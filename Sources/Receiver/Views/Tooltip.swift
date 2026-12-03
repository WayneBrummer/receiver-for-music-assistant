import AppKit
import SwiftUI

/// How `.tip(L("…"))` behaves; chosen in Settings → Appearance.
enum TooltipStyle: String, CaseIterable, Identifiable {
    case system, styled, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: L("Standard")
        case .styled: L("Styled")
        case .off: L("Off")
        }
    }
}

/// Styled tooltips: a control marked with `.tip(L("…"))` reports its bounds while hovered;
/// `TooltipLayer` (installed once on the popover root) shows the bubble in its own floating
/// panel, so it can extend past the popover's edges instead of being clipped by them.
struct TipInfo: Equatable {
    let text: String
    let anchor: Anchor<CGRect>
    static func == (a: TipInfo, b: TipInfo) -> Bool { a.text == b.text }
}

struct TipKey: PreferenceKey {
    static let defaultValue: [TipInfo] = []
    static func reduce(value: inout [TipInfo], nextValue: () -> [TipInfo]) { value += nextValue() }
}

private struct TooltipStyleKey: EnvironmentKey {
    static let defaultValue = TooltipStyle.system
}

extension EnvironmentValues {
    var tooltipStyle: TooltipStyle {
        get { self[TooltipStyleKey.self] }
        set { self[TooltipStyleKey.self] = newValue }
    }
}

private struct TipModifier: ViewModifier {
    let text: String
    @Environment(\.tooltipStyle) private var style
    @ViewState private var shown = false
    @ViewState private var delay: Task<Void, Never>?

    func body(content: Content) -> some View {
        switch style {
        case .off:
            content.accessibilityHint(text)
        case .system:
            // AppKit tooltip on a tracking view: works in the menu bar panel, where SwiftUI's
            // `.help` and `.onHover` don't reliably fire.
            content.overlay(HoverTracker(toolTip: text, onHover: nil))
        case .styled:
            content
                .overlay(HoverTracker(toolTip: nil) { inside in
                    delay?.cancel()
                    guard inside else { return shown = false }
                    delay = Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled else { return }
                        shown = true
                    }
                })
                // Clicking means the user knows what it does; get out of the way.
                .simultaneousGesture(TapGesture().onEnded { delay?.cancel(); shown = false })
                .anchorPreference(key: TipKey.self, value: .bounds) { shown ? [TipInfo(text: text, anchor: $0)] : [] }
                .accessibilityHint(text)
        }
    }
}

extension View {
    /// Hover callback that also fires in the menu bar panel (SwiftUI's `onHover` doesn't reliably).
    func onTrackedHover(_ action: @escaping (Bool) -> Void) -> some View {
        overlay(HoverTracker(toolTip: nil, onHover: action))
    }
}

/// Transparent AppKit view that reports hover via an always-active tracking area (fires even
/// when the window isn't key) and can carry a native tooltip. Clicks pass straight through.
struct HoverTracker: NSViewRepresentable {
    let toolTip: String?
    let onHover: ((Bool) -> Void)?

    final class TrackingView: NSView {
        var onHover: ((Bool) -> Void)?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onHover = onHover
        view.toolTip = toolTip
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onHover = onHover
        view.toolTip = toolTip
    }
}

extension View {
    /// Hover tooltip following the user's tooltip setting (standard, styled, or off).
    func tip(_ text: String) -> some View { modifier(TipModifier(text: text)) }
}

/// Converts the hovered control's position to screen coordinates and drives `TooltipPanel`.
/// Install with `.overlayPreferenceValue(TipKey.self) { TooltipLayer(tips: $0) }`.
struct TooltipLayer: View {
    let tips: [TipInfo]
    @ViewState private var window: NSWindow?

    var body: some View {
        GeometryReader { geo in
            let target: CGRect? = tips.last.map {
                // `.global` is the window's content view space (top-left origin).
                geo[$0.anchor].offsetBy(dx: geo.frame(in: .global).minX, dy: geo.frame(in: .global).minY)
            }
            Color.clear
                .background(WindowReader { window = $0 })
                .onChange(of: TipPlacement(text: tips.last?.text, rect: target)) { _, placement in
                    guard let text = placement.text, let rect = placement.rect, let window else {
                        return TooltipPanel.shared.hide()
                    }
                    TooltipPanel.shared.show(text, around: rect, in: window)
                }
                .onDisappear { TooltipPanel.shared.hide() }
        }
        .allowsHitTesting(false)
    }
}

private struct TipPlacement: Equatable {
    let text: String?
    let rect: CGRect?
}

/// Hands back the hosting `NSWindow` of the view it's placed in.
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(view.window) }
    }
}

/// Borderless, click-through floating panel that shows one tooltip bubble on screen.
@MainActor
final class TooltipPanel {
    static let shared = TooltipPanel()
    /// Room around the bubble for its shadow.
    private let margin: CGFloat = 10
    private var panel: NSPanel?

    func show(_ text: String, around target: CGRect, in window: NSWindow) {
        guard let content = window.contentView else { return }
        let host = NSHostingView(rootView:
            TipBubble(text: text)
                .padding(margin)
                .themedColorScheme(HiFi.theme)
        )
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        self.panel = panel

        // Target rect: content-view coords (SwiftUI, top-left) → window → screen.
        let local = NSRect(x: target.minX, y: content.isFlipped ? target.minY : content.bounds.height - target.maxY,
                           width: target.width, height: target.height)
        let onScreen = window.convertToScreen(content.convert(local, to: nil))
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? onScreen.insetBy(dx: -1000, dy: -1000)

        let origin = Self.origin(for: onScreen, size: size, visible: visible, margin: margin)

        panel.contentView = host
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    /// Panel origin (screen coords, bottom-left) for a bubble of `size` around `target`: centred
    /// above it, flipped below when that would leave the screen, and kept inside horizontally.
    /// `size` includes `margin` of transparent shadow room on every side.
    nonisolated static func origin(for target: NSRect, size: NSSize, visible: NSRect, margin: CGFloat) -> NSPoint {
        var origin = NSPoint(x: target.midX - size.width / 2, y: target.maxY - margin + 4)
        if origin.y + size.height > visible.maxY { origin.y = target.minY - size.height + margin - 4 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        return origin
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.08
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        return panel
    }
}

/// The bubble itself, styled like the theme's display window.
struct TipBubble: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            LED(on: true, size: 3.5)
            Text(text)
                .font(HiFi.din(11))
                .foregroundStyle(HiFi.theme.faceplate == nil ? HiFi.ivory : HiFi.displayText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: 220)
        .fixedSize()
        .background {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            if HiFi.theme.faceplate == nil {
                shape.fill(.thickMaterial)
            } else {
                shape.fill(HiFi.glass)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: min(6, HiFi.theme.cornerRadius + 2), style: .continuous).strokeBorder(HiFi.phosphorDim, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }
}
