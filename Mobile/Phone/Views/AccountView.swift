import MinutesKit
import SwiftUI

/// アカウント: ログイン中のアドレス（Mac で使うアドレス）、プランと今月の量、通知、ログアウト、アカウントの削除（ガイドライン 5.1.1(v)）。
/// ログアウトとアカウントの削除は隣に並べない。削除は画面のいちばん下の別の場所に置き、押すと説明と確認の画面（AccountDeletionView）に進む。
struct AccountView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var passkeyWorking = false
    @State private var passkeyMessage: String?
    /// パスキーを作る前の確かめ直し（ログインから 1 日を過ぎたセッション）
    @State private var reauthenticating = false
    @State private var reauthenticated = false
    @State private var removingPasskey: MinutesCloudPasskey?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.isSignedIn {
                        usageCard
                        planCard
                        if model.iCloudAvailable { destinationCard }
                        emailCard
                        passkeyCard
                        NotificationSettingsCard(push: PushNotifications.shared)
                        signOutCard
                        deletionSection
                    } else {
                        // アカウントなしで使っている（録音を iCloud で Mac に届ける。SPEC §4.6）
                        withoutAccountCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Surface.page.ignoresSafeArea())
            .navigationTitle("アカウント")
            .navigationBarTitleDisplayMode(.inline)
            .transparentNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .task {
                async let refresh: Void = model.refresh()
                async let passkeys: Void = model.loadPasskeys()
                _ = await (refresh, passkeys)
            }
            // 確かめ直しのシートが閉じきってから、パスキーを作る（閉じている途中にはパスキーの画面を出さない）
            .sheet(isPresented: $reauthenticating, onDismiss: {
                if reauthenticated {
                    reauthenticated = false
                    createPasskey()
                }
            }) {
                PasskeyReauthView(onDone: { reauthenticated = true })
            }
            .confirmationDialog("このパスキーを外しますか？", isPresented: Binding(get: { removingPasskey != nil }, set: { if !$0 { removingPasskey = nil } }), titleVisibility: .visible, presenting: removingPasskey) { passkey in
                Button("外す", role: .destructive) { removePasskey(passkey) }
            } message: { _ in
                Text("外したパスキーでは、ログインできなくなります。Apple やメールのコードでは、これまでどおりログインできます。")
            }
        }
    }

    /// パスキー（iCloud キーチェーン）: 一覧・作る・外す
    private var passkeyCard: some View {
        SectionCard("パスキー", systemImage: "person.badge.key.fill", tint: Palette.violet) {
            VStack(alignment: .leading, spacing: 12) {
                if let passkeys = model.passkeys {
                    ForEach(passkeys) { passkey in
                        passkeyRow(passkey)
                    }
                    if passkeys.isEmpty {
                        Text("パスキーを作ると、次から Face ID や Touch ID だけでログインできます。パスキーは iCloud キーチェーンに入り、同じ Apple アカウントのほかの iPhone・iPad でも使えます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { createPasskey() } label: {
                        Label(passkeys.isEmpty ? "パスキーを作る" : "パスキーをもう 1 つ作る", systemImage: "plus")
                    }
                    .buttonStyle(PillButtonStyle(height: 36, leadingGlyph: false))
                    .disabled(passkeyWorking)
                    .accessibilityIdentifier("account.passkey.create")
                } else {
                    if model.passkeysUnavailable {
                        Text("パスキーを読めませんでした")
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBlock(width: 180)
                            SkeletonBlock(width: 120, height: 12)
                        }
                        .accessibilityElement()
                        .accessibilityLabel("読み込んでいます")
                    }
                }
                if let passkeyMessage {
                    Label(passkeyMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .overlay { if passkeyWorking { ProgressView() } }
        }
    }

    private func passkeyRow(_ passkey: MinutesCloudPasskey) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(passkey.name.flatMap { $0.isEmpty ? nil : $0 } ?? "パスキー")
                    .font(.body.weight(.medium))
                Text(Self.passkeyDetail(passkey))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                removingPasskey = passkey
            } label: {
                Image(systemName: "trash")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.rose)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(passkeyWorking)
            .accessibilityLabel("このパスキーを外す")
        }
    }

    static func passkeyDetail(_ passkey: MinutesCloudPasskey) -> String {
        var parts: [String] = []
        if let created = passkey.createdAt {
            parts.append(created.formatted(.dateTime.year().month(.wide).day().locale(Locale(identifier: "ja_JP"))) + "に作成")
        }
        parts.append(passkey.isSynced ? "iCloud キーチェーン" : "この端末だけ")
        return parts.joined(separator: "・")
    }

    private func createPasskey() {
        passkeyWorking = true
        passkeyMessage = nil
        Task {
            defer { passkeyWorking = false }
            do {
                try await model.createPasskey()
            } catch PasskeyFailure.needsReauthentication {
                reauthenticating = true
            } catch where PasskeyAuthorization.isCancellation(error) {
                // 閉じた
            } catch {
                passkeyMessage = PasskeyAuthorization.message(for: error)
            }
        }
    }

    private func removePasskey(_ passkey: MinutesCloudPasskey) {
        passkeyWorking = true
        passkeyMessage = nil
        Task {
            defer { passkeyWorking = false }
            do {
                try await model.deletePasskey(passkey)
            } catch {
                passkeyMessage = "外せませんでした（\(error.localizedDescription)）"
            }
        }
    }

    /// ログアウト（1 回で済む。この iPhone の録音とサーバーのものは残る）
    private var signOutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task {
                    await model.signOut()
                    dismiss()
                }
            } label: {
                row("ログアウト", systemImage: "rectangle.portrait.and.arrow.right", tint: .primary)
            }
            .buttonStyle(CardPressStyle())
            .cardBackground()
            .accessibilityIdentifier("account.signOut")
            Text("ログアウトしても、この iPhone の録音とサーバーの議事録は消えません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }

    /// アカウントの削除（ガイドライン 5.1.1(v)）: 見つけやすい場所（アカウントの画面）のまま、ログアウトから離して画面のいちばん下に置く。
    /// 押してもすぐには消さず、消えるものを並べた画面に進む
    private var deletionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("アカウントの削除")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            NavigationLink {
                AccountDeletionView(onDeleted: { dismiss() })
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "trash")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Palette.rose)
                        .frame(width: 24)
                    Text("アカウントを消す")
                        .foregroundStyle(Palette.rose)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .contentShape(.rect)
            }
            .buttonStyle(CardPressStyle())
            .cardBackground()
            .accessibilityIdentifier("account.delete")
            Text("アカウントと、サーバーの録音・文字起こし・議事録を消します。消えるものを確かめてから消せます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .padding(.top, 36)
    }

    /// 録音の送り先（ログインしているとき。SPEC §4.6）
    private var destinationCard: some View {
        SectionCard("録音の送り先", systemImage: "arrow.up.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("録音の送り先", selection: Binding(get: { model.prefersICloudWhenSignedIn }, set: { model.setSendsToICloud($0) })) {
                    Text("Minutes クラウド").tag(false)
                    Text("iCloud で Mac へ").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("「iCloud で Mac へ」は、これから録る音声を Minutes のサーバーに送らず、あなたの iCloud であなたの Mac の Minutes に届けます。議事録は Mac にできます（この iPhone には出ません）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var withoutAccountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCard("アカウントなしで使っています", systemImage: "icloud") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("録音は、あなたの iCloud であなたの Mac の Minutes に届き、Mac で議事録になります。Minutes のサーバーには送りません。")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Mac の Minutes の 設定 > 録音 で「iPhone・Apple Watch の録音を iCloud から取り込む」を入れてください。iPhone と Mac は、同じ Apple Account の iCloud にサインインしている必要があります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SectionCard("この iPhone で議事録を読む", systemImage: "sparkles") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("アカウントを作って Minutes Pro にすると、Mac がなくても議事録になり、この iPhone で読めて、リンクで共有できます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("ログイン・アカウントを作る") {
                        dismiss()
                        model.showSignIn()
                    }
                    .buttonStyle(QuietPillButtonStyle(height: 48))
                    .disabled(model.recorder.isActive)
                }
            }
        }
    }

    private var usageCard: some View {
        // App Store の契約は契約した日から 1 か月ごと、ほかは暦の月で数える（P6）
        SectionCard(model.account?.planSource == "app_store" ? "この 1 か月の録音" : "今月の録音", systemImage: "chart.bar.fill", tint: Palette.periwinkle) {
            if let account = model.account {
                let limit = max(account.usage.secondsLimit, 1)
                let used = min(1, account.usage.secondsThisMonth / limit)
                let pending = min(1 - used, account.usage.secondsPending / limit)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        DurationText(seconds: account.usage.secondsThisMonth, size: 34)
                        Text("/ \(Formatting.duration(account.usage.secondsLimit))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        InfoChip(text: account.plan == "pro" ? "Pro" : "無料", systemImage: account.plan == "pro" ? "star.fill" : nil)
                    }
                    // 1 本の棒を左から塗る（使った分の続きに処理中の分）。0 より多ければ丸 1 つ分は見せる
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        let minimum = proxy.size.height
                        ZStack(alignment: .leading) {
                            Capsule().fill(Surface.raised)
                            if pending > 0 {
                                Capsule().fill(Palette.amber).frame(width: max(minimum, width * (used + pending)))
                            }
                            if used > 0 {
                                Capsule().fill(Palette.periwinkle).frame(width: max(minimum, width * used))
                            }
                        }
                    }
                    .frame(height: 8)
                    .animation(Motion.layout, value: used)
                    if account.usage.secondsPending > 0 {
                        Text("処理中 \(Formatting.duration(account.usage.secondsPending))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    // App Store の契約は、契約した日から 1 か月ごとに戻る（P6）
                    if account.plan == "pro", account.planSource == "app_store", let end = account.usage.periodEnd {
                        Text("\(PlanView.date(end))に 0 に戻ります（契約した日から 1 か月ごと）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if account.plan != "pro" {
                        Text("無料のアカウントでは、録音を議事録にできません。録った音声は、会議の「⋯」から書き出せます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                // 読めたときと同じ高さの仮の表示（数字の行と、量の棒）
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBlock(width: 150, height: 34)
                    SkeletonBlock(height: 8)
                }
                .accessibilityElement()
                .accessibilityLabel("読み込んでいます")
            }
        }
    }

    /// プラン（P6）: 無料なら Pro にする入口、Pro なら期限・自動更新と契約の管理
    private var planCard: some View {
        NavigationLink {
            PlanView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: model.account?.plan == "pro" ? "star.fill" : "sparkles")
                    .font(.body.weight(.medium))
                    .foregroundStyle(model.account?.plan == "pro" ? Palette.amber : Palette.periwinkle)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.account?.plan == "pro" ? "プラン" : "Pro にする")
                        .foregroundStyle(.primary)
                    Text(planSubtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(CardPressStyle())
        .cardBackground()
        .accessibilityIdentifier("account.plan")
    }

    private var planSubtitle: String {
        guard let account = model.account else { return "読み込んでいます" }
        guard account.plan == "pro" else { return "文字起こしと議事録を使う・購入を復元する" }
        if account.planSource == "manual" { return "Pro（手で設定）" }
        if let end = account.planExpiresAt { return "Pro・いまの期間は\(PlanView.date(end))まで" }
        return "Pro"
    }

    private var emailCard: some View {
        SectionCard("ログイン", systemImage: "envelope.fill", tint: Palette.cyan) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.user?.email ?? "—")
                    .font(.body.weight(.medium))
                    .textSelection(.enabled)
                    .lineLimit(2)
                Text(model.user?.isApplePrivateRelay == true
                    ? "Apple の「メールを非公開」のアドレスです。Mac の Minutes では、このアドレスでログインしてください（コードは Apple が本当のアドレスへ転送します）。"
                    : "Mac の Minutes では、このアドレスでログインすると同じアカウントになります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .frame(width: 24)
            Text(title)
            Spacer()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 16)
        .frame(height: 54)
        .contentShape(.rect)
    }
}
