import MinutesKit
import SwiftUI

/// Watch の最初の画面: 録音のボタンと、この Watch の録音の一覧。
struct WatchRootView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingNotice = false
    @State private var startError: String?
    @State private var starting = false

    var body: some View {
        // 録音中は一覧の代わりに録音の画面を出す（全画面のシートは watchOS が閉じるボタンを付け、録音したまま画面だけ消せてしまう）
        ZStack {
            if model.recorder.isActive {
                WatchRecordingView()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            } else {
                list
                    .transition(.opacity)
            }
        }
        .animation(Motion.layout, value: model.recorder.isActive)
        .tint(Palette.periwinkle)
        .sensoryFeedback(trigger: model.recorder.isActive) { _, active in active ? .start : .stop }
        .sheet(isPresented: $showingNotice) {
            WatchNoticeView(iCloud: model.sendsToICloud) {
                model.noticeAccepted = true
                showingNotice = false
                start()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.becameActive()
                takeQuickRecord()
            }
        }
        // 文字盤・コントロールセンター・Siri・ショートカットからの「録音を始める」（QuickRecord。SPEC §5.7）
        .onChange(of: QuickRecord.shared.isPending, initial: true) { takeQuickRecord() }
        .onOpenURL { url in
            if QuickRecord.isRecordURL(url) { QuickRecord.shared.request() }
        }
    }

    private var list: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    MinutesBrandLockup(height: 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 6)
                    Button {
                        start()
                    } label: {
                        VStack(spacing: 6) {
                            PillGlyph(kind: .record, size: 64)
                            Text("録音")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(CardPressStyle())
                    .disabled(starting)
                    .accessibilityLabel("録音を始める")

                    // 送り先（SPEC §4.6）: この Watch だけで、iCloud で Mac に届ける形を選べる（iCloud を使えるビルドでだけ出す）
                    if model.iCloudAvailable {
                        Toggle(isOn: Binding(get: { model.sendsToICloud }, set: { model.setSendsToICloud($0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("iCloud で Mac へ")
                                    .font(.footnote.weight(.semibold))
                                Text(model.sendsToICloud ? "Mac で議事録にします" : "切: Minutes クラウドへ")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .cardBackground(cornerRadius: 14)
                        .disabled(model.recorder.isActive)
                    }
                    if !model.isSignedIn && CloudEnvironment.uploadsAllowed && !model.sendsToICloud {
                        Label("iPhone の Minutes でログインすると、録音を送れます", systemImage: "iphone")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardBackground(cornerRadius: 14)
                    }
                    if let startError {
                        Text(startError)
                            .font(.footnote)
                            .foregroundStyle(Palette.rose)
                    }
                    if !model.recordings.isEmpty {
                        Text("この Watch の録音")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                            .padding(.leading, 4)
                        ForEach(model.recordings, id: \.clientId) { upload in
                            NavigationLink(value: upload.clientId) {
                                WatchRecordingRow(upload: upload)
                            }
                            .buttonStyle(CardPressStyle())
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .navigationDestination(for: String.self) { clientId in
                WatchRecordingDetailView(clientId: clientId)
            }
        }
    }

    /// 「録音を始める」の求めを、アプリが前面になってから受け取り、「録音」のボタンと同じ流れで始める（最初の録音の前は告知を出す）。
    /// 録音中なら 2 本目は始めず、録音の画面を出したままにする。
    private func takeQuickRecord() {
        guard scenePhase == .active, QuickRecord.shared.take() else { return }
        guard !model.recorder.isActive, !starting, !showingNotice else { return }
        start()
    }

    private func start() {
        guard model.noticeAccepted else {
            showingNotice = true
            return
        }
        starting = true
        Task {
            defer { starting = false }
            do {
                try await model.recorder.start(title: nil)
                startError = nil
            } catch {
                startError = error.localizedDescription
            }
        }
    }
}

private struct WatchRecordingRow: View {
    let upload: MinutesCloudUpload
    @Environment(WatchModel.self) private var model

    var body: some View {
        let state = model.state(upload)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(upload.title ?? Formatting.dayTitle(upload.startedAt))
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Formatting.timeOfDay(upload.startedAt))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let duration = upload.durationSeconds {
                    Text(Formatting.duration(duration))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Label(state.short, systemImage: state.systemImage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(state.tint)
                    .symbolEffect(.pulse, options: .repeating, isActive: state.isBusy)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 14)
    }
}

/// 最初の録音の前に一度だけ: 参加者への告知と、音声の送り先（ガイドライン 2.5.14）。
struct WatchNoticeView: View {
    /// 録音を iCloud で Mac に届ける（Minutes のサーバーには送らない。SPEC §4.6）
    var iCloud = false
    let onAccept: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("録音の前に")
                    .font(.headline)
                Label("録音することを参加者に伝え、了承を得てください。", systemImage: "person.2.wave.2.fill")
                Label(iCloud
                      ? "音声は、あなたの iCloud に置き、あなたの Mac の Minutes が受け取って議事録にします。Minutes のサーバーには送りません。iCloud の音声は、Mac が受け取ってから数日で消えます。"
                      : "音声は Minutes のサーバーに送り、文字起こしと議事録を作ります。音声は 30 日で消えます。", systemImage: "icloud.and.arrow.up.fill")
                    .foregroundStyle(.secondary)
                Button("わかりました", action: onAccept)
                    .buttonStyle(FilledPillButtonStyle(height: 40))
                    .padding(.top, 4)
            }
            .font(.footnote)
        }
    }
}

/// 録音中の画面。録音していることがはっきり分かるようにする。手首を下ろしても録り続ける（前面で始めた録音）。
struct WatchRecordingView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmingStop = false
    @State private var confirmingDiscard = false
    @State private var history = LevelHistory()
    /// 止めた・破棄したあと（idle）、画面が消えていくあいだは、直前の形のままにする（中断の画面に、録音中の形が一瞬戻らないように）
    @State private var lastPhase: MeetingRecorder.Phase = .recording

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    // 「中止して破棄」（iPhone と同じ決まり）: 「止める」の確認には並べず、いちばん遠い左上に小さく置く。
                    // 会議がまるごと消えるので、押したあとにもう一度確かめる（そのあいだも録音は続ける）
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            confirmingDiscard = true
                        } label: {
                            Image(systemName: "trash")
                                .accessibilityLabel("中止して破棄")
                        }
                        .tint(nil)
                    }
                }
        }
        .alert("この録音を破棄しますか？", isPresented: $confirmingDiscard) {
            Button("破棄する", role: .destructive) { model.discardRecording() }
            Button("録音に戻る", role: .cancel) {}
        } message: {
            Text("ここまでの録音を消します。送らず、議事録も作りません。元に戻せません。")
        }
    }

    private var content: some View {
        let recorder = model.recorder
        let phase = recorder.phase == .idle ? lastPhase : recorder.phase
        let recording = recorder.phase == .recording
        // 中断（電話・Siri など）のあいだは、知らせ（3 行まで）と「再開」「止める」を、いちばん小さい Watch（40mm）にも収める。
        // 音を録っていないので、ピル・経過時間・波形はしまう（止まっていることは、琥珀色の知らせと「再開」で分かる）
        let interrupted = phase == .interrupted
        return VStack(spacing: 4) {
            if !interrupted {
                StatusPill(text: recording ? "録音中" : "止まっています", tint: recording ? Palette.record : Palette.amber,
                           systemImage: recording ? "record.circle.fill" : "pause.circle.fill", isBusy: recording)
                    .transition(.opacity)
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    BigTimerText(seconds: recorder.elapsed(at: context.date), size: 46, isDimmed: !recording)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
                LevelWaveform(levels: history.levels, tint: recording ? Palette.record : .secondary, barWidth: 2, spacing: 2)
                    .frame(height: 18)
                    .padding(.horizontal, 16)
                    .opacity(recording ? 1 : 0.35)
                    .transition(.opacity)
            }
            if let notice = recorder.notice {
                Text(notice)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.amber)
                    .lineLimit(3)
                    // 縦が足りなくても 1 行に潰さない
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.content(reduceMotion: reduceMotion))
            }
            Spacer(minLength: 2)
            if interrupted {
                Button {
                    recorder.resume()
                } label: {
                    HStack(spacing: 8) {
                        PillGlyph(kind: .resume, size: 24)
                        Text("再開")
                    }
                }
                .buttonStyle(PillButtonStyle(height: 38))
                .transition(Motion.content(reduceMotion: reduceMotion))
            }
            Button {
                confirmingStop = true
            } label: {
                HStack(spacing: 8) {
                    PillGlyph(kind: .stop, size: 26)
                    Text("止める")
                }
            }
            .buttonStyle(PillButtonStyle(height: 42))
        }
        .padding(.top, 2)
        .animation(Motion.layout, value: interrupted)
        .onChange(of: model.recorder.phase, initial: true) { _, phase in
            if phase != .idle { lastPhase = phase }
        }
        .confirmationDialog("録音を止めますか？", isPresented: $confirmingStop) {
            Button("止めて送る", role: .destructive) { recorder.stop() }
            Button("続ける", role: .cancel) {}
        }
        .onAppear { history.start(capacity: 48) { model.recorder.phase == .recording ? model.recorder.level : 0 } }
        .onDisappear { history.stop() }
    }
}

/// 録音の詳細: 再生・消す・送り直す。
struct WatchRecordingDetailView: View {
    let clientId: String
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var player = RunPlayback()
    @State private var confirmingDelete = false
    @State private var deleteError: String?

    var body: some View {
        if let upload = model.recording(clientId) {
            let state = model.state(upload)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Formatting.dayTitle(upload.startedAt)) \(Formatting.timeOfDay(upload.startedAt))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let duration = upload.durationSeconds {
                            DurationText(seconds: duration, size: 26)
                        }
                        Label(state.text, systemImage: state.systemImage)
                            .font(.footnote)
                            .foregroundStyle(state.tint)
                            .symbolEffect(.pulse, options: .repeating, isActive: state.isBusy)
                        if !upload.gaps.isEmpty {
                            Text("録れていない時間が \(upload.gaps.count) か所あります")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardBackground(cornerRadius: 14)

                    Button {
                        if player.isPlaying { player.stop() } else { player.play(model.runURLs(upload)) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: player.isPlaying ? "stop.fill" : "play.fill")
                                .contentTransition(.symbolEffect(.replace))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Palette.periwinkle, in: .circle)
                            Text(player.isPlaying ? "止める" : "再生")
                        }
                    }
                    .buttonStyle(PillButtonStyle(height: 40))
                    .disabled(model.runURLs(upload).isEmpty || upload.clientId == model.recorder.clientId)

                    if upload.lastError != nil {
                        Button("もう一度送る") { model.retry(upload) }
                            .buttonStyle(FilledPillButtonStyle(height: 38))
                    }
                    if let deleteError {
                        Text(deleteError)
                            .font(.footnote)
                            .foregroundStyle(Palette.rose)
                    }
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("消す", systemImage: "trash")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.rose)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .disabled(upload.clientId == model.recorder.clientId)
                }
            }
            .confirmationDialog("この録音を消しますか？", isPresented: $confirmingDelete) {
                Button("消す", role: .destructive) {
                    player.stop()
                    Task {
                        do {
                            try await model.delete(upload)
                            dismiss()
                        } catch {
                            deleteError = "サーバーで消せませんでした（\(error.localizedDescription)）。つながってからもう一度消してください"
                        }
                    }
                }
            } message: {
                Text(upload.isICloud ? "この Watch と iCloud から消します。元に戻せません。" : "この Watch とサーバーから消します。元に戻せません。")
            }
            .onDisappear { player.stop() }
        } else {
            Text("録音が見つかりません")
        }
    }
}
