# Minutes

会議を録音し、話者付きの文字起こしと要約から議事録を作るアプリです。オンラインの会議は Mac で、対面の会議は iPhone と Apple Watch で録ります。

- **Mac のアプリ**（無料・オープンソース）: 録音とライブ字幕はこの Mac の中で行い、会議が終わったら、選んだサービスで文字起こしと要約を作ります。
- **iPhone と Apple Watch のアプリ**（[App Store](https://apps.apple.com/jp/app/id6839002031)）: 録音は無料です。文字起こしと議事録は、Minutes クラウド（有料の Minutes Pro）が作ります。

公開ページ: <https://minutes.tools>

[English](#english)

## できること

- **会議アプリの音と自分の声を別々に録音**: Google Meet・Microsoft Teams・Zoom などの音（相手の声）と、マイクの声（自分）を分けて録るので、誰が話したかを分けやすくなります。
- **ライブ字幕**: 録音中の字幕は、この Mac の中（macOS の音声認識）で作ります。
- **議事録**: 会議が終わると、文字起こし・要約・決定事項・アクション・未決の論点を作ります。要約やアクションには、根拠の発言へのリンクが付きます。
- **日本語と英語の会議**: 会議ごとに言語を持ちます。「自動」にしておくと、会議のあとで英語の会議かを判定し、英語で文字起こし・要約します（英語の会議の要約を日本語にすることもできます）。録音中に字幕の言語を切り替えることも、あとから会議の画面で言語を変えることもできます。
- **話者の名前**: 話者を一度選ぶと、同じ話者の発言すべてに名前が付きます。相手のマイクが拾った周りの会話（背景の声）は、話者ごとに外せます。
- **検索と書き出し**: タイトル・参加者・本文・要約を全文検索できます。会議ごとに Markdown と JSON を書き出し、好きなフォルダ（Dropbox などの同期フォルダも可）にコピーできます。
- **自動録音**: カレンダーの予定（Meet・Teams のリンク付き）の時刻に会議アプリから音がすると、録音するかを通知で確かめてから始めます（すぐに始める・自動では録音しない、も選べます）。
- **取り忘れの防止**: 予定のない通話でも、会議アプリがマイクを使い始めると、画面の上の小さな窓で録音するかを尋ねます（押すまで録音は始めません。アプリごと・全体で切れます）。
- **録音の取り込み**: ほかのアプリで録った音声ファイル（ボイスメモなど）を取り込んで、同じように議事録にできます。
- **iPhone と Apple Watch**: 対面の会議は、iPhone か Apple Watch のアプリで録音します。Minutes Pro なら、録音を止めると Minutes クラウドが議事録を作り、iPhone で読めます。同じ Minutes アカウントでログインした Mac の一覧にも入ります（[iPhone と Apple Watch のアプリ](#iphone-と-apple-watch-のアプリ)）。

## 動作環境

- Apple Silicon の Mac、macOS 26 以降
- 文字起こし（どれか 1 つ）
  - Minutes クラウド（Minutes Pro。キー不要で、要約もまとめて任せます）
  - ElevenLabs Scribe v2（おすすめ。API キーが要ります）
  - OpenAI（API キーが要ります）
  - この Mac の中（キー不要。精度は下がり、初回にモデルをダウンロードします）
- 要約（どれか 1 つ）
  - Codex（ChatGPT のログイン）
  - Claude Code（Claude のログイン）
  - Anthropic API（API キー）
  - 要約しない
- iPhone と Apple Watch のアプリ: iOS 26 以降の iPhone、watchOS 26 以降の Apple Watch（Watch はなくても使えます）

## 入れ方

[Releases](https://github.com/pictors/minutes/releases) から公証済みの DMG をダウンロードし、開いて Minutes を「アプリケーション」フォルダへドラッグします。公式の版は、新しい版が出ると知らせて、自動で更新できます（Sparkle）。ソースからビルドすることもできます（[ソースからビルドする](#ソースからビルドする)）。

初めて起動すると「初回の案内」が開きます。

1. **許可**: マイク・会議アプリの音（画面収録とシステムオーディオ録音）・カレンダー・通知。会議アプリの音の許可は、テスト音で確かめられます。
2. **会議アプリ**: 会議に使うブラウザとアプリを選び、予定の時刻の自動録音の動きを選びます。
3. **文字起こしと要約**: 使うサービスを選び、必要なら API キーを登録します（キーは Keychain に保存します）。
4. **試しの録音**: 20 秒録って、会議アプリの音・自分の声・ライブ字幕が届くかを確かめます（保存しません）。
5. **準備完了**: 参加者に録音を知らせる文面を確かめます。

あとから 設定 > 診断 の「初回の案内を開く」で、もう一度開けます。

## 会議は専用のブラウザで開く

macOS はアプリ単位で音を録ります。**ブラウザのタブ単位では分けられない**ので、会議に使うブラウザで動画や音楽を流すと、それも録音されます。会議は会議専用のブラウザで開いてください（例: 普段は Safari、会議は Chrome）。録音画面にも、録っているアプリを表示します。

## 使い方

- **メニューバー**: Minutes のアイコンからパネルを開き、録音の開始・停止、録音する予定とプライバシーの選択、今日・今週の会議時間、今日の予定、最近の会議を見られます。録音中はメニューバーに経過時間が出ます。
- **ウィンドウ**（⌘⇧M）: 左に検索とフォルダ（今日・今週・すべて・処理中・失敗・タグ）、中央に会議の一覧、右に議事録（要約 → 決定事項 → アクション → 未決 → メモ → 全文）。時刻を押すとその位置から再生します。
- **ショートカット**: 設定 > 録音 で、どのアプリからでも録音を始めたり止めたりできるショートカットを決められます。
- **後処理**: 録音を止めると、文字起こしと要約は裏で順番に進みます。その間に次の会議を録音できます。失敗した会議は、会議の画面の「後処理をやり直す」でやり直せます。要約や書き出しだけの失敗は、会議を完了にしたまま警告として残します。
- **編集**: 本文の修正、発話ごとの話者の変更、タイトル・参加者・タグ・アクションの編集ができます。編集した本文は、文字起こしをやり直しても保たれます。
- **録音の取り込み**: 音声ファイル（m4a・mp3・wav など）を会議の一覧にドロップするか、ファイル > 音声ファイルを取り込む…（⌘⇧I）で選びます。題名・開始日時・会議の言語を確かめてから取り込み、時間が重なるカレンダーの予定があれば題名と参加者を付けます。Apple Watch のボイスメモは iCloud で Mac のボイスメモに同期されるので、Mac のボイスメモから Minutes へドラッグします（iPhone と Mac で、ボイスメモの iCloud の同期をオンにしておきます。ドラッグで取り込めないときは、ボイスメモからファイルとして書き出して選びます）。音声全体を 1 本のトラックとして話者を分けるので、自分の声も番号の話者の 1 人になります。

## iPhone と Apple Watch のアプリ

[App Store](https://apps.apple.com/jp/app/id6839002031) から入れます（App Store での名前は「Minutes - 議事録」。iPhone のアプリに Apple Watch のアプリが入っています）。ソースコードは [Mobile/](Mobile/) にあります。

- **録音**: iPhone か Apple Watch で録音します。Watch は、録音・一覧・再生・削除が Watch だけでできます。iPhone のウィジェット・コントロールセンター・アクションボタン、Watch の文字盤、Siri とショートカットから、すぐに録音を始められます。
- **議事録**: 録音を止めると、Minutes クラウドが文字起こしと議事録（要約・決まったこと・やること・確かめること）を作ります。iPhone で読み、根拠の発言へ飛び、そこから音声を聞けます。題名と話者の名前を直せ、やることを済みにできます。
- **Mac とつながる**: 同じ Minutes アカウントでログインした Mac は、iPhone と Apple Watch の会議を一覧に取り込みます。Mac の設定で同期を入れると、Mac の会議の文字起こしと議事録を iPhone でも読めます（音声は送りません）。
- **iCloud で Mac に届ける**（iPhone のアプリの 1.1、Apple Watch のアプリの 1.2 から。Mac は 0.5.0 から）: iPhone のアプリでログインの画面の「アカウントなしで使う」を選ぶと（Apple Watch のアプリでは、最初の画面の「iCloud で Mac へ」を入れると）、録った音声を Minutes のサーバーへ送らず、あなたの iCloud であなたの Mac の Minutes に届けます。Mac の 設定 > 録音 で「iPhone・Apple Watch の録音を iCloud から取り込む」を入れておくと、Mac が受け取って、その Mac の手段（自分の API キー・ローカル・Codex など）で議事録にします。Minutes のアカウントも契約も要りません。議事録は Mac にでき、iPhone・Apple Watch には出ません。iPhone と Mac は、同じ Apple Account の iCloud にサインインしている必要があります。
- **音声の書き出し**（1.1 から）: 録った音声を、会議の「⋯」から共有のシート（AirDrop・ファイルに保存など）へ渡せます。無料でも使えます。
- **リンクで共有**: 議事録を、ブラウザで読めるリンクにできます。受け取った人はアカウントなしで読めます。期限を選べて、いつでも取り消せます。
- **ログイン**: Minutes アカウント（Apple でサインイン、またはメールに届くコード）。Mac では、設定 > アカウント の「サインイン…」から、同じ 2 つの方法でログインします。

## 料金

Mac のアプリは、これまでどおり無料でオープンソースです。Minutes Pro は、API キーやほかのサービスのログインを用意しなくても、Minutes クラウドが文字起こしと議事録を作るプランです。

| | 無料 | Minutes Pro |
|---|---|---|
| 料金 | 0 円 | 月額 1,980 円、または年額 19,800 円（税込み）。最初の 7 日間は無料（試用のあいだは合計 3 時間まで） |
| Mac のアプリ（録音・ライブ字幕・検索・書き出し） | ○ | ○ |
| 自分の API キーやログインでの文字起こしと要約、この Mac の中での文字起こし | ○ | ○ |
| iPhone と Apple Watch での録音・一覧・再生・削除 | ○ | ○ |
| iPhone と Apple Watch の録音を、自分の iCloud で自分の Mac に届けて、Mac で議事録にする（アカウントなし） | ○ | ○ |
| Minutes クラウドの文字起こしと議事録（iPhone・Apple Watch・Mac） | — | 1 か月に 20 時間まで |
| 閲覧用のリンクでの共有、Mac の会議を iPhone でも読む同期 | — | ○ |

- 契約は、iPhone のアプリの中で行います（App 内課金）。Mac では、同じ Minutes アカウントでログインすると使えます。
- いまは、日本の App Store だけで販売しています。
- 月 20 時間は、契約した日から 1 か月ごとに数えます。上限に達すると、次の区切りまで、Minutes クラウドの文字起こしと議事録は作れません（録音はできます。Mac は、この Mac の中の文字起こしに切り替えます）。
- 要約を作れるのは、1 つの会議につき、最初の要約を含めて 3 回までです。
- 文字起こしは ElevenLabs Scribe v2、要約は Anthropic の Claude Opus 5.5 で作ります。
- 解約と自動更新の変更は、App Store のサブスクリプションの管理からできます。くわしい条件は、[利用規約](https://minutes.tools/terms/)と[特定商取引法に基づく表記](https://minutes.tools/tokushoho/)にあります。

## 送信先と送信の条件

### Mac のアプリ

会議ごとに「クラウド OK」か「ローカルのみ」を選べます（既定は設定で決め、会議ごとに録音の前に変えられます）。

| | クラウド OK | ローカルのみ |
|---|---|---|
| 録音した音声 | 会議のあと、選んだ文字起こしのサービス（ElevenLabs / OpenAI。Minutes クラウドは Minutes のサーバー）へ送る。参加者の名前と用語も、精度を上げるために送る | 送らない（この Mac の中で文字起こし） |
| 文字起こしの本文・会議名・参加者 | 選んだ要約の手段へ送る（Codex は OpenAI、Claude Code と Anthropic API は Anthropic。Minutes クラウドは Minutes のサーバー） | 送らない（要約は作らない） |
| 書き出し・同期 | 選んだフォルダへコピーする | しない |

- ライブ字幕は、いつもこの Mac の中で作ります。
- 文字起こしのサービスのキーがなければ、この Mac の中で文字起こしします。
- 初めて使うときに、macOS の音声認識モデル（Apple から）と、話者分離のモデル（Hugging Face から）をダウンロードします。
- 音声と議事録はこの Mac に保存します（`~/Library/Application Support/Minutes/`）。音声は既定で 30 日後に削除します（書き出しが済んだ会議だけ。ローカルのみの会議の音声は残ります。日数は設定で変えられます）。文字起こしと議事録は残ります。
- API キーと Minutes アカウントのログインの印は Keychain に保存します。利用状況の送信（テレメトリ）はしません。
- 新しい版の確認のため、1 日に 1 回 GitHub から更新の情報を読みます（設定 > 情報 で止められます）。新しい版は、確かめてから入れます。
- 送った先での扱い（保存・学習への利用など）は、それぞれのサービスの規約と設定によります。

### Minutes クラウド（iPhone・Apple Watch の会議と、Mac で「Minutes クラウドに任せる」を選んだ会議）

- **送るもの**: 会議の音声、会議の名前と日時。Mac の会議では、会議の言語、参加者の名前と用語も送ります。Mac の「ローカルのみ」の会議は送りません。iPhone と Apple Watch で録った会議は、いつも Minutes クラウドへ送ります。
- **音声を置く場所と期間**: Pictors Inc. が運営する Minutes のサーバー（api.minutes.tools。Cloudflare）に置き、30 日たつと自動で消します。日本の外に保存されることがあります。
- **文字起こしと要約を頼む先**: サーバーは、文字起こしを ElevenLabs、要約を Anthropic に頼みます。どちらも海外の事業者です。送った先での扱いは、それぞれの規約によります。
- **文字起こしと議事録**: iPhone と Mac で読めるように、サーバーに保存します。音声が消えたあとも残ります。
- **Mac の会議の同期**: 設定 > アカウント の「この Mac の会議を iPhone でも読む」を入れたときだけ、その Mac の会議の文字起こしと議事録をサーバーに置きます（自分のキーで作ったものも含みます）。音声と、ローカルのみの会議は送りません。
- **閲覧用のリンク**: リンクを知っている人は、ログインせずに議事録を読めます。既定は要約だけで、全文は作るときに選んだときだけ入れます。音声は出しません。
- **消すとき**: iPhone と Apple Watch の会議は、アプリからいつでも消せます。アカウントを消すと、音声・文字起こし・議事録もサーバーから消えます。
- くわしくは[プライバシーポリシー](https://minutes.tools/privacy/)にあります。

## 録音の告知と同意

録音することを参加者に伝え、必要な同意を得るのは、Minutes を使う人の責任です。法律と、所属する組織のルールに従ってください。Mac では、参加者に知らせる文面を初回の案内で編集でき、録音画面とメニューからいつでもコピーできます。iPhone と Apple Watch では、最初の録音の前に、参加者への告知と音声の送り先を確かめます。

## 困ったとき

- **会議アプリの音が録れない**: システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で Minutes を許可してください。会議アプリが起動していても、まだ音を出していないと録音の対象に見えません。
- **自分の声が録れない**: システム設定 > プライバシーとセキュリティ > マイク で Minutes を許可し、設定 > 録音 のマイクを確かめてください。
- **自動で録音が始まらない**: カレンダーと通知の許可、設定 > 録音 の自動録音、予定に会議のリンクがあるかを確かめてください。
- **問い合わせ**: 設定 > 診断 の「診断情報を書き出す…」で書き出した JSON を、[Issue](https://github.com/pictors/minutes/issues) に添えてください。本文・音声・API キーは入らず、会議名は会議の ID に置き換わります。

## ソースからビルドする

Xcode 26 以降が要ります。

```bash
git clone https://github.com/pictors/minutes.git
cd minutes
scripts/build-app.sh --install   # Minutes.app を組み立てて /Applications に入れる
open /Applications/Minutes.app
```

マイクとシステムオーディオ録音の許可は、アプリの署名に紐づきます。ad-hoc 署名だとビルドごとに許可がリセットされるので、続けて使うなら固定の証明書で署名してください。自分の Mac で使うだけなら、Xcode の Settings > Accounts に Apple ID を登録して作る「Apple Development」証明書で足ります。`security find-identity -v -p codesigning` に出る名前を、`.env` の `CODESIGN_IDENTITY` に書きます（[.env.example](.env.example)）。

- CLI（録音・文字起こし・評価・後処理）: [docs/CLI.md](docs/CLI.md)
- 開発の手順・コマンド・構成: [AGENTS.md](AGENTS.md)
- 設計: [docs/SPEC.md](docs/SPEC.md)
- iPhone と Apple Watch のアプリ: [Mobile/](Mobile/)（Xcode のプロジェクト。ビルドの手順は AGENTS.md）
- 貢献の手順: [CONTRIBUTING.md](CONTRIBUTING.md)
- セキュリティ: [SECURITY.md](SECURITY.md)

## ライセンス

Mac・iPhone・Apple Watch のアプリと CLI は [Apache License 2.0](LICENSE)（Minutes クラウドのサーバーは公開していません）。第三者のソフトウェアとモデルの帰属表示は [NOTICE](NOTICE)（アプリでは 設定 > 情報）。名前「Minutes」とロゴの扱いは [TRADEMARKS.md](TRADEMARKS.md)。

© 2026 Pictors Inc.

---

## English

Minutes records your meetings and turns them into minutes: a transcript with speakers, a summary, decisions, and action items. Record online meetings on your Mac, and in-person meetings on iPhone and Apple Watch. The apps' UI is in Japanese.

- **Mac app** (free and open source): recording and live captions stay on your Mac. After the meeting, Minutes transcribes and summarizes with the services you choose.
- **iPhone and Apple Watch apps** ([App Store](https://apps.apple.com/jp/app/id6839002031), Japan only for now): recording is free. Transcripts and minutes are made by Minutes Cloud, with the paid Minutes Pro plan.

**Features**

- Records the meeting app's audio (Meet, Teams, Zoom, …) and your microphone as separate tracks, so speakers are easier to tell apart.
- On-device live captions (macOS speech recognition).
- After the meeting: transcript, summary, decisions, action items, and open questions, each linked to the source utterances.
- Meetings in Japanese or English. In automatic mode, Minutes detects English meetings after the meeting and transcribes and summarizes them in English (or summarizes them in Japanese, if you prefer). You can switch the caption language while recording, or change a meeting's language afterwards.
- Speaker naming, background-voice exclusion, full-text search, and Markdown/JSON export.
- Optional automatic recording for calendar meetings, with a confirmation notification by default.
- For calls without a calendar event, a small prompt asks whether to record when a meeting app starts using the microphone (nothing is recorded until you press the button).
- Import audio files recorded with other apps (for example, Voice Memos) and process them the same way: drop them on the meeting list or use the File menu (⇧⌘I).

**iPhone and Apple Watch**

- Record in-person meetings on iPhone or Apple Watch. The Watch app records, lists, plays, and deletes on its own. Start from a widget, Control Center, the Action button, a watch face, or Siri and Shortcuts.
- When you stop, Minutes Cloud writes the transcript and the minutes. Read them on your iPhone, jump to the source line, and play the audio from there.
- A Mac signed in to the same Minutes account imports these meetings. With sync turned on in the Mac's settings, the Mac's meetings (transcripts and minutes, not audio) show up on your iPhone too.
- Share minutes with a view-only link that expires and can be revoked.

**Pricing**: The Mac app stays free and open source, including transcription and summaries with your own keys or sign-ins and on-device transcription. Recording, listing, playback, and deletion on iPhone and Apple Watch are free. Minutes Pro is ¥1,980 a month or ¥19,800 a year (tax included), with the first 7 days free (up to 3 hours in total during the trial). It includes transcripts and minutes from Minutes Cloud for up to 20 hours a month on iPhone, Apple Watch, and Mac, without API keys or other sign-ins, plus view-only links and sync. Each meeting can be summarized up to 3 times, including the first summary. You subscribe inside the iPhone app (in-app purchase) and sign in to the same Minutes account on your Mac. For now, Minutes Pro is sold only on the App Store in Japan.

**Requirements**: Apple Silicon Mac with macOS 26 or later. Transcription with Minutes Cloud (Minutes Pro, no key), ElevenLabs Scribe v2 (recommended, API key), OpenAI (API key), or on-device (no key). Summaries with Minutes Cloud (together with transcription), Codex (ChatGPT sign-in), Claude Code (Claude sign-in), the Anthropic API (API key), or none. The iPhone and Apple Watch apps need iOS 26 and watchOS 26 or later.

**Privacy (Mac app)**: Each meeting is either "cloud OK" or "local only". For cloud OK meetings, the recorded audio is sent after the meeting to the transcription service you chose, and the transcript, title, and participants to the summarizer you chose. Local-only meetings never leave your Mac (on-device transcription, no summary, no export). Live captions are always on-device. Audio and minutes are stored in `~/Library/Application Support/Minutes/`; audio is deleted after 30 days by default. API keys are stored in the Keychain. Minutes sends no telemetry; it checks GitHub for updates once a day (you can turn this off in Settings > About).

**Privacy (Minutes Cloud)**: Meetings recorded on iPhone and Apple Watch, and Mac meetings you let Minutes Cloud handle, are sent to the Minutes server run by Pictors Inc. (api.minutes.tools, on Cloudflare): the audio, the title and date, and, for Mac meetings, the language, participant names, and terms. Audio is deleted automatically after 30 days and may be stored outside Japan. The server sends the audio to ElevenLabs for transcription and the transcript to Anthropic for the summary; both are companies outside Japan, and how they handle the data is governed by their own terms. Transcripts and minutes stay on the server so you can read them on your iPhone and Mac. Mac sync is off by default; when you turn it on, that Mac's transcripts and minutes (not audio, and not local-only meetings) are stored on the server. You can delete iPhone and Apple Watch meetings in the app at any time, and deleting your account deletes its audio, transcripts, and minutes from the server. See the [Privacy Policy](https://minutes.tools/privacy/) (in Japanese).

**Consent**: You are responsible for telling participants that you are recording and for obtaining any consent required by law or your organization. Minutes can copy a notice text for you.

**Install**: Download the notarized DMG from [Releases](https://github.com/pictors/minutes/releases), or build from source with Xcode 26: `scripts/build-app.sh --install`. Official builds update themselves with Sparkle. See [AGENTS.md](AGENTS.md) for development and [docs/CLI.md](docs/CLI.md) for the command-line tool.

**License**: The Mac, iPhone, and Apple Watch apps and the command-line tool are under the [Apache License 2.0](LICENSE); the Minutes Cloud server is not open source. Third-party notices are in [NOTICE](NOTICE). The name "Minutes" and the logo are covered by [TRADEMARKS.md](TRADEMARKS.md). © 2026 Pictors Inc.
