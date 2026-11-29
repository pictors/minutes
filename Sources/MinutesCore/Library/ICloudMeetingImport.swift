import CryptoKit
import Foundation

/// 前回の続きから読んだ変更。
public struct ICloudChanges: Sendable {
    /// 作られた・書き換えられた録音
    public var recordings: [ICloudRecording]
    /// 次に渡す続きの印（nil は、まだゾーンがない）
    public var token: Data?

    public init(recordings: [ICloudRecording], token: Data?) {
        self.recordings = recordings
        self.token = token
    }
}

/// iCloud の録音を読み書きする口。実物は CloudKit（アプリの側。iCloud の entitlements があるビルドだけ）、テストは偽物。
public protocol ICloudRecordingSource: Sendable {
    /// 前回の続き（`token`）からの変更。続きの印が古すぎるときは、実装が最初から読み直す。ゾーンがなければ 0 件。
    func changes(since token: Data?) async throws -> ICloudChanges
    /// 録音 1 つを読み直す（なければ nil）
    func recording(_ clientID: String) async throws -> ICloudRecording?
    /// 区切り 1 つの中身を `url` に落とす
    func download(_ part: ICloudRecording.Part, of clientID: String, to url: URL) async throws
    /// 取り込みの印を付ける。同じ Mac の印はそのまま true。ほかの Mac が先に付けていたら false（`staleAfter` より古い印は無いものとして上書きする）
    func claim(_ clientID: String, by device: String, now: Date, staleAfter: TimeInterval) async throws -> Bool
    /// 取り込み終えた印と、音声を消してよい日時を書く
    func markReceived(_ clientID: String, at date: Date, purgeAfter: Date) async throws
    /// 音声の区切りを消す（録音の行は残す）
    func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws
}

/// 取り込み全体をやめる誤り（回線・iCloud のアカウント・混雑）。実物の口が、CloudKit の誤りをこれに直して投げる。
public struct ICloudInterruption: LocalizedError, Sendable, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// iPhone・Apple Watch の録音を、利用者の iCloud から取り込んで、この Mac の会議にする（SPEC §4.6）。
/// - 音声の区切りを落として照らし、つないで、外部の録音の取り込み（`AudioImport`）と同じ形の会議にする（音声全体を 1 本の system トラック）。
/// - 文字起こしと要約は、この Mac の手段でする（サーバーから取り込んだ会議とは違い、処理済みの印は付けない）。
/// - 同じ録音は二重に取り込まない（`icloud_imports`。会議を消しても取り込み直さない）。Mac が 2 台あるときは、先に印を付けた 1 台だけが取り込む。
/// - 取り込んだあと、iCloud の音声は設定の日数だけ残してから消す。
public enum ICloudMeetingImport {
    public static let platforms: [String: MeetingPlatform] = ["iphone": .iphone, "watch": .watch]
    /// 続きの印を覚えるキー（`cloud_state`）
    static let tokenKey = "icloud.change_token"
    /// 取り込みの印を古いものと見なすまで（印を付けたまま止まった Mac に備える）
    public static let claimStaleAfter: TimeInterval = 3600

    public struct Failure: Sendable, Equatable {
        public var clientID: String
        public var message: String
    }

    public struct Report: Sendable {
        public var imported: [MeetingRecord] = []
        /// 取り込めなかった録音（覚えておき、間をあけて試し直す）
        public var failures: [Failure] = []
        /// まだ録音中・送信中の録音
        public var pending = 0
        /// いまは取り込まず、あとで見直す録音（ほかの Mac が取り込み中・この版が読めない型）
        public var deferred = 0
        /// iCloud の音声を消した録音の数
        public var purged = 0
        /// 途中でやめた理由（回線・iCloud のアカウントなど。残りは次の取り込みで続ける）
        public var interruption: String?

        public init() {}
    }

    public enum ImportError: LocalizedError, Equatable {
        case incomplete
        case mismatch(String)
        case unreadableAudio(String)
        case tooShort

        public var errorDescription: String? {
            switch self {
            case .incomplete: "音声の区切りがそろっていません"
            case let .mismatch(detail): "音声の区切りが合いません（\(detail)）"
            case let .unreadableAudio(detail): "iCloud の音声を読めません（\(detail)）"
            case .tooShort: "音声が短すぎます"
            }
        }
    }

    /// 変更を読み、まだ取り込んでいない録音を取り込み、期限の来た音声を iCloud から消す。会議と後処理の依頼を作るだけで、後処理は呼び出し側が始める。
    /// 変更を読めなければ投げる。途中の回線などの誤りは `interruption` に残してそこでやめ（続きの印を進めない）、1 つの録音だけの誤りは覚えて次へ進む。
    /// 音声全体を読み込むので、main の外で呼ぶ。同じプロセスで同時に 2 つ走らせない。
    public static func pull(source: any ICloudRecordingSource, store: Store, audioRoot: URL, device: String, retentionDays: Int,
                            privacy: PrivacyMode = .cloudOk, now: Date = Date()) async throws -> Report {
        let token = try store.cloudState(tokenKey).flatMap { Data(base64Encoded: $0) }
        let changes = try await source.changes(since: token)
        var report = Report()
        let known = Dictionary(uniqueKeysWithValues: try store.iCloudImports().map { ($0.clientId, $0) })

        // 変わった録音と、前に取り込めなかった・見送った録音のうち、見直す時刻の来たもの
        var candidates = changes.recordings
        let changed = Set(candidates.map(\.clientID))
        do {
            for record in known.values where !record.isImported && record.retryAt <= now && !changed.contains(record.clientId) {
                if let recording = try await source.recording(record.clientId) {
                    candidates.append(recording)
                } else {
                    // iCloud から消えた（端末で消した）
                    try store.forgetICloudImport(clientId: record.clientId)
                }
            }
        } catch let error as ICloudInterruption {
            report.interruption = error.message
            return report
        }

        for recording in candidates.sorted(by: { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }) {
            guard let platform = recording.source.flatMap({ platforms[$0] }) else { continue }
            guard recording.finished else {
                if let started = recording.startedAt, now.timeIntervalSince(started) < CloudMeetingImport.activeWindow { report.pending += 1 }
                continue
            }
            let record = known[recording.clientID]
            // この Mac が取り込み済みの録音と、取り込めずに次に試す時刻を待っている録音（見送った録音は、変更が届いたらすぐ見直す）
            if let record, record.isImported || (record.status == ICloudImportRecord.failed && record.retryAt > now) { continue }
            // ほかの Mac が受け取った録音は、もう見ない
            guard recording.receivedAt == nil else {
                try? store.forgetICloudImport(clientId: recording.clientID)
                continue
            }
            // この版が読めない型の録音は、見送って覚える（Mac を新しくしたあとで取り込む）
            guard recording.schema <= ICloudRecording.supportedSchema else {
                try? store.deferICloudImport(clientId: recording.clientID, reason: "この版の Minutes では読めない録音です", now: now)
                report.deferred += 1
                continue
            }
            do {
                try Task.checkCancellation()
                // ほかの Mac が取り込み中なら見送る（その Mac が止まっていたら、印が古くなったあとで取り込む）
                guard try await source.claim(recording.clientID, by: device, now: now, staleAfter: claimStaleAfter) else {
                    try? store.deferICloudImport(clientId: recording.clientID, reason: "ほかの Mac が取り込み中です", now: now)
                    report.deferred += 1
                    continue
                }
                let purgeAfter = now.addingTimeInterval(Double(max(0, retentionDays)) * 86_400)
                if let meeting = try await importRecording(recording, platform: platform, source: source, store: store, audioRoot: audioRoot,
                                                           privacy: privacy, purgeAfter: purgeAfter) {
                    report.imported.append(meeting)
                }
            } catch let error as ICloudInterruption {
                report.interruption = error.message
                return report
            } catch is CancellationError {
                report.interruption = "中止しました"
                return report
            } catch {
                try? store.recordICloudImportFailure(clientId: recording.clientID, error: error.localizedDescription, now: now)
                report.failures.append(Failure(clientID: recording.clientID, message: error.localizedDescription))
            }
        }
        // ここまで来たら、読んだ変更はすべて見た（取り込めなかった録音は記録にある）。続きの印を進める
        if let next = changes.token { try store.setCloudState(tokenKey, next.base64EncodedString()) }

        // 受け取った印を iCloud に書く（会議はもうできている。書けなかった印は、次の見回りで書き直す）と、
        // 残す期間を過ぎた音声を iCloud から消す
        do {
            for record in try store.iCloudImports() where record.isImported {
                if !record.receivedMarked {
                    try await source.markReceived(record.clientId, at: record.attemptedAt, purgeAfter: record.purgeAfter ?? record.attemptedAt)
                    try store.markICloudReceivedWritten(clientId: record.clientId)
                }
                if !record.purged, (record.purgeAfter ?? .distantFuture) <= now {
                    if let recording = try await source.recording(record.clientId), !recording.parts.isEmpty {
                        try await source.deleteParts(recording.parts, of: record.clientId)
                    }
                    try store.markICloudAudioPurged(clientId: record.clientId)
                    report.purged += 1
                }
            }
        } catch let error as ICloudInterruption {
            report.interruption = error.message
        }
        return report
    }

    /// 1 つの録音を会議にする。すでに取り込み済みなら nil。
    static func importRecording(_ recording: ICloudRecording, platform: MeetingPlatform, source: any ICloudRecordingSource, store: Store,
                                audioRoot: URL, privacy: PrivacyMode, purgeAfter: Date) async throws -> MeetingRecord? {
        guard !recording.parts.isEmpty else { throw ImportError.incomplete }
        let id = ULID.generate()
        let directory = audioRoot.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            // 区切りを走の順・位置の順に落として照らし、1 本につなぐ
            let joined = directory.appendingPathComponent("icloud_audio.download")
            FileManager.default.createFile(atPath: joined.path, contents: nil)
            let output = try FileHandle(forWritingTo: joined)
            do {
                defer { try? output.close() }
                let piece = directory.appendingPathComponent("icloud_part.download")
                var expected = (run: -1, offset: 0)
                for part in recording.parts.sorted(by: { ($0.run, $0.offset) < ($1.run, $1.offset) }) {
                    // 走の中は、位置が切れ目なく続く
                    if part.run != expected.run { expected = (part.run, 0) }
                    guard part.offset == expected.offset else { throw ImportError.mismatch("走 \(part.run) の位置 \(part.offset)") }
                    try? FileManager.default.removeItem(at: piece)
                    try await source.download(part, of: recording.clientID, to: piece)
                    let data = try Data(contentsOf: piece)
                    guard data.count == part.size else { throw ImportError.mismatch("走 \(part.run) の位置 \(part.offset) の大きさ") }
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    guard digest == part.sha256.lowercased() else { throw ImportError.mismatch("走 \(part.run) の位置 \(part.offset) の中身") }
                    try output.write(contentsOf: data)
                    expected.offset += part.size
                }
                try? FileManager.default.removeItem(at: piece)
            }
            // AVAudioFile は拡張子で読み方を決めるので、中身に合う名前にしてから読む
            let audio = directory.appendingPathComponent("icloud_audio." + CloudMeetingImport.audioExtension(of: joined))
            try FileManager.default.moveItem(at: joined, to: audio)
            let samples: [Float]
            do { samples = try AudioFileTools.loadMono16k(audio) } catch { throw ImportError.unreadableAudio(error.localizedDescription) }
            let duration = Double(samples.count) / AudioFileTools.sttSampleRate
            guard duration >= AudioImport.minimumDuration else { throw ImportError.tooShort }
            // 外部の録音の取り込みと同じ 2 つのファイル（文字起こし用の WAV と、保存・再生用の m4a）
            try AudioFileTools.writeWAV(samples: samples, sampleRate: AudioFileTools.sttSampleRate,
                                        to: directory.appendingPathComponent(RecordingSession.systemSTTName))
            try AudioFileTools.writeAAC(samples: samples, sampleRate: AudioFileTools.sttSampleRate,
                                        to: directory.appendingPathComponent(RecordingSession.systemArchiveName), bitrate: AudioImport.archiveBitrate)
            try FileManager.default.removeItem(at: audio)

            let startedAt = recording.startedAt ?? Date()
            // 題名を付けずに録った会議は、仮の題名にして要約に付けさせる（SPEC §8.1）
            let title = recording.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let record = MeetingRecord(
                id: id,
                title: title.isEmpty ? CloudMeetingImport.fallbackTitle(platform: platform) : title,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(duration),
                platform: platform,
                privacyMode: privacy,
                status: .finalizing,
                audioDir: directory.path,
                // 録音の原点と会議の開始を同じにする（外部の録音の取り込みと同じ）
                recordingStartedAt: startedAt,
                titleAuto: title.isEmpty
            )
            guard let created = try store.createICloudMeeting(record, clientId: recording.clientID, purgeAfter: purgeAfter) else {
                try? FileManager.default.removeItem(at: directory)
                return nil
            }
            return created
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
