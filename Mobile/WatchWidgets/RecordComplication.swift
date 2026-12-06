import SwiftUI
import WidgetKit

/// 文字盤のコンプリケーション「録音」（SPEC §5.7）。押すとアプリが開き、録音を始める（`widgetURL` → アプリの `onOpenURL` → `QuickRecord`）。
/// 中身は変わらないので、タイムラインは 1 つの項目だけで、更新しない。
/// 絵は Minutes のマーク（Mobile/Brand の輪郭）を 1 色で塗る。色を絞った文字盤（Hermès など）は、コンプリケーションを 1 色にするので、
/// 前の「赤い円に白い点」は点が円と同じ色になって消え、暗い丸だけになっていた（2026-12-06、実機）。形だけで読める絵にする。
/// 確認済み（Xcode 27.2 の watchOS 27.2 SDK の WidgetKit・SwiftUI の swiftinterface）: `View.widgetURL(_:)`（watchOS 9 から）、
/// `AccessoryWidgetBackground`・`widgetAccentable(_:)`・`widgetLabel(_:)`（watchOS 9 から）、`WidgetFamily.accessoryCorner`、
/// `containerBackground(for:alignment:content:)`（watchOS 10 から）。
struct RecordComplication: Widget {
    static let kind = "jp.pictors.minutes.watch.record"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: Provider()) { _ in
            RecordComplicationView()
                .widgetURL(QuickRecord.url)
                .containerBackground(for: .widget) { WidgetPalette.card }
        }
        .configurationDisplayName("録音")
        .description("押すと Minutes で会議の録音を始めます。")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }

    struct Entry: TimelineEntry {
        let date: Date
    }

    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry {
            Entry(date: Date())
        }

        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
            completion(Entry(date: Date()))
        }

        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            completion(Timeline(entries: [Entry(date: Date())], policy: .never))
        }
    }
}

private struct RecordComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCorner:
            MarkGlyph()
                .widgetLabel("録音")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Minutes で録音を始める")
        case .accessoryRectangular:
            HStack(spacing: 8) {
                MarkGlyph()
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Minutes")
                        .font(.headline)
                        .widgetAccentable()
                    Text("押して録音を始める")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Minutes で録音を始める")
        case .accessoryInline:
            Label("Minutes で録音", systemImage: "record.circle.fill")
        default:
            ZStack {
                AccessoryWidgetBackground()
                MarkGlyph()
                    .padding(11)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Minutes で録音を始める")
        }
    }
}

/// Minutes のマーク。重ねる形を持たない 1 色の塗りなので、色を絞った文字盤でも形が残る（文字盤の色合いを受ける）。
private struct MarkGlyph: View {
    var body: some View {
        BrandShape(part: .mark)
            .fill(WidgetPalette.periwinkle, style: FillStyle(eoFill: true))
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}
