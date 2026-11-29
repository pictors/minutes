import Foundation
import MinutesKit

/// 画面の表示の決まり（日本語）。
enum Formatting {
    /// 11月23日（日）14:05
    static func meetingDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "ja_JP")))
    }

    /// 12:34 か 1:02:03
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 1 時間 2 分 / 12 分 / 40 秒（数字と単位のあいだは空ける。Mac のアプリと同じ書き方）
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) 秒" }
        let minutes = (total + 30) / 60
        if minutes < 60 { return "\(minutes) 分" }
        return minutes % 60 == 0 ? "\(minutes / 60) 時間" : "\(minutes / 60) 時間 \(minutes % 60) 分"
    }

    /// 話者の表示名（名前がなければ「話者 1」）
    static func speaker(_ label: String?, in document: TranscriptDocument?) -> String {
        guard let label else { return "話者" }
        if let name = document?.speakers.first(where: { $0.label == label })?.name, !name.isEmpty { return name }
        if label == "me" { return "自分" }
        if let number = Int(label.split(separator: "_").last ?? "") { return "話者 \(number + 1)" }
        return label
    }

    /// やることの期限の出し方。
    struct Due: Equatable {
        enum Timing: Equatable { case overdue, today, upcoming, unknown }
        /// 「11/25（水）」・「今日」・「明日」（読めない形はそのまま）
        var text: String
        var timing: Timing
        /// 読み上げ用（「11月25日（水）、期限を過ぎています」）
        var spoken: String
    }

    /// 期限 "2026-11-25" を「11/25（水）」にする（年が違えば「2027/1/5（火）」、今日・明日はそう書く）。
    /// 期限は人が直せるので（Mac で書き換えた文など）、日付として読めない形はそのまま出す。和暦などの設定でも西暦で読む。
    static func due(_ raw: String, now: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> Due {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard trimmed.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.month, from: date) == month, calendar.component(.day, from: date) == day
        else { return Due(text: trimmed, timing: .unknown, spoken: trimmed) }
        let weekday = date.formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP")).weekday(.abbreviated))
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let sameYear = calendar.component(.year, from: now) == year
        let text = sameYear ? "\(month)/\(day)（\(weekday)）" : "\(year)/\(month)/\(day)（\(weekday)）"
        let spoken = sameYear ? "\(month)月\(day)日（\(weekday)）" : "\(year)年\(month)月\(day)日（\(weekday)）"
        switch days {
        case ..<0: return Due(text: text, timing: .overdue, spoken: "\(spoken)、期限を過ぎています")
        case 0: return Due(text: "今日", timing: .today, spoken: "今日")
        case 1: return Due(text: "明日", timing: .upcoming, spoken: "明日")
        default: return Due(text: text, timing: .upcoming, spoken: spoken)
        }
    }

    /// 要約の文（要約・決まったこと・やること・確かめること）の中の話者のラベル（spk_0 など）を、全文と同じ見せ方（名前か「話者 1」）にする。
    /// 保存した要約は変えないので、あとで話者の名前を付けても、要約し直さずに出る（共有のページと同じ決まり。SummarySpeakerText）
    static func summaryText(_ text: String, in document: TranscriptDocument?) -> String {
        SummarySpeakerText.replacingLabels(in: text) { speaker($0, in: document) }
    }

    /// やることの担当者の表示名。要約は担当者を "me"・"agent"・話者のラベルか名前で返す（Mac の ActionRow と同じ読み方）。空なら出さない。
    /// 担当「me」を「自分」と出すのは、その会議に「me」の話者がいる（同期した Mac の会議）か、手で足したやることのときだけ。
    /// iPhone・Watch の会議には「me」の話者がいないので、要約が書いた「me」は推し量りとして出さない
    static func owner(_ action: MinutesSummary.ActionItem, in document: TranscriptDocument?) -> String? {
        switch action.owner {
        case "": return nil
        case "agent": return "エージェント"
        case "me":
            let hasSelf = document.map { $0.speakers.contains { $0.label == "me" } }
            return SummarySpeakerText.ownerIsSelf(action, meetingHasSelfSpeaker: hasSelf) ? speaker("me", in: document) : nil
        default: return speaker(action.owner, in: document)
        }
    }

    /// 一覧と詳細に出す状態（空なら出さない）。ピルに入る短い語だけを返す（理由は statusDetail）
    static func status(_ item: MeetingItem, recordingClientId: String?) -> String {
        if item.id == recordingClientId { return "録音中" }
        // iCloud で Mac に届ける録音（SPEC §4.6）。議事録は Mac にできるので、ここには届いたかどうかだけを出す
        if let local = item.local, local.isICloud, item.server == nil {
            if !local.completed {
                if local.lastError != nil { return "送れていません" }
                return local.stopped ? "iCloud に送っています" : "録音中"
            }
            if local.iCloudReceivedAt != nil { return "Mac が受け取りました" }
            return local.iCloudAudioPurged == true ? "この端末に保存" : "Mac を待っています"
        }
        if let local = item.local, !local.completed {
            if local.lastError != nil { return "送れていません" }
            if !CloudEnvironment.uploadsAllowed { return "この端末に保存" }
            if !local.stopped { return "録音中" }
            return "送っています"
        }
        switch item.server?.status {
        case "uploading": return "送っています"
        case "queued", "transcribing": return "文字起こし中"
        case "summarizing": return "議事録を作っています"
        case "failed": return "失敗しました"
        case "done": return item.server?.summaryError != nil ? "要約できませんでした" : ""
        case nil: return item.local?.lastError != nil ? "送れていません" : "サーバーで処理しています"
        default: return ""
        }
    }

    /// 状態の理由・補足（ピルには入れず、会議の画面のカードに出す。なければ nil）
    static func statusDetail(_ item: MeetingItem, recordingClientId: String?) -> String? {
        if item.id == recordingClientId { return nil }
        if let local = item.local, local.isICloud, item.server == nil {
            if !local.completed { return local.lastError }
            if local.iCloudReceivedAt != nil { return "議事録は Mac の Minutes にあります" }
            if local.iCloudAudioPurged == true { return "Mac に届かないまま 30 日がたったので、iCloud の音声を消しました。音声を書き出して、Mac の Minutes に取り込めます" }
            return "Mac の Minutes を開くと、議事録になります（Mac の 設定 > 録音 で、iCloud からの取り込みを入れておきます）"
        }
        if let local = item.local, !local.completed {
            if let error = local.lastError { return error }
            if !CloudEnvironment.uploadsAllowed { return "シミュレータからは本番に送りません" }
            return nil
        }
        switch item.server?.status {
        case "failed": return item.server?.error
        case "done": return item.server?.summaryError != nil ? "文字起こしはあります" : nil
        case nil: return item.local?.lastError
        default: return nil
        }
    }
}
