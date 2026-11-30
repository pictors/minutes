import Foundation

/// 予定のない通話を見つけて「録音しますか」と尋ねるかを決める（SPEC §6.2）。
///
/// 対象アプリがマイクを使い始めたら通話とみなす。音の出力は通知音や動画でも鳴るので見ない。
/// 尋ねるだけで、録音は始めない（ブラウザのマイクは会議とは限らない）。
/// - 1 つの通話に尋ねるのは 1 度。閉じた通話・録音した通話には、マイクを離して `callEndSeconds` たつまで尋ね直さない。
/// - 録音準備・録音のあいだは尋ねない。そのあいだから続いている通話にも、録音を止めたあとで尋ねない。
/// - 尋ねたまま答えがないときは、通話が続くあいだ出したままにし、マイクを離したら引っ込める。
public struct CallPromptPolicy: Sendable {
    public struct Configuration: Sendable {
        /// マイクを使い始めてから尋ねるまでの秒数（マイクの確かめ・短い音声入力では出さない）。
        public var minimumMicSeconds: Double = 5
        /// マイクを離してから、尋ねる窓を引っ込めるまでの秒数（見回りの抜けで点滅させない）。
        public var graceSeconds: Double = 8
        /// マイクを離してから、通話が終わったとみなすまでの秒数（次に使い始めたら別の通話として尋ねる）。
        public var callEndSeconds: Double = 60

        public init() {}
    }

    private struct Call: Sendable {
        var firstSeen: Date
        var lastSeen: Date
        /// 閉じた・録音した・録音中から続いている。この通話ではもう尋ねない。
        var settled: Bool
    }

    public var configuration: Configuration
    private var calls: [String: Call] = [:]
    /// 前の見回りは録音準備・録音のあいだだった。次に見えた通話は、そのあいだから続いているものとして扱う。
    private var wasBusy = false
    /// いま尋ねている対象アプリ（bundle id）。
    public private(set) var prompting: String?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// 見回りの結果を渡し、いま尋ねる対象アプリ（bundle id）を返す。nil なら窓を出さない。
    /// - Parameters:
    ///   - micTargets: いまマイクを使っている対象アプリ（優先の順）。`idle` が false のときは読まなくてよい（空でよい）。
    ///   - excluded: 「このアプリでは尋ねない」にしたアプリ。
    ///   - idle: 録音準備も録音もしていない。
    public mutating func observe(micTargets: [String], excluded: [String] = [], idle: Bool, now: Date) -> String? {
        guard idle else {
            wasBusy = true
            prompting = nil
            return nil
        }
        let active = micTargets.filter { target in !excluded.contains { $0.caseInsensitiveCompare(target) == .orderedSame } }
        for target in active {
            if var call = calls[target], now.timeIntervalSince(call.lastSeen) < configuration.callEndSeconds, now >= call.lastSeen {
                call.lastSeen = now
                if wasBusy { call.settled = true }
                calls[target] = call
            } else {
                calls[target] = Call(firstSeen: now, lastSeen: now, settled: wasBusy)
            }
        }
        wasBusy = false
        // 終わった通話と、尋ねないことにしたアプリを忘れる（時計が戻ったときも忘れる）
        calls = calls.filter { target, call in
            active.contains(target) || (now >= call.lastSeen && now.timeIntervalSince(call.lastSeen) < configuration.callEndSeconds
                && !excluded.contains { $0.caseInsensitiveCompare(target) == .orderedSame })
        }
        func askable(_ target: String) -> Bool {
            guard let call = calls[target], !call.settled else { return false }
            return now.timeIntervalSince(call.firstSeen) >= configuration.minimumMicSeconds
                && now.timeIntervalSince(call.lastSeen) <= configuration.graceSeconds
        }
        // 出している窓は、その通話が続くあいだ替えない
        if let current = prompting, askable(current) { return current }
        prompting = active.first(where: askable)
            ?? calls.keys.sorted().first(where: askable)
        return prompting
    }

    /// 尋ねた通話に答えた（閉じた・録音を始めた）。この通話ではもう尋ねない。
    public mutating func settle(_ target: String) {
        calls[target]?.settled = true
        if prompting == target { prompting = nil }
    }

    /// 通話の検知を切った。覚えている通話を忘れる（入れ直したとき、続いている通話には改めて尋ねる）。
    public mutating func reset() {
        calls = [:]
        wasBusy = false
        prompting = nil
    }
}
