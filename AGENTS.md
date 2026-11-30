# Minutes — 開発メモ

このリポジトリで作業する人とコーディングエージェント（Claude Code、Codex など）向けの手順・構成・決まり。設計は `docs/SPEC.md`。迷ったらそこに戻る。

## 現在の段階

**Phase 1.5 — 公開準備**。段階と完了条件は SPEC §12。Phase 1（アプリ MVP）は 2026-09-30 に完了した。final の既定プロバイダは ElevenLabs Scribe v2、要約の既定は Codex app server。

## 環境

- macOS 26 以降（SpeechAnalyzer）、Xcode 26 以降、Swift 6（言語モード 6）。Apple Silicon。
- 依存: GRDB.swift、FluidAudio（ローカル話者分離）。それ以外は Apple フレームワークのみ。swift-argument-parser は使わず `Sources/MinutesCore/Support/ArgumentParser.swift` の最小実装を使う。
- 秘密情報: `.env`（`.gitignore` 済み、`.env.example` を参照）または環境変数。`ELEVENLABS_API_KEY` / `OPENAI_API_KEY` / `ANTHROPIC_API_KEY`。コードにもリポジトリにも入れない。アプリは 設定 > プロバイダ で Keychain に登録する。

## コマンド

```bash
swift build                                  # Core + CLI + App（debug）
swift test                                   # 単体テスト（TCC / ネットワーク / 実 API に依存しない）
swift build -c release --product minutes-cli # 60 分録音や CER 計算は release で
scripts/build-cli.sh                         # CLI の release ビルド + 署名（.env / 環境変数の CODESIGN_IDENTITY で固定 ID 署名すると TCC 許可が持続する）
scripts/build-app.sh                         # Minutes.app を組み立てて署名 → open .build/Minutes.app
scripts/build-app.sh --install               # 組み立てて /Applications/Minutes.app へ移す（Minutes の起動中は中止。API キーは Keychain から読む）
PROVISIONING_PROFILE=<開発用のプロファイル> scripts/build-app.sh   # iCloud からの取り込み（SPEC §4.6）を入れて組み立てる（.env にも書ける。配布用は DEVELOPER_ID_PROFILE。なければ iCloud を入れず、設定の項目も出ない）
(cd Mobile && xcodebuild -project Minutes.xcodeproj -scheme Minutes -destination 'generic/platform=iOS Simulator' -derivedDataPath ../.build/xcode build)   # iPhone と Watch のアプリをシミュレータ向けに（署名は「Sign to Run Locally」。CODE_SIGNING_ALLOWED=NO にすると裏の送信が動かない）
(cd Mobile && TEST_RUNNER_MINUTES_CLOUD_BASE_URL=<手元のサーバー> TEST_RUNNER_MINUTES_CLOUD_TOKEN=<印> xcodebuild -project Minutes.xcodeproj -scheme Minutes -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath ../.build/xcode test -only-testing:MinutesTests)   # App 内課金を StoreKit Testing in Xcode で通す（買う・返金・復元。無料の利用者で、Xcode の署名を受ける手元のサーバーが要る。なければ飛ばす）
swift scripts/build-mobile-brand.swift       # iPhone と Watch のアイコン・起動画面の素材を、ロゴの輪郭から描き直す（Mobile/*/Assets.xcassets）
python3 scripts/check-public.py              # 禁止語の検査（個人環境・実会議の情報・秘密情報）。--all-history で全履歴とコミットメッセージ
(cd site && npm ci && npm run build)        # 公開ページの CSS（Tailwind CSS）を site/assets/site.css に作る。直しながら見るときは npm run dev
python3 -m http.server 8787 --directory site   # 公開ページを手元で見る（外部のフォント・解析は読み込まない。画面の写真は架空の会議で撮る）
python3 scripts/site-en.py                   # 日本語のページ（site/index.html）から英語のページを作り直す。日本語の文を変えたら先にスクリプトの対応する行を直す
scripts/release.sh                           # 配布用の DMG と appcast.xml: Developer ID で署名 → アプリを公証・添付 → DMG を署名・公証・添付 → Sparkle の EdDSA 署名（.env の DEVELOPER_ID_IDENTITY と NOTARY_PROFILE。版は Info.plist）
scripts/release.sh --dry-run                 # 公証せず、組み立てと DMG の形だけを確かめる（CODESIGN_IDENTITY か ad-hoc で署名）
.build/release/minutes-cli bench --seconds 120   # 録音中の書き出し処理の CPU を合成音声で測る（デバイス・許可は不要）
python3 scripts/cpu-breakdown.py ~/Library/Application\ Support/Minutes/audio/<会議 id>   # 録音中の CPU を画面の状態・スレッドごとに集計（G7）
```

App のデータ: `~/Library/Application Support/Minutes/`（`minutes.sqlite`、`settings.json`、`audio/<meeting id>/`、`export/`、`voices/`）。API キーは Keychain（設定画面）か `.env`。

CLI の実行例（release ビルド後、バイナリは `.build/release/minutes-cli`）:

```bash
# 録音（Ctrl-C で停止）。録音対象は `processes`、マイクは `devices` で確認できる
.build/release/minutes-cli processes --app com.google.Chrome
.build/release/minutes-cli devices                       # マイク入力デバイスの uid（record --mic-device <uid>）
.build/release/minutes-cli record --app com.google.Chrome --out recordings/2026-09-16_weekly
.build/release/minutes-cli record --app com.google.Chrome --duration 3600 --out recordings/soak   # 60 分 dropout 検証

# ライブ字幕（遅延計測）
.build/release/minutes-cli assets --install
.build/release/minutes-cli live --app com.google.Chrome --out recordings/live-test
.build/release/minutes-cli live --file fixtures/sample_meeting/system_16k.wav   # 録音なしで live 経路を評価（--fast で最速）

# final 文字起こしと評価
.build/release/minutes-cli transcribe recordings/2026-09-16_weekly --provider elevenlabs
.build/release/minutes-cli transcribe recordings/2026-09-16_weekly --provider openai
.build/release/minutes-cli transcribe recordings/2026-09-16_weekly --provider local
.build/release/minutes-cli eval recordings/2026-09-16_weekly/transcript.elevenlabs.json reference.txt --json

# アプリと同じ後処理パイプラインを録音フォルダに掛ける（--db で別 DB も可）
.build/release/minutes-cli process recordings/2026-09-16_weekly --provider elevenlabs --title "週次定例"
.build/release/minutes-cli process recordings/2026-09-16_weekly --summary-only   # 保存済み本文から要約だけやり直す（編集・根拠 ID を保持）
.build/release/minutes-cli process recordings/2026-09-16_weekly --summary-provider claude-code   # 要約の手段: codex（既定）/ claude-code / anthropic / minutes-cloud / none
.build/release/minutes-cli account login --email you@example.com      # Minutes クラウド（SPEC §5.6）のログイン。--provider minutes と --summary-provider minutes-cloud で使う
.build/release/minutes-cli pull --db <試し用の DB> --audio-root <フォルダ> --export-dir <フォルダ>   # iPhone・Watch で録った会議をサーバーから取り込む（SPEC §4.5）。--db を省くとアプリの DB に入るので、試すときは必ず付ける
<プロファイルを入れて署名したバンドル>/Contents/MacOS/minutes-cli icloud pull --db <試し用の DB> --audio-root <フォルダ>   # iPhone・Watch の録音を iCloud から取り込む（SPEC §4.6）。iCloud の entitlements がある実行ファイルでだけ働く（ふつうの minutes-cli は断る）。`icloud put <音声>` で、端末と同じ型の録音を置ける
.build/release/minutes-cli sync --db <試し用の DB> --export-dir <フォルダ>   # この Mac の会議を Minutes クラウドへ同期する（SPEC §5.6、iPhone で読める）。--db を省くとアプリの会議をすべて送るので、試すときは必ず --db と手元のサーバー（MINUTES_CLOUD_BASE_URL・MINUTES_CLOUD_TOKEN）を付ける
.build/release/minutes-cli actions <会議の ID> --db <試し用の DB> [--done <やることの ID>] --sync   # やることの済みを見る・付ける・iPhone と合わせる（SPEC §5.6）。試すときは --db と手元のサーバーを付ける

# 既存の録音（ほかのサービスで録ったものなど）から評価区間を切り出して 3 プロバイダを比較する
.build/release/minutes-cli cut recordings/external/meeting.m4a recordings/external/cut/system_16k.wav --start 10:00 --duration 600
python3 scripts/reference-from-transcript.py recordings/external/meeting.transcript.json --start 10:00 --end 20:00 --out recordings/external/cut/reference.txt
for p in elevenlabs openai local; do .build/release/minutes-cli transcribe recordings/external/cut --provider $p --num-speakers 3; done
for p in elevenlabs openai local; do .build/release/minutes-cli eval recordings/external/cut/transcript.$p.json recordings/external/cut/reference.txt --strip-speaker-prefix --json; done
for p in elevenlabs openai local; do python3 scripts/speaker-agreement.py recordings/external/cut/transcript.$p.json recordings/external/cut/reference.speakers.json; done

# TTS fixture（実会議を使わない動作確認）
python3 scripts/make-fixtures.py
.build/release/minutes-cli transcribe fixtures/sample_meeting --provider local --num-speakers 2
.build/release/minutes-cli eval fixtures/sample_meeting/transcript.local.json fixtures/sample_meeting/reference.txt --strip-speaker-prefix
```

`eval --track system|mic` は参照テキストが全会話の場合は意味を持たない（トラック別の参照が必要）。比較は `--track all` で行う。

## レイアウト

```
Sources/MinutesKit/          機種に依らない型・JSON・ログ・Minutes クラウドのサーバーとのやり取り（依存なし。macOS・iOS・watchOS。MinutesCore が @_exported で含める）。iCloud に置く録音の型と書く側は Cloud/ICloudRecording（`ICloudSchema`・`ICloudRecordingWriter`。SPEC §4.6。本番の型は足すだけで消せない）。要約の文と担当の中の話者の見せ方は Summarize/SummarySpeakerText（Mac・iPhone で共有。サーバー（非公開）の共有のページと同じ決まりで、例の表 Tests/MinutesCoreTests/Fixtures/summary-speaker-text-cases.json をサーバーのテストにも写す。変えるときは両方をそろえる）。要約が付ける題名の整え方は Summarize/SummaryTitle（題名を付けずに録った会議、SPEC §8.1。サーバーの iPhone・Watch の会議の題名付けと同じ決まりで、例の表 Tests/MinutesCoreTests/Fixtures/summary-title-cases.json をサーバーのテストにも写す）
Sources/MinutesCore/         UI 非依存のロジック（CLI と App の両方から使う）
  Audio/                     ProcessTap, MicCapture（入力デバイス指定・一覧）, TrackPipeline（整合・欠落補完・AAC/WAV）, RecordingSession, AudioProcessList, AudioImport（外部の録音の取り込み、SPEC §4.4）
  Transcription/             BatchTranscriber 実装（ElevenLabs / OpenAI / Local）, SpeechAnalyzer ラッパ（録音中の言語の切り替え）, MeetingLanguage（会議の言語と自動判定）, TrackMerger, TranscriptDocument
  Eval/                      CER
  Support/                   ArgumentParser, DotEnv, Multipart, HostClock, JSON, Log, AppSettings, Diagnostics（診断情報の書き出し）
  Store/                     GRDB レコード・スキーマ・Store・音声保持、サーバーからの取り込みの記録（CloudImport）、やることの済みの送る列と読んだところ（CloudActionChecks）、取り込んだ会議を直した題名・話者の名前の送る列と当て方（CloudMeetingEdits）
  Session/                   SessionStateMachine、MeetingSessionController、VoiceSampleExtractor、CallPromptPolicy（予定のない通話を見つけて尋ねる決まり、SPEC §6.2）
  Pipeline/                  PostProcessPipeline（8 ステップ、pipeline_runs で再開）、PostProcessingQueue
  Library/                   MeetingDetailModel（会議詳細のデータ・操作。DB を監視して画面へ反映）、BackgroundVoices（背景の声の音量・候補・除外）、CloudMeetingImport（iPhone・Watch の会議をサーバーから取り込む、SPEC §4.5）、CloudActionSync（やることの済みを iPhone・ほかの Mac と合わせる、SPEC §5.6）、CloudEditSync（題名・話者の名前を iPhone・ほかの Mac と合わせる、SPEC §5.6）、ICloudMeetingImport と CloudKitRecordingSource（iPhone・Watch の録音を利用者の iCloud から取り込む、SPEC §4.6。CloudKit は `ICloudAvailability.isEntitled` のときだけ触る。entitlements のない実行ファイルは CKContainer を作った時点で落ちる）
  Summarize/                 MinutesSummary、CodexSummarizer、ClaudeCodeSummarizer（claude -p）、ClaudeSummarizer（API）、Resources/Prompts/summarize_ja.md
  Export/                    MeetingExporter、ExportManifest、SyncTarget（LocalDirectory）
Sources/minutes-cli/         評価・検証用の CLI（Info.plist をリンカで埋め込む）
Mobile/                      iPhone と Watch のアプリ（製品版、SPEC §5.7）。Minutes.xcodeproj（フォルダと同期するグループ。ファイルを足してもプロジェクトを直さなくてよい）
  Brand/                     ロゴの輪郭（BrandGeometry: BrandLogo・BrandShape）。iPhone・Watch のアプリとウィジェットの拡張で共有する（Palette に頼らない）。scripts/build-mobile-brand.swift もここを読む
  Shared/                    iPhone と Watch で共通: 見た目の決まり（DesignSystem: Palette・Surface・Motion・BigTimerText・PillButtonStyle・SectionCard。Mac の DesignSystem と同じ言葉。system の赤・橙を直接使わない）、録音（MeetingRecorder・AudioCapture）、送信（UploadEngine、裏の URLSession）、iCloud で Mac に届ける送信（ICloudUploader と ICloudMode。SPEC §4.6。iCloud の entitlements を入れたビルドでだけ働く）、端末の録音（RecordingStore）、ログインの印（TokenStore）
  Phone/                     iPhone のアプリ（PhoneModel、Views/。入口からの「録音を始める」は Views/QuickRecordHandler、Siri とショートカットの言い方は MinutesPhoneShortcuts。アカウントの削除（ガイドライン 5.1.1(v)）は Views/AccountDeletionView で、打ち込む文字の照らし合わせは MinutesKit の MinutesCloudDeletionConfirmation。パスキーは PasskeyAuthorization（ASAuthorization と ASCredentialUpdater）・Views/PasskeyReauthView（確かめ直し）・Views/PasskeyOfferView（ログインの直後に 1 度だけ勧める）で、WebAuthn の JSON と Cookie の持ち回りは MinutesKit の MinutesCloudPasskey。処理が終わったときの通知（APNs の登録・押した通知で会議を開く）は PushNotifications と Views/NotificationViews。音声の書き出し（無料でも使える。走をつないで M4A に詰め直し、共有のシートへ渡す）は AudioExport）
  Phone/Billing/             App 内課金（StoreKit 2）: 商品 ID と規約の URL（BillingCatalog。仮）、購入・復元・取引の受け渡し（BillingStore）。画面は Views/PlanView（月額・年額の切り替えとカード 1 枚）と、購入のあとの演出の Views/ProCelebrationView（紙吹雪と「Pro になりました」のカード）
  PhoneTests/                iPhone のアプリに載せて走るテスト（MinutesTests）。StoreKit Testing in Xcode の試しの商品（Minutes.storekit）と、買う・返金・復元のテスト
  PhoneIntents/              iPhone のアプリと拡張で共通: 録音を始める App Intent（StartRecordingIntent）と、入口からアプリへ求めを渡す口（QuickRecord）、録音中の Live Activity の中身（RecordingActivityAttributes。出し入れはアプリの Phone/RecordingActivityController）。WatchIntents と同じ名前・同じ形（入るターゲットが別）
  PhoneWidgets/              iPhone の拡張（MinutesWidgets）: ホーム画面・ロック画面のウィジェットとコントロール（状態を持たない）、録音中の Live Activity の表示（RecordingLiveActivity）。Shared は入れない
  Watch/                     Watch のアプリ（WatchModel、WatchViews。ログインは iPhone から LoginRelay で受け取る。Siri とショートカットの言い方は MinutesWatchShortcuts）
  WatchIntents/              Watch のアプリと拡張で共通: 録音を始める App Intent（StartRecordingIntent）と、入口からアプリへ求めを渡す口（QuickRecord）
  WatchWidgets/              Watch の拡張（MinutesWatchWidgets）: 文字盤のコンプリケーションとコントロールセンターのコントロール。状態を持たない。Shared は入れない
  Support/                   設定（Base.xcconfig）、Info.plist、entitlements。署名のチーム ID は Signing.xcconfig（git に入れない。.example を写す）
Sources/MinutesApp/          SwiftUI アプリ（AppModel、OnboardingModel・SetupChecks（初回の案内）、CalendarService、MeetingDetector、GlobalHotKey、Views/）。Info.plist と entitlements は build-app.sh が使う
Tests/MinutesCoreTests/      単体テスト（golden JSON は Fixtures/）
fixtures/                    TTS 生成の模擬会議（実会議の音声は入れない）
scripts/                     ビルド・署名、配布（release.sh）、評価、禁止語の検査（check-public.py）
docs/                        SPEC.md、CLI.md
site/                        公開ページ（minutes.tools、日本語と英語。CSS は Tailwind CSS（src/site.css → assets/site.css）。.github/workflows/pages.yml が CSS を作って GitHub Pages に出す）
```

## ルール

- 外部 API のシグネチャは実装前に公式ドキュメント / SDK の swiftinterface で確認する（確認済みの内容は各ファイル冒頭のコメントに記す）。
- 識別子・ファイル名は英語、コメント・文書・コミットメッセージは日本語でよい。
- ログに API キー・音声・本文を出さない（本文は `Log.preview` で先頭 40 文字まで）。
- 実会議の音声・会議名・参加者名・発言を、コード・テスト・文書・コミットメッセージに入れない。テストの会議と人名は架空のものにする。コミットやプッシュの前に `python3 scripts/check-public.py` を通す（語の一覧はリポジトリの外、`~/.config/minutes/private-terms.txt`。会議名などは Minutes の DB から読む）。
- コミットメッセージに AI の関与を示す表記を入れない。
- 性能のために UI の動きを削らない。止まらないアニメーションは、同じ見た目のまま AppKit / Core Animation で描く（`AnimatedSymbol`・`LevelMeter`・`RollingTimerView`）。SwiftUI の状態は表示が変わるときだけ替える（`LevelFeed`）。

## 実行時の注意

- iPhone の「iCloud で Mac に届ける」（SPEC §4.6・§5.7）: シミュレータは本物の iCloud を使わない。開発のビルドは `SIMCTL_CHILD_MINUTES_ICLOUD_FAKE_DIR=<フォルダ>` を付けると、iCloud の代わりにそのフォルダへ書き（`<client_id>/recording.json` と区切り）、ログインの画面に「アカウントなしで使う」が出る。受け取りの印は、`recording.json` に `receivedAt`・`purgeAfter` を書いてアプリを開き直すと出る。Watch のシミュレータは、`xcrun simctl spawn <端末> defaults write jp.pictors.minutes.watchkitapp recordingDestinationICloud -bool YES` で送り先を iCloud にしてから、同じ環境変数と `MINUTES_AUTORECORD_SECONDS` で起動する。iPhone のアプリは `Support/Phone.entitlements` に iCloud があり、`Support/Base.xcconfig` の `MINUTES_ICLOUD = YES` で出る（Watch のアプリは `Support/Watch.entitlements` と `MINUTES_ICLOUD_WATCH = YES`。1.2 から）。Xcode から入れた開発のビルドは CloudKit の開発環境を見るので、Developer ID の Mac の版（本番環境だけ）とは出会わない。iPhone と Mac を合わせて試すときは、TestFlight の版か、entitlements の `com.apple.developer.icloud-container-environment` を `Production` にした署名を使う。`MINUTES_FIXTURE_AUDIO` が「/」で始まらないときは、アプリの Documents の中のファイルを読む（実機では devicectl でコンテナに写す）。
- iPhone と Watch のアプリ（Mobile/）: シミュレータでは録音にマイクを使わず、本番（api.minutes.tools）にも送らない（シミュレータのマイクは Mac のマイク）。開発のビルドは `xcrun simctl launch` の前に `SIMCTL_CHILD_MINUTES_CLOUD_BASE_URL`・`SIMCTL_CHILD_MINUTES_CLOUD_TOKEN`（手元のサーバー）と `SIMCTL_CHILD_MINUTES_FIXTURE_AUDIO=<fixtures/sample_meeting/system_16k.wav の絶対パス>`・`SIMCTL_CHILD_MINUTES_FIXTURE_SPEED`（録音の代わりに書く架空の会議）を付ける。Watch のシミュレータは外から画面を押せないので、`SIMCTL_CHILD_MINUTES_AUTORECORD_SECONDS=<秒>` で起動してすぐ録音し、その秒数で止める（DEBUG だけ）。文字盤・コントロールセンター・Siri からの「録音を始める」（SPEC §5.7）は、`SIMCTL_CHILD_MINUTES_QUICK_RECORD=1` で起動時に、`xcrun simctl spawn <端末> notifyutil -p jp.pictors.minutes.debug.quick-record` で動いているアプリに、同じ求めを立てて確かめる（DEBUG だけ。コンプリケーションとコントロールを押すところはシミュレータでは確かめられない）。実機に入れるには Signing.xcconfig にチーム ID を書く（初めての実機のビルドで、Xcode が Apple Developer に App ID と開発用のプロファイルを作る）。
- iPhone の「録音を始める」（SPEC §5.7）をシミュレータで試すとき: xcodebuild はシミュレータ向けを DEVELOPMENT_TEAM があっても Sign to Run Locally（チーム ID なし）で署名し、そのアプリでは Spotlight のショートカットが linkd に断られる（「ショートカットが見つかりません」）。Spotlight のショートカットを試すときは、チームの Apple Development 証明書で `.appex` と `.app` を署名し直して（entitlements は空）から入れる（ホーム画面のウィジェットは、署名し直さなくても動く）。ウィジェット・コントロールからの冷えた起動には `SIMCTL_CHILD_` が渡らないので、`xcrun simctl spawn <端末> launchctl setenv` で渡す（先に MINUTES_CLOUD_BASE_URL、あとで MINUTES_CLOUD_TOKEN。外すときは印から）。アクションボタンは 設定 > アクションボタン > コントロール で割り当て、XCUITest の `XCUIDevice.shared.press(.action)` で押せる。
- iPhone の処理が終わったときの通知（SPEC §5.7）: サーバー（minutes-server）が APNs で送り、アプリは `PushNotifications` で許可・登録・押した通知を扱う。シミュレータは APNs につながらずトークンが届かないことがあるので、開発のビルド（DEBUG）だけ `SIMCTL_CHILD_MINUTES_PUSH_TEST_TOKEN=<16 進>` の偽のトークンでサーバーへの登録を確かめる（手元のサーバーの E2E_SERVE は偽の APNs を持ち、届いたものを `<ファイル>.pushes` に書く）。届いた通知は `xcrun simctl push <端末> jp.pictors.minutes <payload.json>` で確かめる（シミュレータは通知の出るのが 10 秒ほど遅れる。中身はサーバーと同じ形: `{"aps":{"alert":{"title":…,"body":…}},"minutes":{"event":"done","recording_id":…,"client_id":<一覧の会議の ID>}}`）。`Support/Phone.entitlements` の aps-environment は、App ID に Push Notifications がないと実機向けの署名が通らない（シミュレータ向けは通る）。App Store に出すときは、Xcode が production に替える。
- iPhone の App 内課金（SPEC §5.7）: 商品 ID（Minutes Pro の月額・年額）と利用規約・プライバシーポリシーの URL（仮）は `Mobile/Phone/Billing/BillingCatalog.swift`、手元の試しの商品は `Mobile/PhoneTests/Minutes.storekit`（テストの束にだけ入る）。StoreKit Testing in Xcode（storekitd）は get-task-allow のある（開発で入れた）アプリだけを相手にし、ないアプリには「is not installed for development」と答えて試しの商品を出さない。xcodebuild のシミュレータ向けの署名は get-task-allow を付けないので、iPhone のアプリの Debug のシミュレータ向けは `Support/Phone-Simulator.entitlements` を使う。テスト（`Mobile/PhoneTests/StoreKitPurchaseTests.swift`）は SKTestSession で試しの商品を読み、アプリの BillingStore で買う・返金（`Transaction.updates`）・復元をして、手元のサーバーの有料かどうかが変わるのを確かめる。テストのあとは、ふつうの起動（`simctl launch`）でもプランの画面に試しの商品が出て、ボタンで買える（確かめの画面は出ない）。手元のサーバーは無料の利用者で開き、Xcode の署名の証明書（取引の x5c にある 1 つ。指紋はテストのログの `[storekit]` に出る）を受ける設定にする。Xcode の Run で試すときは、スキームの Run > Options > StoreKit Configuration で `Minutes.storekit` を選ぶ（共有のスキームには入れていない。入れると、Xcode から実機に入れた開発のビルドも試しの商品になる）。
- iPhone のパスキー（SPEC §5.7）: RP ID は minutes.tools で、アプリの関連ドメインは `webcredentials:minutes.tools`（`Support/Phone.entitlements` と `Phone-Simulator.entitlements` の両方）。`site/.well-known/apple-app-site-association` がアプリ（チーム ID つきの App ID）を挙げ、公開ページのワークフローは `include-hidden-files` で「.」のフォルダも出す（外すと `.well-known` が消え、パスキーが使えなくなる）。端末は Apple の CDN（`https://app-site-association.cdn-apple.com/a/v1/minutes.tools`）から読む。CDN は取れなかったことを 1 時間覚えるので、AASA を変えたら CDN が新しい中身を返すのを確かめてから試す。シミュレータで試すときは、Signing.xcconfig にチーム ID を入れてビルドする（シミュレータの entitlements の `application-identifier` にチーム ID が入らないと、関連ドメインが合わない）。Face ID は `xcrun simctl spawn <端末> notifyutil -s com.apple.BiometricKit.enrollmentChanged 1` と `-p com.apple.BiometricKit.enrollmentChanged` で登録し、確かめの画面で `notifyutil -p com.apple.BiometricKit_Sim.pearl.match`（と `fingerTouch.match`）を送る。ログインから 1 日を過ぎたセッションを試すには、手元のサーバーの DB で `sessions.created_at` を 2 日前にする。シミュレータの AuthenticationServicesAgent は保存したアカウントの一覧を覚えていて、そのあとに作ったパスキーへの ASCredentialUpdater の知らせが「0 件一致」になることがある（アプリの誤りではない）。端末の一覧から消えるかを確かめるときは、`xcrun simctl spawn <端末> launchctl list` で見たその端末の AuthenticationServicesAgent の pid を止めてから試す。「パスキーでログイン」と確かめ直しは `preferImmediatelyAvailableCredentials` で、この端末にパスキーがないときは画面を出さない（ほかの端末の QR を出さない。あるときのシートには iOS の「Sign In with Other Device」が残る）。端末にパスキーがないと、iOS は画面を出さずにすぐ canceled（理由「No credentials available for login.」）を返し、利用者が閉じたときと同じ code なので、理由の文言か 1 秒未満かで見分ける（画面を出す場所はどちらでも聞いてくるので、目印にならない）。アプリを入れ直した直後は関連ドメインの確かめが済んでおらず「Unable to verify webcredentials association」になるので、数秒おいて試す。

- TCC: `record` / `live` はマイクと「システムオーディオ録音」の許可が必要。ターミナルから起動した場合、許可はターミナルアプリ（責任プロセス）に紐づく。ad-hoc 署名のバイナリはビルドごとに許可がリセットされるので、継続利用は `CODESIGN_IDENTITY`（`.env` か環境変数。Apple Development 証明書で可）を設定した `scripts/build-cli.sh` / `scripts/build-app.sh` で。無効な ID はビルド前に止まる（`scripts/codesign-identity.sh`）。
- Process Tap は「タブ単位」の切り出しができない。会議は専用ブラウザで開く運用（初回の案内と README）。
- SpeechAnalyzer の日本語モデルと FluidAudio のモデルは初回にダウンロードされる（`assets --install`、`transcribe --provider local` の初回、アプリの初回の案内）。
- 最初の起動では初回の案内（`OnboardingView`）が開き、終えるまで自動録音を準備しない。会議がすでにある環境では出さない。設定 > 診断 から開き直せる。
- 起動の窓は `AppDelegate`（`MinutesApp.swift`）が起動の Apple イベントで決める（`LaunchKind`: ログイン項目ならメニューバーだけ、SPEC §10.1）。窓を開く操作は `AppModel.present` を通す（Dock を持たせてから開き、前に出す）。macOS 14 からのアクティベーションは協調的で、Finder・Dock・Spotlight から起動した直後のメニューバー常駐アプリは `NSApp.activate()` を断られる（macOS 26.5 で確認）ので、アクティブでないときだけ `activate(ignoringOtherApps:)` を使う。
- 会議の言語（日本語・英語、SPEC §5.5）: 会議ごとに `meetings.language` を持ち、ライブ字幕・確定の文字起こし・要約・書き出しが従う。自動は日本語のライブ字幕で始め、後処理の文字起こしの前に字幕の文字の種類で判定する（`MeetingLanguageDetector`）。録音中の切り替えは `LiveLocaleControl` で認識器を開き直す。日本語は後処理の指紋と要約の入力に値を足さない（足すと既存の会議がすべて文字起こしし直しになる）。英語のライブ字幕のモデルは初めて英語を選んだときにダウンロードする。
- Minutes クラウド（以前の名前は「Minutes（キーなし）」）は、0.4.0 から誰にでも出す（設定の「アカウント」のタブ、設定 > プロバイダ と初回の案内の「Minutes クラウドに任せる」、SPEC §5.6）。Minutes Pro は iPhone のアプリの App 内課金だけなので、Mac の画面では「iPhone のアプリで始めます」と案内する。「iPhone・Watch の会議を取り込む」のメニュー（SPEC §4.5）は、ログインしているときだけ出る。
- 録音中の終了（SPEC §6.4）: 終了の求めはすべて `AppDelegate.applicationShouldTerminate` から `AppModel.terminationReply` を通る。録音中は確認を出し、ログアウト・システム終了は確かめずに止めて保存する。更新の再起動は、録音・後処理が終わるまで `UpdateController` が遅らせる（`RelaunchGate`）。会議が始まったかの印は、録音のフォルダの `recording-phase.json`。起動時の復旧（`Store.recoverInterruptedMeetings`）がこの印を見て、録音準備だけなら行と音声を消し、会議なら後処理を依頼する。
- 予定のない通話の確認（SPEC §6.2）: `AppModel.checkCallPrompt` が 3 秒ごとに `AudioProcessList.micTargets`（対象アプリのマイクの使用。許可は要らない）を読み、`CallPromptPolicy` が尋ねるかを決め、`Views/CallPromptPanel.swift` の窓（前面もキーを奪わない NSPanel）を出す。録音は始めない。窓のボタンは `startRecording`（手動の開始）を呼ぶ。決まりを変えるときは `CallPromptPolicyTests` を直す。
- 自動の録音準備（SPEC §6.4）: `MeetingSessionController.arm` はマイクの許可を尋ねない。許可がなければ行を作らずに `ArmPermissionError` で終え、`AppModel.checkArmCondition` は予定回を使わずに通知で知らせる（許可を尋ねるのは手動の開始と初回の案内）。偽の録音で、マイクを録る設定のまま録音準備を試すテストは `micAuthorization` を差し込む（既定は実際の TCC を読む）。
- 自動更新は Sparkle（`Updates.swift`）。配布用のビルド（`build-app.sh --dist`）だけが SUFeedURL を持ち、開発用のビルドと `swift run` では動かさない。Sparkle.framework は XPC サービスを外して内側から署名する。更新の DMG は EdDSA で署名する（鍵はキーチェーンのアカウント `jp.pictors.minutes`。公開鍵は Info.plist の SUPublicEDKey）。版を上げるときは Info.plist の CFBundleShortVersionString と CFBundleVersion（数字、毎回増やす）を直す。

## 要約（Codex / Claude Code / Anthropic）

- 要約の既定は Codex app server。`codex login` と設定の「接続を確認」を使う。Claude Code（`claude -p`、Claude Code のログイン）と Anthropic API（キー）も選べる。「要約しない」なら文字起こしまで。
- GUI 起動時も実行ファイルを探せるよう、デスクトップアプリ同梱 CLI / PATH / ~/.local/bin / Homebrew を確認する。設定の実行ファイルはポップアップ（自動検出 / 見つかった CLI（版つき）/ その他…）で選ぶ（`ExecutablePickerRow`。候補は `SummaryCLI.candidates()` で自動検出と同じ順）。
- モデルは設定のピッカーで選ぶ。Codex は app-server の `model/list`（非表示を除く）、Claude Code は接続確認で `claude -p --input-format stream-json` に制御要求（`initialize` の `models`、`get_context_usage` の `model`）だけを送って読む（推論・送信なし）。未選択はそれぞれの CLI の設定に従う。
- 要約・書き出しの失敗は会議を failed にせず警告（`PipelineOutcome.warnings`）として残す。録音準備（armed）中の音声は、mic・system とも `meetings.recording_started_at` と `started_at` の差で送信前に切り落とす（会議の開始は、開始のボタン・確認の承認ならその時刻、音声の検知なら検知した監視区間の始まりの 1 秒前）。開始より前に終わったライブ字幕は開始の時点で消す。
- 通常の `swift test` は実 API を呼ばない。次の任意テストは架空の会議だけを送る（一覧の読み取りは送信なし）:
  - `MINUTES_CODEX_LIVE=1 swift test --filter CodexSummarizerTests.liveSmoke`（`MINUTES_CODEX_MODEL=<id>`）
  - `MINUTES_CLAUDE_CODE_LIVE=1 swift test --filter ClaudeCodeSummarizerTests.liveSmoke`（`MINUTES_CLAUDE_CODE_MODEL=<alias>`）
  - `MINUTES_CLAUDE_CODE_LIVE=1 swift test --filter ClaudeCodeSummarizerTests.liveModels`
- CLI の品質検証は `python3 scripts/test-transcribe-validation.py .build/debug/minutes-cli`。
- `MINUTES_SPEECH_LIVE=1 swift test --filter LiveLocaleRestartTests` は、実際の SpeechAnalyzer で録音中の言語の切り替え（認識器の開き直し）を確かめる任意テスト（fixtures/sample_meeting の音声を使う。送信なし、新しいモデルも落とさない）。
