import MinutesCore
import SwiftUI

/// プロバイダの行に出す、Minutes アカウントのログインの状態。ログインしていなければ、設定 > アカウント へ進むボタンを添える。
struct MinutesCloudStatusLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let email = model.minutesCloudEmail {
            Label(email.isEmpty ? "ログイン中" : "ログイン中（\(email)）", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 10) {
                Label("ログインしていません", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                Button("ログイン…") { model.requestedSettingsTab = .account }
            }
        }
    }
}

/// 設定 > アカウント（SPEC §5.6・§10.3）: Minutes アカウントのログイン、プランと今月の量、このアカウントでできること。
/// ログインは「サインイン…」から開くパネル（AccountSignInSheet）で、Apple でサインイン（ブラウザを通すウェブの流れ。Developer ID の Mac は
/// ネイティブの Sign in with Apple を使えない）か、メールに届く 6 桁のコード。iPhone で Apple を選んだ人は、Apple でサインインすれば同じアカウントになる。
/// ログインは、文字起こしと要約の手段（Minutes クラウド）を選ぶこととは別に置く: iPhone・Apple Watch の会議の取り込み（§4.5）は、
/// ログインだけで働く。印は Keychain に置く（MinutesCloudCredentials）。印・メールアドレスはログに出さない。
struct AccountSettingsPane: View {
    @Environment(AppModel.self) private var model
    @State private var showingSignIn = false
    @State private var busy = false
    @State private var account: MinutesCloudAccount?
    @State private var accountError: String?

    var body: some View {
        Form {
            if let signedIn = model.minutesCloudEmail {
                signedInSection(signedIn)
            } else {
                signInSection
            }
            featuresSection
        }
        .formStyle(.grouped)
        .frame(height: SettingsView.paneHeight)
        .task(id: model.minutesCloudEmail) { await loadAccount() }
        .sheet(isPresented: $showingSignIn) {
            AccountSignInSheet(actions: .init(
                signInWithApple: {
                    do {
                        try await model.signInToMinutesCloudWithApple()
                    } catch AppleWebSignIn.Failure.cancelled {
                        throw CancellationError()
                    }
                },
                sendCode: { try await model.sendMinutesCloudCode(email: $0) },
                signIn: { try await model.signInToMinutesCloud(email: $0, code: $1) }
            ))
        }
    }

    // MARK: ログイン

    private var signInSection: some View {
        Section {
            LabeledContent {
                Button("サインイン…") { showingSignIn = true }
            } label: {
                Text("ログインしていません")
                Text("Apple でサインインするか、メールに届くコードでログインします。")
            }
        } header: {
            Text("Minutes アカウント")
        }
    }

    private func signedInSection(_ signedIn: String) -> some View {
        Section {
            LabeledContent("ログイン中") {
                Text(signedIn.isEmpty ? "（メールアドレスは記録していません）" : signedIn)
                    .textSelection(.enabled)
            }
            LabeledContent("プラン") { Text(planText) }
            if let account, account.plan != "free" {
                LabeledContent("今月の利用") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(Self.usageText(account.usage))
                            .monospacedDigit()
                        ProgressView(value: Self.usageFraction(account.usage))
                            .frame(width: 200)
                    }
                }
            }
            Button("ログアウト", role: .destructive) { signOut() }
                .disabled(busy)
        } header: {
            Text("Minutes アカウント")
        } footer: {
            // Minutes Pro は App 内課金だけ（SPEC §5.7）。Mac には買う場所がないので、どこで始めるかを書く
            if let account, account.plan == "free" {
                Text("Minutes クラウドでの文字起こしと要約には、Minutes Pro が要ります。iPhone の Minutes のアプリで同じアカウントにログインし、「プラン」から始めます。iPhone・Apple Watch の会議の取り込みは、無料のままで使えます。")
            }
        }
    }

    // MARK: この Mac での使いみち

    /// このアカウントを、この Mac で何に使っているか（SPEC §4.5・§5.6）。取り込みはログインしていればいつも、
    /// Mac の会議の文字起こしと要約は「プロバイダ」で Minutes クラウドに任せているときだけ。
    private var featuresSection: some View {
        let signedIn = model.minutesCloudEmail != nil
        let cloud = model.settings.usesMinutesCloud
        return Section {
            usage("applewatch", title: "iPhone・Apple Watch の会議をこの Mac へ",
                  status: signedIn ? "取り込んでいます" : "ログインすると、自動で取り込みます", active: signedIn) {
                EmptyView()
            }
            usage("cloud", title: "Mac で録った会議の文字起こしと要約",
                  status: cloud ? "Minutes クラウドに任せています" : "使っていません（\(ownProvidersText) を使っています）", active: cloud) {
                Button("変える") { model.requestedSettingsTab = .providers }
            }
            usage("iphone", title: "この Mac の会議を iPhone でも読む",
                  status: syncStatus(signedIn: signedIn), active: signedIn && model.settings.syncMeetingsToMinutesCloud,
                  warning: syncFailed(signedIn: signedIn)) {
                HStack(spacing: 10) {
                    if syncFailed(signedIn: signedIn) {
                        Button("送り直す") { model.retryFailedCloudSync() }
                            .disabled(model.isRetryingCloudSync)
                    }
                    Toggle("この Mac の会議を iPhone でも読む", isOn: Binding(
                        get: { model.settings.syncMeetingsToMinutesCloud },
                        set: { model.setMeetingSync($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!signedIn)
                }
            }
        } header: {
            Text("この Mac での使いみち")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Minutes クラウドは、会議の音声と文字起こしを Minutes のサーバー（api.minutes.tools）に送ります。サーバーは ElevenLabs で文字起こしし、Anthropic で要約します。音声はサーバーに 30 日保存し、そのあと自動で消します。iPhone・Apple Watch で録った会議は、いつも Minutes クラウドで文字起こしと要約をします。")
                Text("「iPhone でも読む」を入れると、この Mac の会議（これまでの会議も）の文字起こしと議事録を Minutes のサーバーに置き、iPhone の Minutes で読めるようにします。ほかの参加者の発言も含みます。音声と、ローカルのみの会議は送りません。切ると、それより後は送りません（送った会議はサーバーに残ります）。Mac で会議を消すと、サーバーからも消えます。送れなかった会議は、ここに数を出し、Minutes を起動するたびに送り直します。")
            }
        }
    }

    private func syncStatus(signedIn: Bool) -> String {
        guard signedIn else { return "ログインすると使えます" }
        guard model.settings.syncMeetingsToMinutesCloud else { return "切っています" }
        if syncFailed(signedIn: signedIn) { return "\(model.cloudSyncFailedCount) 件の会議を送れませんでした（ほかは同期しています）" }
        return "同期しています（iPhone の Minutes に出ます）"
    }

    /// 同期を入れていて、送れなかった会議がある（サーバーが形の誤りなどで断った。送り直しても通らないので待たせていない）
    private func syncFailed(signedIn: Bool) -> Bool {
        signedIn && model.settings.syncMeetingsToMinutesCloud && model.cloudSyncFailedCount > 0
    }

    /// 「自分で選ぶ」で使っている手段（「ElevenLabs Scribe v2・Codex」）
    private var ownProvidersText: String {
        let summary: String = switch model.settings.resolvedSummaryProvider {
        case .codex: "Codex"
        case .claudeCode: "Claude Code"
        case .anthropic: "Anthropic API"
        case .minutesCloud: "Minutes クラウド"
        case .none: "要約なし"
        }
        return "\(ProviderCatalog.finalShortTitle(model.settings.finalProviderId))・\(summary)"
    }

    private func usage(_ symbol: String, title: String, status: String, active: Bool, warning: Bool = false, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Label(status, systemImage: warning ? "exclamationmark.triangle.fill" : active ? "checkmark.circle.fill" : "minus.circle")
                    .font(.callout)
                    .foregroundStyle(warning ? Palette.amber : active ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }

    // MARK: 表示

    private var planText: String {
        if let accountError { return accountError }
        guard let account else { return "確かめています…" }
        return account.plan == "free" ? "無料" : "Minutes Pro"
    }

    /// 「4 時間 10 分 / 30 時間」（処理中の分も使った量に入れる）
    static func usageText(_ usage: MinutesCloudAccount.Usage) -> String {
        "\(duration(usage.secondsThisMonth + usage.secondsPending)) / \(duration(usage.secondsLimit))"
    }

    static func usageFraction(_ usage: MinutesCloudAccount.Usage) -> Double {
        guard usage.secondsLimit > 0 else { return 0 }
        return min(1, max(0, (usage.secondsThisMonth + usage.secondsPending) / usage.secondsLimit))
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded(.down))
        guard minutes >= 60 else { return "\(minutes) 分" }
        return minutes % 60 == 0 ? "\(minutes / 60) 時間" : "\(minutes / 60) 時間 \(minutes % 60) 分"
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: 操作

    private func signOut() {
        busy = true
        Task {
            await model.signOutOfMinutesCloud()
            account = nil
            accountError = nil
            busy = false
        }
    }

    private func loadAccount() async {
        account = nil
        accountError = nil
        guard model.minutesCloudEmail != nil else { return }
        do {
            account = try await model.minutesCloudAccount()
        } catch {
            accountError = describe(error)
        }
    }
}
