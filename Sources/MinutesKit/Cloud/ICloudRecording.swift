// iCloud（CloudKit）に置く録音の型と、書く側（SPEC §4.6）。iPhone・Apple Watch の Minutes が書き、Mac の Minutes が読む。
//
// 確かめたこと（2026-11-29、iOS・macOS 27.2 の SDK と実機）:
// - 本番環境の型は足すだけで消せない。レコードは 1 MB まで、アセット 1 つは 50 MB まで（Apple の CloudKit Web Services の文書）。
// - 既定の保存（変わっていなければ書く）は、同じ名前のレコードがあると断られる。送り直しが重複にも失敗にもならないよう、
//   書く側は欄を上書きする保存（allKeys）を使う。
// - iCloud の entitlements のない実行ファイルは、CKContainer を作った時点で落ちる。作る前に呼び出し側が見分ける。
import CloudKit
import Foundation

/// iCloud（利用者のプライベート DB）に置かれた録音 1 つ（SPEC §4.6）。iPhone・Apple Watch の Minutes が書く。
/// 録音の ID は端末の client_id。音声は区切り（`Part`）に分かれていて、`finished` が付くまではそろっていない。
public struct ICloudRecording: Sendable, Equatable {
    /// この版が読める型の版（`schema`）。これより新しい録音は飛ばす
    public static let supportedSchema = 1

    public struct Part: Sendable, Equatable, Codable {
        public var run: Int
        public var offset: Int
        public var size: Int
        /// 区切りのバイト列の SHA-256（16 進）
        public var sha256: String

        public init(run: Int, offset: Int, size: Int, sha256: String) {
            self.run = run
            self.offset = offset
            self.size = size
            self.sha256 = sha256
        }
    }

    public var clientID: String
    public var schema: Int
    /// 録った機器（`iphone` / `watch`）
    public var source: String?
    public var startedAt: Date?
    public var title: String?
    /// 録音が終わり、区切りがすべて書かれた
    public var finished: Bool
    public var durationSeconds: Double?
    /// 終わったときの区切りの一覧（走の順・位置の順につなぐと音声になる）
    public var parts: [Part]
    /// 取り込みを始めた Mac の印
    public var claimedBy: String?
    public var claimedAt: Date?
    /// Mac が取り込み終えた
    public var receivedAt: Date?
    /// この日時を過ぎたら、音声の区切りを iCloud から消してよい
    public var purgeAfter: Date?

    public init(clientID: String, schema: Int = ICloudRecording.supportedSchema, source: String? = nil, startedAt: Date? = nil, title: String? = nil,
                finished: Bool = false, durationSeconds: Double? = nil, parts: [Part] = [], claimedBy: String? = nil, claimedAt: Date? = nil,
                receivedAt: Date? = nil, purgeAfter: Date? = nil) {
        self.clientID = clientID
        self.schema = schema
        self.source = source
        self.startedAt = startedAt
        self.title = title
        self.finished = finished
        self.durationSeconds = durationSeconds
        self.parts = parts
        self.claimedBy = claimedBy
        self.claimedAt = claimedAt
        self.receivedAt = receivedAt
        self.purgeAfter = purgeAfter
    }
}

/// iCloud の録音の型の名前と欄（本番の型は足すだけで消せない。変えるときは版 `schema` を上げて、読む側が飛ばせるようにする）。
public enum ICloudSchema {
    public static let containerIdentifier = "iCloud.jp.pictors.minutes"
    public static let zoneName = "Recordings"
    public static let recordingType = "Recording"
    public static let partType = "RecordingPart"

    /// 録音のレコードの欄（音声は持たない）
    public static let recordingKeys = ["schema", "source", "startedAt", "title", "finished", "durationSeconds", "parts", "runs",
                                       "claimedBy", "claimedAt", "receivedAt", "purgeAfter"]

    public static var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName) }

    /// 区切りのレコードの名前
    public static func partName(_ part: ICloudRecording.Part, of clientID: String) -> String {
        "\(clientID).\(part.run).\(part.offset)"
    }

    public static func recording(_ record: CKRecord) -> ICloudRecording {
        var parts: [ICloudRecording.Part] = []
        if let json = record["parts"] as? String, let decoded = try? JSONDecoder().decode([ICloudRecording.Part].self, from: Data(json.utf8)) {
            parts = decoded
        }
        return ICloudRecording(
            clientID: record.recordID.recordName,
            // 版の欄がない録音は読まない（読めない版として飛ばす）
            schema: (record["schema"] as? NSNumber)?.intValue ?? Int.max,
            source: record["source"] as? String,
            startedAt: record["startedAt"] as? Date,
            title: record["title"] as? String,
            finished: ((record["finished"] as? NSNumber)?.intValue ?? 0) == 1,
            durationSeconds: (record["durationSeconds"] as? NSNumber)?.doubleValue,
            parts: parts,
            claimedBy: record["claimedBy"] as? String,
            claimedAt: record["claimedAt"] as? Date,
            receivedAt: record["receivedAt"] as? Date,
            purgeAfter: record["purgeAfter"] as? Date
        )
    }
}

/// 録音を iCloud に置く口（端末の送る側が使う）。実物は `ICloudRecordingWriter`、開発の確かめではフォルダに書く偽物に差し替える。
public protocol ICloudRecordingSink: Sendable {
    func ensureZone() async throws
    func begin(clientID: String, source: String, startedAt: Date, title: String?) async throws
    func savePart(_ part: ICloudRecording.Part, of clientID: String, file: URL) async throws
    func finish(clientID: String, durationSeconds: Double, parts: [ICloudRecording.Part], runs: String?) async throws
    func recording(clientID: String) async throws -> ICloudRecording?
    func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws
    func delete(clientID: String) async throws
}

/// 録音を iCloud に書く側（iPhone・Apple Watch。Mac の確かめ用の CLI も使う）。iCloud の entitlements があるときだけ作る。
/// どの保存も、同じ名前のレコードを上書きする（送り直しても重複しない）。誤りは CloudKit のもの（CKError）をそのまま投げる。
public final class ICloudRecordingWriter: ICloudRecordingSink, @unchecked Sendable {
    private let container: CKContainer
    private let database: CKDatabase

    public init(containerIdentifier: String = ICloudSchema.containerIdentifier) {
        container = CKContainer(identifier: containerIdentifier)
        database = container.privateCloudDatabase
    }

    public func accountStatus() async throws -> CKAccountStatus { try await container.accountStatus() }

    /// ゾーンを作る（あれば何もしない）。
    public func ensureZone() async throws {
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: ICloudSchema.zoneID)], deleting: [])
    }

    /// 録音を始めた: 録音のレコードを置く（終わりの印はまだ）。
    public func begin(clientID: String, source: String, startedAt: Date, title: String?) async throws {
        let record = CKRecord(recordType: ICloudSchema.recordingType, recordID: recordingID(clientID))
        record["schema"] = ICloudRecording.supportedSchema as NSNumber
        record["source"] = source as NSString
        record["startedAt"] = startedAt as NSDate
        if let title, !title.isEmpty { record["title"] = title as NSString }
        try await save(record)
    }

    /// 音声の区切りを 1 つ置く。`file` は、その区切りのバイト列だけが入ったファイル。
    public func savePart(_ part: ICloudRecording.Part, of clientID: String, file: URL) async throws {
        let id = CKRecord.ID(recordName: ICloudSchema.partName(part, of: clientID), zoneID: ICloudSchema.zoneID)
        let record = CKRecord(recordType: ICloudSchema.partType, recordID: id)
        // 録音を消すと、区切りも一緒に消える
        record["recording"] = CKRecord.Reference(recordID: recordingID(clientID), action: .deleteSelf)
        record["run"] = part.run as NSNumber
        record["offset"] = part.offset as NSNumber
        record["size"] = part.size as NSNumber
        record["sha256"] = part.sha256 as NSString
        record["data"] = CKAsset(fileURL: file)
        try await save(record)
    }

    /// 録音が終わり、区切りをすべて置いた: 終わりの印と区切りの一覧を書く。Mac はこれが付いてから取り込む。
    public func finish(clientID: String, durationSeconds: Double, parts: [ICloudRecording.Part], runs: String?) async throws {
        let record = CKRecord(recordType: ICloudSchema.recordingType, recordID: recordingID(clientID))
        record["durationSeconds"] = durationSeconds as NSNumber
        record["parts"] = String(decoding: try JSONEncoder().encode(parts), as: UTF8.self) as NSString
        if let runs { record["runs"] = runs as NSString }
        record["finished"] = 1 as NSNumber
        try await save(record)
    }

    /// 録音の今の状態（Mac が受け取ったか、など）。なければ nil。
    public func recording(clientID: String) async throws -> ICloudRecording? {
        do {
            return ICloudSchema.recording(try await database.record(for: recordingID(clientID)))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound || error.code == .userDeletedZone {
            return nil
        }
    }

    /// 音声の区切りを消す（録音のレコードは残す）。すでに消えているものは、消えたものとして進む。
    public func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws {
        let ids = parts.map { CKRecord.ID(recordName: ICloudSchema.partName($0, of: clientID), zoneID: ICloudSchema.zoneID) }
        // 1 回の操作に入るレコードの数に上限がある
        for start in stride(from: 0, to: ids.count, by: 100) {
            let result = try await database.modifyRecords(saving: [], deleting: Array(ids[start..<min(ids.count, start + 100)]),
                                                          savePolicy: .allKeys, atomically: false)
            for (_, outcome) in result.deleteResults {
                if case let .failure(error) = outcome, (error as? CKError)?.code != .unknownItem { throw error }
            }
        }
    }

    /// 録音を消す（区切りも一緒に消える）。なければ何もしない。
    public func delete(clientID: String) async throws {
        let id = recordingID(clientID)
        let result = try await database.modifyRecords(saving: [], deleting: [id], savePolicy: .allKeys, atomically: false)
        if case let .failure(error)? = result.deleteResults[id] {
            let code = (error as? CKError)?.code
            if code != .unknownItem && code != .zoneNotFound && code != .userDeletedZone { throw error }
        }
    }

    private func recordingID(_ clientID: String) -> CKRecord.ID { CKRecord.ID(recordName: clientID, zoneID: ICloudSchema.zoneID) }

    private func save(_ record: CKRecord) async throws {
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: true)
        _ = try result.saveResults[record.recordID]?.get()
    }
}
