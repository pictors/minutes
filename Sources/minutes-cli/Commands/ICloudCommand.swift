import CloudKit
import CryptoKit
import Foundation
import MinutesCore

/// iCloud（CloudKit）の経路の確かめ用（SPEC §4.6）。iCloud の entitlements がある実行ファイルでだけ働く
/// （ふつうの minutes-cli にはない。プロビジョニングプロファイルを入れて署名したバンドルの中に置いたときだけ）。
///   minutes-cli icloud status
///   minutes-cli icloud put <音声ファイル> [--title <題名>] [--source iphone|watch] [--chunk <バイト>] [--runs <数>] [--unfinished]
///   minutes-cli icloud pull --db <path> --audio-root <dir> [--retention-days <日>] [--device <名前>] [--process]
///   minutes-cli icloud show <client_id>
///   minutes-cli icloud delete <client_id>
/// `put` は、iPhone・Watch の Minutes と同じ型で録音を置く（音声を区切りに分け、終わりの印を付ける）。
/// `pull` は、アプリと同じ取り込み（会議と後処理の依頼を作るところまで）。試すときは必ず --db と --audio-root を付ける。
/// `--process` を付けると、取り込んだ会議をローカルの文字起こしで後処理まで通す（要約と書き出しはしない）。
enum ICloudCommand {
    static let spec = ArgumentSpec(options: ["title", "source", "chunk", "runs", "db", "audio-root", "retention-days", "device"], flags: ["unfinished", "process"])

    static func run(_ arguments: [String]) async throws {
        let parsed = try ArgumentParser.parse(arguments, spec: spec)
        guard let action = parsed.positionals.first else { throw ArgumentError.missingPositional("icloud <status|put|pull|show|delete>") }
        guard ICloudAvailability.isEntitled else {
            Console.out("この実行ファイルには iCloud の entitlements がありません（プロビジョニングプロファイルを入れて署名したバンドルの中でだけ使えます）。")
            exit(1)
        }
        let writer = ICloudRecordingWriter()
        switch action {
        case "status":
            let status = try await writer.accountStatus()
            Console.out("iCloud のアカウント: \(status == .available ? "使えます" : "使えません（\(status.rawValue)）")")
        case "put":
            guard parsed.positionals.count > 1 else { throw ArgumentError.missingPositional("icloud put <音声ファイル>") }
            let data = try Data(contentsOf: URL(fileURLWithPath: parsed.positionals[1]))
            let chunk = max(1, Int(parsed.value("chunk") ?? "") ?? 1_000_000)
            let runCount = max(1, Int(parsed.value("runs") ?? "") ?? 1)
            let clientID = UUID().uuidString.lowercased()
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("minutes-icloud-put-\(clientID)")
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            try await writer.ensureZone()
            try await writer.begin(clientID: clientID, source: parsed.value("source") ?? "iphone", startedAt: Date(), title: parsed.value("title"))
            var parts: [ICloudRecording.Part] = []
            let started = Date()
            // 同じ音声を走の数だけ並べる（中断で分かれた録音の代わり）
            for run in 0..<runCount {
                var offset = 0
                while offset < data.count {
                    let piece = data.subdata(in: offset..<min(data.count, offset + chunk))
                    let part = ICloudRecording.Part(run: run, offset: offset, size: piece.count,
                                                    sha256: SHA256.hash(data: piece).map { String(format: "%02x", $0) }.joined())
                    let file = scratch.appendingPathComponent("part")
                    try piece.write(to: file)
                    try await writer.savePart(part, of: clientID, file: file)
                    parts.append(part)
                    offset += piece.count
                }
            }
            if !parsed.has("unfinished") {
                // 端末の送る側と同じ欄をすべて書く（走ごとの開始・長さ・バイト数）
                let runs = (0..<runCount).map { #"{"index":\#($0),"startedAt":"\#(ISO8601DateFormatter().string(from: Date()))","durationSeconds":0,"bytes":\#(data.count)}"# }
                try await writer.finish(clientID: clientID, durationSeconds: 0, parts: parts, runs: "[" + runs.joined(separator: ",") + "]")
            }
            Console.out(String(format: "put %@（区切り %d、%d bytes、%.1f 秒）%@", clientID, parts.count, data.count * runCount,
                               Date().timeIntervalSince(started), parsed.has("unfinished") ? " 終わりの印なし" : ""))
        case "pull":
            guard let db = parsed.value("db"), let root = parsed.value("audio-root") else {
                throw ArgumentError.missingPositional("icloud pull --db <path> --audio-root <dir>")
            }
            guard let source = CloudKitRecordingSource() else { exit(1) }
            let store = try Store.open(at: URL(fileURLWithPath: db))
            let device = try parsed.value("device") ?? store.iCloudDeviceID()
            let report = try await ICloudMeetingImport.pull(source: source, store: store, audioRoot: URL(fileURLWithPath: root, isDirectory: true),
                                                            device: device, retentionDays: Int(parsed.value("retention-days") ?? "") ?? 7)
            Console.out("取り込み: \(report.imported.count) 件（録音中・送信中 \(report.pending) 件、取り込めず \(report.failures.count) 件、iCloud から消した音声 \(report.purged) 件）")
            for meeting in report.imported { Console.out("  \(meeting.id)  \(meeting.title)  \(meeting.platform ?? "")  題名を要約に付けさせる: \(meeting.titleAuto)") }
            for failure in report.failures { Console.out("  取り込めません: \(failure.clientID) — \(failure.message)") }
            if let interruption = report.interruption { Console.out("途中でやめました: \(interruption)") }
            guard parsed.has("process") else { return }
            let providers = PipelineProviders(cloud: nil, local: LocalTranscriber(), summarizer: nil,
                                              exportDirectory: URL(fileURLWithPath: root).appendingPathComponent("export"))
            let pipeline = PostProcessPipeline(store: store, providers: providers)
            for meeting in report.imported {
                _ = try await pipeline.run(meetingId: meeting.id)
                let done = try store.meeting(id: meeting.id)
                let segments = try store.segments(meetingId: meeting.id, source: .final)
                Console.out("  \(meeting.id)  \(done?.status ?? "?")  言語 \(done?.language ?? "-")  発話 \(segments.count)  先頭「\(Log.preview(segments.first?.text ?? ""))」")
            }
        case "show":
            guard parsed.positionals.count > 1 else { throw ArgumentError.missingPositional("icloud show <client_id>") }
            guard let recording = try await writer.recording(clientID: parsed.positionals[1]) else {
                Console.out("ありません")
                return
            }
            Console.out("finished: \(recording.finished)、区切り: \(recording.parts.count)、claimedBy: \(recording.claimedBy ?? "-")、receivedAt: \(recording.receivedAt.map { "\($0)" } ?? "-")、purgeAfter: \(recording.purgeAfter.map { "\($0)" } ?? "-")")
            // 区切りが iCloud に残っているか（1 つ目だけ見る）
            if let first = recording.parts.first, let source = CloudKitRecordingSource() {
                let probe = FileManager.default.temporaryDirectory.appendingPathComponent("minutes-icloud-probe-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: probe) }
                do {
                    try await source.download(first, of: recording.clientID, to: probe)
                    Console.out("音声: iCloud にあります")
                } catch {
                    Console.out("音声: iCloud にありません")
                }
            }
        case "delete":
            guard parsed.positionals.count > 1 else { throw ArgumentError.missingPositional("icloud delete <client_id>") }
            try await writer.delete(clientID: parsed.positionals[1])
            Console.out("消しました")
        default:
            throw ArgumentError.missingPositional("icloud <status|put|pull|show|delete>")
        }
    }
}
