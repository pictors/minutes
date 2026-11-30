import Foundation
import Testing
@testable import MinutesCore

/// 予定のない通話を見つけて尋ねる決まり（SPEC §6.2）。対象アプリは架空の bundle id。
@Suite struct CallPromptPolicyTests {
    private let chat = "com.example.chat"
    private let browser = "com.example.browser"
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// 3 秒ごとの見回りを `seconds` まで進め、最後の答えを返す。
    private func run(_ policy: inout CallPromptPolicy, mic: [String], from start: Double, to end: Double, idle: Bool = true, excluded: [String] = []) -> String? {
        var result: String?
        var t = start
        while t <= end {
            result = policy.observe(micTargets: mic, excluded: excluded, idle: idle, now: t0.addingTimeInterval(t))
            t += 3
        }
        return result
    }

    @Test func asksAfterTheMicHasBeenInUseForAWhile() {
        var policy = CallPromptPolicy()
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0) == nil)
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0.addingTimeInterval(3)) == nil)
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0.addingTimeInterval(6)) == chat)
        #expect(policy.prompting == chat)
    }

    @Test func aShortMicUseIsNotACall() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 3) == nil)
        #expect(run(&policy, mic: [], from: 6, to: 120) == nil)
    }

    @Test func staysWhileTheCallContinuesAndLeavesWhenTheMicIsReleased() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 600) == chat)
        // マイクを離した直後は出したまま（見回りの抜けで点滅させない）、少しして引っ込める
        #expect(policy.observe(micTargets: [], idle: true, now: t0.addingTimeInterval(603)) == chat)
        #expect(policy.observe(micTargets: [], idle: true, now: t0.addingTimeInterval(612)) == nil)
        // 同じ通話でマイクに戻ったら（ミュートを外した）、待たずに出し直す
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0.addingTimeInterval(630)) == chat)
    }

    @Test func aDismissedCallIsNotAskedAgain() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 9) == chat)
        policy.settle(chat)
        #expect(policy.prompting == nil)
        #expect(run(&policy, mic: [chat], from: 12, to: 3600) == nil)
        // 短くマイクを離しても（ミュート）、同じ通話のまま
        #expect(run(&policy, mic: [], from: 3603, to: 3630) == nil)
        #expect(run(&policy, mic: [chat], from: 3633, to: 3700) == nil)
    }

    @Test func theNextCallIsAskedAgain() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 9) == chat)
        policy.settle(chat)
        #expect(run(&policy, mic: [], from: 12, to: 90) == nil)
        // マイクを離して 60 秒たったあとの通話は、別の通話
        #expect(run(&policy, mic: [chat], from: 93, to: 96) == nil)
        #expect(run(&policy, mic: [chat], from: 99, to: 102) == chat)
    }

    @Test func neverAsksWhileArmedOrRecording() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 9) == chat)
        // 録音が始まったら引っ込める（録音中は見回りがマイクを読まない）
        #expect(run(&policy, mic: [], from: 12, to: 1800, idle: false) == nil)
        #expect(policy.prompting == nil)
        // 録音を止めても、続いている通話には尋ねない
        #expect(run(&policy, mic: [chat], from: 1803, to: 2400) == nil)
        // 次の通話には尋ねる
        #expect(run(&policy, mic: [], from: 2403, to: 2470) == nil)
        #expect(run(&policy, mic: [chat], from: 2473, to: 2482) == chat)
    }

    @Test func aCallThatStartedDuringARecordingIsNotAsked() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [], from: 0, to: 60, idle: false) == nil)
        #expect(run(&policy, mic: [browser], from: 63, to: 300) == nil)
    }

    @Test func excludedAppsAreIgnored() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 60, excluded: ["COM.EXAMPLE.CHAT"]) == nil)
        // 出しているあいだに「このアプリでは尋ねない」にしたら、すぐ引っ込める
        #expect(run(&policy, mic: [browser], from: 63, to: 72) == browser)
        #expect(policy.observe(micTargets: [browser], excluded: [browser], idle: true, now: t0.addingTimeInterval(75)) == nil)
        // 外したら、続いている通話に改めて尋ねる
        #expect(run(&policy, mic: [browser], from: 78, to: 87) == browser)
    }

    @Test func keepsTheCurrentPromptWhenAnotherAppStartsACall() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [browser], from: 0, to: 9) == browser)
        // 優先の順が上のアプリが通話を始めても、出している窓は替えない
        #expect(run(&policy, mic: [chat, browser], from: 12, to: 60) == browser)
        policy.settle(browser)
        #expect(policy.observe(micTargets: [chat, browser], idle: true, now: t0.addingTimeInterval(63)) == chat)
    }

    @Test func resetForgetsCalls() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 9) == chat)
        policy.settle(chat)
        policy.reset()
        #expect(run(&policy, mic: [chat], from: 12, to: 15) == nil)
        #expect(run(&policy, mic: [chat], from: 18, to: 21) == chat)
    }

    @Test func aClockThatJumpsBackStartsOver() {
        var policy = CallPromptPolicy()
        #expect(run(&policy, mic: [chat], from: 0, to: 9) == chat)
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0.addingTimeInterval(-3600)) == nil)
        #expect(policy.observe(micTargets: [chat], idle: true, now: t0.addingTimeInterval(-3594)) == chat)
    }

    @Test func settingsDefaultsAndOldFiles() throws {
        let old = try JSONCoding.decoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.promptOnCall)
        #expect(old.callPromptExcludedBundleIdentifiers.isEmpty)
        var settings = AppSettings()
        settings.promptOnCall = false
        settings.callPromptExcludedBundleIdentifiers = [chat]
        let back = try JSONCoding.decoder().decode(AppSettings.self, from: JSONCoding.encoder().encode(settings))
        #expect(!back.promptOnCall)
        #expect(back.callPromptExcludedBundleIdentifiers == [chat])
    }

    /// 本物の Core Audio の一覧を読む（許可は要らない）。対象がなければ読まずに空、あっても落ちない。
    @Test func micTargetsReadsWithoutPermission() throws {
        #expect(try AudioProcessList.micTargets([]).isEmpty)
        _ = try AudioProcessList.micTargets([chat])
    }
}
