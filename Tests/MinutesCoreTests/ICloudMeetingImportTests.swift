import AVFoundation
import CryptoKit
import Foundation
@testable import MinutesCore
import Synchronization
import Testing

/// 偽の iCloud（録音と区切りの中身を持ち、呼ばれたことを数える）。
private final class FakeICloud: ICloudRecordingSource, Sendable {
    struct State {
        var recordings: [String: ICloudRecording] = [:]
        var data: [String: Data] = [:]
        /// 変更の順（録音の ID）。続きの印は、この列のどこまで読んだか
        var log: [String] = []
        var downloads = 0
        var deleted: [String] = []
        var received: [String: (at: Date, purgeAfter: Date)] = [:]
        var interruptOnChanges = false
        var interruptOnDownload = false
        var interruptOnMark = false
        var zoneExists = true
    }

    let state = Mutex(State())

    static func key(_ clientID: String, _ part: ICloudRecording.Part) -> String { "\(clientID).\(part.run).\(part.offset)" }

    /// 録音を置く（音声を走ごとの `chunk` バイトの区切りに分ける）。
    func put(_ clientID: String, runs: [Data], chunk: Int = 4_000, source: String = "iphone", title: String? = nil, startedAt: Date,
             finished: Bool = true) {
        var parts: [ICloudRecording.Part] = []
        var blobs: [String: Data] = [:]
        for (run, bytes) in runs.enumerated() {
            var offset = 0
            while offset < bytes.count {
                let piece = bytes.subdata(in: offset..<min(bytes.count, offset + chunk))
                let part = ICloudRecording.Part(run: run, offset: offset, size: piece.count,
                                                sha256: SHA256.hash(data: piece).map { String(format: "%02x", $0) }.joined())
                parts.append(part)
                blobs[Self.key(clientID, part)] = piece
                offset += piece.count
            }
        }
        state.withLock {
            $0.recordings[clientID] = ICloudRecording(clientID: clientID, source: source, startedAt: startedAt, title: title, finished: finished,
                                                      durationSeconds: 3, parts: finished ? parts : [])
            $0.data.merge(blobs) { _, new in new }
            $0.log.append(clientID)
        }
    }

    func touch(_ clientID: String, _ change: (inout ICloudRecording) -> Void) {
        state.withLock {
            guard var recording = $0.recordings[clientID] else { return }
            change(&recording)
            $0.recordings[clientID] = recording
            $0.log.append(clientID)
        }
    }

    func changes(since token: Data?) async throws -> ICloudChanges {
        try state.withLock { state in
            if state.interruptOnChanges { throw ICloudInterruption("回線がありません") }
            guard state.zoneExists else { return ICloudChanges(recordings: [], token: nil) }
            let from = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            var seen = Set<String>()
            let ids = state.log[min(from, state.log.count)...].filter { seen.insert($0).inserted }
            return ICloudChanges(recordings: ids.compactMap { state.recordings[$0] }, token: Data(String(state.log.count).utf8))
        }
    }

    func recording(_ clientID: String) async throws -> ICloudRecording? {
        state.withLock { $0.recordings[clientID] }
    }

    func download(_ part: ICloudRecording.Part, of clientID: String, to url: URL) async throws {
        let data: Data? = try state.withLock {
            if $0.interruptOnDownload { throw ICloudInterruption("回線が切れました") }
            $0.downloads += 1
            return $0.data[Self.key(clientID, part)]
        }
        guard let data else { throw CocoaError(.fileNoSuchFile) }
        try data.write(to: url)
    }

    func claim(_ clientID: String, by device: String, now: Date, staleAfter: TimeInterval) async throws -> Bool {
        state.withLock {
            guard var recording = $0.recordings[clientID] else { return false }
            if let owner = recording.claimedBy, owner != device, let at = recording.claimedAt, now.timeIntervalSince(at) < staleAfter { return false }
            recording.claimedBy = device
            recording.claimedAt = now
            $0.recordings[clientID] = recording
            return true
        }
    }

    func markReceived(_ clientID: String, at date: Date, purgeAfter: Date) async throws {
        try state.withLock {
            if $0.interruptOnMark { throw ICloudInterruption("回線が切れました") }
            $0.recordings[clientID]?.receivedAt = date
            $0.received[clientID] = (date, purgeAfter)
        }
    }

    func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws {
        state.withLock {
            for part in parts { $0.data[Self.key(clientID, part)] = nil }
            $0.deleted.append(clientID)
        }
    }
}

/// 呼ばれた回数を数える、この Mac の文字起こしの代わり。
private final class CountingTranscriber: BatchTranscriber, Sendable {
    let id = "icloud-fixture"
    let runsLocally = true
    let calls = Mutex(0)

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        calls.withLock { $0 += 1 }
        return TranscriptionResult(segments: [.init(start: 0, end: 2, text: "公開日は来週の月曜日にします。", speakerLabel: "speaker_0")], providerMeta: ["provider": id])
    }
}

private struct ICloudFixture {
    static let phoneID = "33333333-3333-4333-8333-333333333333"
    static let watchID = "44444444-4444-4444-8444-444444444444"
    static let start = Date(timeIntervalSince1970: 1_795_050_000)
    static let now = start.addingTimeInterval(3_600)

    let root: URL
    let store: Store
    let cloud = FakeICloud()
    var audioRoot: URL { root.appendingPathComponent("audio") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("minutes-icloud-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = try Store.open(at: root.appendingPathComponent("test.sqlite"))
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }

    /// iPhone・Watch の録音と同じ形の音声（ADTS の AAC、16 kHz mono 32 kbps）。
    func adts(seconds: Int = 3) throws -> Data {
        let url = root.appendingPathComponent("device-\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
        var file: AVAudioFile? = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = try #require(file?.processingFormat)
        for second in 0..<seconds {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            buffer.frameLength = 16_000
            for i in 0..<16_000 { buffer.floatChannelData![0][i] = 0.2 * sin(Float(second * 16_000 + i) * 2 * .pi * 330 / 16_000) }
            try file?.write(from: buffer)
        }
        file = nil  // 閉じる
        return try Data(contentsOf: url)
    }

    func pull(device: String = "mac-a", retentionDays: Int = 7, now: Date = ICloudFixture.now) async throws -> ICloudMeetingImport.Report {
        try await ICloudMeetingImport.pull(source: cloud, store: store, audioRoot: audioRoot, device: device, retentionDays: retentionDays, now: now)
    }
}

@Suite("iCloud からの取り込み（iPhone・Apple Watch の録音、SPEC §4.6）")
struct ICloudMeetingImportTests {
    @Test("終わった録音を、区切りを照らしてつなぎ、この Mac の手段で処理する会議にする")
    func importsFinishedRecording() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], title: "架空の打ち合わせ", startedAt: ICloudFixture.start)
        fixture.cloud.put(ICloudFixture.watchID, runs: [try fixture.adts()], source: "watch", startedAt: ICloudFixture.start.addingTimeInterval(600))

        let report = try await fixture.pull()
        #expect(report.imported.count == 2)
        #expect(report.failures.isEmpty)
        let phone = try #require(report.imported.first)
        #expect(phone.title == "架空の打ち合わせ")
        #expect(phone.platform == MeetingPlatform.iphone.rawValue)
        #expect(!phone.titleAuto)
        // サーバーから取り込んだ会議とは違い、この Mac で文字起こしと要約をする
        #expect(!phone.cloudProcessed)
        #expect(phone.cloudRecordingId == nil)
        #expect(phone.meetingStatus == .finalizing)
        #expect(phone.language == nil)
        let directory = try #require(phone.audioDirectoryURL)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(RecordingSession.systemSTTName).path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(RecordingSession.systemArchiveName).path))
        let seconds = try AudioFileTools.duration(of: directory.appendingPathComponent(RecordingSession.systemSTTName))
        #expect(abs(seconds - 3) < 0.3)
        // 題名を付けずに録った会議は、仮の題名にして要約に付けさせる
        let watch = report.imported[1]
        #expect(watch.title == "Apple Watch の録音")
        #expect(watch.titleAuto)
        #expect(watch.platform == MeetingPlatform.watch.rawValue)
        // 後処理の依頼と、受け取った印
        let jobs = try await fixture.store.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM post_processing_jobs") }
        #expect(jobs == 2)
        let received = fixture.cloud.state.withLock { $0.received }
        #expect(received[ICloudFixture.phoneID]?.purgeAfter == ICloudFixture.now.addingTimeInterval(7 * 86_400))
        #expect(fixture.cloud.state.withLock { $0.deleted }.isEmpty)
    }

    @Test("中断で分かれた録音（走が 2 つ）は、つないで 1 本にする")
    func joinsRuns() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts(seconds: 3), try fixture.adts(seconds: 2)], startedAt: ICloudFixture.start)
        let report = try await fixture.pull()
        let meeting = try #require(report.imported.first)
        let seconds = try AudioFileTools.duration(of: try #require(meeting.audioDirectoryURL).appendingPathComponent(RecordingSession.systemSTTName))
        #expect(abs(seconds - 5) < 0.4)
    }

    @Test("同じ録音は二重に取り込まない。2 回目は続きから読み、何も落とさない")
    func importsOnce() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        try await #expect(try await fixture.pull().imported.count == 1)
        let downloads = fixture.cloud.state.withLock { $0.downloads }
        try await #expect(try await fixture.pull().imported.isEmpty)
        // 受け取った印で録音が書き換わっても（変更としてもう一度届いても）取り込み直さない
        fixture.cloud.touch(ICloudFixture.phoneID) { _ in }
        try await #expect(try await fixture.pull().imported.isEmpty)
        #expect(fixture.cloud.state.withLock { $0.downloads } == downloads)
        #expect(try fixture.store.listMeetings().count == 1)
    }

    @Test("録音中（終わりの印がない）の録音は取り込まず、終わってから取り込む")
    func waitsForFinish() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        let audio = try fixture.adts()
        fixture.cloud.put(ICloudFixture.phoneID, runs: [audio], startedAt: ICloudFixture.start, finished: false)
        let first = try await fixture.pull()
        #expect(first.imported.isEmpty)
        #expect(first.pending == 1)
        fixture.cloud.put(ICloudFixture.phoneID, runs: [audio], startedAt: ICloudFixture.start)
        try await #expect(try await fixture.pull().imported.count == 1)
    }

    @Test("区切りの中身が合わない録音は取り込まず、覚えて間をあけて試す")
    func rejectsMismatch() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        // 区切りを 1 つ壊す
        fixture.cloud.state.withLock { state in
            let key = state.data.keys.sorted()[0]
            state.data[key] = Data(repeating: 0, count: state.data[key]!.count)
        }
        let report = try await fixture.pull()
        #expect(report.imported.isEmpty)
        #expect(report.failures.count == 1)
        #expect(try fixture.store.listMeetings().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.audioRoot.path).isEmpty)
        #expect(fixture.cloud.state.withLock { $0.received }.isEmpty)
        // すぐの見回りでは試さない。間（10 分）をあけると、変更がなくても試し直す
        let downloads = fixture.cloud.state.withLock { $0.downloads }
        _ = try await fixture.pull(now: ICloudFixture.now.addingTimeInterval(60))
        #expect(fixture.cloud.state.withLock { $0.downloads } == downloads)
        let later = try await fixture.pull(now: ICloudFixture.now.addingTimeInterval(700))
        #expect(later.failures.count == 1)
        #expect(fixture.cloud.state.withLock { $0.downloads } > downloads)
    }

    @Test("回線が切れたら途中でやめ、続きの印を進めない（次の見回りで取り込む）")
    func interruptionKeepsToken() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        fixture.cloud.state.withLock { $0.interruptOnDownload = true }
        let report = try await fixture.pull()
        #expect(report.interruption != nil)
        #expect(report.failures.isEmpty)
        #expect(try fixture.store.iCloudImports().isEmpty)
        fixture.cloud.state.withLock { $0.interruptOnDownload = false }
        try await #expect(try await fixture.pull().imported.count == 1)
    }

    @Test("Mac が 2 台あるときは、先に印を付けた 1 台だけが取り込む。止まった Mac の古い印は、変更がなくても 1 時間後に見直して取り込む")
    func oneMacImports() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        // ほかの Mac が 10 分前に印を付けた
        fixture.cloud.state.withLock {
            $0.recordings[ICloudFixture.phoneID]?.claimedBy = "mac-b"
            $0.recordings[ICloudFixture.phoneID]?.claimedAt = ICloudFixture.now.addingTimeInterval(-600)
        }
        let first = try await fixture.pull(device: "mac-a")
        #expect(first.imported.isEmpty && first.failures.isEmpty && first.deferred == 1)
        // 30 分後はまだ見直さない（変更も届いていない）
        try await #expect(try await fixture.pull(device: "mac-a", now: ICloudFixture.now.addingTimeInterval(1_800)).imported.isEmpty)
        // 1 時間後に見直す。印は 1 時間より古いので、止まった Mac と見なして取り込む
        try await #expect(try await fixture.pull(device: "mac-a", now: ICloudFixture.now.addingTimeInterval(3_700)).imported.count == 1)

        // 別の Mac（別の DB）: 受け取った印のある録音は取り込まず、覚えもしない
        let other = try ICloudFixture()
        defer { other.cleanup() }
        let report = try await ICloudMeetingImport.pull(source: fixture.cloud, store: other.store, audioRoot: other.audioRoot, device: "mac-c",
                                                        retentionDays: 7, now: ICloudFixture.now.addingTimeInterval(4_000))
        #expect(report.imported.isEmpty)
        #expect(try other.store.iCloudImports().isEmpty)
    }

    @Test("ほかの Mac が受け取ったら、見送っていた録音は忘れる")
    func forgetsWhenOtherMacReceives() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        fixture.cloud.state.withLock {
            $0.recordings[ICloudFixture.phoneID]?.claimedBy = "mac-b"
            $0.recordings[ICloudFixture.phoneID]?.claimedAt = ICloudFixture.now
        }
        _ = try await fixture.pull(device: "mac-a")
        #expect(try fixture.store.iCloudImports().map(\.status) == [ICloudImportRecord.deferred])
        fixture.cloud.touch(ICloudFixture.phoneID) { $0.receivedAt = ICloudFixture.now.addingTimeInterval(60) }
        try await #expect(try await fixture.pull(device: "mac-a", now: ICloudFixture.now.addingTimeInterval(120)).imported.isEmpty)
        #expect(try fixture.store.iCloudImports().isEmpty)
    }

    @Test("受け取った印を書けなかったら、次の見回りで書き直す（会議は 1 つのまま）")
    func rewritesReceivedMark() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        fixture.cloud.state.withLock { $0.interruptOnMark = true }
        let first = try await fixture.pull()
        #expect(first.imported.count == 1)
        #expect(first.interruption != nil)
        #expect(fixture.cloud.state.withLock { $0.received }.isEmpty)
        #expect(try fixture.store.iCloudImports().first?.receivedMarked == false)
        fixture.cloud.state.withLock { $0.interruptOnMark = false }
        let second = try await fixture.pull(now: ICloudFixture.now.addingTimeInterval(600))
        #expect(second.imported.isEmpty && second.interruption == nil)
        // 残す期間は、取り込んだときから数える
        #expect(fixture.cloud.state.withLock { $0.received[ICloudFixture.phoneID]?.purgeAfter } == ICloudFixture.now.addingTimeInterval(7 * 86_400))
        #expect(try fixture.store.iCloudImports().first?.receivedMarked == true)
        #expect(try fixture.store.listMeetings().count == 1)
    }

    @Test("取り込んだ会議は、この Mac の手段で文字起こしと要約をして done になる（言語は自動、題名は要約が付ける）")
    func processesWithLocalMeans() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts(), try fixture.adts(seconds: 2)], startedAt: ICloudFixture.start)
        let meeting = try #require(try await fixture.pull().imported.first)
        let transcriber = CountingTranscriber()
        let queue = PostProcessingQueue(store: fixture.store, pipeline: PostProcessPipeline(store: fixture.store, providers: PipelineProviders(
            cloud: nil, local: transcriber, summarizer: FakeSummarizer(), exportDirectory: fixture.root.appendingPathComponent("export"))))
        await queue.start()
        await queue.waitUntilIdle()
        let done = try #require(try fixture.store.meeting(id: meeting.id))
        #expect(done.meetingStatus == .done)
        #expect(!done.cloudProcessed)
        #expect(transcriber.calls.withLock { $0 } == 1)
        #expect(done.language != nil)
        #expect(try fixture.store.segments(meetingId: meeting.id, source: .final).count == 1)
        #expect(try fixture.store.notes(meetingId: meeting.id) != nil)
    }

    @Test("iCloud の音声は、設定の日数を過ぎてから消す。0 日なら受け取ったらすぐ消す")
    func purgesAfterRetention() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        let first = try await fixture.pull(retentionDays: 3)
        #expect(first.imported.count == 1)
        #expect(first.purged == 0)
        try await #expect(try await fixture.pull(retentionDays: 3, now: ICloudFixture.now.addingTimeInterval(2 * 86_400)).purged == 0)
        #expect(fixture.cloud.state.withLock { $0.deleted }.isEmpty)
        let later = try await fixture.pull(retentionDays: 3, now: ICloudFixture.now.addingTimeInterval(3 * 86_400 + 60))
        #expect(later.purged == 1)
        #expect(fixture.cloud.state.withLock { $0.deleted } == [ICloudFixture.phoneID])
        #expect(fixture.cloud.state.withLock { $0.data }.isEmpty)
        // 1 度消したら、もう見に行かない
        try await #expect(try await fixture.pull(retentionDays: 3, now: ICloudFixture.now.addingTimeInterval(9 * 86_400)).purged == 0)
        // 会議と音声は Mac に残る
        #expect(try fixture.store.listMeetings().count == 1)

        fixture.cloud.put(ICloudFixture.watchID, runs: [try fixture.adts()], source: "watch", startedAt: ICloudFixture.start)
        let immediate = try await fixture.pull(retentionDays: 0)
        #expect(immediate.imported.count == 1)
        #expect(immediate.purged == 1)
    }

    @Test("ゾーンがまだない（誰も録っていない）ときは 0 件。知らない版・知らない機器の録音は飛ばす")
    func emptyAndUnknown() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.state.withLock { $0.zoneExists = false }
        let empty = try await fixture.pull()
        #expect(empty.imported.isEmpty && empty.failures.isEmpty && empty.interruption == nil)
        fixture.cloud.state.withLock { $0.zoneExists = true }
        fixture.cloud.put(ICloudFixture.phoneID, runs: [try fixture.adts()], startedAt: ICloudFixture.start)
        fixture.cloud.touch(ICloudFixture.phoneID) { $0.schema = ICloudRecording.supportedSchema + 1 }
        fixture.cloud.put(ICloudFixture.watchID, runs: [try fixture.adts()], source: "vision", startedAt: ICloudFixture.start)
        let report = try await fixture.pull()
        #expect(report.imported.isEmpty && report.failures.isEmpty && report.deferred == 1)
        // 読めない型の録音は覚えておき、読めるようになったら（ここでは型の版を戻して代える）変更が届かなくても取り込む
        fixture.cloud.state.withLock { $0.recordings[ICloudFixture.phoneID]?.schema = ICloudRecording.supportedSchema }
        try await #expect(try await fixture.pull(now: ICloudFixture.now.addingTimeInterval(1_800)).imported.isEmpty)
        try await #expect(try await fixture.pull(now: ICloudFixture.now.addingTimeInterval(3_700)).imported.count == 1)
    }

    @Test("変更を読めないときは投げる（呼び出し側が次の見回りで試す）")
    func changesFailure() async throws {
        let fixture = try ICloudFixture()
        defer { fixture.cleanup() }
        fixture.cloud.state.withLock { $0.interruptOnChanges = true }
        await #expect(throws: ICloudInterruption.self) { _ = try await fixture.pull() }
    }
}
