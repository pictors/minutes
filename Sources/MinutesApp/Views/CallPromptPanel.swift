import AppKit
import SwiftUI

/// 予定のない通話を見つけたときに尋ねる内容（SPEC §6.2）。
struct CallPrompt: Equatable {
    /// 通話しているアプリ（録音対象アプリの bundle id）
    var target: String
    var appName: String
    /// いまの時間帯にカレンダーの会議があれば、その名前（録音にもその予定を付ける）
    var meetingTitle: String?

    var title: String {
        if let meetingTitle, !meetingTitle.isEmpty { return "「\(meetingTitle)」を録音しますか？" }
        return "\(appName) の通話を録音しますか？"
    }
}

/// 尋ねる窓の中身。記号・問いと録音の告知の一言・「録音を開始」・尋ねない設定のメニュー・閉じる。
struct CallPromptView: View {
    let prompt: CallPrompt
    var onStart: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onMuteApp: () -> Void = {}
    var onDisable: () -> Void = {}

    static let height: CGFloat = 56

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: BrandAssets.mark)
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .foregroundStyle(Palette.periwinkle)
                .frame(width: 20 * 354 / 297, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("参加者に録音を伝えてから始めてください")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: 300, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 6)
            Button(action: onStart) {
                HStack(spacing: 8) {
                    PillGlyph(kind: .record, size: 22)
                    Text("録音を開始")
                }
            }
            .buttonStyle(PillButtonStyle(height: 34))
            .help("この通話の録音を始めます")
            Menu {
                Button("\(prompt.appName) では尋ねない", action: onMuteApp)
                Button("通話を見つけても尋ねない", action: onDisable)
            } label: {
                CallPromptIcon(systemName: "chevron.down")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("尋ねない設定")
            Button(action: onDismiss) {
                CallPromptIcon(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("閉じる（この通話ではもう尋ねません）")
            .accessibilityLabel("閉じる")
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(height: CallPromptView.height)
        .overlay { Capsule().strokeBorder(Surface.hairline) }
        .fixedSize()
    }
}

/// 窓の右の小さい丸いボタンの見た目（メニューと閉じる）。
private struct CallPromptIcon: View {
    let systemName: String
    @State private var hovering = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .background(hovering ? Surface.pressed : Surface.raised, in: .circle)
            .contentShape(.circle)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}

/// 前に出ても、会議アプリからキーボードもアクティブも奪わない窓。
private final class CallPromptWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// アクティブでないアプリの窓でも、最初のクリックでボタンが押せるようにする。
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 尋ねる窓（画面の上の中央に浮く小さなカプセル）を出し入れする。通知は集中モードで隠れることがあるので、窓で出す（SPEC §6.2）。
@MainActor
final class CallPromptPanelController {
    var onStart: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onMuteApp: () -> Void = {}
    var onDisable: () -> Void = {}

    private var window: CallPromptWindow?
    private var shown: CallPrompt?
    /// 出し入れの世代（引っ込める動きの途中で出し直したら、古い片づけを捨てる）
    private var generation = 0

    var isVisible: Bool { shown != nil }

    func show(_ prompt: CallPrompt) {
        guard prompt != shown else { return }
        generation += 1
        let wasVisible = shown != nil
        shown = prompt
        let window = self.window ?? makeWindow()
        self.window = window
        let host = FirstMouseHostingView(rootView: CallPromptView(
            prompt: prompt,
            onStart: { [weak self] in self?.onStart() },
            onDismiss: { [weak self] in self?.onDismiss() },
            onMuteApp: { [weak self] in self?.onMuteApp() },
            onDisable: { [weak self] in self?.onDisable() }
        ))
        let size = host.fittingSize
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = CallPromptPanelController.capsuleMask(height: size.height)
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        window.contentView = effect

        let frame = CallPromptPanelController.frame(for: size)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if wasVisible {
            window.setFrame(frame, display: true)
            window.alphaValue = 1
        } else {
            // 上から少し降りながら現れる（Reduce Motion ではフェードだけ）
            window.setFrame(reduceMotion ? frame : frame.offsetBy(dx: 0, dy: 10), display: true)
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
                window.animator().setFrame(frame, display: true)
            }
        }
        window.invalidateShadow()
    }

    func hide() {
        guard shown != nil, let window else { return }
        shown = nil
        generation += 1
        let closing = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == closing else { return }
                window.orderOut(nil)
                window.contentView = nil
            }
        })
    }

    private func makeWindow() -> CallPromptWindow {
        let window = CallPromptWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isFloatingPanel = true
        window.level = .statusBar
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.animationBehavior = .none
        // どの操作スペースにも、フルスクリーンの会議アプリの上にも出す
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.setAccessibilityLabel("Minutes: 録音の確認")
        return window
    }

    /// ポインタのある画面（会議の窓を触ったばかりの画面）の上の中央。メニューバーのすぐ下。
    private static func frame(for size: NSSize) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.maxY - size.height - 10).rounded(), width: size.width, height: size.height)
    }

    /// カプセルの形の抜き型（幅に合わせて中央が伸びる）。
    private static func capsuleMask(height: CGFloat) -> NSImage {
        let radius = height / 2
        let image = NSImage(size: NSSize(width: height + 1, height: height), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
