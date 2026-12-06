@preconcurrency import AVFAudio
import Foundation
import MinutesKit
import Observation
import SwiftUI

/// Watch のアプリの状態（録音・この Watch の録音の一覧・送信・ログイン）。
@MainActor
@Observable
final class WatchModel {
    private(set) var recordings: [MinutesCloudUpload] = []
    private(set) var isSignedIn: Bool

    let recorder: MeetingRecorder
    let uploads: UploadEngine
    let store: RecordingStore
    /// iCloud で Mac に届ける録音を送る（SPEC §4.6）。iCloud を使えないビルドでは nil
    let iCloud: ICloudUploader?
    /// これから始める録音を、iCloud で Mac に届けるか（この Watch で選ぶ。iPhone がなくても選べる）
    private(set) var sendsToICloud: Bool

    private static let noticeAcceptedKey = "recordingNoticeAccepted"
    private static let iCloudNoticeAcceptedKey = "recordingNoticeAcceptedICloud"
    private static let sendsToICloudKey = "recordingDestinationICloud"
    private static let discardedKey = "discardedRecordings"
    /// 破棄した録音（client_id → 破棄した時刻）。録音中から区切りを上げているので、サーバーに作りかけの録音が残っていることがある
    /// （残すと、iPhone の一覧に「送っています」のまま 30 日出る）。サーバーの一覧で消したのを確かめるまで覚える。
    private var discardedRecordings: [String: Date] = WatchModel.loadDiscarded()
    private var deletingDiscarded = false

    init(store: RecordingStore = .standard) {
        self.store = store
        recorder = MeetingRecorder(source: "watch", store: store)
        uploads = UploadEngine(store: store) { CloudEnvironment.client() }
        isSignedIn = TokenStore.shared.isSignedIn
        weak var owner: WatchModel?
        iCloud = ICloudMode.makeSink().map { sink in
            ICloudUploader(store: store, sink: sink, onChange: { _ in owner?.reload() })
        }
        sendsToICloud = iCloud != nil && UserDefaults.standard.bool(forKey: Self.sendsToICloudKey)
        owner = self
        recorder.destination = { [weak self] in self?.sendsToICloud == true ? MinutesCloudUpload.iCloudDestination : nil }
        recorder.onProgress = { [weak self] clientId in
            self?.uploads.kick(clientId)
            self?.iCloud?.kick(clientId)
            self?.reload()
        }
        uploads.onChange = { [weak self] _ in self?.reload() }
        LoginRelay.shared.onChange = { [weak self] in self?.loginChanged() }
    }

    /// 録音の告知と送り先の説明に同意したか（最初の録音の前に一度だけ）。
    /// 送り先（Minutes のサーバー / 利用者の iCloud）で説明が違うので、送り先ごとに 1 度聞く。
    var noticeAccepted: Bool {
        get { UserDefaults.standard.bool(forKey: sendsToICloud ? Self.iCloudNoticeAcceptedKey : Self.noticeAcceptedKey) }
        set { UserDefaults.standard.set(newValue, forKey: sendsToICloud ? Self.iCloudNoticeAcceptedKey : Self.noticeAcceptedKey) }
    }

    /// このビルドで iCloud を使えるか（使えなければ、送り先の選択を出さない）
    var iCloudAvailable: Bool { iCloud != nil }

    /// 送り先を選ぶ（これから始める録音から。録った録音の送り先は変わらない）。
    func setSendsToICloud(_ enabled: Bool) {
        guard iCloudAvailable else { return }
        sendsToICloud = enabled
        UserDefaults.standard.set(enabled, forKey: Self.sendsToICloudKey)
    }

    func onLaunch() {
        recoverUnfinished()
        reload()
        uploads.restore()
        iCloud?.kickAll()
        LoginRelay.shared.activate()
        Task { await deleteDiscardedOnServer() }
        #if DEBUG
        autoRecordIfRequested()
        quickRecordIfRequested()
        observeQuickRecordNotification()
        #endif
    }

    #if DEBUG
    /// 開発用: Watch のシミュレータは外から画面を押せないので、環境変数 MINUTES_AUTORECORD_SECONDS があれば、起動してすぐ録音を始めて
    /// その秒数で止める（シミュレータでは MINUTES_FIXTURE_AUDIO の架空の会議を書く。マイクは使わない）。
    private func autoRecordIfRequested() {
        guard let value = ProcessInfo.processInfo.environment["MINUTES_AUTORECORD_SECONDS"], let seconds = Double(value), seconds > 0 else { return }
        Task {
            do {
                try await recorder.start(title: nil)
            } catch {
                Log.audio.error("autorecord_failed \(error.localizedDescription, privacy: .public)")
                return
            }
            try? await Task.sleep(for: .seconds(seconds))
            recorder.stop()
        }
    }

    /// 開発用: 環境変数 MINUTES_QUICK_RECORD=1 があれば、起動してすぐ「録音を始める」の求めを立てる（コンプリケーション・コントロールから
    /// 開いたときと同じ道。告知と、録音中なら始めないことも同じ）。外から画面を押せない Watch のシミュレータで確かめる。
    private func quickRecordIfRequested() {
        guard ProcessInfo.processInfo.environment["MINUTES_QUICK_RECORD"] == "1" else { return }
        QuickRecord.shared.request()
    }

    /// 開発用: 動いているアプリに「録音を始める」の求めを立てる（待っているとき・録音中に、コントロールから求めが来たときと同じ道）。
    /// `xcrun simctl spawn <端末> notifyutil -p jp.pictors.minutes.debug.quick-record`
    private func observeQuickRecordNotification() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in QuickRecord.shared.request() }
        }, "jp.pictors.minutes.debug.quick-record" as CFString, nil, .deliverImmediately)
    }
    #endif

    func becameActive() {
        reload()
        uploads.kickAll()
        iCloud?.kickAll()
        Task { await deleteDiscardedOnServer() }
    }

    private func loginChanged() {
        isSignedIn = TokenStore.shared.isSignedIn
        if isSignedIn { uploads.kickAll() }
        reload()
    }

    /// 録音の途中でアプリが終わった録音は、録れたところまでで止めて送る。
    private func recoverUnfinished() {
        for upload in store.all() where !upload.stopped && upload.clientId != recorder.clientId {
            try? store.update(clientId: upload.clientId) { $0.stop() }
        }
    }

    func reload() {
        recordings = store.all()
        isSignedIn = TokenStore.shared.isSignedIn
    }

    func recording(_ clientId: String) -> MinutesCloudUpload? {
        recordings.first { $0.clientId == clientId }
    }

    /// この Watch とサーバーから消す。サーバーで消せなければ（回線など）、この Watch の録音も残して誤りを返す。
    /// iCloud で Mac に届ける録音は、iCloud からも消す（いま消せなければ覚えて、次のきっかけで消す。Mac に取り込み済みの会議は Mac に残る）。
    func delete(_ upload: MinutesCloudUpload) async throws {
        if upload.isICloud {
            iCloud?.delete(upload.clientId)
        } else if let serverId = upload.serverId {
            do {
                try await CloudEnvironment.client().deleteRecording(id: serverId)
            } catch let error as MinutesCloudError where error.status == 404 {
                // サーバーにはもうない
            }
        }
        uploads.cancel(upload.clientId)
        try? store.delete(clientId: upload.clientId)
        reload()
    }

    /// 録音をやめて、送らずに消す（録音の画面の「中止して破棄」。iPhone の PhoneModel.discardRecording と同じ）。
    /// 止めた印を付けないので、complete は送られず議事録も作られない。iCloud 行きの録音は iCloud からも消す。
    func discardRecording() {
        guard let id = recorder.discard() else { return }
        let wasICloud = (try? store.load(clientId: id))?.isICloud == true
        uploads.discard(id)
        if wasICloud {
            iCloud?.delete(id)
        } else {
            discardedRecordings[id] = Date()
            saveDiscarded()
            Task { await deleteDiscardedOnServer() }
        }
        reload()
    }

    /// 破棄した録音がサーバーにあれば消す。一覧で探すのは、作る求めの返事を待っているうちに破棄すると、サーバーの ID を知らないため。
    /// 覚えた録音は、破棄から 1 分たってから読んだ一覧になければ忘れる（行き違った作る求めが、一覧より遅れて届くことがあるので）。
    private func deleteDiscardedOnServer() async {
        guard !discardedRecordings.isEmpty, !deletingDiscarded, CloudEnvironment.uploadsAllowed, isSignedIn else { return }
        deletingDiscarded = true
        defer { deletingDiscarded = false }
        let client = CloudEnvironment.client()
        let listedAt = Date()
        guard let recordings = try? await client.recordings(scope: .mobile) else { return }
        var failed: Set<String> = []
        for recording in recordings where discardedRecordings[recording.clientId] != nil {
            do {
                try await client.deleteRecording(id: recording.id)
            } catch let error as MinutesCloudError where error.status == 404 {
                // サーバーにはもうない
            } catch {
                failed.insert(recording.clientId)
            }
        }
        discardedRecordings = discardedRecordings.filter { failed.contains($0.key) || listedAt.timeIntervalSince($0.value) < 60 }
        saveDiscarded()
    }

    private static func loadDiscarded() -> [String: Date] {
        let stored = UserDefaults.standard.dictionary(forKey: discardedKey) as? [String: Double] ?? [:]
        return stored.mapValues(Date.init(timeIntervalSince1970:))
    }

    private func saveDiscarded() {
        UserDefaults.standard.set(discardedRecordings.mapValues(\.timeIntervalSince1970), forKey: Self.discardedKey)
    }

    func retry(_ upload: MinutesCloudUpload) {
        if upload.isICloud {
            iCloud?.kick(upload.clientId)
        } else {
            uploads.retry(upload.clientId)
        }
    }

    func runURLs(_ upload: MinutesCloudUpload) -> [URL] {
        upload.runs.sorted { $0.index < $1.index }.map { store.runURL(upload, $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 一覧と詳細に出す状態。
    func status(_ upload: MinutesCloudUpload) -> String {
        if upload.clientId == recorder.clientId { return "録音中" }
        // iCloud で Mac に届ける録音（SPEC §4.6）
        if upload.isICloud {
            if !upload.completed {
                if let error = upload.lastError { return "送れていません: \(error)" }
                return upload.stopped ? "iCloud に送っています" : "録音中"
            }
            if upload.iCloudReceivedAt != nil { return "Mac が受け取りました。議事録は Mac の Minutes にあります" }
            if upload.iCloudAudioPurged == true { return "この Watch に保存（Mac に届かないまま 30 日がたち、iCloud の音声を消しました）" }
            return "iCloud に送りました。Mac の Minutes を開くと議事録になります"
        }
        if upload.completed { return upload.lastError ?? "送りました。議事録は iPhone で見られます" }
        if !CloudEnvironment.uploadsAllowed { return "この Watch に保存（シミュレータからは本番に送りません）" }
        if !isSignedIn { return "iPhone の Minutes でログインすると送ります" }
        if let error = upload.lastError { return "送れていません: \(error)" }
        return upload.stopped ? "送っています" : "録音中"
    }

    /// 状態の見せ方（一覧は短い文言、詳細は全文）。
    struct RecordingState {
        var text: String
        var short: String
        var tint: Color
        var systemImage: String
        var isBusy: Bool
    }

    func state(_ upload: MinutesCloudUpload) -> RecordingState {
        let text = status(upload)
        if upload.clientId == recorder.clientId || !upload.stopped {
            return RecordingState(text: text, short: "録音中", tint: Palette.record, systemImage: "record.circle.fill", isBusy: true)
        }
        if upload.lastError != nil {
            return RecordingState(text: text, short: "送れていません", tint: Palette.rose, systemImage: "exclamationmark.triangle.fill", isBusy: false)
        }
        if upload.isICloud {
            if !upload.completed {
                return RecordingState(text: text, short: "iCloud に送っています", tint: Palette.periwinkle, systemImage: "icloud.and.arrow.up.fill", isBusy: true)
            }
            if upload.iCloudReceivedAt != nil {
                return RecordingState(text: text, short: "Mac が受け取りました", tint: Palette.mint, systemImage: "checkmark.icloud.fill", isBusy: false)
            }
            if upload.iCloudAudioPurged == true {
                return RecordingState(text: text, short: "この Watch に保存", tint: .secondary, systemImage: "internaldrive", isBusy: false)
            }
            return RecordingState(text: text, short: "Mac を待っています", tint: Palette.periwinkle, systemImage: "icloud.fill", isBusy: false)
        }
        if upload.completed {
            return RecordingState(text: text, short: "送りました", tint: Palette.mint, systemImage: "checkmark.circle.fill", isBusy: false)
        }
        if !CloudEnvironment.uploadsAllowed || !isSignedIn {
            return RecordingState(text: text, short: "この Watch に保存", tint: .secondary, systemImage: "internaldrive", isBusy: false)
        }
        return RecordingState(text: text, short: "送っています", tint: Palette.periwinkle, systemImage: "arrow.up.circle.fill", isBusy: true)
    }
}

/// この Watch の録音の再生（走ごとのファイルを順に）。
@MainActor
@Observable
final class RunPlayback {
    private(set) var isPlaying = false
    private var queue: [URL] = []
    private var player: AVAudioPlayer?
    private let finish = FinishDelegate()

    init() {
        finish.onFinish = { [weak self] in self?.next() }
    }

    func play(_ urls: [URL]) {
        queue = urls
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        next()
    }

    func stop() {
        queue = []
        player?.stop()
        player = nil
        isPlaying = false
    }

    private func next() {
        guard !queue.isEmpty else {
            isPlaying = false
            return
        }
        let url = queue.removeFirst()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = finish
        if player?.play() == true {
            isPlaying = true
        } else {
            next()
        }
    }

    private final class FinishDelegate: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
        @MainActor var onFinish: (() -> Void)?

        func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            Task { @MainActor in self.onFinish?() }
        }
    }
}
