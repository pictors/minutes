// iCloud（CloudKit）の録音の読み書き（SPEC §4.6）。
//
// 確かめたこと（2026-11-29、macOS 27.2 の SDK と実機）:
// - Developer ID で署名したアプリは、プロビジョニングプロファイル（Contents/embedded.provisionprofile）と iCloud の entitlements が
//   あれば CloudKit を使える。Developer ID のプロファイルが許す環境は Production だけ。
// - iCloud の entitlements のない実行ファイルは、CKContainer を作った時点で落ちる（何も出さずに SIGTRAP）。
//   `swift run`・`swift test`・minutes-cli・プロファイルのないビルドでは、`ICloudAvailability.isEntitled` を見てから作る。
// - `recordZoneChanges(inZoneWith:since:desiredKeys:)` の desiredKeys に音声の欄を入れなければ、変更を読むだけでは音声を落とさない。
// - 使い始めたばかりのコンテナは、保存が quotaExceeded（Retry after つき）で断られることがある（容量ではない。待てば通る）。
import CloudKit
import Foundation
import Security

/// この実行ファイルが iCloud（CloudKit）を使えるか。使えないときは、CloudKit のコードを呼ばない（呼ぶと落ちる）。
public enum ICloudAvailability {
    public static var containerIdentifier: String { ICloudSchema.containerIdentifier }

    /// 署名に iCloud の entitlements があり、会議のコンテナが入っている。
    public static let isEntitled: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil)
        let containers = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String]
        return services != nil && (containers ?? []).contains(containerIdentifier)
    }()
}

/// CloudKit のプライベート DB を相手にする口。`ICloudAvailability.isEntitled` のときだけ作る。
public final class CloudKitRecordingSource: ICloudRecordingSource, @unchecked Sendable {
    private let container: CKContainer
    private let database: CKDatabase
    private let zoneID = CKRecordZone.ID(zoneName: ICloudSchema.zoneName, ownerName: CKCurrentUserDefaultName)

    public init?() {
        guard ICloudAvailability.isEntitled else { return nil }
        container = CKContainer(identifier: ICloudAvailability.containerIdentifier)
        database = container.privateCloudDatabase
    }

    /// iCloud のアカウントを使えるか（使えないときは理由の文）。
    public func accountProblem() async -> String? {
        do {
            switch try await container.accountStatus() {
            case .available: return nil
            case .noAccount: return "この Mac は iCloud にサインインしていません"
            case .restricted: return "この Mac では iCloud が制限されています"
            case .temporarilyUnavailable: return "iCloud のアカウントを確かめられません（システム設定で確認してください）"
            case .couldNotDetermine: return "iCloud のアカウントの状態が分かりません"
            @unknown default: return "iCloud のアカウントの状態が分かりません"
            }
        } catch {
            return Self.interruption(error)?.message ?? error.localizedDescription
        }
    }

    public func changes(since token: Data?) async throws -> ICloudChanges {
        var since: CKServerChangeToken?
        if let token { since = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: token) }
        do {
            return try await readChanges(since: since)
        } catch let error as CKError where error.code == .changeTokenExpired {
            // 続きの印が古すぎる: 最初から読み直す（取り込み済みの記録があるので二重にならない）
            return try await translating { try await self.readChanges(since: nil) }
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            // まだ誰も録っていない
            return ICloudChanges(recordings: [], token: nil)
        } catch {
            throw Self.interruption(error) ?? error
        }
    }

    private func readChanges(since: CKServerChangeToken?) async throws -> ICloudChanges {
        var token = since
        var recordings: [String: ICloudRecording] = [:]
        var more = true
        while more {
            // 音声の欄（区切りの data）は頼まない。変更を読むだけでは音声を落とさない
            let page = try await database.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: ICloudSchema.recordingKeys)
            for (id, result) in page.modificationResultsByID {
                guard let record = try? result.get().record, record.recordType == ICloudSchema.recordingType else { continue }
                recordings[id.recordName] = ICloudSchema.recording(record)
            }
            for deletion in page.deletions { recordings[deletion.recordID.recordName] = nil }
            token = page.changeToken
            more = page.moreComing
        }
        let data = try token.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return ICloudChanges(recordings: Array(recordings.values), token: data)
    }

    public func recording(_ clientID: String) async throws -> ICloudRecording? {
        try await fetch(clientID).map(ICloudSchema.recording)
    }

    public func download(_ part: ICloudRecording.Part, of clientID: String, to url: URL) async throws {
        let id = CKRecord.ID(recordName: ICloudSchema.partName(part, of: clientID), zoneID: zoneID)
        let record = try await translating { try await self.database.record(for: id) }
        guard let asset = record["data"] as? CKAsset, let source = asset.fileURL else {
            throw ICloudMeetingImport.ImportError.incomplete
        }
        try FileManager.default.copyItem(at: source, to: url)
    }

    public func claim(_ clientID: String, by device: String, now: Date, staleAfter: TimeInterval) async throws -> Bool {
        guard let record = try await fetch(clientID) else { return false }
        if let owner = record["claimedBy"] as? String, owner != device, let at = record["claimedAt"] as? Date,
           now.timeIntervalSince(at) < staleAfter {
            return false
        }
        if record["claimedBy"] as? String == device { return true }
        record["claimedBy"] = device as NSString
        record["claimedAt"] = now as NSDate
        do {
            // 読んだあとにほかの Mac が書き換えていたら断られる（先に印を付けた 1 台だけが取り込む）
            _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
                .saveResults[record.recordID]?.get()
            return true
        } catch let error as CKError where error.code == .serverRecordChanged {
            return false
        } catch {
            throw Self.interruption(error) ?? error
        }
    }

    public func markReceived(_ clientID: String, at date: Date, purgeAfter: Date) async throws {
        guard let record = try await fetch(clientID) else { return }
        record["receivedAt"] = date as NSDate
        record["purgeAfter"] = purgeAfter as NSDate
        try await translating {
            _ = try await self.database.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys, atomically: true)
                .saveResults[record.recordID]?.get()
        }
    }

    public func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws {
        let ids = parts.map { CKRecord.ID(recordName: ICloudSchema.partName($0, of: clientID), zoneID: zoneID) }
        // 1 回の操作に入るレコードの数に上限がある
        for start in stride(from: 0, to: ids.count, by: 100) {
            let batch = Array(ids[start..<min(ids.count, start + 100)])
            try await translating {
                let result = try await self.database.modifyRecords(saving: [], deleting: batch, savePolicy: .allKeys, atomically: false)
                for (_, outcome) in result.deleteResults {
                    // すでに消えている区切りは、消えたものとして進む
                    if case let .failure(error) = outcome, (error as? CKError)?.code != .unknownItem { throw error }
                }
            }
        }
    }

    private func fetch(_ clientID: String) async throws -> CKRecord? {
        do {
            return try await database.record(for: CKRecord.ID(recordName: clientID, zoneID: zoneID))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound || error.code == .userDeletedZone {
            return nil
        } catch {
            throw Self.interruption(error) ?? error
        }
    }

    private func translating<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw Self.interruption(error) ?? error }
    }

    /// 取り込み全体をやめる誤り（回線・アカウント・混雑・一時的な制限）。録音ごとの失敗としては覚えない。
    static func interruption(_ error: Error) -> ICloudInterruption? {
        guard let error = error as? CKError else {
            return error is URLError ? ICloudInterruption("回線につながりません") : nil
        }
        switch error.code {
        case .networkUnavailable, .networkFailure: return ICloudInterruption("回線につながりません")
        case .notAuthenticated, .accountTemporarilyUnavailable: return ICloudInterruption("iCloud にサインインしていません")
        case .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost: return ICloudInterruption("iCloud が混み合っています")
        // 使い始めたばかりのコンテナでも出る（Retry after つき）。容量とは限らないので、待って試す
        case .quotaExceeded: return ICloudInterruption("iCloud に書けません（少し待つか、iCloud の空き容量を確かめてください）")
        case .operationCancelled: return ICloudInterruption("中止しました")
        default: return nil
        }
    }
}
