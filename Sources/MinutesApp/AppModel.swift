import AppKit
import Foundation
import EventKit
import GRDB
import MinutesCore
import Observation
import SwiftUI
import UserNotifications

/// ライブ字幕の確定行。
struct LiveLine: Identifiable, Sendable {
    var id = UUID()
    var track: String
    var start: Double
    var text: String
}

enum SmartFolder: String, CaseIterable, Identifiable, Sendable {
    case today, thisWeek, all, unprocessed, failed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今日"
        case .thisWeek: return "今週"
        case .all: return "すべて"
        case .unprocessed: return "処理中"
        case .failed: return "失敗"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "sun.max"
        case .thisWeek: return "calendar"
        case .all: return "tray.full"
        case .unprocessed: return "hourglass"
        case .failed: return "exclamationmark.triangle"
        }
    }

    var filter: MeetingFilter {
        switch self {
        case .today: return .today
        case .thisWeek: return .thisWeek
        case .all: return .all
        case .unprocessed: return .processing
        case .failed: return .status(.failed)
        }
    }
}

/// サイドバーの選択（スマートフォルダ or タグ）。
enum SidebarItem: Hashable, Sendable {
    case folder(SmartFolder)
    case tag(String)

    var title: String {
        switch self {
        case let .folder(folder): return folder.title
        case let .tag(tag): return tag
        }
    }

    var systemImage: String {
        switch self {
        case let .folder(folder): return folder.systemImage
        case .tag: return "tag"
        }
    }

    var filter: MeetingFilter {
        switch self {
        case let .folder(folder): return folder.filter
        case let .tag(tag): return .tag(tag)
        }
    }

    var folder: SmartFolder? {
        if case let .folder(folder) = self { return folder }
        return nil
    }
}

/// アプリ全体の状態（メニューバー・ウィンドウ・設定が共有する）。
@MainActor
@Observable
final class AppModel {
    nonisolated static let startRecordingActionIdentifier = "jp.pictors.minutes.action.start-recording"
    nonisolated static let confirmStartCategoryIdentifier = "jp.pictors.minutes.category.confirm-start"
    /// 押すと初回の案内（許可の確認）を開く通知の印（userInfo のキー）。
    nonisolated static let opensOnboardingKey = "opensOnboarding"

    private(set) var settings: AppSettings
    private(set) var store: Store?
    private(set) var pipeline: PostProcessPipeline?
    private(set) var session: MeetingSessionController?
    private(set) var postProcessingQueue: PostProcessingQueue?
    private(set) var postProcessingJobs: [PostProcessingJob] = []
    let calendar = CalendarService()
    let detector = MeetingDetector()
    let playback = AudioPlayback()
    /// 自動更新（配布用のビルドだけ）
    let updates = UpdateController()

    private(set) var sessionState: SessionState = .idle
    private(set) var currentMeeting: MeetingRecord?
    private(set) var liveVolatile: [String: String] = [:]
    private(set) var liveLines: [LiveLine] = []
    /// 画面に出す前の途中経過（`scheduleVolatileFlush` でまとめて liveVolatile に移す）。
    @ObservationIgnored private var pendingVolatile: [String: String] = [:]
    @ObservationIgnored private var volatileFlush: Task<Void, Never>?
    private(set) var events: [String] = []
    private(set) var candidates: [CalendarCandidate] = []
    private(set) var meetings: [MeetingRecord] = []
    /// meeting id → 要約 1 行目（一覧の副題）。
    private(set) var meetingPreviews: [String: String] = [:]
    /// メニューバーの「最近の会議」。選択中のフォルダに依存しない。
    private(set) var recentMeetings: [MeetingRecord] = []
    /// メニューバーの「概要」（今日・週ごとの会議時間）: 直近 `panelWeeks` 週 + 比較用の 1 週に開始した会議。
    private(set) var panelMeetings: [MeetingRecord] = []
    /// パネルで遡れる週の数（今週を含む）。
    static let panelWeeks = 8
    @ObservationIgnored private var panelMeetingsSince: Date?
    /// 全会議のタグと件数（サイドバー）。
    private(set) var tags: [TagCount] = []
    var selectedItem: SidebarItem = .folder(.thisWeek)
    var selectedMeetingId: String?
    var searchText = ""
    private(set) var searchResults: [SearchResult] = []
    private(set) var isSearching = false
    var isSearchActive: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }
    private(set) var startupError: String?
    var operationError: String?
    /// 確認を待っている音声の取り込み（先頭を確認のシートに出す、SPEC §4.4）。
    private(set) var pendingImports: [PendingImport] = []
    /// 音声を写している取り込みの件数（会議リストの下に進み具合を出す）。
    private(set) var importingCount = 0
    /// メニューの「音声ファイルを取り込む…」で開くファイル選択。
    var showingImportPicker = false
    /// メニューから頼んだ「iPhone・Watch の会議を取り込む」の進み具合と結果（会議リストの下に出す。定期の取り込みでは出さない）。
    private(set) var cloudPullNotice: CloudPullNotice?
    @ObservationIgnored private var cloudPullRunning = false
    /// iCloud からの取り込み（SPEC §4.6）。iCloud を使えるビルド（公式の版）でだけ働く
    @ObservationIgnored private var iCloudPullRunning = false
    @ObservationIgnored private var nextICloudPullAt: Date?
    @ObservationIgnored private var lastICloudPull: Date?
    /// メニューから頼まれた（取り込みが終わったら、結果を少しのあいだ出す）
    @ObservationIgnored private var iCloudNoticeRequested = false
    @ObservationIgnored private lazy var iCloudSource = CloudKitRecordingSource()
    /// 設定の画面に出す、iCloud の取り込みの状態（最後の結果か、使えない理由）
    private(set) var iCloudImportStatus: String?
    /// このビルドが iCloud を使えるか（使えなければ、設定の項目を出さない）
    var iCloudAvailable: Bool { ICloudAvailability.isEntitled }
    @ObservationIgnored private var lastCloudPull: Date?
    /// 次に見回りで取りに行く時刻（取り込みのたびに、処理中の録音があれば 1 分後、なければ 10 分後。`CloudMeetingImport.nextPullDelay`）
    @ObservationIgnored private var nextCloudPullAt: Date?
    @ObservationIgnored private var cloudPullLoopTask: Task<Void, Never>?
    /// やることの済みの同期（P7、`CloudActionSync`）を走らせているか。走っているあいだに頼まれたら、終わってからもう一度走らせる。
    @ObservationIgnored private var actionSyncRunning = false
    @ObservationIgnored private var actionSyncRequested = false
    @ObservationIgnored private var actionPushObservation: Task<Void, Never>?
    /// 取り込んだ会議をこの Mac で直した題名・話者の名前の送る列（P7、`CloudEditSync`）の監視
    @ObservationIgnored private var editPushObservation: Task<Void, Never>?
    /// iPhone の直しを当てたが、使われていて書き出しをやり直せなかった会議（次の同期でやり直す）
    @ObservationIgnored private var pendingEditRefresh: Set<String> = []
    @ObservationIgnored private var notesDrafts: [String: UserNotesDraft] = [:]
    var privacyModeForNextMeeting: PrivacyMode
    /// 次の録音の言語（既定は設定の「会議の言語」）。英語を選んだら英語のライブ字幕のモデルを先に用意する。
    var languageForNextMeeting: MeetingLanguageChoice {
        didSet { if languageForNextMeeting == .en { prepareLiveModel(.en) } }
    }
    /// 録音中のライブ字幕の言語（自動は日本語で始め、会議のあとで判定する）。録音していなければ nil。
    private(set) var liveLanguageChoice: MeetingLanguageChoice?
    @ObservationIgnored private var preparedLiveModels: Set<MeetingLanguage> = []
    /// minutes://meeting/<id>?seg=<n> で指定されたセグメント
    var pendingSegmentId: Int64?
    /// 表示中の会議の「⋯」（ウィンドウのツールバー）の状態。会議を出していなければ nil。
    /// 等しい値の代入は通知されないので、状態が同じ会議どうしの切り替えではツールバーを作り直さない。
    var meetingActions: MeetingActionsState?
    /// 「⋯」の操作の対象。押したときに読むだけなので監視しない（切り替えのたびにツールバーを更新させない）。
    @ObservationIgnored var meetingActionsTarget: MeetingActionsTarget?
    /// minutes://settings?tab=<tab> やサイドバーから要求された設定タブ。設定画面が開いたら消費する。
    var requestedSettingsTab: SettingsTab?
    /// Keychain の API キーを保存・削除するたびに増える（キーの有無で変わる表示の更新用）。
    private(set) var apiKeysRevision = 0
    /// Minutes クラウドにログインしているメールアドレス（表示用）。ログイン・ログアウトで変わり、プロバイダの状態の表示を更新する
    private(set) var minutesCloudEmail: String? = MinutesCloudCredentials.isSignedIn ? (MinutesCloudCredentials.email() ?? "") : nil
    /// Minutes クラウドへ送れなかった会議の数（P7。設定のアカウントのタブに出す。DB を監視して変わる）
    private(set) var cloudSyncFailedCount = 0
    /// 会議ごとの Minutes クラウドへの最新の記録（一覧の同期の印。DB を監視して変わる）
    private(set) var cloudSyncRecords: [String: CloudSyncRecord] = [:]
    /// いま Minutes クラウドへ送っている会議（一覧の「送っています」の印。後処理の `onSyncActivity` で変わる）
    private(set) var syncingMeetingIds: Set<String> = []
    private var cloudSyncRecordsObservation: Task<Void, Never>?
    /// 送れなかった会議を「送り直す」で送っているあいだ
    private(set) var isRetryingCloudSync = false
    /// 送れなかった会議を、この起動で送り直したか（起動のたびに 1 回）
    @ObservationIgnored private var requeuedFailedCloudSync = false
    /// armed 中に音声を検知し、設定により開始の確認を待っている。
    private(set) var awaitingStartConfirmation = false
    /// 録音中の経過時間。表示する場所ごとに分け、見えていない場所は更新しない。閉じたパネルやウィンドウも、値が替わるたびに
    /// レイアウトをやり直すため（G7）。メニューバーは常に見えている。パネルとウィンドウは見え始めたらすぐ最新にする。
    private(set) var menuBarElapsedSeconds: Double = 0
    private(set) var panelElapsedSeconds: Double = 0
    private(set) var windowElapsedSeconds: Double = 0
    @ObservationIgnored private var visibleElapsedSurfaces: Set<ElapsedSurface> = []
    /// 初回の案内のテスト音で確かめた、会議アプリの音の録音の許可（診断情報用。事前に調べる API がない）。
    var lastSystemAudioCheck: String?

    enum ElapsedSurface { case panel, window }
    private var meetingsObservation: Task<Void, Never>?
    private var recentObservation: Task<Void, Never>?
    private var panelObservation: Task<Void, Never>?
    private var tagsObservation: Task<Void, Never>?
    private var jobsObservation: Task<Void, Never>?
    private var cloudSyncFailuresObservation: Task<Void, Never>?
    @ObservationIgnored private let hotKeys = GlobalHotKeyCenter()
    /// ショートカットの登録失敗（設定画面に表示）。
    private(set) var shortcutError: String?
    private var sessionGeneration = UUID()
    private var housekeepingTask: Task<Void, Never>?
    private var elapsedTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var rebuildAfterRecording = false
    private var autoStartTask: Task<Void, Never>?
    private var autoStartObservers: [NSObjectProtocol] = []
    /// 自動録音判定の再入防止。UI の「録音中」判定には使わない。
    private var checkingArm = false
    /// 録音準備をしなかった許可の理由を知らせた（同じ理由では、許可されるまで知らせ直さない。SPEC §6.4）。
    @ObservationIgnored private var notedArmPermission: ArmPermissionError?
    private var startingRecording = false
    /// 予定のない通話の見回り（SPEC §6.2）。対象アプリがマイクを使い始めたら、録音するかを小さな窓で尋ねる。
    @ObservationIgnored private var callPromptPolicy = CallPromptPolicy()
    @ObservationIgnored private let callPromptPanel = CallPromptPanelController()
    @ObservationIgnored private var callWatchTask: Task<Void, Never>?
    /// いま尋ねている通話と、その時間帯のカレンダーの会議（あれば、録音に付ける）
    @ObservationIgnored private var shownCallPrompt: CallPrompt?
    @ObservationIgnored private var callPromptEvent: CalendarCandidate?
    @ObservationIgnored private let notificationDelegate = NotificationDelegate()
    /// 回線の見張り。回線を待っている後処理を、つながったら再開する（SPEC §8.2）。
    @ObservationIgnored private let networkWatcher = NetworkPathWatcher()
    /// Mac が起きた知らせ（スリープで止めた後処理を再開する）。
    @ObservationIgnored private var queueWakeObservers: [NSObjectProtocol] = []
    /// 終了のために録音を止めている（SPEC §6.4）。新しい録音を始めない。
    @ObservationIgnored private var terminating = false
    /// ログアウト・再起動・システム終了の知らせを受けた（終了の Apple イベントに理由がなくても、確認を出さない）。
    @ObservationIgnored private var systemPowerOff = false
    @ObservationIgnored private var powerOffObserver: NSObjectProtocol?

    init() {
        var settings = AppSettings.load()
        // 片方だけ Minutes クラウドの設定（ビルド 8 までの版や CLI で書いたもの）は、どちらかにそろえて保存する（SPEC §5.6）
        if settings.normalizeProcessingMode() { try? settings.save() }
        self.privacyModeForNextMeeting = settings.defaultPrivacyMode
        self.languageForNextMeeting = settings.meetingLanguage
        var openedStore: Store?
        var openError: (any Error)?
        do { openedStore = try Store.open() } catch { openError = error }
        // 初回の案内を作る前から使っている人（会議がある）には案内を出さず、設定も変えない
        if settings.onboardingCompletedAt == nil, let openedStore, (try? openedStore.listMeetings(.all, limit: 1).isEmpty) == false {
            settings.onboardingCompletedAt = Date()
            try? settings.save()
        }
        self.settings = settings
        if let openError {
            startupError = "データベースを開けません: \(openError.localizedDescription)"
        }
        if let store = openedStore {
            self.store = store
            rebuildPipeline()
            if settings.meetingLanguage == .en { prepareLiveModel(.en) }
            observeMeetings()
            observeRecentMeetings()
            observePanelMeetings()
            observeTags()
            observePostProcessingJobs()
            observeCloudSyncFailures()
            observeCloudSyncRecords()
            observeCloudActionPushes()
            observeCloudEditPushes()
        }
        applyGlobalShortcut()
        // NSApplication の起動処理が終わってから外観を当てる
        Task { @MainActor [weak self] in self?.applyAppearance() }
        detector.targetBundleIdentifiers = settings.targetBundleIdentifiers
        detector.onTargetTerminated = { [weak self] _ in
            Task { await self?.session?.targetProcessExited() }
        }
        detector.onTargetLaunched = { [weak self] _ in
            Task { await self?.checkArmCondition() }
        }
        detector.start()
        configureNotifications()
        startHousekeeping()
        startCloudPulls()
        startAutoRecordingChecks()
        startCallWatch()
        // ログアウト・システム終了は、終了を求められる前に知らせが来る。知らせはメインのキューで届くので、その場で覚える
        powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemPowerOff = true }
        }
        Task {
            // 初回の案内では、許可を案内の中で 1 つずつ求める
            guard !needsOnboarding else { return }
            _ = await calendar.requestAccess()
            await checkArmCondition()
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    // MARK: - 初回の案内

    /// 初回の案内をまだ終えていない。終えるまで自動録音の準備をしない（許可も選んでいないうちに録音を始めない）。
    var needsOnboarding: Bool { settings.onboardingCompletedAt == nil }

    func completeOnboarding() {
        guard needsOnboarding else { return }
        var updated = settings
        updated.onboardingCompletedAt = Date()
        updateSettings(updated)
    }

    // MARK: - Settings / providers

    func updateSettings(_ newSettings: AppSettings) {
        var sameExceptAppearance = newSettings
        sameExceptAppearance.appearance = settings.appearance
        let appearanceOnly = sameExceptAppearance == settings
        if privacyModeForNextMeeting == settings.defaultPrivacyMode {
            privacyModeForNextMeeting = newSettings.defaultPrivacyMode
        }
        if languageForNextMeeting == settings.meetingLanguage {
            languageForNextMeeting = newSettings.meetingLanguage
        }
        let startsICloudImport = newSettings.importFromICloud && !settings.importFromICloud
        settings = newSettings
        // iCloud からの取り込みを入れたら、すぐ 1 度見に行く（SPEC §4.6）
        if startsICloudImport { pullICloudMeetings(.menu) }
        if !newSettings.importFromICloud { iCloudImportStatus = nil }
        do { try newSettings.save() } catch {
            operationError = "設定を保存できません: \(error.localizedDescription)"
            appendEvent(operationError ?? error.localizedDescription)
        }
        applyAppearance()
        // テーマだけの変更で録音・後処理の構成を作り直さない
        guard !appearanceOnly else { return }
        detector.targetBundleIdentifiers = newSettings.targetBundleIdentifiers
        applyGlobalShortcut()
        rebuildPipeline()
        Task {
            await checkArmCondition()
            await checkCallPrompt()
        }
    }

    /// メニューバーのパネルからテーマを切り替える。
    func setAppearance(_ appearance: AppAppearance) {
        guard settings.appearance != appearance else { return }
        var updated = settings
        updated.appearance = appearance
        updateSettings(updated)
    }

    /// テーマを全ウィンドウ（メニューバーのパネル・メインウィンドウ・設定・ポップオーバー）に当てる。
    func applyAppearance() {
        NSApp?.appearance = switch settings.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// 設定のショートカットを Carbon ホットキーとして登録する（nil なら解除）。
    private func applyGlobalShortcut() {
        hotKeys.register(settings.globalShortcut) { [weak self] in self?.toggleRecordingFromShortcut() }
        shortcutError = hotKeys.lastError
    }

    /// ショートカットの動作: 待機中は録音開始、準備中は今すぐ開始、録音中は停止。画面がなくても通知で結果を知らせる。
    func toggleRecordingFromShortcut() {
        switch sessionState {
        case .idle:
            guard !startingRecording else { return }
            startRecording()
            AppModel.postNotification(title: "録音を開始します", body: "ショートカット \(settings.globalShortcut?.display ?? "") で開始しました。もう一度押すと停止します。")
        case .armed:
            startNow()
        case .recording, .finalizing:
            stopRecording()
            AppModel.postNotification(title: "録音を停止しました", body: "文字起こしと要約を作成します。")
        default:
            break
        }
    }

    func rebuildPipeline() {
        guard let store else { return }
        // 設定保存で進行中の録音セッションを差し替えない。
        guard !isRecording else { rebuildAfterRecording = true; return }
        rebuildAfterRecording = false
        let cloud: (any BatchTranscriber)?
        switch settings.finalProviderId {
        case "openai.gpt-4o-transcribe-diarize":
            cloud = APIKeys.resolve(APIKeys.openAI).map { OpenAITranscriber(apiKey: $0) }
        case "local.speechanalyzer+fluidaudio":
            cloud = nil
        case MinutesCloudTranscriber.providerID:
            // ログインの印は呼ぶたびに読む（ログアウト・ログインし直しで作り直さなくてよい）
            cloud = MinutesCloudTranscriber(client: .standard())
        default:
            cloud = APIKeys.resolve(APIKeys.elevenLabs).map { ElevenLabsTranscriber(apiKey: $0) }
        }
        // この Mac の中の文字起こしは、会議ごとの言語（日本語・英語）のロケールで認識する
        let local = LocalTranscriber()
        let summarizer = try? SummaryProviders.make(settings: settings)
        var targets: [any SyncTarget] = []
        if let sync = settings.syncDirectoryURL { targets.append(LocalDirectorySyncTarget(destination: sync)) }
        // Minutes クラウドへの会議の同期（P7）。ログインしていれば置く: 同期を切っていても、ローカルのみにした会議と消した会議をサーバーから消す
        if minutesCloudEmail != nil || MinutesCloudCredentials.hasStoredLogin {
            // 上げ直しに、iPhone の直しを読んだところ（edits_seen）を付ける（`CloudEditSync`）
            targets.append(MinutesCloudSyncTarget(client: .standard(), uploads: settings.syncMeetingsToMinutesCloud,
                                                  editsSeen: { [store] in CloudEditSync.editsSeen(client: .standard(), store: store) }))
        }
        let providers = PipelineProviders(
            cloud: cloud,
            local: local,
            summarizer: summarizer,
            exportDirectory: settings.exportDirectoryURL,
            syncTargets: targets,
            learnKeyterms: settings.keytermsAutoLearn,
            englishSummaryLanguage: settings.englishSummaryLanguage,
            notify: { meeting, notes in
                Task { @MainActor in
                    AppModel.postNotification(title: "議事録ができました", body: meeting.title + (notes?.summaryMd == nil ? "（要約なし）" : ""), meetingId: meeting.id)
                }
            },
            onProgress: { [weak self] _, step, message in
                Task { @MainActor in self?.appendEvent("\(step.rawValue): \(message)") }
            },
            onSyncActivity: { [weak self] meetingId, targetId, active in
                guard targetId == MinutesCloudSyncTarget.targetID else { return }
                Task { @MainActor in
                    if active { self?.syncingMeetingIds.insert(meetingId) } else { self?.syncingMeetingIds.remove(meetingId) }
                }
            }
        )
        let pipeline = PostProcessPipeline(store: store, providers: providers)
        self.pipeline = pipeline
        let queue: PostProcessingQueue
        if let existing = postProcessingQueue {
            existing.updatePipeline(pipeline)
            queue = existing
        } else {
            let networkWatcher = networkWatcher
            queue = PostProcessingQueue(store: store, pipeline: pipeline, onEvent: { [weak self] event in
                Task { @MainActor in self?.handlePostProcessing(event) }
            }, isNetworkAvailable: { networkWatcher.isAvailable })
            postProcessingQueue = queue
            watchForResumingPostProcessing(queue)
        }
        var configuration = SessionConfiguration(targetBundleIdentifiers: settings.targetBundleIdentifiers, audioRootDirectory: settings.audioRootDirectoryURL)
        configuration.includeMic = settings.includeMic
        configuration.micDeviceUID = settings.micDevice
        // 会議の言語が自動のときは日本語で始める（英語の会議は、日本語のライブ字幕の文字の種類で会議のあとに判定する）
        configuration.liveLocale = MeetingLanguage.ja.locale
        configuration.silenceTimeout = settings.silenceTimeoutSeconds
        configuration.confirmBeforeAutoStart = settings.confirmBeforeAutoStart
        let session = MeetingSessionController(store: store, pipeline: pipeline, configuration: configuration, postProcessingQueue: queue)
        self.session = session
        let generation = UUID()
        sessionGeneration = generation
        Task {
            await session.setHandlers(
                state: { [weak self] state, meeting in
                    Task { @MainActor in
                        guard self?.sessionGeneration == generation else { return }
                        self?.handleState(state, meeting: meeting)
                    }
                },
                live: { [weak self] meetingId, track, segment in
                    Task { @MainActor in
                        guard self?.sessionGeneration == generation else { return }
                        self?.handleLive(meetingId: meetingId, track: track, segment: segment)
                    }
                },
                event: { [weak self] message in
                    Task { @MainActor in self?.appendEvent(message) }
                }
            )
            await session.setConfirmationHandler { [weak self] meeting in
                Task { @MainActor in
                    guard self?.sessionGeneration == generation else { return }
                    self?.handleStartConfirmationRequest(meeting)
                }
            }
            await queue.start()
        }
    }

    var hasCloudTranscriber: Bool { hasKey(APIKeys.elevenLabs) || hasKey(APIKeys.openAI) }
    /// 要約できるか。Codex / Claude Code は実行時まで分からないので可とする。「要約しない」と、キーのない Anthropic は不可。
    var hasSummarizer: Bool {
        switch settings.resolvedSummaryProvider {
        case .codex, .claudeCode: true
        case .anthropic: hasKey(APIKeys.anthropic)
        case .minutesCloud: minutesCloudEmail != nil
        case .none: false
        }
    }
    var summaryLabel: String {
        switch settings.resolvedSummaryProvider {
        case .codex: "Codex / \(settings.codexModel.flatMap { $0.isEmpty ? nil : $0 } ?? "既定モデル")"
        case .claudeCode: "Claude Code / \(settings.claudeCodeModel.flatMap { $0.isEmpty ? nil : $0 } ?? "既定モデル")"
        case .anthropic: settings.summaryModel
        case .minutesCloud: "Minutes クラウド"
        case .none: "要約しない"
        }
    }
    /// サイドバーの要約の状態。「要約しない」は選んだ結果なので未設定と区別する。
    var summaryStatusLabel: String {
        settings.resolvedSummaryProvider == .none || hasSummarizer ? summaryLabel : "未設定"
    }
    /// サイドバー等に出す確定文字起こしの表示名。クラウドを選んでいてもキーがなければローカルにフォールバックする旨を示す。
    var finalProviderLabel: String {
        finalProviderReady ? ProviderCatalog.finalTitle(settings.finalProviderId) : "ローカル（キー未設定）"
    }
    /// 選択中の確定プロバイダが使えるか（ローカルは常に可、クラウドは対応するキーがあるとき）。
    var finalProviderReady: Bool {
        guard let entry = ProviderCatalog.final(settings.finalProviderId) else { return hasCloudTranscriber }
        if entry.usesMinutesAccount { return minutesCloudEmail != nil }
        guard let key = entry.keyName else { return true }
        return hasKey(key)
    }

    // MARK: - Minutes クラウドのアカウント

    /// ログイン（なければ登録）のコードをメールに送る。
    func sendMinutesCloudCode(email: String) async throws {
        try await MinutesCloudClient.standard().sendSignInCode(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// メールのコードでログインし、印を Keychain に置く。
    func signInToMinutesCloud(email: String, code: String) async throws {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = try await MinutesCloudClient.standard().signIn(email: address, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
        try finishMinutesCloudSignIn(session, email: address)
    }

    /// Apple でサインイン（ウェブの流れ、SPEC §5.6）: ブラウザで Apple のページを通し、戻ったコードを印に替える。
    /// iPhone で Apple を選んだ人（「メールを非公開」でも）が、同じアカウントに入れる。利用者が閉じたら `AppleWebSignIn.Failure.cancelled`。
    func signInToMinutesCloudWithApple() async throws {
        let client = MinutesCloudClient.standard()
        let attempt = MinutesCloudAppleWeb.make()
        let browser = AppleWebSignIn()
        let code = try await browser.authorize(attempt, baseURL: client.baseURL)
        let session = try await client.signInWithAppleWeb(code: code, verifier: attempt.verifier)
        // メールアドレスは表示用（「メールを非公開」なら中継のアドレス）
        try finishMinutesCloudSignIn(session, email: session.email ?? "")
        // ブラウザから戻ったあと、設定の窓を前に出す
        NSApp.activate(ignoringOtherApps: true)
    }

    /// ログインのあと（どの方法でも同じ）: 印を Keychain に置き、同期と取り込みを始める。
    private func finishMinutesCloudSignIn(_ session: MinutesCloudSession, email: String) throws {
        try MinutesCloudCredentials.save(session, email: email)
        minutesCloudEmail = email
        // 同期の同期先を置く（ログインしたら、消した会議をサーバーから消せる）
        rebuildPipeline()
        // 同期を入れていれば、これまでの会議を送り直す（アカウントを作り直した・替えたときは、サーバーにこの Mac の会議がない）
        resendSyncedMeetingsAfterSignIn()
        // iPhone・Watch で録った会議があれば、すぐ取り込む
        pullCloudMeetings(.scheduled)
    }

    /// ログインし直したら、同期する会議をまとめて送り直す（同期を入れているときだけ。同じアカウントなら、サーバーは置き換えるだけ）。
    private func resendSyncedMeetingsAfterSignIn() {
        guard settings.syncMeetingsToMinutesCloud, let pipeline, let count = pipeline.requeueAllForCloudSync(), count > 0 else { return }
        appendEvent("Minutes クラウドにログインしたので、同期する会議を送り直します: \(count) 件")
        Task { [weak self] in
            let report = await pipeline.retryPendingExports()
            for line in report { self?.appendEvent("sync: \(line)") }
        }
    }

    /// この Mac のログインを取り消す（サーバーに伝えられなくても、手元の印は消す）。
    func signOutOfMinutesCloud() async {
        try? await MinutesCloudClient.standard().signOut()
        try? MinutesCloudCredentials.clear()
        minutesCloudEmail = nil
        rebuildPipeline()
    }

    /// この Mac の会議を Minutes クラウドに同期するか（P7）。入れると、これまでの会議（終わった・クラウド OK・取り込んだ会議でない）もまとめて送る。
    /// 切ると、それより後は送らない（送った会議はサーバーに残る）。ローカルのみにした会議と、消した会議は、切っていてもサーバーから消す。
    func setMeetingSync(_ enabled: Bool) {
        guard settings.syncMeetingsToMinutesCloud != enabled else { return }
        var updated = settings
        updated.syncMeetingsToMinutesCloud = enabled
        updateSettings(updated)
        guard enabled, let store else { return }
        do {
            let ids = try store.meetingIdsForCloudSync()
            try store.queueExports(meetingIds: ids, target: MinutesCloudSyncTarget.targetID)
            appendEvent("Minutes クラウドへの同期: \(ids.count) 件の会議を送ります")
        } catch {
            operationError = "同期を始められません: \(error.localizedDescription)"
            return
        }
        Task { [weak self] in
            guard let pipeline = self?.pipeline else { return }
            let report = await pipeline.retryPendingExports()
            for line in report { self?.appendEvent("sync: \(line)") }
        }
    }

    /// 設定の「送り直す」: Minutes クラウドへ送れなかった会議を、いま送り直す（通らなければ、また数に出る）。
    func retryFailedCloudSync() {
        guard !isRetryingCloudSync, let pipeline, let count = pipeline.requeueFailedCloudSync(), count > 0 else { return }
        isRetryingCloudSync = true
        appendEvent("Minutes クラウドへ送れなかった会議を送り直します: \(count) 件")
        Task { [weak self] in
            let report = await pipeline.retryPendingExports()
            self?.isRetryingCloudSync = false
            for line in report { self?.appendEvent("sync: \(line)") }
        }
    }

    func minutesCloudAccount() async throws -> MinutesCloudAccount {
        try await MinutesCloudClient.standard().account()
    }

    // MARK: - API キー

    /// API キーを Keychain に保存する（前後の空白・改行は除く）。.env より優先し、次の後処理から使う。
    func saveAPIKey(_ value: String, name: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        try KeychainStore.set(key, account: name)
        apiKeysDidChange()
    }

    func deleteAPIKey(name: String) throws {
        try KeychainStore.delete(account: name)
        apiKeysDidChange()
    }

    /// キーがあるか。`apiKeysRevision` を読み、設定でキーを変えたらサイドバーなどの表示を更新させる。
    private func hasKey(_ name: String) -> Bool {
        _ = apiKeysRevision
        return APIKeys.resolve(name) != nil
    }

    private func apiKeysDidChange() {
        apiKeysRevision += 1
        rebuildPipeline()
    }
    /// 自分（mic）の表示名。設定が空なら「自分」。
    var selfDisplayName: String { settings.resolvedSelfName ?? "自分" }

    // MARK: - Session

    /// 録音セッションが動いている（準備中・録音中・終了待ち）。自動録音の判定処理（`checkingArm`）は含めない。
    var isRecording: Bool { startingRecording || sessionState == .recording || sessionState == .finalizing || sessionState == .armed }
    var isArmed: Bool { sessionState == .armed }

    var postProcessingSummary: String? {
        let running = postProcessingJobs.filter { $0.jobStatus == .running }.count
        let queued = postProcessingJobs.filter { $0.jobStatus == .queued }.count
        guard running + queued > 0 else { return nil }
        // スリープ・回線で止めた依頼は、待っている理由を添える（SPEC §8.2）
        let reason = postProcessingJobs.first { $0.jobStatus == .queued && $0.error != nil }?.error
        return "後処理: \(running) 件実行中・\(queued) 件待機" + (reason.map { "（\($0)）" } ?? "")
    }

    /// 手動開始。開始できなければアラートで理由を示す（権限・対象アプリ未起動など）。
    /// タイトルが空なら、開始の時点で音を出している対象アプリから付ける（`defaultTitle`）。この仮の名前は、要約のときに会議の中身からの題名に替わる。
    /// `notifyFailure` は、窓を開いていないところからの開始（通話を見つけて尋ねた窓）で、開始できなかったことを通知でも知らせる。
    func startRecording(_ info: PendingMeetingInfo? = nil, notifyFailure: Bool = false) {
        guard let session, !startingRecording, !terminating else { return }
        startingRecording = true
        hideCallPrompt()
        refreshUpdateBusy()
        var pending = info ?? PendingMeetingInfo(title: "")
        if info == nil { pending.privacyMode = privacyModeForNextMeeting }
        if pending.language == nil { pending.language = languageForNextMeeting.language }
        liveLanguageChoice = MeetingLanguageChoice(pending.language)
        if let eventId = pending.calendarEventId, let candidate = candidates.first(where: { $0.id == eventId }), let store {
            _ = try? store.claimAutoRecording(occurrence: eventId + "/" + Store.isoString(candidate.startDate), expiresAt: candidate.endDate, now: Date())
        }
        liveLines = []
        clearLiveVolatile()
        Task { [pending] in
            var pending = pending
            defer {
                startingRecording = false
                refreshUpdateBusy()
                if rebuildAfterRecording, !isRecording { rebuildPipeline() }
            }
            do {
                if pending.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pending.title = await defaultTitle(targets: pending.targetBundleIdentifiers)
                    // 仮の名前。要約のときに、会議の中身から題名を付ける（SPEC §8.1）
                    pending.titleAuto = true
                }
                try await session.start(pending)
                // 手動開始は録音ビューを見せる（自動開始では選択を変えない）
                if let meeting = await session.currentMeeting { selectedMeetingId = meeting.id }
            } catch {
                // 画面には分かる言葉で、ログには元の理由を残す
                operationError = "録音を開始できません: " + SetupMessages.describe(error, targets: pending.targetBundleIdentifiers ?? settings.targetBundleIdentifiers)
                appendEvent("録音を開始できません: \(error.localizedDescription)")
                if notifyFailure {
                    AppModel.postNotification(title: "録音を開始できません", body: SetupMessages.describe(error, targets: pending.targetBundleIdentifiers ?? settings.targetBundleIdentifiers))
                }
            }
        }
    }

    /// 録音準備（armed）中に、音声検知や確認を待たずに録音へ入る。カレンダー由来のタイトル・参加者は保つ。
    func startNow() {
        guard let session, sessionState == .armed else { return }
        awaitingStartConfirmation = false
        Task {
            do { try await session.startNow() } catch {
                operationError = "録音を開始できません: \(error.localizedDescription)"
                appendEvent(operationError ?? error.localizedDescription)
            }
        }
    }

    /// 録音中にライブ字幕と会議の言語を切り替える（会議のあとの文字起こし・要約もこの言語になる）。
    func setLiveLanguage(_ language: MeetingLanguage) {
        guard let session, isRecording else { return }
        let previous = liveLanguageChoice
        liveLanguageChoice = MeetingLanguageChoice(language)
        Task {
            do { try await session.setLiveLanguage(language) } catch {
                liveLanguageChoice = previous
                operationError = "言語を切り替えられません: \(error.localizedDescription)"
                appendEvent(operationError ?? error.localizedDescription)
            }
        }
    }

    /// ライブ字幕のモデルを先に入れておく（録音中に切り替えたときに待たせない）。失敗してもログだけ残す。
    func prepareLiveModel(_ language: MeetingLanguage) {
        guard !preparedLiveModels.contains(language) else { return }
        preparedLiveModels.insert(language)
        Task { [weak self] in
            do { try await SpeechAssets.prepareLiveTranscription(locale: language.locale) } catch {
                self?.preparedLiveModels.remove(language)
                self?.appendEvent("\(language.title)のライブ字幕のモデルを用意できません: \(error.localizedDescription)")
            }
        }
    }

    func stopRecording() {
        guard let session else { return }
        awaitingStartConfirmation = false
        Task { await session.stop() }
    }

    /// 後処理をやり直す。`reprocess` は完了済みの会議も対象にする（会議の言語を変えたとき）。
    /// スリープ・回線で待っている後処理を、待たずにすぐ試す（SPEC §8.2）。
    func retryWaitingPostProcessing(meetingId: String) {
        Task { await postProcessingQueue?.retryNow(meetingId: meetingId) }
    }

    func retryPipeline(meetingId: String, reprocess: Bool = false) {
        guard let session else { return }
        Task {
            do { try await session.retryPipeline(meetingId: meetingId, reprocess: reprocess) }
            catch {
                operationError = "再実行できません: \(error.localizedDescription)"
                appendEvent(operationError ?? error.localizedDescription)
            }
        }
    }

    // MARK: - 音声の取り込み（SPEC §4.4）

    /// 選んだ・ドロップされた音声を読み、確認のシートに並べる。`temporary` はドロップで受け取った写し（取り込みのあとで消す）。
    func prepareImports(_ urls: [URL], temporary: Bool = false) {
        Task {
            for url in urls {
                do {
                    let probe = try await AudioImport.probe(url)
                    pendingImports.append(PendingImport(source: url, probe: probe, temporary: temporary))
                } catch {
                    if temporary { PendingImport.removeTemporary(url) }
                    operationError = error.localizedDescription
                }
            }
        }
    }

    /// 取り込む録音と時間が重なる予定（前後 1 時間も候補に出す）。
    func importEvents(start: Date, duration: Double) -> [CalendarCandidate] {
        calendar.events(overlapping: DateInterval(start: start.addingTimeInterval(-3600), duration: duration + 7200),
                        calendarIdentifiers: settings.calendarIdentifiers)
    }

    func cancelImport(_ item: PendingImport) {
        pendingImports.removeAll { $0.id == item.id }
        if item.temporary { PendingImport.removeTemporary(item.source) }
    }

    /// 音声を写して会議を作り（main の外で）、後処理を始めて、その会議を開く。
    func confirmImport(_ item: PendingImport, details: AudioImport.Details) {
        pendingImports.removeAll { $0.id == item.id }
        guard let store else { return }
        let root = settings.audioRootDirectoryURL
        importingCount += 1
        Task {
            defer {
                importingCount -= 1
                if item.temporary { PendingImport.removeTemporary(item.source) }
            }
            do {
                let meeting = try await Task.detached(priority: .userInitiated) {
                    try AudioImport.importMeeting(from: item.source, details: details, store: store, audioRoot: root)
                }.value
                appendEvent("音声を取り込みました: \(meeting.id)")
                select(.folder(.all))
                selectedMeetingId = meeting.id
                await postProcessingQueue?.start()
            } catch {
                operationError = "\(item.source.lastPathComponent) を取り込めません: \(error.localizedDescription)"
                appendEvent(operationError ?? error.localizedDescription)
            }
        }
    }

    // MARK: - サーバーの会議の取り込み（iPhone・Apple Watch、SPEC §4.5）

    /// 取り込みのきっかけ。メニューから頼んだときだけ結果を出し、前に出したときは 1 分に 1 回までにする。
    enum CloudPullTrigger {
        /// 起動・見回り・ログインのあと
        case scheduled
        /// アプリを前に出した
        case activation
        /// ファイルのメニューから頼んだ（結果を会議リストの下に出す）
        case menu
    }

    /// iPhone・Apple Watch で録った会議を、サーバーからこの Mac の会議リストへ取り込む（Minutes にログインしているときだけ）。
    /// 見回り（`startCloudPulls`。起動時、ふだんは 10 分ごと、サーバーで送信中・処理中の録音があるあいだは 1 分ごと）、ログインのあと、
    /// アプリを前に出したとき、ファイルのメニューから呼ぶ。同時に 2 つは走らせない。
    /// 文字起こしと要約はサーバーのものを使うので、取り込んだ会議はこの Mac から音声を送らない。
    func pullCloudMeetings(_ trigger: CloudPullTrigger = .scheduled) {
        guard let store, minutesCloudEmail != nil else { return }
        if trigger == .menu { cloudPullNotice = CloudPullNotice(text: "iPhone・Watch の会議を確認中…", busy: true) }
        guard !cloudPullRunning else { return }
        // 前に出すたびにサーバーへ聞かない（見回りと頼まれた取り込みは、すぐに行う）
        if trigger == .activation, let last = lastCloudPull, Date().timeIntervalSince(last) < CloudMeetingImport.activeInterval { return }
        cloudPullRunning = true
        lastCloudPull = Date()
        let root = settings.audioRootDirectoryURL
        Task {
            var result: String
            var pulled: CloudMeetingImport.Report?
            defer { nextCloudPullAt = Date().addingTimeInterval(CloudMeetingImport.nextPullDelay(after: pulled)) }
            do {
                // 音声全体を読み込むので、main の外で行う
                let report = try await Task.detached(priority: .utility) {
                    try await CloudMeetingImport.pull(client: .standard(), store: store, audioRoot: root)
                }.value
                pulled = report
                if !report.imported.isEmpty {
                    appendEvent("iPhone・Watch の会議を取り込みました: \(report.imported.count) 件")
                    await postProcessingQueue?.start()
                }
                for failure in report.failures { appendEvent("取り込めない録音: \(failure.recordingID) — \(failure.message)") }
                if let interruption = report.interruption { appendEvent("取り込みを途中でやめました: \(interruption)") }
                if let interruption = report.interruption {
                    result = "取り込みを途中でやめました（\(interruption)）"
                } else if !report.imported.isEmpty {
                    result = "\(report.imported.count) 件の会議を取り込みました"
                } else if !report.failures.isEmpty {
                    result = "取り込めない録音が \(report.failures.count) 件あります（間をあけて試します）"
                } else if report.pending > 0 {
                    result = "サーバーで処理中の会議が \(report.pending) 件あります"
                } else {
                    result = "新しい会議はありません"
                }
            } catch {
                result = "取り込めません（\(error.localizedDescription)）"
                appendEvent("iPhone・Watch の会議を取り込めません: \(error.localizedDescription)")
            }
            // やることの済みも同じ見回りで合わせる（P7。取り込んだばかりの会議の済みも重なる）
            syncCloudActionChecks()
            cloudPullRunning = false
            // 頼まれた取り込みだけ、結果を少しのあいだ出す
            guard cloudPullNotice != nil else { return }
            let notice = CloudPullNotice(text: result, busy: false)
            cloudPullNotice = notice
            try? await Task.sleep(for: .seconds(4))
            if cloudPullNotice == notice { cloudPullNotice = nil }
        }
    }

    /// iPhone・Apple Watch の録音を、利用者の iCloud から取り込む（SPEC §4.6。設定で入れたときだけ。Minutes のアカウントは要らない）。
    /// サーバーからの取り込みと同じきっかけで呼ぶ。文字起こしと要約は、この Mac の手段でする。
    func pullICloudMeetings(_ trigger: CloudPullTrigger = .scheduled) {
        guard let store, settings.importFromICloud, let source = iCloudSource else { return }
        // メニューから頼まれたとき、Minutes にログインしていなければ、結果はここから出す（ログインしていればサーバーの取り込みが出す）
        // （取り込みの途中に頼まれたときは、いまの取り込みが終わったところで結果を出す）
        if trigger == .menu, minutesCloudEmail == nil {
            iCloudNoticeRequested = true
            if cloudPullNotice == nil { cloudPullNotice = CloudPullNotice(text: "iPhone・Watch の録音を確認中…", busy: true) }
        }
        guard !iCloudPullRunning else { return }
        // 前に出すたびに iCloud へ聞かない（見回りと頼まれた取り込みは、すぐに行う）
        if trigger == .activation, let last = lastICloudPull, Date().timeIntervalSince(last) < CloudMeetingImport.activeInterval { return }
        iCloudPullRunning = true
        lastICloudPull = Date()
        let root = settings.audioRootDirectoryURL
        let retention = settings.iCloudAudioRetentionDays
        let privacy = settings.defaultPrivacyMode
        Task {
            var pulled: ICloudMeetingImport.Report?
            defer {
                nextICloudPullAt = Date().addingTimeInterval((pulled?.pending ?? 0) > 0 ? CloudMeetingImport.activeInterval : CloudMeetingImport.idleInterval)
                iCloudPullRunning = false
                if iCloudNoticeRequested {
                    iCloudNoticeRequested = false
                    let notice = CloudPullNotice(text: iCloudImportStatus ?? "新しい録音はありません", busy: false)
                    cloudPullNotice = notice
                    Task {
                        try? await Task.sleep(for: .seconds(4))
                        if cloudPullNotice == notice { cloudPullNotice = nil }
                    }
                }
            }
            if let problem = await source.accountProblem() {
                iCloudImportStatus = problem
                return
            }
            do {
                // 音声全体を読み込むので、main の外で行う
                let report = try await Task.detached(priority: .utility) {
                    let device = try store.iCloudDeviceID()
                    return try await ICloudMeetingImport.pull(source: source, store: store, audioRoot: root, device: device,
                                                              retentionDays: retention, privacy: privacy)
                }.value
                pulled = report
                if !report.imported.isEmpty {
                    appendEvent("iCloud から iPhone・Watch の録音を取り込みました: \(report.imported.count) 件")
                    await postProcessingQueue?.start()
                }
                for failure in report.failures { appendEvent("iCloud から取り込めない録音: \(failure.clientID) — \(failure.message)") }
                if let interruption = report.interruption {
                    appendEvent("iCloud からの取り込みを途中でやめました: \(interruption)")
                    iCloudImportStatus = "途中でやめました（\(interruption)）"
                } else if !report.failures.isEmpty {
                    iCloudImportStatus = "取り込めない録音が \(report.failures.count) 件あります（間をあけて試します）"
                } else if !report.imported.isEmpty {
                    iCloudImportStatus = "\(report.imported.count) 件の録音を取り込みました"
                } else if report.pending > 0 {
                    iCloudImportStatus = "録音中・送信中の録音が \(report.pending) 件あります"
                } else {
                    iCloudImportStatus = "新しい録音はありません"
                }
            } catch {
                iCloudImportStatus = "取り込めません（\(error.localizedDescription)）"
                appendEvent("iCloud から取り込めません: \(error.localizedDescription)")
            }
        }
    }

    /// iPhone・Watch の会議の見回り（SPEC §4.5）。1 分ごとに時刻だけを見て、次の時刻を過ぎていたら取りに行く
    /// （ふだんは 10 分ごと、サーバーで送信中・処理中の録音があるあいだは 1 分ごと。サーバーへ聞くのは取りに行くときだけ）。
    private func startCloudPulls() {
        cloudPullLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, Date() >= self.nextCloudPullAt ?? .distantPast { self.pullCloudMeetings(.scheduled) }
                if let self, Date() >= self.nextICloudPullAt ?? .distantPast { self.pullICloudMeetings(.scheduled) }
                try? await Task.sleep(for: .seconds(CloudMeetingImport.activeInterval))
            }
        }
    }

    private func startAutoRecordingChecks() {
        autoStartTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkArmCondition()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        autoStartObservers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.checkArmCondition() }
        })
        autoStartObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.checkArmCondition() }
        })
        // アプリを前に出したら、iPhone・Watch で録った会議が届いていないか見る（SPEC §4.5）
        autoStartObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.pullCloudMeetings(.activation)
                self?.pullICloudMeetings(.activation)
            }
        })
    }

    /// 対象アプリを起動済みでも、時計・起動・復帰・予定変更から同じ条件を再評価する。
    func checkArmCondition() async {
        guard let session, let store, !checkingArm, !startingRecording, !terminating,
              sessionState == .idle, settings.autoStartOnAudio, !needsOnboarding else { return }
        checkingArm = true
        defer { checkingArm = false }
        guard await session.state == .idle else { return }
        refreshCandidates()
        let now = Date()
        let scheduler = AutoRecordingScheduler(store: store)
        let appRunning = detector.isTargetRunning()
        for candidate in candidates where candidate.startDate <= now.addingTimeInterval(300) && candidate.endDate > now {
            // 録音準備では許可を尋ねない（SPEC §6.4）。許可がなければ予定回を使わずに知らせ、許可されたら次の確認で準備する
            if appRunning {
                if let problem = session.armPermissionProblem {
                    noteArmPermission(problem, meetingTitle: candidate.title)
                    return
                }
                notedArmPermission = nil
            }
            do {
                guard try scheduler.claim(eventId: candidate.id, start: candidate.startDate, end: candidate.endDate,
                                          enabled: settings.autoStartOnAudio, appRunning: appRunning, idle: true) else { continue }
                var info = candidate.pendingInfo
                info.privacyMode = privacyModeForNextMeeting
                info.language = languageForNextMeeting.language
                try await session.arm(info)
                liveLanguageChoice = MeetingLanguageChoice(info.language)
                AppModel.postNotification(title: "録音準備", body: settings.confirmBeforeAutoStart
                    ? "\(candidate.title) の音声を検知したら開始を確認します"
                    : "\(candidate.title) の音声を検知したら録音を開始します")
            } catch let problem as ArmPermissionError {
                noteArmPermission(problem, meetingTitle: candidate.title)  // 確かめたあとで許可が変わった
            } catch AudioCaptureError.invalidState(let reason) {
                // 手動の開始・停止と重なった（行は作っていない）。これまでどおり知らせない
                appendEvent("録音準備をしません: \(reason)")
            } catch {
                // 会議になる前なので、行は残らない（失敗の会議の知らせも出ない）。理由はここで知らせる
                appendEvent("録音準備に失敗: \(error.localizedDescription)。手動で開始し直してください")
                AppModel.postNotification(title: "録音準備に失敗しました",
                                          body: "\(candidate.title): " + SetupMessages.describe(error, targets: settings.targetBundleIdentifiers))
            }
            return
        }
    }

    // MARK: - 予定のない通話（SPEC §6.2）

    /// 見回りの間隔（秒）。マイクを使っているプロセスがないあいだは、Core Audio のプロセスの一覧を読むだけ。
    private static let callWatchInterval: Double = 3

    private func startCallWatch() {
        callPromptPanel.onStart = { [weak self] in self?.acceptCallPrompt() }
        callPromptPanel.onDismiss = { [weak self] in self?.dismissCallPrompt() }
        callPromptPanel.onMuteApp = { [weak self] in self?.muteCallPromptApp() }
        callPromptPanel.onDisable = { [weak self] in self?.disableCallPrompt() }
        callWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkCallPrompt()
                try? await Task.sleep(for: .seconds(AppModel.callWatchInterval))
            }
        }
    }

    /// 対象アプリがマイクを使っているかを見て、尋ねる窓を出し入れする。録音準備・録音のあいだは読まない。
    func checkCallPrompt() async {
        guard settings.promptOnCall, !needsOnboarding, !terminating, session != nil else {
            callPromptPolicy.reset()
            hideCallPrompt()
            return
        }
        let targets = settings.targetBundleIdentifiers
        var mic: [String] = []
        if !isRecording {
            // Core Audio のプロセスの一覧は main の外で読む
            mic = await Task.detached { (try? AudioProcessList.micTargets(targets)) ?? [] }.value
        }
        // 読んでいるあいだに設定や録音の状態が変わっていたら、その状態で決める
        guard settings.promptOnCall, !terminating else { return }
        let target = callPromptPolicy.observe(micTargets: mic, excluded: settings.callPromptExcludedBundleIdentifiers, idle: !isRecording, now: Date())
        guard let target else {
            hideCallPrompt()
            return
        }
        guard shownCallPrompt?.target != target else { return }
        let appName = detector.runningTargets().first { BundleIDMatcher.matches($0.bundleIdentifier, target: target) }?.localizedName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: target).map { FileManager.default.displayName(atPath: $0.path) }
            ?? target
        // いまの時間帯にカレンダーの会議があれば、その名前で尋ね、録音にも予定を付ける（自動開始を切っている人・予定回を使い終えた会議）
        let now = Date()
        let event = calendar.candidates(now: now, calendarIdentifiers: settings.calendarIdentifiers)
            .first { $0.startDate <= now.addingTimeInterval(300) && $0.endDate > now }
        let prompt = CallPrompt(target: target, appName: appName, meetingTitle: event?.title)
        shownCallPrompt = prompt
        callPromptEvent = event
        callPromptPanel.show(prompt)
        appendEvent("通話を検知: \(appName)。録音するかを尋ねます")
    }

    private func hideCallPrompt() {
        shownCallPrompt = nil
        callPromptEvent = nil
        callPromptPanel.hide()
    }

    /// 尋ねた窓の「録音を開始」。手動の開始と同じ扱い（マイクの許可がなければ、ここで尋ねる）。
    func acceptCallPrompt() {
        guard let prompt = shownCallPrompt else { return }
        var info = callPromptEvent?.pendingInfo
        info?.privacyMode = privacyModeForNextMeeting
        callPromptPolicy.settle(prompt.target)
        hideCallPrompt()
        startRecording(info, notifyFailure: true)
    }

    /// 尋ねた窓を閉じた。この通話ではもう尋ねない。
    func dismissCallPrompt() {
        guard let prompt = shownCallPrompt else { return }
        callPromptPolicy.settle(prompt.target)
        hideCallPrompt()
    }

    /// 「このアプリでは尋ねない」。設定 > 録音 で戻せる。
    func muteCallPromptApp() {
        guard let prompt = shownCallPrompt else { return }
        var updated = settings
        if !updated.callPromptExcludedBundleIdentifiers.contains(where: { $0.caseInsensitiveCompare(prompt.target) == .orderedSame }) {
            updated.callPromptExcludedBundleIdentifiers.append(prompt.target)
        }
        hideCallPrompt()
        updateSettings(updated)
    }

    /// 「通話を見つけても尋ねない」。設定 > 録音 で戻せる。
    func disableCallPrompt() {
        var updated = settings
        updated.promptOnCall = false
        hideCallPrompt()
        updateSettings(updated)
    }

    /// 録音準備をしなかった許可の理由を、通知で 1 度だけ知らせる。押すと初回の案内（許可の確認）を開く（SPEC §6.4）。
    private func noteArmPermission(_ problem: ArmPermissionError, meetingTitle: String) {
        guard notedArmPermission != problem else { return }
        notedArmPermission = problem
        appendEvent("録音準備をしません: \(problem.localizedDescription)")
        let guidance = switch problem {
        case .microphoneNotDetermined:
            "マイクの許可がまだありません。録音を手動で始めると許可を求めます。初回の案内（設定 > 診断）からも許可できます。"
        case .microphoneDenied:
            "マイクの許可がありません。システム設定 > プライバシーとセキュリティ > マイク で Minutes を許可してください。"
        }
        AppModel.postNotification(title: "録音準備をしませんでした", body: "\(meetingTitle): \(guidance)", opensOnboarding: true)
    }

    func refreshCandidates() {
        candidates = calendar.candidates(calendarIdentifiers: settings.calendarIdentifiers)
    }

    /// 今日の Meet / Teams の予定（開始順、終わった予定も含む）。メニューバーの「予定」。
    func todaySchedule(now: Date = Date()) -> [CalendarCandidate] {
        let startOfDay = Calendar.current.startOfDay(for: now)
        return calendar.candidates(now: startOfDay, before: 0, after: 86_400 - 1, calendarIdentifiers: settings.calendarIdentifiers)
            .sorted { $0.startDate < $1.startDate }
    }

    /// 予定のない会議の名前。対象アプリ（nil なら設定の一覧）のうち、いま音を出しているかマイクを使っているアプリの名前と日時。
    /// どれも鳴っていなければ「会議」。
    func defaultTitle(targets: [String]? = nil) async -> String {
        let targets = targets ?? settings.targetBundleIdentifiers
        let date = Date()
        // Core Audio のプロセス一覧を読むのに時間がかかるので main の外で読む
        let active = await Task.detached { (try? AudioProcessList.activeTargets(targets)) ?? [] }.value
        let running = detector.runningTargets()
        let name = active.lazy.compactMap { target in
            running.first { BundleIDMatcher.matches($0.bundleIdentifier, target: target) }?.localizedName
        }.first
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日 H:mm"
        return "\(name ?? "会議") \(formatter.string(from: date))"
    }

    /// 録音対象として設定されているアプリのうち、起動しているもの（開始前の選択用）。
    func runningTargetApps() -> [(bundleID: String, name: String)] {
        var seen: Set<String> = []
        return detector.runningTargets().compactMap { app in
            guard let id = app.bundleIdentifier else { return nil }
            let target = settings.targetBundleIdentifiers.first { BundleIDMatcher.matches(id, target: $0) } ?? id
            guard !seen.contains(target) else { return nil }
            seen.insert(target)
            return (target, app.localizedName ?? target)
        }
    }

    private func handleState(_ state: SessionState, meeting: MeetingRecord?) {
        sessionState = state
        currentMeeting = meeting
        if state != .armed { awaitingStartConfirmation = false }
        // 録音準備・録音に入ったら、尋ねる窓をすぐ引っ込める（次の見回りを待たない）
        if state == .armed || state == .recording || state == .finalizing { hideCallPrompt() }
        if state == .recording, selectedMeetingId == nil, let meeting { selectedMeetingId = meeting.id }
        if state == .failed, let meeting {
            selectedMeetingId = meeting.id
            AppModel.postNotification(title: "録音・後処理に失敗しました", body: "\(meeting.title) の保存済みデータを確認してください", meetingId: meeting.id)
        }
        if state == .idle {
            clearLiveVolatile()
            if rebuildAfterRecording { rebuildPipeline() }
        }
        if state != .armed, state != .recording, state != .finalizing, !startingRecording { liveLanguageChoice = nil }
        updateElapsedTicker()
        refreshUpdateBusy()
    }

    /// 更新の再起動を待たせるか（録音・録音準備・後処理の実行中。回線・スリープで待っている後処理は数えない。SPEC §6.4）。
    private func refreshUpdateBusy() {
        let processing = postProcessingJobs.contains { $0.jobStatus == .running || ($0.jobStatus == .queued && $0.error == nil) }
        updates.setBusy(isRecording || processing)
    }

    // MARK: - 終了（SPEC §6.4）

    /// 終了を求められた（`applicationShouldTerminate`）。録音していなければすぐ終える。録音準備は確かめずに取りやめる。
    /// 録音中・終了待ちは、利用者の終了なら確かめてから、ログアウト・システム終了なら確かめずに、録音を止めて保存してから終える。
    func terminationReply(_ request: QuitRequest) -> NSApplication.TerminateReply {
        // 止めている途中にもう一度求められた（⌘Q の二度押しなど）。最初の終了がそのまま進む
        guard !terminating else { return .terminateCancel }
        guard let session, sessionState == .armed || sessionState == .recording || sessionState == .finalizing else { return .terminateNow }
        if sessionState != .armed, request == .user, !systemPowerOff, !confirmQuitWhileRecording() {
            return .terminateCancel
        }
        terminating = true
        // 返事はメインのキューに頼らない。終了の返事を待つ AppKit のループは、終了をメインのキューの処理の中から求めると
        // （SwiftUI のメニューの項目など）、メインのキュー（MainActor の処理）を回さない。止める処理はメインの外で待ち、
        // 返事はループの仕事（`RunLoop.perform`）として置く（テスト用のアプリで、MainActor の Task では返事が届かず止まった）。
        Task.detached {
            // 止める処理が戻らなくても終える（会議の行と依頼は残り、次の起動で復旧する）
            let stopping = Task { await session.stopForTermination() }
            await TaskDrain.wait([stopping], timeout: .seconds(10))
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        return .terminateLater
    }

    /// 録音中に終了しようとしたときの確認。⌘Q の押し間違いのあとで Return や Escape を押しても、録音を止めない。
    /// メニューバーのパネルから選ぶと Minutes は前にいないので、先に前へ出す。
    private func confirmQuitWhileRecording() -> Bool {
        if NSApp.isActive { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "録音中です。Minutes を終了しますか？"
        alert.informativeText = "終了すると、ここで録音を止めて保存します。議事録は、次に Minutes を開いたときに作ります。"
        // 止めるボタンを既定（Return）にしない。最初のボタンを「キャンセル」にすると、日本語の環境では NSAlert がそれに Escape を
        // 付け、Return で押すボタンはなくなる（macOS 26.5、テスト用のアプリで確認。既定のボタンを足すと Escape が外れる）。
        // どちらのキーでも録音は止まらない
        alert.addButton(withTitle: "キャンセル")
        let stop = alert.addButton(withTitle: "録音を止めて終了")
        stop.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func updateElapsedTicker() {
        if sessionState == .recording || sessionState == .finalizing || sessionState == .armed {
            guard elapsedTask == nil else { return }
            // 値を替えるたびに表示する画面がレイアウトをやり直すので、変わったときだけ、秒の切り替わりの直後に 1 回替える（G7）
            elapsedTask = Task { [weak self] in
                while !Task.isCancelled {
                    var wait = 1.0
                    if let session = self?.session {
                        let elapsed = await session.snapshot().elapsedSeconds
                        self?.showElapsed(elapsed)
                        // 1 秒ずつ待つと読む時刻が少しずつずれ、表示の秒がときどき飛ぶ
                        if elapsed > 0 { wait = 1 - elapsed.truncatingRemainder(dividingBy: 1) + 0.02 }
                    }
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
        } else {
            elapsedTask?.cancel()
            elapsedTask = nil
            menuBarElapsedSeconds = 0
            panelElapsedSeconds = 0
            windowElapsedSeconds = 0
        }
    }

    private func showElapsed(_ elapsed: Double) {
        if menuBarElapsedSeconds != elapsed { menuBarElapsedSeconds = elapsed }
        if visibleElapsedSurfaces.contains(.panel), panelElapsedSeconds != elapsed { panelElapsedSeconds = elapsed }
        if visibleElapsedSurfaces.contains(.window), windowElapsedSeconds != elapsed { windowElapsedSeconds = elapsed }
    }

    /// パネル・メインウィンドウが見え始めた / 隠れた。見え始めたら経過時間をすぐ最新にする。
    func setElapsedSurface(_ surface: ElapsedSurface, visible: Bool) {
        if visible { visibleElapsedSurfaces.insert(surface) } else { visibleElapsedSurfaces.remove(surface) }
        guard visible, elapsedTask != nil, let session else { return }
        Task { [weak self] in
            let elapsed = await session.snapshot().elapsedSeconds
            // 隠れていた間の古い値から転がさず、今の値をそのまま出す
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { self?.showElapsed(elapsed) }
        }
    }

    private func handleStartConfirmationRequest(_ meeting: MeetingRecord?) {
        awaitingStartConfirmation = true
        AppModel.postNotification(
            title: "会議の音声を検知しました",
            body: "\(meeting?.title ?? "会議") の録音を開始しますか？",
            meetingId: meeting?.id,
            category: AppModel.confirmStartCategoryIdentifier
        )
    }

    private func handleLive(meetingId: String, track: String, segment: LiveSegment) {
        guard currentMeeting?.id == meetingId else { return }
        if segment.isFinal {
            pendingVolatile[track] = nil
            liveVolatile[track] = ""
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { liveLines.append(LiveLine(track: track, start: segment.start, text: text)) }
            if liveLines.count > 500 { liveLines.removeFirst(liveLines.count - 500) }
        } else {
            pendingVolatile[track] = segment.text
            scheduleVolatileFlush()
        }
    }

    /// 途中経過の字幕は 1 秒に 4 回までにまとめて画面へ出す（G7）。
    /// SpeechAnalyzer は 1 文字ごとに途中経過を返すので、そのまま出すと字幕欄の組み直しとスクロールが走り続ける。
    private func scheduleVolatileFlush() {
        guard volatileFlush == nil else { return }
        volatileFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.volatileFlush = nil
            for (track, text) in self.pendingVolatile { self.liveVolatile[track] = text }
            self.pendingVolatile = [:]
        }
    }

    @ObservationIgnored private var recordingSurfaces: Set<String> = []

    /// 録音を表示している画面（録音中のウィンドウ・メニューバーのパネル）を録音の診断ログに残す（G7: 画面を出しているときの CPU を分けて見る）。
    func setRecordingSurface(_ name: String, visible: Bool) {
        if visible { recordingSurfaces.insert(name) } else { recordingSurfaces.remove(name) }
        let state = recordingSurfaces.isEmpty ? "none" : recordingSurfaces.sorted().joined(separator: "+")
        Task { await session?.setUIState(state) }
    }

    private func clearLiveVolatile() {
        volatileFlush?.cancel()
        volatileFlush = nil
        pendingVolatile = [:]
        liveVolatile = [:]
    }

    func appendEvent(_ message: String) {
        events.append("\(JSONCoding.iso8601Local(Date()).suffix(14).prefix(8)) \(message)")
        if events.count > 500 { events.removeFirst(events.count - 500) }
    }

    func clearEvents() { events = [] }

    // MARK: - Meetings list / search

    private func observePostProcessingJobs() {
        jobsObservation?.cancel()
        guard let store else { return }
        jobsObservation = Task { [weak self] in
            do {
                for try await jobs in store.postProcessingJobsObservation().values(in: store.writer) {
                    self?.postProcessingJobs = jobs
                    self?.refreshUpdateBusy()
                }
            } catch { self?.appendEvent("後処理一覧の監視に失敗: \(error.localizedDescription)") }
        }
    }

    /// スリープ・回線で止めた後処理を、Mac が起きた・回線がつながったときに再開する（SPEC §8.2）。
    /// 起動の知らせと画面の点灯の両方を使う（どちらかが届かなくても、キューは起きている時間で数えた待ちのあとに再開する）。
    private func watchForResumingPostProcessing(_ queue: PostProcessingQueue) {
        networkWatcher.onAvailable { [weak queue] in
            Task { await queue?.networkBecameAvailable() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            queueWakeObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak queue] _ in
                Task { await queue?.systemDidWake() }
            })
        }
    }

    private func handlePostProcessing(_ event: PostProcessingQueue.Event) {
        switch event {
        case let .deferred(id, message):
            // 失敗の通知は出さない。会議は処理中のまま、条件がそろったら再開して「議事録ができました」を出す
            appendEvent("後処理を一時停止: \(id): \(message)")
        case let .completed(id, warnings):
            appendEvent("後処理完了: \(id)")
            for (step, message) in warnings { appendEvent("後処理の警告 \(step.rawValue): \(message)") }
            // iPhone・Watch から取り込んだ会議の議事録ができたら、議事録を待っていたやることの済みを重ねる（P7）
            if (try? store?.meeting(id: id))?.cloudRecordingId != nil { syncCloudActionChecks() }
            if !warnings.isEmpty {
                let title = (try? store?.meeting(id: id))?.title ?? "会議"
                let steps = warnings.keys.map(\.title).sorted().joined(separator: "・")
                AppModel.postNotification(title: "\(steps)に失敗しました", body: "\(title) の文字起こしは保存済みです。会議画面からやり直せます。", meetingId: id)
            }
        case let .failed(id, message):
            appendEvent("後処理失敗: \(id): \(message)")
            let title = (try? store?.meeting(id: id))?.title ?? "会議"
            AppModel.postNotification(title: "後処理に失敗しました", body: "\(title) は保存済みです。会議画面から再実行できます。", meetingId: id)
        case let .unavailable(message):
            operationError = "後処理を開始できません: \(message)"
            appendEvent(operationError ?? message)
        }
    }

    /// この Mac で付けた・外したやることの済み（サーバーにある会議）を、すぐにサーバーへ送る（P7）。送る列が増えたら、少し待ってから送る
    /// （続けて付けたものをまとめる）。送れなかった分は、iPhone・Watch の会議の見回りでも送り直す。
    private func observeCloudActionPushes() {
        actionPushObservation?.cancel()
        guard let store else { return }
        actionPushObservation = Task { [weak self] in
            do {
                for try await count in store.pendingCloudActionPushObservation().values(in: store.writer) where count > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    self?.syncCloudActionChecks()
                }
            } catch { self?.appendEvent("やることの済みの監視に失敗: \(error.localizedDescription)") }
        }
    }

    /// 取り込んだ会議をこの Mac で直した題名・話者の名前（P7）を、すぐにサーバーへ送る（済みと同じく、少し待ってからまとめて送る）。
    private func observeCloudEditPushes() {
        editPushObservation?.cancel()
        guard let store else { return }
        editPushObservation = Task { [weak self] in
            do {
                for try await count in store.pendingCloudEditPushObservation().values(in: store.writer) where count > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    self?.syncCloudActionChecks()
                }
            } catch { self?.appendEvent("題名・話者の名前の監視に失敗: \(error.localizedDescription)") }
        }
    }

    /// iPhone・ほかの Mac の直しを当てた会議の書き出しと同期をやり直す（同期した会議は、上げ直しで直しを読んだところをサーバーに伝える）。
    /// 会議が使われていて（後処理・ほかの書き出しの途中）やり直せなかったものは、次の同期でやり直す。
    private func refreshExports(afterEdits changed: [String]) async {
        guard let pipeline, let store else { return }
        let ids = pendingEditRefresh.union(changed)
        pendingEditRefresh = []
        for id in ids {
            guard let meeting = try? store.meeting(id: id), meeting.meetingStatus == .done, meeting.privacy == .cloudOk else { continue }
            do {
                try await pipeline.refreshExport(meetingId: id)
            } catch StoreError.meetingBusy {
                pendingEditRefresh.insert(id)
            } catch {
                appendEvent("書き出しを更新できません: \(id): \(error.localizedDescription)")
            }
        }
    }

    /// やることの済みと、題名・話者の名前の同期（P7、SPEC §5.6）: この Mac の済み・直しを送り、iPhone・ほかの Mac の済み・直しを手元の会議に
    /// 重ねる。Minutes にログインしているときだけ。済みは、同期した Mac の会議は同期を入れているときだけ（直しは切っていても当てる）。
    func syncCloudActionChecks() {
        guard let store, minutesCloudEmail != nil else { return }
        guard !actionSyncRunning else {
            actionSyncRequested = true
            return
        }
        actionSyncRunning = true
        let includesMacMeetings = settings.syncMeetingsToMinutesCloud
        Task {
            repeat {
                actionSyncRequested = false
                let report = await CloudActionSync.sync(client: .standard(), store: store, includesMacMeetings: includesMacMeetings)
                if report.applied > 0 { appendEvent("iPhone・ほかの Mac で付けたやることの済みを重ねました: \(report.applied) 件") }
                if let interruption = report.interruption {
                    appendEvent("やることの済みの同期を途中でやめました: \(interruption)")
                    break
                }
                let edits = await CloudEditSync.sync(client: .standard(), store: store)
                if edits.applied > 0 { appendEvent("iPhone・ほかの Mac で直した題名・話者の名前を当てました: \(edits.applied) 件") }
                await refreshExports(afterEdits: edits.changedMeetings)
                if let interruption = edits.interruption {
                    appendEvent("題名・話者の名前の同期を途中でやめました: \(interruption)")
                    break
                }
            } while actionSyncRequested
            actionSyncRunning = false
        }
    }

    /// Minutes クラウドへ送れなかった会議の数を、設定のアカウントのタブに出す（P7）。
    /// 一覧の同期の印のために、会議ごとの Minutes クラウドへの最新の記録を見張る。
    private func observeCloudSyncRecords() {
        cloudSyncRecordsObservation?.cancel()
        guard let store else { return }
        cloudSyncRecordsObservation = Task { [weak self] in
            do {
                for try await records in store.cloudSyncRecordsObservation().removeDuplicates().values(in: store.writer) {
                    self?.cloudSyncRecords = records
                }
            } catch { self?.appendEvent("同期の記録の監視に失敗: \(error.localizedDescription)") }
        }
    }

    /// 一覧に出す同期の印（同期を入れていて、ログインしているときだけ。SPEC §5.6）。
    func cloudSyncMark(for meeting: MeetingRecord) -> CloudSyncMark? {
        CloudSyncMark.make(meeting: meeting, record: cloudSyncRecords[meeting.id], isSyncing: syncingMeetingIds.contains(meeting.id),
                           enabled: minutesCloudEmail != nil && settings.syncMeetingsToMinutesCloud)
    }

    /// 一覧の右クリックの「Minutes クラウドへ送り直す」: この会議を待ちに戻して、いま送る。
    func resendMeetingToCloud(_ meeting: MeetingRecord) {
        guard let store, let pipeline else { return }
        do {
            try store.queueExports(meetingIds: [meeting.id], target: MinutesCloudSyncTarget.targetID)
        } catch {
            operationError = "送り直せません: \(error.localizedDescription)"
            return
        }
        appendEvent("Minutes クラウドへ送り直します: \(meeting.title)")
        Task { [weak self] in
            let report = await pipeline.retryPendingExports()
            for line in report { self?.appendEvent("sync: \(line)") }
        }
    }

    private func observeCloudSyncFailures() {
        cloudSyncFailuresObservation?.cancel()
        guard let store else { return }
        cloudSyncFailuresObservation = Task { [weak self] in
            do {
                for try await ids in store.failedCloudSyncObservation().values(in: store.writer) {
                    self?.cloudSyncFailedCount = ids.count
                }
            } catch { self?.appendEvent("同期の失敗の監視に失敗: \(error.localizedDescription)") }
        }
    }

    private func observeTags() {
        tagsObservation?.cancel()
        guard let store else { return }
        tagsObservation = Task { [weak self] in
            do {
                for try await tags in store.tagsObservation().values(in: store.writer) {
                    self?.tags = tags
                    // 選択中のタグが消えたら「すべて」へ戻す
                    if let self, case let .tag(tag) = self.selectedItem, !tags.contains(where: { $0.tag == tag }) {
                        self.select(.folder(.all))
                    }
                }
            } catch {
                self?.appendEvent("タグ一覧の監視に失敗: \(error.localizedDescription)")
            }
        }
    }

    /// 会議リストの右クリックなどからタグを付け外しする。
    func toggleTag(_ tag: String, for meeting: MeetingRecord) {
        guard let store else { return }
        var tags = meeting.tags
        if let index = tags.firstIndex(of: tag) { tags.remove(at: index) } else { tags.append(tag) }
        do { try store.setMeetingTags(id: meeting.id, tags: tags) } catch { operationError = "タグを保存できません: \(error.localizedDescription)" }
    }

    private func observeMeetings() {
        meetingsObservation?.cancel()
        guard let store else { return }
        let filter = selectedItem.filter
        meetingsObservation = Task { [weak self] in
            do {
                for try await snapshot in store.meetingListObservation(filter).values(in: store.writer) {
                    self?.meetings = snapshot.meetings
                    self?.meetingPreviews = snapshot.previews
                }
            } catch {
                self?.appendEvent("会議一覧の監視に失敗: \(error.localizedDescription)")
            }
        }
    }

    private func observeRecentMeetings() {
        recentObservation?.cancel()
        guard let store else { return }
        recentObservation = Task { [weak self] in
            do {
                for try await meetings in store.meetingsObservation(.all, limit: 8).values(in: store.writer) {
                    self?.recentMeetings = meetings
                }
            } catch {
                self?.appendEvent("最近の会議の監視に失敗: \(error.localizedDescription)")
            }
        }
    }

    /// パネルの集計範囲の起点（`panelWeeks` 週前の週の初め。前週比のためさらに 1 週前から）。
    private static func panelRangeStart(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        return calendar.date(byAdding: .weekOfYear, value: -panelWeeks, to: weekStart) ?? weekStart
    }

    private func observePanelMeetings() {
        panelObservation?.cancel()
        guard let store else { return }
        let since = AppModel.panelRangeStart()
        panelMeetingsSince = since
        panelObservation = Task { [weak self] in
            do {
                for try await meetings in store.meetingsObservation(.since(since), limit: 2000).values(in: store.writer) {
                    self?.panelMeetings = meetings
                }
            } catch {
                self?.appendEvent("会議時間の集計の監視に失敗: \(error.localizedDescription)")
            }
        }
    }

    /// 週が進んだら集計範囲を付け直す（常駐が長くても古い会議を読み続けない）。
    func refreshPanelMeetingsIfNeeded() {
        guard let since = panelMeetingsSince, since < AppModel.panelRangeStart() else { return }
        observePanelMeetings()
    }

    func select(_ item: SidebarItem) {
        selectedItem = item
        observeMeetings()
    }

    func selectFolder(_ folder: SmartFolder) {
        select(.folder(folder))
    }

    /// 入力を 200 ms まとめ、DB 検索はバックグラウンドで行う。
    func runSearch() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, !query.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let results = await Task.detached(priority: .userInitiated) { () -> [SearchResult] in
                (try? store.search(query)) ?? []
            }.value
            guard !Task.isCancelled else { return }
            self?.searchResults = results
            self?.isSearching = false
        }
    }

    func meeting(id: String) -> MeetingRecord? {
        meetings.first { $0.id == id } ?? recentMeetings.first { $0.id == id } ?? (try? store?.meeting(id: id)) ?? nil
    }

    func deleteMeeting(_ meeting: MeetingRecord) {
        guard let store else { return }
        do {
            guard canDeleteMeeting(meeting) else { throw StoreError.meetingBusy(meeting.id) }
            try store.deleteMeeting(id: meeting.id)
            // サーバーへ同期していた会議は、サーバーからも消す（消せなければ印が残り、10 分ごとに試す）
            if let pipeline { Task { _ = await pipeline.retryPendingRemovals() } }
        } catch {
            operationError = error.localizedDescription
            appendEvent("会議の削除に失敗: \(error.localizedDescription)")
        }
        do {
            if try store.meeting(id: meeting.id) == nil {
                notesDrafts.removeValue(forKey: meeting.id)?.discard()
                if playback.meetingId == meeting.id { playback.stop() }
                if selectedMeetingId == meeting.id { selectedMeetingId = nil }
            }
        } catch { operationError = error.localizedDescription }
    }

    func canDeleteMeeting(_ meeting: MeetingRecord) -> Bool {
        meeting.meetingStatus != .recording && meeting.meetingStatus != .finalizing
            && !(isRecording && currentMeeting?.id == meeting.id)
    }

    func notesDraft(for meetingId: String) -> UserNotesDraft {
        if let draft = notesDrafts[meetingId] { return draft }
        let store = store
        let draft = UserNotesDraft { text in
            guard let store else { throw StoreError.notFound("データベース") }
            try store.updateUserNotes(meetingId: meetingId, markdown: text)
        }
        notesDrafts[meetingId] = draft
        return draft
    }

    /// 会議詳細のモデル。画面ごとに作り、監視は画面の寿命に合わせる。
    func makeDetailModel(meetingId: String) -> MeetingDetailModel? {
        guard let store else { return nil }
        return MeetingDetailModel(
            store: store,
            pipeline: pipeline,
            meetingId: meetingId,
            notesDraft: notesDraft(for: meetingId),
            voicesDirectory: Store.applicationSupportDirectory().appendingPathComponent("voices", isDirectory: true)
        )
    }

    // MARK: - Window / activation

    /// 出している間 Dock とアプリメニューを持たせる窓。`main` と `onboarding` は Scene の id。
    enum AppWindow: String {
        case main, onboarding, settings
    }

    /// メインウィンドウ・初回の案内・設定を出している間だけ Dock とアプリメニューを持つ（⌘Tab・Edit メニューが使える）。閉じたらメニューバー常駐に戻る。
    func setMainWindowVisible(_ visible: Bool) {
        setElapsedSurface(.window, visible: visible)
        setWindowVisible(.main, visible: visible)
    }

    func setOnboardingVisible(_ visible: Bool) {
        setWindowVisible(.onboarding, visible: visible)
    }

    func setSettingsVisible(_ visible: Bool) {
        setWindowVisible(.settings, visible: visible)
    }

    @ObservationIgnored private var visibleWindows: Set<AppWindow> = []

    private func setWindowVisible(_ window: AppWindow, visible: Bool) {
        if visible { visibleWindows.insert(window) } else { visibleWindows.remove(window) }
        let policy: NSApplication.ActivationPolicy = visibleWindows.isEmpty ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// 利用者が求めた窓を開いて、Minutes を前に出す。パネル・通知・URL・起動・開き直しのどれもここを通す。
    /// Dock とメニューを先に持たせてから開き、それからアクティブにする（窓が出ていても毎回。出ている窓がほかのアプリの後ろにあることがある）。
    func present(_ window: AppWindow, open: () -> Void) {
        let wasActive = NSApp.isActive
        setWindowVisible(window, visible: true)
        open()
        // macOS 14 からアクティベーションは協調的になり、activate() は「お願い」で、システムが断ることがある（公式の説明:
        // "Passing control from one app to another with cooperative activation"）。メニューバーのパネルを操作している間や、
        // 二度目の起動・URL で開いたときは Minutes がすでにアクティブなので activate() で前に出る。Finder・Dock・Spotlight から
        // 起動した直後はアクティブでなく、activate() は断られる（macOS 26.5 で確認）。そのときだけ、利用者が窓を求めた操作として
        // activate(ignoringOtherApps:) で前に出す（将来廃止の予定。26.5 の SDK では警告は出ない）。
        if wasActive {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// メインウィンドウを開いて前に出す。会議を指定すれば選んでおく。
    func showMainWindow(meetingId: String? = nil) {
        if let meetingId {
            selectFolder(.all)
            selectedMeetingId = meetingId
        }
        present(.main) { windowOpener?(.main) }
    }

    func showOnboarding() {
        present(.onboarding) { windowOpener?(.onboarding) }
    }

    // MARK: - 起動と開き直し

    /// 窓を開く手段（SwiftUI の openWindow）。メニューバーのラベルが起動直後に渡す。
    @ObservationIgnored private var windowOpener: (@MainActor (AppWindow) -> Void)?
    /// 起動のしかた。窓を開く手段とそろったら最初の窓を出す（どちらが先に来てもよい）。
    @ObservationIgnored private var pendingLaunch: LaunchKind?

    func setWindowOpener(_ opener: @escaping @MainActor (AppWindow) -> Void) {
        windowOpener = opener
        presentLaunchWindowIfReady()
    }

    /// 起動を終えた（`AppDelegate.applicationDidFinishLaunching`）。
    func didFinishLaunching(_ kind: LaunchKind) {
        pendingLaunch = kind
        presentLaunchWindowIfReady()
    }

    private func presentLaunchWindowIfReady() {
        guard let kind = pendingLaunch, windowOpener != nil else { return }
        pendingLaunch = nil
        switch LaunchWindow.choose(kind: kind, needsOnboarding: needsOnboarding, startupFailed: startupError != nil) {
        case .main: showMainWindow()
        case .onboarding: showOnboarding()
        case nil: break
        }
    }

    /// 起動中に Dock・Finder・Spotlight からもう一度開いた。案内の途中なら案内を、そうでなければメインウィンドウを前に出す。
    func reopen() {
        if needsOnboarding { showOnboarding() } else { showMainWindow() }
    }

    // MARK: - URL scheme

    enum DeepLink: Equatable {
        case meeting, settings, ignored
    }

    /// minutes://meeting/<id>?seg=<n> と minutes://settings?tab=<recording|providers|export|calendar|people|appearance|diagnostics|about>。
    /// 旧 tab=keys（API キーはプロバイダのタブに統合した）はプロバイダを開く。
    @discardableResult
    func handle(url: URL) -> DeepLink {
        guard url.scheme == "minutes" else { return .ignored }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "meeting":
            let id = url.pathComponents.dropFirst().first ?? ""
            guard !id.isEmpty else { return .ignored }
            select(.folder(.all))
            selectedMeetingId = id
            if let seg = query.first(where: { $0.name == "seg" })?.value, let segId = Int64(seg) {
                pendingSegmentId = segId
            }
            return .meeting
        case "settings":
            let tab = query.first(where: { $0.name == "tab" })?.value
            requestedSettingsTab = tab == "keys" ? .providers : tab.flatMap(SettingsTab.init(rawValue:)) ?? .recording
            return .settings
        default:
            return .ignored
        }
    }

    // MARK: - Housekeeping（起動時と 10 分ごと: 再送と音声保持）

    private func startHousekeeping() {
        housekeepingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.housekeep()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    private func housekeep() async {
        guard let store, let pipeline else { return }
        await postProcessingQueue?.start()
        do {
            for message in try store.retryPendingAudioDeletions() { appendEvent(message) }
        } catch { appendEvent("削除の再試行に失敗: \(error.localizedDescription)") }
        // Minutes クラウドへ送れなかった会議を、起動のたびに 1 回だけ送り直す（アプリやサーバーの直しで通るようになったものを届ける）。
        // 同期を切っている・ログインしていないときは数えない（入れたら、その次の見回りで送り直す）
        if !requeuedFailedCloudSync, let count = pipeline.requeueFailedCloudSync() {
            requeuedFailedCloudSync = true
            if count > 0 { appendEvent("Minutes クラウドへ送れなかった会議を送り直します: \(count) 件") }
        }
        let report = await pipeline.retryPendingExports()
        for line in report { appendEvent("export retry: \(line)") }
        // 消した会議・ローカルのみにした会議を、同期先（サーバー）から消す
        for line in await pipeline.retryPendingRemovals() { appendEvent("sync removal: \(line)") }
        do {
            let purged = try AudioRetention.purge(store: store, retentionDays: settings.audioRetentionDays, managedRoot: settings.audioRootDirectoryURL)
            if !purged.purgedMeetingIds.isEmpty { appendEvent("音声を削除: \(purged.purgedMeetingIds.count) 件") }
        } catch { appendEvent("音声の保持処理に失敗: \(error.localizedDescription)") }
    }

    // MARK: - Notifications

    private func configureNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let start = UNNotificationAction(identifier: AppModel.startRecordingActionIdentifier, title: "録音を開始", options: [.foreground])
        let category = UNNotificationCategory(identifier: AppModel.confirmStartCategoryIdentifier, actions: [start], intentIdentifiers: [])
        center.setNotificationCategories([category])
        notificationDelegate.onOpenMeeting = { [weak self] meetingId in
            Task { @MainActor in
                guard let self else { return }
                if let meetingId { self.handle(url: URL(string: "minutes://meeting/\(meetingId)")!) }
                self.showMainWindow()
            }
        }
        notificationDelegate.onStartRecording = { [weak self] in
            Task { @MainActor in self?.startNow() }
        }
        notificationDelegate.onOpenOnboarding = { [weak self] in
            Task { @MainActor in self?.showOnboarding() }
        }
        center.delegate = notificationDelegate
    }

    static func postNotification(title: String, body: String, meetingId: String? = nil, category: String? = nil, opensOnboarding: Bool = false) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let meetingId { content.userInfo["meetingId"] = meetingId }
        if opensOnboarding { content.userInfo[AppModel.opensOnboardingKey] = true }
        if let category { content.categoryIdentifier = category }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// 通知のクリック・アクションをアプリの操作に変換する。前面にあるときもバナーを出す。
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onOpenMeeting: (@Sendable (String?) -> Void)?
    var onStartRecording: (@Sendable () -> Void)?
    var onOpenOnboarding: (@Sendable () -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        let meetingId = userInfo["meetingId"] as? String
        if response.actionIdentifier == AppModel.startRecordingActionIdentifier {
            onStartRecording?()
            return
        }
        if userInfo[AppModel.opensOnboardingKey] as? Bool == true {
            onOpenOnboarding?()
            return
        }
        onOpenMeeting?(meetingId)
    }
}

/// メニューから頼んだ、サーバーの会議の取り込みの進み具合と結果（SPEC §4.5）。
struct CloudPullNotice: Equatable {
    var text: String
    var busy: Bool
}

/// 確認を待っている音声の取り込み（SPEC §4.4）。
struct PendingImport: Identifiable, Equatable {
    let id = UUID()
    var source: URL
    var probe: AudioImport.Probe
    /// ドロップで受け取った写し（`DroppedAudioFile` の一時フォルダ）。元のファイルではない。
    var temporary: Bool

    /// 写しを入れた一時フォルダごと消す（`DroppedAudioFile` が作ったフォルダだけ）。
    static func removeTemporary(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        guard directory.lastPathComponent.hasPrefix(DroppedAudioFile.directoryPrefix) else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}
