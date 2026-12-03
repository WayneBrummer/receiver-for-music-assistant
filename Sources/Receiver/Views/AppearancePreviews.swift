import SwiftUI

/// Clickable theme thumbnail for Settings: a miniature of the popover's display, keys and knob
/// drawn with `theme`'s own tokens (not `Theme.current`), so all themes can show side by side.
struct ThemeCard: View {
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                miniature
                    .themedColorScheme(theme)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25),
                                          lineWidth: selected ? 2.5 : 1)
                    )
                HStack(spacing: 4) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                    Text(theme.id.title).font(.callout.weight(selected ? .semibold : .regular))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var miniature: some View {
        let radius = min(theme.cornerRadius, 5)
        return VStack(alignment: .leading, spacing: 7) {
            // Display
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(theme.text.opacity(0.15)).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("One Night Only")).font(theme.displayFont(10)).foregroundStyle(theme.displayText)
                            .shadow(color: theme.accent.opacity(theme.glow ? 0.5 : 0), radius: 2)
                        Text(L("The Struts")).font(theme.displayFont(8)).foregroundStyle(theme.displayTextDim)
                    }
                    .lineLimit(1)
                }
                HStack(spacing: 1) {
                    ForEach(0..<18, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 0.5)
                            .fill(i < 7 ? theme.accent : theme.accentDim.opacity(0.4))
                            .frame(height: 3)
                    }
                }
            }
            .padding(6)
            .background(theme.glass, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 0.75))

            // Keys + knob
            HStack(spacing: 8) {
                Circle()
                    .fill(RadialGradient(colors: [theme.knobTop, theme.knobBottom], center: .init(x: 0.4, y: 0.3),
                                         startRadius: 1, endRadius: 9))
                    .overlay(Circle().strokeBorder(theme.glassBorder, lineWidth: 0.5))
                    .frame(width: 16, height: 16)
                ForEach(["backward.fill", "pause.fill", "forward.fill"], id: \.self) { symbol in
                    Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(theme.text)
                }
                Spacer(minLength: 0)
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(i == 0 ? theme.accent : theme.ledOff).frame(width: 3.5, height: 3.5)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let faceplate = theme.faceplate { faceplate } else { Rectangle().fill(.regularMaterial) }
        }
    }
}

/// Live tooltip preview for Settings: real keys you can hover, using the chosen style, plus a
/// still example of the styled bubble.
struct TooltipPreview: View {
    let style: TooltipStyle

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                FaceplateKey(systemImage: "heart", help: L("Add to Liked")) {}
                FaceplateKey(systemImage: "shuffle", led: true, help: L("Shuffle")) {}
                FaceplateKey(systemImage: "repeat", led: false, help: L("Repeat")) {}
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .themedBackground(HiFi.theme)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .themedColorScheme(HiFi.theme)

            switch style {
            case .styled:
                VStack(alignment: .leading, spacing: 4) {
                    TipBubble(text: L("Shuffle")).themedColorScheme(HiFi.theme)
                    Text(L("Hover the keys to try it.")).font(.caption).foregroundStyle(.secondary)
                }
            case .system:
                Text(L("Hover the keys for a standard macOS tooltip.")).font(.caption).foregroundStyle(.secondary)
            case .off:
                Text(L("Tooltips are off.")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .environment(\.tooltipStyle, style)
        .overlayPreferenceValue(TipKey.self) { TooltipLayer(tips: $0) }
    }
}
