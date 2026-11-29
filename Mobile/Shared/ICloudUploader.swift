import CloudKit
import Foundation
import MinutesKit

/// このビルドで iCloud（CloudKit）を使えるか（SPEC §4.6）。iCloud の entitlements のないアプリは、CloudKit のコンテナを作った時点で落ちる。
/// entitlements を入れたビルドだけ、Info.plist の MinutesICloud を YES にする（Support/Base.xcconfig の MINUTES_ICLOUD）。
enum ICloudMode {
    /// 開発のビルドだけ: iCloud の代わりに、このフォルダへ書く（シミュレータは iCloud にサインインしていないので、送る側と画面をこれで確かめる）
    static let fakeDirectoryEnvName = "MINUTES_ICLOUD_FAKE_DIR"

    static var fakeDirectory: URL? {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment[fakeDirectoryEnvName], !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        #endif
        return nil
    }

    static var isAvailable: Bool {
        if fakeDirectory != nil { return true }
        // シミュレータでは本物の iCloud を使わない（署名を確かめないので、entitlements の印を当てにしない）
        if CloudEnvironment.isSimulator { return false }
        return (Bundle.main.object(forInfoDictionaryKey: "MinutesICloud") as? String)?.uppercased() == "YES"
    }

    static func makeSink() -> (any ICloudRecordingSink)? {
        #if DEBUG
        if let fake = fakeDirectory { return FolderICloudSink(root: fake) }
        #endif
        // CloudKit のコンテナは、iCloud 行きの録音を初めて送るときに作る（起動のたびには作らない。
        // iCloud を使わない人のアプリは CloudKit に触らない。印と署名が食い違うビルドでも、使わない人の起動は落ちない）
        return isAvailable ? LazyICloudSink { ICloudRecordingWriter() } : nil
    }
}

/// 初めて使うときに、中身の口を作る。
final class LazyICloudSink: ICloudRecordingSink, @unchecked Sendable {
    private let make: @Sendable () -> any ICloudRecordingSink
    private let lock = NSLock()
    private var made: (any ICloudRecordingSink)?

    init(_ make: @escaping @Sendable () -> any ICloudRecordingSink) { self.make = make }

    private var sink: any ICloudRecordingSink {
        lock.withLock {
            if let made { return made }
            let created = make()
            made = created
            return created
        }
    }

    func ensureZone() async throws { try await sink.ensureZone() }
    func begin(clientID: String, source: String, startedAt: Date, title: String?) async throws {
        try await sink.begin(clientID: clientID, source: source, startedAt: startedAt, title: title)
    }
    func savePart(_ part: ICloudRecording.Part, of clientID: String, file: URL) async throws { try await sink.savePart(part, of: clientID, file: file) }
    func finish(clientID: String, durationSeconds: Double, parts: [ICloudRecording.Part], runs: String?) async throws {
        try await sink.finish(clientID: clientID, durationSeconds: durationSeconds, parts: parts, runs: runs)
    }
    func recording(clientID: String) async throws -> ICloudRecording? { try await sink.recording(clientID: clientID) }
    func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws { try await sink.deleteParts(parts, of: clientID) }
    func delete(clientID: String) async throws { try await sink.delete(clientID: clientID) }
}

/// iCloud 行きの録音（`MinutesCloudUpload.isICloud`）を、利用者の iCloud へ送る（iPhone と Watch で共通。SPEC §4.6）。
/// - 録音中から区切り（1〜4 MB）を置き、止めたときに残りと終わりの印を置く。Mac の Minutes は、終わりの印が付いてから取り込む。
/// - 送り具合は upload.json に書く（区切りごとの送った印、録音のレコードを置いた印、終わりの印 = completed）。
///   同じ名前のレコードは上書きなので、送り直しても重複しない。
/// - 失敗した送信はすぐには繰り返さない。次のきっかけ（録音が進んだ・アプリが前に出た・起動した）で続ける。
///   iCloud が「しばらく待て」と返したとき（使い始めの制限・混雑）だけ、その時間のあとに 1 度続ける。
/// - 送り終えた録音は、前に出たときに iCloud を見て、Mac が受け取ったかを記録に写し、残す期間を過ぎた音声を iCloud から消す。
actor ICloudUploader {
    private let store: RecordingStore
    private let sink: any ICloudRecordingSink
    private var running: Set<String> = []
    private var again: Set<String> = []
    private var zoneReady = false
    private var verified: Set<String> = []
    private var retries: [String: Task<Void, Never>] = [:]
    /// 録音の送り具合が変わった（client_id）
    private let onChange: @MainActor @Sendable (String) -> Void
    /// アプリが裏に回っても、いまの送信を終えるまでの時間をもらう（iPhone だけ）
    private let withBackgroundTime: @Sendable (@Sendable () async -> Void) async -> Void

    private static let pendingDeletesKey = "iCloudPendingDeletes"

    init(store: RecordingStore = .standard, sink: any ICloudRecordingSink,
         withBackgroundTime: @escaping @Sendable (@Sendable () async -> Void) async -> Void = { await $0() },
         onChange: @escaping @MainActor @Sendable (String) -> Void) {
        self.store = store
        self.sink = sink
        self.withBackgroundTime = withBackgroundTime
        self.onChange = onChange
    }

    nonisolated func kick(_ clientId: String) {
        Task { await run(clientId) }
    }

    /// 起動したとき・前に出たとき: 送りかけの録音を続け、送り終えた録音の受け取りを見て、消せなかった録音を消し直す。
    nonisolated func kickAll() {
        Task {
            await retryDeletes()
            for upload in store.all() where upload.isICloud { await run(upload.clientId) }
        }
    }

    /// 録音を消した: iCloud からも消す（区切りも一緒に消える）。いま消せなければ覚えて、次のきっかけで消す。
    nonisolated func delete(_ clientId: String) {
        Task { await remove(clientId) }
    }

    private func run(_ clientId: String) async {
        if running.contains(clientId) {
            again.insert(clientId)
            return
        }
        running.insert(clientId)
        defer { running.remove(clientId) }
        repeat {
            again.remove(clientId)
            await withBackgroundTime { await self.step(clientId) }
        } while again.contains(clientId)
    }

    private func step(_ clientId: String) async {
        guard let upload = try? store.load(clientId: clientId), upload.isICloud else { return }
        if upload.isEmpty(fileSizes: store.fileSizes(upload)) {
            // 何も録れなかった録音（すぐ止めた）
            try? store.delete(clientId: clientId)
            if upload.iCloudBegun == true { await remove(clientId) }
            await onChange(clientId)
            return
        }
        if upload.completed {
            await refreshStatus(upload)
            return
        }
        do {
            if !zoneReady {
                try await sink.ensureZone()
                zoneReady = true
            }
            if upload.iCloudBegun != true {
                try await sink.begin(clientID: clientId, source: upload.source, startedAt: upload.startedAt, title: upload.title)
                try store.update(clientId: clientId) { $0.iCloudBegun = true }
            }
            // 新しい区切りを決め、閉じた走は切り出したときのバイト列と比べる（違えば送り直す）
            let planned = try store.update(clientId: clientId) { record -> MinutesCloudUpload in
                record.planParts(fileSizes: store.fileSizes(record), minimumBytes: MinutesCloudUpload.iCloudMinimumPartBytes,
                                 maximumBytes: MinutesCloudUpload.iCloudMaximumPartBytes)
                for run in record.runs where run.finished && !verified.contains("\(clientId)/\(run.index)") {
                    let url = store.runURL(record, run)
                    _ = try? record.invalidateChangedParts(run: run.index) { MinutesCloudUpload.digest(try MinutesCloudUpload.readPart($0, from: url)) }
                    verified.insert("\(clientId)/\(run.index)")
                }
                return record
            }
            for part in planned.pendingParts.sorted(by: { ($0.run, $0.offset) < ($1.run, $1.offset) }) {
                guard let run = planned.runs.first(where: { $0.index == part.run }) else { continue }
                let data = try MinutesCloudUpload.readPart(part, from: store.runURL(planned, run))
                let digest = MinutesCloudUpload.digest(data)
                let file = store.partURL(clientId: clientId, part: part)
                try FileManager.default.createDirectory(at: store.partsDirectory(for: clientId), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                try store.update(clientId: clientId) { $0.recordDigest(run: part.run, offset: part.offset, sha256: digest) }
                try await sink.savePart(ICloudRecording.Part(run: part.run, offset: part.offset, size: part.size, sha256: digest), of: clientId, file: file)
                try? FileManager.default.removeItem(at: file)
                // 消した録音に書き戻さない
                do {
                    try store.update(clientId: clientId) { record in
                        record.markUploaded(run: part.run, offset: part.offset)
                        record.lastError = nil
                    }
                } catch {
                    return
                }
                await onChange(clientId)
            }
            // 止めて、区切りがファイルの終わりまで決まって送れていたら、終わりの印を置く
            let current = try store.load(clientId: clientId)
            let sizes = store.fileSizes(current)
            let complete = current.stopped && !current.runs.isEmpty && current.runs.allSatisfy(\.finished) && current.parts.allSatisfy(\.uploaded)
                && current.totalBytes > 0 && current.runs.allSatisfy { current.plannedBytes(run: $0.index) == (sizes[$0.index] ?? 0) }
            if complete {
                let parts = current.parts.sorted { ($0.run, $0.offset) < ($1.run, $1.offset) }
                    .map { ICloudRecording.Part(run: $0.run, offset: $0.offset, size: $0.size, sha256: $0.sha256 ?? "") }
                try await sink.finish(clientID: clientId, durationSeconds: current.durationSeconds ?? 0, parts: parts, runs: Self.runsJSON(current))
                try store.update(clientId: clientId) { record in
                    record.completed = true
                    record.lastError = nil
                }
                store.removeParts(clientId: clientId)
                await onChange(clientId)
            }
        } catch {
            _ = try? store.update(clientId: clientId) { $0.lastError = Self.message(error) }
            await onChange(clientId)
            if let delay = Self.retryDelay(error) { scheduleRetry(clientId, after: delay) }
        }
    }

    /// 送り終えた録音: Mac が受け取ったかを写し、残す期間を過ぎた音声を iCloud から消す。
    private func refreshStatus(_ upload: MinutesCloudUpload) async {
        guard upload.iCloudAudioPurged != true else { return }
        do {
            guard let remote = try await sink.recording(clientID: upload.clientId) else {
                // iCloud から消えている（ほかの端末で消した・ゾーンを消した）
                _ = try? store.update(clientId: upload.clientId) { $0.iCloudAudioPurged = true }
                await onChange(upload.clientId)
                return
            }
            var changed = false
            let updated = try store.update(clientId: upload.clientId) { record -> MinutesCloudUpload in
                if record.iCloudReceivedAt != remote.receivedAt || record.iCloudPurgeAfter != remote.purgeAfter {
                    record.iCloudReceivedAt = remote.receivedAt
                    record.iCloudPurgeAfter = remote.purgeAfter
                    changed = true
                }
                return record
            }
            if updated.iCloudAudioIsDue() {
                try await sink.deleteParts(remote.parts, of: upload.clientId)
                try store.update(clientId: upload.clientId) { $0.iCloudAudioPurged = true }
                changed = true
            }
            if changed { await onChange(upload.clientId) }
        } catch {
            // 見られなかっただけ。次に前に出たときに見る
        }
    }

    private func remove(_ clientId: String) async {
        retries[clientId]?.cancel()
        retries[clientId] = nil
        do {
            try await sink.delete(clientID: clientId)
            setPendingDeletes(pendingDeletes().filter { $0 != clientId })
        } catch {
            var pending = pendingDeletes()
            if !pending.contains(clientId) { pending.append(clientId) }
            setPendingDeletes(pending)
        }
    }

    private func retryDeletes() async {
        for clientId in pendingDeletes() { await remove(clientId) }
    }

    private func pendingDeletes() -> [String] { UserDefaults.standard.stringArray(forKey: Self.pendingDeletesKey) ?? [] }
    private func setPendingDeletes(_ ids: [String]) { UserDefaults.standard.set(ids, forKey: Self.pendingDeletesKey) }

    private func scheduleRetry(_ clientId: String, after delay: TimeInterval) {
        retries[clientId]?.cancel()
        retries[clientId] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.run(clientId)
        }
    }

    /// 走ごとの開始・長さ・バイト数（Mac は使わないが、あとで中断の時間を出せるように置いておく）。
    private static func runsJSON(_ upload: MinutesCloudUpload) -> String? {
        struct RunInfo: Encodable {
            var index: Int
            var startedAt: Date
            var durationSeconds: Double?
            var bytes: Int
        }
        let runs = upload.runs.sorted { $0.index < $1.index }
            .map { RunInfo(index: $0.index, startedAt: $0.startedAt, durationSeconds: $0.durationSeconds, bytes: upload.plannedBytes(run: $0.index)) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(runs)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// iCloud が「この時間のあとに試せ」と返したとき（使い始めの制限・混雑）の待ち時間。最長 10 分。
    static func retryDelay(_ error: Error) -> TimeInterval? {
        guard let error = error as? CKError, let seconds = error.retryAfterSeconds else { return nil }
        return min(600, max(5, seconds))
    }

    /// 画面に出す理由の文。
    static func message(_ error: Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated: return "iCloud にサインインしていません（設定で iCloud にサインインしてください）"
        case .networkUnavailable, .networkFailure: return "回線につながりません"
        // 使い始めたばかりのときにも出る（待てば通る）。待ち時間が付いていなければ、容量と見る
        case .quotaExceeded:
            return error.retryAfterSeconds == nil ? "iCloud の空き容量が足りません" : "iCloud が混み合っています（しばらくして送り直します）"
        case .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost: return "iCloud が混み合っています（しばらくして送り直します）"
        case .accountTemporarilyUnavailable: return "iCloud のアカウントを確かめられません（設定で確認してください）"
        default: return "iCloud に送れません（\(error.localizedDescription)）"
        }
    }
}

#if DEBUG
/// 開発の確かめ用: iCloud の代わりに、フォルダへ書く（`<root>/<client_id>/recording.json` と区切りのファイル）。
/// 受け取りの印は、`recording.json` の receivedAt・purgeAfter を外から書き換えて代える。
struct FolderICloudSink: ICloudRecordingSink {
    struct Stored: Codable {
        var source: String
        var startedAt: Date
        var title: String?
        var finished = false
        var durationSeconds: Double?
        var parts: [ICloudRecording.Part] = []
        var receivedAt: Date?
        var purgeAfter: Date?
    }

    let root: URL

    private func directory(_ clientID: String) -> URL { root.appending(path: clientID, directoryHint: .isDirectory) }
    private func file(_ clientID: String) -> URL { directory(clientID).appending(path: "recording.json") }

    private func load(_ clientID: String) -> Stored? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: file(clientID))).flatMap { try? decoder.decode(Stored.self, from: $0) }
    }

    private func save(_ stored: Stored, _ clientID: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: directory(clientID), withIntermediateDirectories: true)
        try encoder.encode(stored).write(to: file(clientID), options: .atomic)
    }

    func ensureZone() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func begin(clientID: String, source: String, startedAt: Date, title: String?) async throws {
        var stored = load(clientID) ?? Stored(source: source, startedAt: startedAt)
        stored.title = title
        try save(stored, clientID)
    }

    func savePart(_ part: ICloudRecording.Part, of clientID: String, file: URL) async throws {
        let target = directory(clientID).appending(path: "part-\(part.run)-\(part.offset)")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: file, to: target)
    }

    func finish(clientID: String, durationSeconds: Double, parts: [ICloudRecording.Part], runs: String?) async throws {
        guard var stored = load(clientID) else { throw CocoaError(.fileNoSuchFile) }
        stored.finished = true
        stored.durationSeconds = durationSeconds
        stored.parts = parts
        try save(stored, clientID)
    }

    func recording(clientID: String) async throws -> ICloudRecording? {
        guard let stored = load(clientID) else { return nil }
        return ICloudRecording(clientID: clientID, source: stored.source, startedAt: stored.startedAt, title: stored.title, finished: stored.finished,
                               durationSeconds: stored.durationSeconds, parts: stored.parts, receivedAt: stored.receivedAt, purgeAfter: stored.purgeAfter)
    }

    func deleteParts(_ parts: [ICloudRecording.Part], of clientID: String) async throws {
        for part in parts { try? FileManager.default.removeItem(at: directory(clientID).appending(path: "part-\(part.run)-\(part.offset)")) }
    }

    func delete(clientID: String) async throws {
        try? FileManager.default.removeItem(at: directory(clientID))
    }
}
#endif
