import AppKit
import SwiftUI

/// Style tokens for the popover, forwarded from the active `Theme`. The names come from the
/// original "receiver" design: phosphor = lit indicators, ivory = control text, glass = display.
@MainActor
enum HiFi {
    static var theme: Theme { Theme.current }
    static var rail: Color { theme.rail }
    static var glass: Color { theme.glass }
    /// Lit LEDs and segments (amber in Receiver, accent colour in Mac, blue in Tokyo Night).
    static var phosphor: Color { theme.accent }
    static var phosphorDim: Color { theme.accentDim }
    static var displayText: Color { theme.displayText }
    static var displayTextDim: Color { theme.displayTextDim }
    static var ivory: Color { theme.text }
    static var ivoryMuted: Color { theme.textMuted }
    static var ivoryFaint: Color { theme.faint }

    /// Display and faceplate lettering for the active theme.
    static func din(_ size: CGFloat) -> Font { theme.displayFont(size) }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension View {
    /// Phosphor glow for text and lit segments inside the display.
    @MainActor func phosphorGlow(_ on: Bool = true) -> some View {
        shadow(color: HiFi.phosphor.opacity(on && HiFi.theme.glow ? 0.55 : 0), radius: 3)
    }
}

/// Indicator lamp: lit amber with a glow, or a dark recessed dot.
struct LED: View {
    var on: Bool
    var size: CGFloat = 4

    var body: some View {
        Circle()
            .fill(on ? HiFi.phosphor : HiFi.theme.ledOff)
            .overlay(Circle().strokeBorder(HiFi.ivoryFaint, lineWidth: on ? 0 : 0.5))
            .frame(width: size, height: size)
            .shadow(color: HiFi.phosphor.opacity(on && HiFi.theme.glow ? 0.9 : 0), radius: 2.5)
    }
}

/// The display window: dark glass with a recessed bezel.
struct DisplayGlass<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: HiFi.theme.cornerRadius, style: .continuous)
                    .fill(HiFi.glass)
                    .overlay(alignment: .top) {
                        // Faint reflection along the top edge of the glass.
                        RoundedRectangle(cornerRadius: HiFi.theme.cornerRadius, style: .continuous)
                            .fill(LinearGradient(colors: [.white.opacity(0.05), .clear],
                                                 startPoint: .top, endPoint: .center))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: HiFi.theme.cornerRadius, style: .continuous)
                            .strokeBorder(HiFi.theme.glassBorder, lineWidth: 1)
                    )
                    .shadow(color: .white.opacity(0.06), radius: 0, y: 1)  // bezel lip
            }
    }
}

/// Segmented VFD-style bar. Optionally seekable: drag or click sets the fraction.
struct SegmentBar: View {
    var fraction: Double
    var segments = 40
    var height: CGFloat = 6
    var onSeek: ((Double) -> Void)?
    @ViewState private var dragFraction: Double?

    var body: some View {
        let f = min(max(dragFraction ?? fraction, 0), 1)
        let lit = Int((f * Double(segments)).rounded(.down))
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(0..<segments, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(i < lit ? HiFi.phosphor : HiFi.phosphorDim.opacity(0.35))
                }
            }
            .phosphorGlow(lit > 0)
            .contentShape(Rectangle())
            .gesture(onSeek == nil ? nil : DragGesture(minimumDistance: 0)
                .onChanged { dragFraction = min(max($0.location.x / geo.size.width, 0), 1) }
                .onEnded { g in
                    onSeek?(min(max(g.location.x / geo.size.width, 0), 1))
                    dragFraction = nil
                })
        }
        .frame(height: height)
    }
}

/// Rotary volume knob with an LED ring. Drag up/down or use the scroll wheel.
/// `onPreview` fires continuously (for the display readout); `onCommit` once settled.
struct VolumeKnob: View {
    let level: Int?
    let onPreview: (Int) -> Void
    let onCommit: (Int) -> Void

    @ViewState private var dragStart: Int?
    @ViewState private var preview: Int?
    @ViewState private var scrollCommit: Task<Void, Never>?

    private let sweep = 270.0  // degrees from min to max
    private let ledCount = 11

    var body: some View {
        let value = preview ?? level ?? 0
        let angle = -sweep / 2 + sweep * Double(value) / 100
        ZStack {
            // LED ring
            ForEach(0..<ledCount, id: \.self) { i in
                let a = -sweep / 2 + sweep * Double(i) / Double(ledCount - 1)
                LED(on: level != nil && Double(value) >= Double(i) * 100 / Double(ledCount - 1) && value > 0, size: 3)
                    .offset(y: -27)
                    .rotationEffect(.degrees(a))
            }
            // Knob body
            Circle()
                .fill(RadialGradient(colors: [HiFi.theme.knobTop, HiFi.theme.knobBottom],
                                     center: .init(x: 0.4, y: 0.3), startRadius: 2, endRadius: 26))
                .overlay(Circle().strokeBorder(HiFi.theme.glassBorder, lineWidth: 1))
                .overlay(Circle().inset(by: 1).strokeBorder(.white.opacity(0.07), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                .frame(width: 40, height: 40)
            // Pointer
            Capsule()
                .fill(HiFi.ivory)
                .frame(width: 2.5, height: 9)
                .offset(y: -12)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: 62, height: 62)
        .contentShape(Circle())
        .opacity(level == nil ? 0.4 : 1)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard let level else { return }
                    let start = dragStart ?? level
                    dragStart = start
                    set(start + Int((-g.translation.height / 1.6).rounded()))
                }
                .onEnded { _ in
                    dragStart = nil
                    if let p = preview { onCommit(p) }
                    preview = nil
                }
        )
        .overlay(ScrollWheelCatcher { delta in
            guard let level else { return }
            set((preview ?? level) + (delta > 0 ? 2 : -2))
            scrollCommit?.cancel()
            scrollCommit = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let p = preview else { return }
                onCommit(p)
                preview = nil
            }
        })
        .tip(L("Volume: drag up or down, or scroll"))
        .accessibilityElement()
        .accessibilityLabel(L("Volume"))
        .accessibilityValue(L("%d percent", value))
        .accessibilityAdjustableAction { direction in
            guard let level else { return }
            onCommit(min(max(level + (direction == .increment ? 5 : -5), 0), 100))
        }
    }

    private func set(_ v: Int) {
        let clamped = min(max(v, 0), 100)
        preview = clamped
        onPreview(clamped)
    }
}

/// Transparent view that reports vertical scroll-wheel/trackpad deltas.
private struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    final class CatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var accumulated: CGFloat = 0
        override func scrollWheel(with event: NSEvent) {
            accumulated += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.25 : 1)
            while abs(accumulated) >= 1 {
                onScroll?(accumulated > 0 ? 1 : -1)
                accumulated -= accumulated > 0 ? 1 : -1
            }
        }
        // Let clicks and drags fall through to the SwiftUI gesture underneath.
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
    }

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onScroll = onScroll
        return v
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.onScroll = onScroll }
}

/// Matte faceplate key: ivory icon, presses in slightly; an LED below shows on/off state.
struct FaceplateKey: View {
    let systemImage: String
    var led: Bool? = nil
    var size: CGFloat = 14
    var help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(HiFi.ivory)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 18)
                LED(on: led == true)
                    .opacity(led == nil ? 0 : 1)
            }
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .tip(help)
    }
}
