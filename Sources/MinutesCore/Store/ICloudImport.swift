import Foundation
import GRDB

/// iCloud から取り込んだ録音の記録（SPEC §4.6）。録音の ID は端末の client_id。会議を消しても残し、同じ録音を取り込み直さない。
/// 取り込めなかった録音は回数を覚えて、間をあけて試し直す（`CloudImportRecord` と同じ間）。
public struct ICloudImportRecord: MinutesRecord, Equatable {
    public static let databaseTableName = "icloud_imports"

    public var clientId: String
    /// 作った会議（取り込めなかった録音は nil。会議を消しても消さない）
    public var meetingId: String?
    public var status: String
    public var attempts: Int
    public var attemptedAt: Date
    public var error: String?
    /// この日時を過ぎたら、iCloud の音声を消してよい（取り込めた録音だけ）
    public var purgeAfter: Date?
    /// 受け取った印を iCloud に書けた（書けなかったら、次の見回りで書き直す）
    public var receivedMarked: Bool
    /// iCloud の音声を消した（もう見に行かない）
    public var purged: Bool

    public static let imported = "imported"
    public static let failed = "failed"
    /// いまは取り込まないが、あとで見直す（ほかの Mac が取り込み中・この版が読めない型）
    public static let deferred = "deferred"

    public var isImported: Bool { status == Self.imported }
    /// 次に見直してよい時刻。取り込めなかった録音は 10 分から倍々（`CloudImportRecord` と同じ）、見送った録音は 1 時間ごと。
    public var retryAt: Date {
        attemptedAt.addingTimeInterval(status == Self.deferred ? ICloudMeetingImport.claimStaleAfter : CloudImportRecord.retryDelay(attempts: attempts))
    }
}

public extension Store {
    func iCloudImports() throws -> [ICloudImportRecord] {
        try writer.read { db in try ICloudImportRecord.fetchAll(db) }
    }

    func iCloudImport(clientId: String) throws -> ICloudImportRecord? {
        try writer.read { db in try ICloudImportRecord.fetchOne(db, key: clientId) }
    }

    /// iCloud の録音から会議を作る。会議の行・後処理の依頼・取り込みの記録を 1 つのトランザクションで書く。
    /// すでに取り込み済みなら、何も書かずに nil を返す。この Mac の手段で文字起こしと要約をする（サーバー処理済みの印は付けない）。
    func createICloudMeeting(_ meeting: MeetingRecord, clientId: String, purgeAfter: Date) throws -> MeetingRecord? {
        guard meeting.audioDirectoryURL != nil else { throw PipelineError.noAudio(meeting.id) }
        var record = meeting
        record.meetingStatus = .finalizing
        record.cloudProcessed = false
        record.createdAt = Date()
        record.updatedAt = record.createdAt
        return try writer.write { db in
            if let existing = try ICloudImportRecord.fetchOne(db, key: clientId), existing.isImported { return nil }
            try record.insert(db)
            try db.execute(sql: "INSERT INTO post_processing_jobs(meeting_id, status, enqueued_at) VALUES (?, 'queued', ?)",
                           arguments: [record.id, Store.isoString(Date())])
            try ICloudImportRecord(clientId: clientId, meetingId: record.id, status: ICloudImportRecord.imported, attempts: 0,
                                   attemptedAt: record.createdAt, error: nil, purgeAfter: purgeAfter, receivedMarked: false, purged: false).save(db)
            return record
        }
    }

    /// 取り込めなかった録音を覚える（次は間をあけて試す）。取り込み済みの記録は書き換えない。
    func recordICloudImportFailure(clientId: String, error: String, now: Date = Date()) throws {
        try writer.write { db in
            let previous = try ICloudImportRecord.fetchOne(db, key: clientId)
            guard previous?.isImported != true else { return }
            let attempts = previous?.status == ICloudImportRecord.failed ? (previous?.attempts ?? 0) + 1 : 1
            try ICloudImportRecord(clientId: clientId, meetingId: nil, status: ICloudImportRecord.failed, attempts: attempts, attemptedAt: now,
                                   error: String(error.prefix(500)), purgeAfter: nil, receivedMarked: false, purged: false).save(db)
        }
    }

    /// いまは取り込まない録音を覚える（1 時間ごとに見直す）。取り込み済みの記録は書き換えない。
    func deferICloudImport(clientId: String, reason: String, now: Date = Date()) throws {
        try writer.write { db in
            guard try ICloudImportRecord.fetchOne(db, key: clientId)?.isImported != true else { return }
            try ICloudImportRecord(clientId: clientId, meetingId: nil, status: ICloudImportRecord.deferred, attempts: 0, attemptedAt: now,
                                   error: reason, purgeAfter: nil, receivedMarked: false, purged: false).save(db)
        }
    }

    /// 見直さなくてよくなった録音（ほかの Mac が受け取った・iCloud から消えた）の記録を消す。取り込み済みの記録は消さない。
    func forgetICloudImport(clientId: String) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM icloud_imports WHERE client_id = ? AND status != 'imported'", arguments: [clientId])
        }
    }

    func markICloudReceivedWritten(clientId: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE icloud_imports SET received_marked = 1 WHERE client_id = ?", arguments: [clientId])
        }
    }

    /// この Mac の印（iCloud の録音に「取り込みを始めた Mac」として書く。DB ごとに 1 つ作って覚える）。
    func iCloudDeviceID() throws -> String {
        if let existing = try cloudState("icloud.device_id") { return existing }
        let created = UUID().uuidString.lowercased()
        try setCloudState("icloud.device_id", created)
        return created
    }

    func markICloudAudioPurged(clientId: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE icloud_imports SET purged = 1 WHERE client_id = ?", arguments: [clientId])
        }
    }
}
