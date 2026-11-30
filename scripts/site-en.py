#!/usr/bin/env python3
# 公開ページの英語版（site/en/index.html）を、日本語版（site/index.html）から作る。
# 使い方: python3 scripts/site-en.py
#   日本語版を直したらこれを実行する。下の置き換え（日本語 → 英語）はどれも回数を確かめるので、
#   日本語版の文を変えると止まる。そのときは対応する行を直す。
#   アプリの画面に似せた飾り（aria-hidden）はアプリと同じ日本語のまま残す。
import os, re, sys

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
src = open("site/index.html", encoding="utf-8").read()
s = src

def rep(a, b, count=1):
    global s
    n = s.count(a)
    if n != count:
        sys.exit(f"一致の数が違う（{n} != {count}）: {a[:90]!r}")
    s = s.replace(a, b)

# 頭
rep('<html lang="ja" class="no-js">', '<html lang="en" class="no-js">')
rep('<title>Minutes — Mac・iPhone・Apple Watch の議事録アプリ</title>', '<title>Minutes — Meeting minutes for Mac, iPhone, and Apple Watch</title>')
rep('content="会議を録音して、話者付きの文字起こし・要約・決定事項・アクションまでまとめる議事録アプリ。オンラインの会議は Mac で、対面の会議は iPhone と Apple Watch で。Mac のアプリは無料・オープンソース。"',
    'content="Minutes records your meetings and writes the minutes: a transcript with speakers, a summary, decisions, and action items. Online meetings on your Mac, in-person meetings on iPhone and Apple Watch. The Mac app is free and open source."')
rep('content="Minutes — 会議は、話すことに集中しよう。"', 'content="Minutes — Focus on the conversation."')
rep('content="Mac・iPhone・Apple Watch で会議を録音し、話者付きの文字起こしと要約から議事録を作るアプリ。Mac のアプリは無料・オープンソース。"',
    'content="Record meetings on Mac, iPhone, and Apple Watch, and get the minutes from a transcript with speakers and a summary. The Mac app is free and open source."')
rep('<meta property="og:url" content="https://minutes.tools/">', '<meta property="og:url" content="https://minutes.tools/en/">')
rep('https://minutes.tools/assets/og-image.jpg', 'https://minutes.tools/assets/og-image-en.jpg')
for attr in ('href', 'src', 'srcset', 'poster'):
    s = s.replace(f'{attr}="assets/', f'{attr}="../assets/')
rep('>本文へ</a>', '>Skip to content</a>')

# ナビ
rep('<nav aria-label="ページ内"', '<nav aria-label="On this page"')
rep('href="#features">できること</a>', 'href="#features">Features</a>')
rep('href="#mobile">iPhone・Watch</a>', 'href="#mobile">iPhone &amp; Watch</a>')
rep('href="#pricing">料金</a>', 'href="#pricing">Pricing</a>')
rep('href="#privacy">送信先</a>', 'href="#privacy">Privacy</a>')
rep('aria-label="GitHub のリポジトリ"', 'aria-label="GitHub repository"')
rep('aria-label="Minutes の X"', 'aria-label="Minutes on X"')
rep('href="en/" hreflang="en" lang="en">EN</a>', 'href="../" hreflang="ja" lang="ja">JA</a>')
rep('Minutes.dmg">ダウンロード</a>', 'Minutes.dmg">Download</a>')

# 最初の画面
rep('        Mac・iPhone・Apple Watch の議事録アプリ\n      </p>', '        Meeting minutes for Mac, iPhone, and Apple Watch\n      </p>')
rep('<span class="inline-block">会議は、</span><br class="max-sm:hidden"><span class="inline-block"><span class="bg-linear-to-r from-accent to-violet bg-clip-text text-transparent">話すこと</span>に</span><span class="inline-block">集中しよう。</span>',
    'Focus on the<br class="max-sm:hidden"> <span class="bg-linear-to-r from-accent to-violet bg-clip-text text-transparent">conversation</span>.')
rep('>Minutes は、会議を録音して、話者付きの文字起こし・要約・決定事項・アクションまでまとめる議事録アプリです。オンラインの会議は Mac で、対面の会議は iPhone と Apple Watch で録れます。</p>',
    '>Minutes records your meetings and writes the minutes: a transcript with speakers, a summary, decisions, and action items. Record online meetings on your Mac, and in-person meetings on iPhone and Apple Watch.</p>')
# 最初の画面と料金の 2 か所（字下げが違うだけ）
rep('          Mac 用をダウンロード\n', '          Download for Mac\n', 2)
rep('>Mac のアプリは無料・オープンソース（macOS 26 以降・Apple Silicon） ・ iPhone と Apple Watch は App Store から（iOS 26・watchOS 26 以降）</p>',
    '>The Mac app is free and open source (macOS 26 or later, Apple Silicon) · iPhone and Apple Watch apps are on the App Store in Japan (iOS 26, watchOS 26 or later) · Japanese interface</p>')
rep('alt="Minutes のウィンドウ。左に会議の一覧、右に要約・決定事項・アクション・話者付きの文字起こし。"',
    'alt="The Minutes window: the list of meetings on the left; the summary, decisions, action items, and the transcript with speakers on the right."')

# 紹介映像
rep('<p class="eyebrow text-[#a9adff]">15 秒の紹介</p>', '<p class="eyebrow text-[#a9adff]">15-second introduction</p>')
rep('<span class="inline-block">Mac で、</span><span class="inline-block">録音するだけ。</span>', 'Just record on your Mac.')
rep('aria-label="Minutes の紹介映像（15 秒）"', 'aria-label="A 15-second introduction to Minutes"')
rep('<track kind="captions" src="../assets/promo-ja.vtt" srclang="ja" label="日本語">', '<track kind="captions" src="../assets/promo-en.vtt" srclang="en" label="English" default>')
rep('<span>画面の会議と名前は架空です</span>', '<span>Japanese narration · The meetings and names are fictional</span>')
rep('data-on="音を消す" data-off="音を出す"', 'data-on="Mute" data-off="Sound on"')
rep('<span class="sound-label">音を出す</span>', '<span class="sound-label">Sound on</span>')

# できること
rep('<p class="eyebrow">Mac でできること</p>', '<p class="eyebrow">On your Mac</p>')
rep('<span class="inline-block">議事録は、</span><span class="inline-block">Minutes が書く。</span>', 'Let Minutes take the minutes.')
rep('>会議アプリの音と自分の声を録り、会議が終わったら、選んだサービスで文字起こしと要約を作ります。メニューバーに常駐して、会議を待ちます。</p>',
    '>Minutes records the meeting app’s audio and your own voice. When the meeting ends, it transcribes and summarizes with the services you choose. It lives in the menu bar and waits for your next meeting.</p>')
rep('<strong>声を分けて録音。</strong>Meet・Teams・Zoom などの会議アプリの音と、マイクの自分の声を別々に録ります。誰が話したかを分けやすくなります。',
    '<strong>Two separate tracks.</strong> The meeting app’s audio (Meet, Teams, Zoom, …) and your microphone are recorded separately, so speakers are easier to tell apart.')
rep('<strong>ライブ字幕。</strong>録音中の字幕は、この Mac の中（macOS の音声認識）で作ります。日本語と英語に対応し、録音中に切り替えられます。',
    '<strong>Live captions.</strong> Captions during the meeting are made on your Mac with macOS speech recognition, in Japanese or English. You can switch while recording.')
rep('<span class="inline-block">要約も、</span><span class="inline-block">決定事項も、</span><span class="inline-block">アクションも。</span>', 'Summary, decisions, and action items.')
rep('<strong>文字起こしと要約。</strong>会議が終わると、話者付きの文字起こし・要約・決定事項・アクション・未決の論点を作ります。どれも根拠の発言へ戻れます。英語の会議は英語でまとめます（日本語にもできます）。',
    '<strong>Transcript and summary.</strong> After the meeting, Minutes writes a transcript with speakers, a summary, decisions, action items, and open questions — each linked back to what was said. English meetings are summarized in English (or in Japanese, if you prefer).')
rep('aria-label="作るもの"', 'aria-label="What Minutes writes"')
rep('ring-line">要約</li>', 'ring-line">Summary</li>')
rep('ring-line">決定事項</li>', 'ring-line">Decisions</li>')
rep('ring-line">アクション</li>', 'ring-line">Action items</li>')
rep('ring-line">未決の論点</li>', 'ring-line">Open questions</li>')
rep('ring-line">話者付きの文字起こし</li>', 'ring-line">Transcript with speakers</li>')
rep('alt="会議の詳細。要約、根拠の時刻と話者が付いた決定事項、担当と期限が付いたアクション。"',
    'alt="Meeting details: the summary, decisions with the time and speaker they came from, and action items with owners and due dates."')
rep('<strong>話者の名前。</strong>一度選べば、同じ話者の発言すべてに名前が付きます。相手のマイクが拾った周りの会話は、話者ごとに外せます。',
    '<strong>Speaker names.</strong> Name a speaker once and every line is updated. Voices picked up around the other person’s microphone can be excluded per speaker.')
rep('<strong>検索と書き出し。</strong>タイトル・参加者・本文・要約を全文検索。会議ごとに Markdown と JSON で書き出し、好きなフォルダへ。',
    '<strong>Search and export.</strong> Full-text search across titles, attendees, transcripts, and summaries. Export each meeting as Markdown and JSON to any folder.')
rep('<strong>予定の会議は自動で。</strong>カレンダーの予定の時刻に会議アプリから音がすると、録音するかを確かめてから始めます。',
    '<strong>Calendar meetings.</strong> When a calendar meeting starts and the meeting app plays audio, Minutes asks before it starts recording.')

# 画面
rep('<p class="eyebrow">画面</p>', '<p class="eyebrow">Screens</p>')
rep('<span class="inline-block">メニューバーから、</span><span class="inline-block">議事録まで。</span>', 'From the menu bar to the minutes.')
rep('>録音の開始・停止と今日の予定はメニューバーのパネルから。議事録はウィンドウで読み、編集し、探せます。</p>',
    '>Start and stop recording and see today’s meetings from the menu bar panel. Read, edit, and search the minutes in the window.</p>')
rep('alt="メニューバーのパネル。録音ボタン、今日と今週の会議時間。"', 'alt="The menu bar panel with the record button and meeting time for today and this week."')
rep('<strong>メニューバーのパネル。</strong>録音の開始・停止と、今日の会議時間や予定をここから。',
    '<strong>The menu bar panel.</strong> Start and stop recording, and see today’s meeting time and schedule.')
rep('alt="初回の案内の試しの録音。会議アプリの音と自分の声のメーター、ライブ字幕。"',
    'alt="The test recording in the first-run guide, with level meters for the meeting app and your voice, and live captions."')
rep('<strong>初回の案内。</strong>試しの録音で、音と字幕が届くかを確かめます。',
    '<strong>The first-run guide.</strong> A test recording checks that audio and captions come through.')
rep('>画面の会議と名前は架空です。</p>', '>The meetings and names shown are fictional. The app’s interface is in Japanese.</p>')

# iPhone と Apple Watch
rep('<p class="eyebrow">iPhone と Apple Watch</p>', '<p class="eyebrow">iPhone and Apple Watch</p>')
rep('<span class="inline-block">対面の会議は、</span><span class="inline-block">手もとで録る。</span>', 'Record in-person meetings right where you are.')
rep('>会議室や外出先の会議は、iPhone か Apple Watch で録音します。録音を止めると、Minutes クラウドが文字起こしと議事録を作り、iPhone でも Mac でも読めます。Mac がなくても使えます。アカウントなしで、iPhone と Apple Watch の録音を iCloud で自分の Mac に届けることもできます。</p>',
    '>For meetings in a room or on the go, record with your iPhone or Apple Watch. When you stop, Minutes Cloud transcribes the recording and writes the minutes, and you can read them on your iPhone and on your Mac. You don’t need a Mac. Without an account, you can also send iPhone and Apple Watch recordings to your own Mac through iCloud.</p>')
rep('<span class="inline-block">議事録は、</span><span class="inline-block">iPhone に届く。</span>', 'The minutes arrive on your iPhone.')
rep('<strong>iPhone のアプリ。</strong>要約・決まったこと・やること・確かめることを読めます。根拠の時刻を押すと、全文のその発言へ飛んで、そこから音声を聞けます。やることは、その場で済みにできます。',
    '<strong>The iPhone app.</strong> Read the summary, decisions, action items, and open questions. Tap the time next to an item to jump to that line in the transcript and play the audio from there. Check off action items as you go.')
rep('aria-label="iPhone でできること"', 'aria-label="What the iPhone app does"')
rep('ring-line">録音</li>', 'ring-line">Recording</li>')
rep('ring-line">議事録と全文</li>', 'ring-line">Minutes and transcript</li>')
rep('ring-line">再生</li>', 'ring-line">Playback</li>')
rep('ring-line">題名と話者の名前</li>', 'ring-line">Titles and speaker names</li>')
rep('ring-line">検索</li>', 'ring-line">Search</li>')
rep('<strong>Apple Watch だけで録る。</strong>録音・一覧・再生・削除が、Watch だけでできます。録った音声は、Watch からそのまま Minutes クラウドへ送ります。',
    '<strong>Record with just an Apple Watch.</strong> Record, browse, play, and delete on the Watch alone. The Watch sends the recording straight to Minutes Cloud.')
rep('<strong>すぐ録音を始める。</strong>iPhone のウィジェット・コントロールセンター・アクションボタン、Apple Watch の文字盤、Siri とショートカットから、すぐに録音を始められます。',
    '<strong>Start recording right away.</strong> Start from an iPhone widget, Control Center, or the Action button; from an Apple Watch face; or with Siri and Shortcuts.')
rep('<strong>Mac とつながる。</strong>同じ Minutes アカウントでログインした Mac は、iPhone と Apple Watch の会議を一覧に取り込みます。Mac で同期を入れると、Mac の会議も iPhone で読めます。',
    '<strong>Works with your Mac.</strong> A Mac signed in to the same Minutes account imports the meetings recorded on iPhone and Apple Watch. Turn on sync on the Mac, and its meetings show up on your iPhone too.')
rep('<strong>リンクで共有。</strong>議事録を、ブラウザで読めるリンクにできます。受け取った人は、アカウントなしで読めます。期限を選べて、いつでも取り消せます。',
    '<strong>Share with a link.</strong> Turn the minutes into a link that opens in a browser. The people you send it to don’t need an account. Choose when it expires, and revoke it at any time.')
rep('<span class="inline-block">アカウントなしで、</span><span class="inline-block">Mac に届ける。</span>', 'Send it to your Mac, no account needed.')
rep('<strong>iCloud で Mac へ。</strong>iPhone のアプリで「アカウントなしで使う」を、Apple Watch のアプリで「iCloud で Mac へ」を選ぶと、録った音声を Minutes のサーバーへ送らず、あなたの iCloud であなたの Mac に届けます。Mac が受け取って、その Mac の手段（自分の API キー・この Mac の中・Codex など）で議事録にします。Minutes のアカウントも契約も要りません。',
    '<strong>iCloud to Mac.</strong> Choose “Use without an account” in the iPhone app, or turn on “iCloud to Mac” in the Apple Watch app, and your recordings go to your Mac through your own iCloud instead of the Minutes server. The Mac picks them up and writes the minutes with the means you set up on it (your own API keys, on-device transcription, Codex, and so on). No Minutes account or subscription needed.')
rep('>議事録は Mac にでき、iPhone・Apple Watch には出ません。Mac の設定で iCloud からの取り込みを入れ、iPhone と Mac で同じ Apple Account にサインインしておきます。iPhone では、ログインしていても、録音の送り先を「iCloud で Mac へ」にできます。Apple Watch では、最初の画面で選びます。</p>',
    '>The minutes are made on your Mac and don’t appear on the iPhone or Apple Watch. Turn on importing from iCloud in the Mac’s settings, and sign in to the same Apple Account on the iPhone and the Mac. On the iPhone, you can set the recording destination to “iCloud to Mac” even when you’re signed in to Minutes. On Apple Watch, turn it on from the first screen.</p>')
rep('>画面は飾りで、会議と名前は架空です。録音・一覧・再生・削除と、iCloud で Mac に届けるのは無料です。Minutes クラウドの文字起こしと議事録には <a',
    '>The screens are illustrations of the Japanese interface, and the meetings and names are fictional. Recording, browsing, playback, deletion, and delivery to your Mac through iCloud are free; transcripts and minutes from Minutes Cloud need <a')
rep('href="#pricing">Minutes Pro</a> が要ります。</p>', 'href="#pricing">Minutes Pro</a>.</p>')

# 料金（価格は円のまま。いまは日本の App Store だけで売っている）
rep('<p class="eyebrow">料金</p>', '<p class="eyebrow">Pricing</p>')
rep('<span class="inline-block">無料で始める。</span><span class="inline-block">Pro で任せる。</span>', 'Start for free.<br class="max-sm:hidden"> Let Pro do the rest.')
rep('>Mac のアプリは、これまでどおり無料でオープンソースです。Minutes Pro にすると、API キーやほかのサービスのログインを用意しなくても、Minutes クラウドが文字起こしと議事録を作ります。</p>',
    '>The Mac app stays free and open source. With Minutes Pro, Minutes Cloud transcribes and writes the minutes for you, with no API keys or other sign-ins to set up.</p>')
rep('tracking-tight">無料</h3>', 'tracking-tight">Free</h3>')
rep('>自分のキーやログインで議事録を作る。録音は、いつでも無料。</p>', '>Write the minutes with your own keys or sign-ins. Recording is always free.</p>')
rep('<span>Mac のアプリのすべて（録音・ライブ字幕・検索・書き出し）</span>', '<span>Everything in the Mac app (recording, live captions, search, export)</span>')
rep('<span>自分の API キーやログインでの文字起こしと要約</span>', '<span>Transcription and summaries with your own API keys or sign-ins</span>')
rep('<span>この Mac の中での文字起こし</span>', '<span>On-device transcription on your Mac</span>')
rep('<span>iPhone と Apple Watch での録音・一覧・再生・削除</span>', '<span>Recording, browsing, playback, and deletion on iPhone and Apple Watch</span>')
rep('<span>iPhone と Apple Watch の録音を、自分の iCloud で自分の Mac に届けて、Mac で議事録に（アカウントなし）</span>', '<span>Send iPhone and Apple Watch recordings to your own Mac through your own iCloud, and get the minutes there (no account)</span>')
rep('>最初の 7 日間は無料</span>', '>First 7 days free</span>')
rep('>/ 月（税込み）</span>', '>/ month (tax included)</span>')
rep('>年額は ¥19,800（税込み。月額の 10 か月分）。</p>', '>Or ¥19,800 a year (tax included; the price of 10 months).</p>')
rep('<span>Minutes クラウドの文字起こしと議事録を、1 か月に 20 時間まで</span>', '<span>Transcripts and minutes from Minutes Cloud, up to 20 hours a month</span>')
rep('<span>iPhone・Apple Watch・Mac で、同じ Minutes アカウントで使える</span>', '<span>One Minutes account across iPhone, Apple Watch, and Mac</span>')
rep('<span>API キーも、ほかのサービスのログインも要らない</span>', '<span>No API keys or other sign-ins needed</span>')
rep('<span>議事録を、閲覧用のリンクで共有</span>', '<span>Share minutes with a view-only link</span>')
rep('<span>Mac の会議を iPhone でも読める同期</span>', '<span>Sync, so you can read your Mac’s meetings on your iPhone</span>')
# App Store のバッジ（最初の画面・料金・Minutes Pro の案内の 3 か所）は、英語のバッジに替える
rep('src="../assets/app-store-badge-ja.svg" alt="App Store からダウンロード" width="131"', 'src="../assets/app-store-badge-en.svg" alt="Download on the App Store" width="144"', 3)
rep('<!-- App Store のバッジ（Apple の公式のアートワーク。変えない・動かさない。高さ 40px 以上、周りの余白は高さの 4 分の 1 以上） -->',
    '<!-- App Store badge (Apple’s official artwork: do not modify or animate; at least 40px tall, with clear space of at least a quarter of its height) -->')
rep('>試用のあいだに使えるのは、合計 3 時間までです。</p>', '>During the trial, you can use up to 3 hours in total.</p>')
rep('<li>契約は、iPhone のアプリの中で行います（App 内課金）。Mac では、同じ Minutes アカウントでログインすると使えます。</li>',
    '<li>You subscribe inside the iPhone app (in-app purchase). On your Mac, sign in to the same Minutes account to use it.</li>')
rep('<li>いまは、日本の App Store だけで販売しています。</li>', '<li>For now, Minutes Pro is sold only on the App Store in Japan, with prices in yen. The apps’ interface is in Japanese.</li>')
rep('<li>月 20 時間は、契約した日から 1 か月ごとに数えます。上限に達すると、次の区切りまで、Minutes クラウドの文字起こしと議事録は作れません（録音はできます）。</li>',
    '<li>The 20 hours are counted over each month, starting from the day you subscribed. When you reach the limit, Minutes Cloud makes no more transcripts or minutes until the next month begins (you can still record).</li>')
rep('<li>要約を作れるのは、1 つの会議につき、最初の要約を含めて 3 回までです。</li>', '<li>Each meeting can be summarized up to 3 times, including the first summary.</li>')
rep('<li>文字起こしは ElevenLabs Scribe v2、要約は Anthropic の Claude Opus 5.5 で作ります。</li>', '<li>Transcription uses ElevenLabs Scribe v2; summaries use Claude Opus 5.5 from Anthropic.</li>')
rep('<li>解約と自動更新の変更は、App Store のサブスクリプションの管理からできます。くわしい条件は、<a', '<li>Cancel or change auto-renewal in your App Store subscription settings. The full conditions are in the <a')
rep('href="terms/">利用規約</a>と<a', 'href="terms/">Terms of Use</a> and the <a')
rep('href="tokushoho/">特定商取引法に基づく表記</a>にあります。</li>', 'href="tokushoho/">disclosure under the Specified Commercial Transactions Act</a> (both in Japanese).</li>')

# 送信先
rep('<p class="eyebrow">送信先</p>', '<p class="eyebrow">Privacy</p>')
rep('<span class="inline-block">どこへ送るかは、</span><span class="inline-block">会議ごとに決める。</span>', 'You decide what leaves your Mac, per meeting.')
rep('>Mac では、会議ごとに「クラウド OK」か「ローカルのみ」を選べます。Mac の音声と議事録は、その Mac に保存します。iPhone と Apple Watch で録った会議は、Minutes クラウドへ送ります（あなたの iCloud であなたの Mac に届けることもできます）。</p>',
    '>On your Mac, each meeting is either “cloud OK” or “local only”, and its audio and minutes are stored on that Mac. Meetings recorded on iPhone and Apple Watch are sent to Minutes Cloud (you can instead send them to your own Mac through your own iCloud).</p>')
rep('>クラウド OK</h3><p class="text-[14px] text-ink-2">選んだサービスへ送る</p>', '>Cloud OK</h3><p class="text-[14px] text-ink-2">Sent to the services you choose</p>')
rep('>ローカルのみ</h3><p class="text-[14px] text-ink-2">この Mac から出さない</p>', '>Local only</h3><p class="text-[14px] text-ink-2">Nothing leaves your Mac</p>')
rep('>録音した音声</dt>', '>Recorded audio</dt>', 2)
rep('>文字起こし・会議名・参加者</dt>', '>Transcript, title, attendees</dt>', 2)
rep('>書き出し・同期</dt>', '>Export and sync</dt>', 2)
rep('>会議のあと、選んだ文字起こしのサービス（ElevenLabs / OpenAI / Minutes クラウド）へ送ります。精度を上げるため、参加者の名前と用語も送ります。</dd>',
    '>Sent after the meeting to the transcription service you chose (ElevenLabs, OpenAI, or Minutes Cloud), with attendee names and terms to improve accuracy.</dd>')
rep('>選んだ要約の手段へ送ります（Codex は OpenAI、Claude Code と Anthropic API は Anthropic、Minutes クラウドは Minutes のサーバー）。</dd>',
    '>Sent to the summarizer you chose (Codex: OpenAI; Claude Code and the Anthropic API: Anthropic; Minutes Cloud: the Minutes server).</dd>')
rep('>選んだフォルダへコピーします。</dd>', '>Copied to the folder you chose.</dd>')
rep('>送りません。この Mac の中で文字起こしします。</dd>', '>Never sent. Transcribed on your Mac.</dd>')
rep('>送りません。要約は作りません。</dd>', '>Never sent. No summary is made.</dd>')
rep('>しません。</dd>', '>Not exported.</dd>')
rep('>Minutes クラウド</h3><p class="text-[14px] text-ink-2">iPhone と Apple Watch の会議（iCloud で Mac に届けるものを除く）と、Mac で「Minutes クラウドに任せる」を選んだ会議</p>',
    '>Minutes Cloud</h3><p class="text-[14px] text-ink-2">Meetings recorded on iPhone and Apple Watch (except those sent to your Mac through iCloud), and Mac meetings you let Minutes Cloud handle</p>')
rep('>送るもの</dt>', '>What is sent</dt>')
rep('>会議の音声、会議の名前と日時。Mac の会議では、会議の言語、参加者の名前と用語も送ります。Mac の「ローカルのみ」の会議は送りません。</dd>',
    '>The meeting’s audio, title, and date. For Mac meetings, also the language, attendee names, and terms. “Local only” meetings on your Mac are never sent.</dd>')
rep('>音声を置く場所と期間</dt>', '>Where the audio is kept, and for how long</dt>')
rep('>Pictors Inc. が運営する Minutes のサーバー（Cloudflare）に置き、30 日たつと自動で消します。日本の外に保存されることがあります。</dd>',
    '>On the Minutes server run by Pictors Inc. (on Cloudflare), and deleted automatically after 30 days. It may be stored outside Japan.</dd>')
rep('>文字起こしと要約を頼む先</dt>', '>Who transcribes and summarizes</dt>')
rep('>文字起こしは ElevenLabs、要約は Anthropic に頼みます。どちらも海外の事業者です。送った先での扱いは、それぞれの規約によります。</dd>',
    '>The server sends the audio to ElevenLabs for transcription and the transcript to Anthropic for the summary. Both are companies outside Japan, and how they handle the data is governed by their own terms.</dd>')
rep('>文字起こしと議事録</dt>', '>Transcripts and minutes</dt>')
rep('>iPhone と Mac で読めるように、サーバーに保存します。音声が消えたあとも残ります。</dd>',
    '>Stored on the server so you can read them on your iPhone and your Mac. They remain after the audio is deleted.</dd>')
rep('>Mac の会議の同期</dt>', '>Syncing Mac meetings</dt>')
rep('>Mac の設定で入れたときだけ、その Mac の会議の文字起こしと議事録をサーバーに置きます（自分のキーで作ったものも含みます）。音声と、ローカルのみの会議は送りません。</dd>',
    '>Only when you turn it on in the Mac’s settings: the transcripts and minutes of that Mac’s meetings are then stored on the server, including ones made with your own keys. Audio and “local only” meetings are not sent.</dd>')
rep('>消すとき</dt>', '>Deleting</dt>')
rep('>iPhone と Apple Watch の会議は、アプリからいつでも消せます。アカウントを消すと、音声・文字起こし・議事録もサーバーから消えます。</dd>',
    '>You can delete a meeting recorded on iPhone or Apple Watch from the app at any time. Deleting your account also deletes its audio, transcripts, and minutes from the server.</dd>')
rep('>iCloud で Mac へ</h3><p class="text-[14px] text-ink-2">iPhone で「アカウントなしで使う」か録音の送り先の「iCloud で Mac へ」を、Apple Watch で「iCloud で Mac へ」を選んだ会議</p>',
    '>iCloud to Mac</h3><p class="text-[14px] text-ink-2">iPhone meetings recorded with “Use without an account” or with the recording destination set to “iCloud to Mac”, and Apple Watch meetings recorded with “iCloud to Mac” turned on</p>')
rep('>iCloud に置くもの</dt>', '>What is stored in iCloud</dt>')
rep('>会議の音声と、録った日時・長さ（題名を付けたときは題名も）。あなたの iCloud（Apple の CloudKit のプライベートデータベース）に置きます。</dd>',
    '>The meeting’s audio, the date and length of the recording, and its title if you gave one. Stored in your iCloud (a private CloudKit database at Apple).</dd>')
rep('>Minutes のサーバー</dt>', '>The Minutes server</dt>')
rep('>通りません。Pictors Inc. は、音声も会議の名前も受け取らず、あなたの iCloud の中を読めません。</dd>',
    '>Not involved. Pictors Inc. receives neither the audio nor the meeting title, and cannot read what is in your iCloud.</dd>')
rep('>Mac が受け取ったあと</dt>', '>After your Mac receives it</dt>')
rep('>Mac の会議と同じく、その Mac の既定（クラウド OK / ローカルのみ）と、選んだ手段で文字起こしと要約をします。議事録は Mac にでき、iPhone・Apple Watch には出ません。</dd>',
    '>Handled like any meeting on that Mac: transcribed and summarized according to its default (“cloud OK” or “local only”) and the services you chose. The minutes are made on the Mac and don’t appear on the iPhone or Apple Watch.</dd>')
rep('>iCloud の音声を消すとき</dt>', '>When the audio is deleted from iCloud</dt>')
rep('>Mac が受け取ってから、Mac で選んだ期間（既定は 7 日）のあとに消します。Mac に届かないときは、30 日で消します。iPhone・Apple Watch で録音を消すと、iCloud からも消えます。</dd>',
    '>After the period you chose on the Mac (7 days by default) once the Mac has received it, or after 30 days if it never reaches a Mac. Deleting the recording on your iPhone or Apple Watch also deletes it from iCloud.</dd>')
rep('<span>Mac のライブ字幕は、いつもその Mac の中で作ります。</span>', '<span>Live captions on your Mac are always made on that Mac.</span>')
rep('<span>利用状況の送信（テレメトリ）はしません。このページも解析のスクリプトを読み込みません。</span>', '<span>No telemetry. This page loads no analytics either.</span>')
rep('<span>API キーと、Minutes アカウントのログインの印は、Keychain に保存します。</span>', '<span>API keys and your Minutes account session are stored in the Keychain.</span>')
rep('<span>Mac のアプリは、新しい版の確認のため、1 日に 1 回 GitHub から更新の情報を読みます（設定で止められます）。</span>',
    '<span>The Mac app checks GitHub for a new version once a day (you can turn this off).</span>')
rep('<span>初めて使うときに、macOS の音声認識モデル（Apple）と、話者分離のモデル（Hugging Face）をダウンロードします。</span>',
    '<span>On first use, Minutes downloads macOS speech models (from Apple) and speaker diarization models (from Hugging Face).</span>')
rep('<span>Mac に保存した音声は、既定で 30 日後に削除します（書き出しが済んだ会議だけ）。文字起こしと議事録は残ります。</span>',
    '<span>Audio stored on your Mac is deleted after 30 days by default (only for exported meetings). Transcripts and minutes are kept.</span>')
rep('>Minutes クラウドでの扱いは、<a', '>How Minutes Cloud handles your data is described in the <a')
rep('href="privacy/">プライバシーポリシー</a>に書いています。</p>', 'href="privacy/">Privacy Policy</a> (in Japanese).</p>')
rep('<span>録音することを参加者に伝え、必要な同意を得るのは、Minutes を使う人の責任です。法律と、所属する組織のルールに従ってください。参加者に知らせる文面は、アプリからいつでもコピーできます。</span>',
    '<span>You are responsible for telling attendees that you are recording and for obtaining any consent required by law or your organization. Minutes can copy a notice text for you at any time.</span>')

# 必要なもの
rep('<p class="eyebrow">はじめる前に</p>', '<p class="eyebrow">Before you start</p>')
rep('>使うのに必要なもの</h2>', '>What you need</h2>')
rep('<li>Apple Silicon の Mac</li>', '<li>A Mac with Apple Silicon</li>')
rep('<li>macOS 26 以降</li>', '<li>macOS 26 or later</li>')
rep('<li class="text-ink-3">アプリの画面は日本語です。</li>', '<li class="text-ink-3">The app’s interface is in Japanese.</li>')
rep('>Mac の文字起こし（どれか 1 つ）</h3>', '>Transcription on Mac (one of)</h3>')
rep('<li>Minutes クラウド（Minutes Pro・キー不要）</li>', '<li>Minutes Cloud (Minutes Pro, no key)</li>')
rep('<li>ElevenLabs Scribe v2（おすすめ・API キー）</li>', '<li>ElevenLabs Scribe v2 (recommended, API key)</li>')
rep('<li>OpenAI（API キー）</li>', '<li>OpenAI (API key)</li>')
rep('<li>この Mac の中（キー不要・精度は下がる）</li>', '<li>On your Mac (no key, lower accuracy)</li>')
rep('>Mac の要約（どれか 1 つ）</h3>', '>Summary on Mac (one of)</h3>')
rep('<li>Minutes クラウド（文字起こしと一緒に任せる）</li>', '<li>Minutes Cloud (together with transcription)</li>')
rep('<li>Codex（ChatGPT のログイン）</li>', '<li>Codex (ChatGPT sign-in)</li>')
rep('<li>Claude Code（Claude のログイン）</li>', '<li>Claude Code (Claude sign-in)</li>')
rep('<li>Anthropic API（API キー）</li>', '<li>Anthropic API (API key)</li>')
rep('<li>要約しない</li>', '<li>No summary</li>')
rep('tracking-tight">iPhone と Apple Watch</h3>', 'tracking-tight">iPhone and Apple Watch</h3>')
rep('<li>iOS 26 以降の iPhone</li>', '<li>An iPhone with iOS 26 or later</li>')
rep('<li>watchOS 26 以降の Apple Watch（なくても使えます）</li>', '<li>An Apple Watch with watchOS 26 or later (optional)</li>')
rep('<li>Minutes クラウドで議事録にするとき: Minutes アカウント（Apple でサインイン、またはメールに届くコード）と Minutes Pro</li>',
    '<li>For minutes from Minutes Cloud: a Minutes account (Sign in with Apple, or a code sent by email) and Minutes Pro</li>')
rep('<li>iCloud で Mac に届けるとき: Mac のアプリと、iPhone と Mac で同じ Apple Account の iCloud（Minutes のアカウントは要りません）</li>',
    '<li>To send recordings to your Mac through iCloud: the Mac app, and iCloud signed in to the same Apple Account on the iPhone and the Mac (no Minutes account needed)</li>')

# Minutes Pro の案内（以前は待機リスト）
rep('<span class="inline-block">最初の 7 日間は、</span><span class="inline-block">無料で試せます。</span>', 'Try it free for the first 7 days.')
rep('>iPhone のアプリから Minutes Pro を始めると、iPhone・Apple Watch・Mac の会議を、Minutes クラウドで議事録にできます。試用のあいだに使えるのは、合計 3 時間までです。</p>',
    '>Start Minutes Pro in the iPhone app, and Minutes Cloud writes the minutes for your meetings on iPhone, Apple Watch, and Mac. During the trial, you can use up to 3 hours in total.</p>')
rep('>月額 1,980 円・年額 19,800 円（税込み）。いまは、日本の App Store だけで販売しています。</p>',
    '>¥1,980 a month or ¥19,800 a year (tax included). For now, sold only on the App Store in Japan.</p>')

# ソースコード
rep('<span class="inline-block">アプリのソースコードは、</span><span class="inline-block">すべて公開しています。</span>', 'All of the app source code is open.')
rep('>Mac・iPhone・Apple Watch のアプリと CLI のソースコードは、Apache License 2.0 で公開しています（Minutes クラウドのサーバーは公開していません）。不具合の報告や改善の提案は GitHub で受け付けます。</p>',
    '>The Mac, iPhone, and Apple Watch apps and the command-line tool are licensed under the Apache License 2.0 (the Minutes Cloud server is not open source). Report bugs and suggest improvements on GitHub.</p>')
rep('          GitHub で見る\n', '          View on GitHub\n')
rep('/releases">リリース</a>', '/releases">Releases</a>')
rep('CONTRIBUTING.md">貢献の手順</a>', 'CONTRIBUTING.md">Contributing</a>')
rep('SECURITY.md">セキュリティ</a>', 'SECURITY.md">Security</a>', 2)
rep('LICENSE">ライセンス</a>', 'LICENSE">License</a>', 2)
rep('NOTICE">第三者の帰属表示</a>', 'NOTICE">Third-party notices</a>')
rep('TRADEMARKS.md">名前とロゴ</a>', 'TRADEMARKS.md">Trademarks</a>')

# フッター
rep('aria-label="フッター"', 'aria-label="Footer"')
# サポート・規約などのページは日本語だけ（hreflang="ja"）。フッターが 1 行に収まるよう、名前は短くする
rep('href="support/">サポート</a>', 'href="support/" hreflang="ja">Support</a>')
rep('href="terms/">利用規約</a>', 'href="terms/" hreflang="ja">Terms</a>')
rep('href="privacy/">プライバシーポリシー</a>', 'href="privacy/" hreflang="ja">Privacy</a>')
rep('href="tokushoho/">特定商取引法に基づく表記</a>', 'href="tokushoho/" hreflang="ja">Commercial Disclosure</a>')
rep('href="en/" hreflang="en" lang="en">English</a>', 'href="../" hreflang="ja" lang="ja">日本語</a>')
rep('>Apple、Apple のロゴ、Apple Watch、iPhone、Mac、macOS、Siri、watchOS は、米国およびその他の国で登録された Apple Inc. の商標です。App Store は、米国およびその他の国で登録された Apple Inc. のサービスマークです。IOS は、米国およびその他の国における Cisco の商標または登録商標であり、ライセンス承諾を受けて使用されています。そのほかの製品名・会社名は、それぞれの会社の商標である場合があります。</p>',
    '>Apple, the Apple logo, Apple Watch, iPhone, Mac, macOS, Siri, and watchOS are trademarks of Apple Inc., registered in the U.S. and other countries. App Store is a service mark of Apple Inc., registered in the U.S. and other countries. IOS is a trademark or registered trademark of Cisco in the U.S. and other countries and is used under license. Other product and company names mentioned herein may be trademarks of their respective companies.</p>')
# 利用規約などのページは日本語だけなので、英語のページからは 1 つ上を指す
for page in ('support', 'terms', 'privacy', 'tokushoho'):
    s = s.replace(f'href="{page}/"', f'href="../{page}/"')

# スクリプトのコメント
rep('// 紹介映像は見えている間だけ音なしで流し、ボタンで音を出す。動きを減らす設定なら自動では流さない。', '// Plays the introduction muted while it is in view; the button turns the sound on. With reduced motion, it does not autoplay.')
rep('// 見えてきた区画を浮かび上がらせる（動きを減らす設定では CSS が何もしない）', '// Fades sections in as they come into view (the CSS does nothing with reduced motion).')
rep('<!-- 横にはみ出す飾り（最初の画面の光など）はここで切る。body で切ると指定がビューポートへ移るだけで、iPhone の Safari はページを横に動かせてしまう -->',
    '<!-- Decorations that stick out sideways (such as the glow behind the hero) are clipped here. On body, the clip only moves to the viewport, and Safari on iPhone can still move the page sideways. -->')
rep('<!-- 最初の画面 -->', '<!-- Hero -->')
rep('<!-- 議事録ができたときの通知（飾り） -->', '<!-- Notification when the minutes are ready (decorative; the app UI is Japanese) -->')
rep('<!-- 録音中のパネル（飾り） -->', '<!-- Recording panel (decorative) -->')
rep('<!-- 紹介映像 -->', '<!-- Introduction video -->')
rep('<!-- できること -->', '<!-- Features -->')
rep('<!-- 画面 -->', '<!-- Screens -->')
rep('<!-- iPhone と Apple Watch -->', '<!-- iPhone and Apple Watch -->')
rep('<!-- iPhone の会議の画面（飾り。本物の画面の写真に替えるときは、この枠の中に picture を置く） -->', '<!-- The meeting screen on iPhone (decorative; to switch to a real screenshot, put a picture inside this frame) -->')
rep('<!-- Apple Watch の録音中の画面（飾り） -->', '<!-- The recording screen on Apple Watch (decorative) -->')
rep('<!-- iPhone → iCloud → Mac（飾り） -->', '<!-- iPhone → iCloud → Mac (decorative) -->')
rep('<!-- 料金 -->', '<!-- Pricing -->')
rep('<!-- 送信先 -->', '<!-- Privacy -->')
rep('<!-- 必要なもの -->', '<!-- Requirements -->')
rep('<!-- Minutes Pro の案内 -->', '<!-- Minutes Pro -->')
rep('<!-- ソースコード -->', '<!-- Open source -->')

# 飾り（アプリの画面に似せた部分）はアプリと同じ日本語のまま。日本語の字形で出すため lang="ja" を付ける
def mark_ja(m):
    cls = m.group(1)
    return m.group(0) if "hero-glow" in cls else f'<div aria-hidden="true" lang="ja" class="{cls}"'
s, n = re.subn(r'<div aria-hidden="true" class="([^"]*)"', mark_ja, s)
open("site/en/index.html", "w", encoding="utf-8").write(s)

# 残った日本語は、飾り（lang="ja"）と言語の切り替えだけのはず。--verbose でその行を出す
jp = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uff00-\uffef]")
rest = [(i + 1, line.strip()[:100]) for i, line in enumerate(s.splitlines()) if jp.search(line)]
decorations = s.count('lang="ja" class=')
print(f"書き出しました: site/en/index.html（日本語が残る行 {len(rest)}、飾り {decorations} 個）")
if "--verbose" in sys.argv:
    for n, line in rest:
        print(n, line)
