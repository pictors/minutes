@preconcurrency import AVFoundation
import MinutesKit
import Observation
import os
import SwiftUI
import UIKit

/// 会議の音声を、アプリの外へ書き出すファイルにする（SPEC §5.7）。
/// 無料の利用者も、録った音声を持ち出せる（Mac の Minutes の「音声ファイルを取り込む」や、ほかのアプリで使う）。
///
/// - この iPhone にある録音は、走のファイル（ADTS の AAC）を順につなぐ（サーバーが 1 本にまとめるときと同じつなぎ方）。
///   なければ、サーバーで処理の終わった録音の音声を取る（Watch で録った会議など）。
/// - ADTS は長さの記録を持たず、開けないアプリもあるので、符号化し直さずに M4A に詰め直す（`AVAssetExportPresetPassthrough`）。
///   M4A には録音を始めた日時を作成日時として入れる（Mac の取り込みが会議の開始日時に使う。`AudioImport.probe`）。
///   詰め直せなかったら、つないだ .aac のまま渡す（手元にしかない音声を、書き出せないままにしない）。
/// - ファイルは一時フォルダに置き、次の書き出しの前に消す（端末に書き出しの写しをためない）。
///
/// 確認済みの API（iOS 27.2 の SDK）: `AVAssetExportSession.export(to:as:)`（async throws）、`AVAssetExportSession.metadata`。
/// macOS で ADTS 2 本をつないだ 148 秒の音声を詰め直し、長さと作成日時（`AVAsset.creationDate` の dateValue）が読み返せるのを確かめた。
enum AudioExport {
    enum ExportError: LocalizedError {
        case noAudio

        var errorDescription: String? { "書き出せる音声がありません" }
    }

    private static var root: URL {
        FileManager.default.temporaryDirectory.appending(path: "minutes-export", directoryHint: .isDirectory)
    }

    /// 書き出しの写しを消す（会議を消した・ログアウトした・アカウントを消したとき。消したはずの音声を端末に残さない）。
    static func clear() {
        try? FileManager.default.removeItem(at: root)
    }

    /// 書き出すファイルを作って、その場所を返す。
    /// - Parameters:
    ///   - runs: この iPhone にある走のファイル（録った順）。空なら `remoteID` の音声をサーバーから取る。
    static func prepare(title: String?, startedAt: Date, runs: [URL], remoteID: String?, client: MinutesCloudClient) async throws -> URL {
        let directory = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = fileName(title: title, startedAt: startedAt)
        let source = directory.appending(path: "source.aac")
        if !runs.isEmpty {
            try await Task.detached(priority: .userInitiated) { try concatenate(runs, to: source) }.value
        } else if let remoteID {
            try await client.downloadAudio(recordingID: remoteID, to: source)
        } else {
            throw ExportError.noAudio
        }
        try Task.checkCancellation()
        // サーバーの音声は M4A のこともある（ほかの道で上げた音声）。そのまま渡す
        if isMPEG4(source) {
            let destination = directory.appending(path: "\(name).m4a")
            try FileManager.default.moveItem(at: source, to: destination)
            return destination
        }
        let packed = directory.appending(path: "\(name).m4a")
        do {
            try await repack(source, to: packed, startedAt: startedAt)
            try? FileManager.default.removeItem(at: source)
            return packed
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.audio.error("audio export: repack failed, sharing the ADTS file: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: packed)
            let fallback = directory.appending(path: "\(name).aac")
            try FileManager.default.moveItem(at: source, to: fallback)
            return fallback
        }
    }

    /// ファイルの名前（拡張子なし）: 題名があれば題名、なければ「Minutes 2026-11-28 1030」。
    /// ファイルの名前に使えない字（/ : と改行など）は空白にし、長い題名は 80 字で切る。
    static func fileName(title: String?, startedAt: Date) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)
        let cleaned = (title ?? "")
            .components(separatedBy: forbidden).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if !cleaned.isEmpty { return String(cleaned.prefix(80)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "Minutes \(formatter.string(from: startedAt))"
    }

    /// 走のファイルを順につなぐ（ADTS はそのままつなげる）。大きなファイルを一度にメモリへ読まない。
    private static func concatenate(_ runs: [URL], to destination: URL) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var written = 0
        for run in runs {
            let input = try FileHandle(forReadingFrom: run)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
                written += chunk.count
            }
        }
        guard written > 0 else { throw ExportError.noAudio }
    }

    private static func isMPEG4(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count >= 8 else { return false }
        return head[head.startIndex + 4..<head.startIndex + 8].elementsEqual("ftyp".utf8)
    }

    /// 符号化し直さずに M4A に詰め直し、録音を始めた日時を作成日時として入れる。
    private static func repack(_ source: URL, to destination: URL, startedAt: Date) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let created = AVMutableMetadataItem()
        created.identifier = .commonIdentifierCreationDate
        created.value = ISO8601DateFormatter().string(from: startedAt) as NSString
        created.extendedLanguageTag = "und"
        session.metadata = [created]
        try await session.export(to: destination, as: .m4a)
    }
}

/// 音声の書き出しの進み（会議の画面と一覧の行の長押しで共通）。用意ができたら `file` を置き、画面が共有のシートを出す。
@MainActor
@Observable
final class AudioExporter {
    struct File: Identifiable {
        let id = UUID()
        let url: URL
    }

    private(set) var isPreparing = false
    var file: File?
    var error: String?
    private var task: Task<Void, Never>?

    func start(_ item: MeetingItem, model: PhoneModel) {
        guard !isPreparing, let source = model.audioExportSource(item) else { return }
        isPreparing = true
        error = nil
        let client = model.client
        task = Task {
            defer { isPreparing = false }
            do {
                let url = try await AudioExport.prepare(title: item.title, startedAt: item.startedAt, runs: source.runs,
                                                        remoteID: source.remoteID, client: client)
                guard !Task.isCancelled else { return }
                file = File(url: url)
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// 用意をやめ、出ているシートを閉じる（録音が始まったとき）
    func reset() {
        task?.cancel()
        file = nil
        error = nil
    }
}

/// iOS の共有のシート（AirDrop・ファイルに保存・ほかのアプリ）。
private struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct AudioExportModifier: ViewModifier {
    @Bindable var exporter: AudioExporter

    func body(content: Content) -> some View {
        content
            .overlay {
                if exporter.isPreparing {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("音声を用意しています…")
                            .font(.callout.weight(.medium))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: .capsule)
                    .transition(.opacity)
                    .accessibilityElement(children: .combine)
                }
            }
            .animation(Motion.layout, value: exporter.isPreparing)
            .sheet(item: $exporter.file) { file in
                ActivityView(url: file.url)
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }
            .alert("音声を書き出せませんでした", isPresented: Binding(get: { exporter.error != nil }, set: { if !$0 { exporter.error = nil } })) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text(exporter.error ?? "")
            }
    }
}

extension View {
    /// 音声の書き出しの用意中の表示・共有のシート・失敗の知らせを付ける。
    func audioExport(_ exporter: AudioExporter) -> some View {
        modifier(AudioExportModifier(exporter: exporter))
    }
}
