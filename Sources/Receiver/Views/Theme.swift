import AppKit
import SwiftUI

/// A complete look for the popover. Views read colours and fonts through `HiFi`, which
/// forwards to `Theme.current`; the root view is re-identified on theme change so
/// everything redraws with the new values.
struct Theme: Identifiable, Equatable {
    enum ID: String, CaseIterable, Identifiable {
        case receiver, mac, tokyoNight, classicAmp
        var id: String { rawValue }
        var title: String {
            switch self {
            case .receiver: "Receiver"
            case .mac: "Mac"
            case .tokyoNight: "Tokyo Night"
            case .classicAmp: "Classic Amp"
            }
        }
    }

    let id: ID
    /// Panel background; `nil` uses the system material (vibrancy).
    let faceplate: Color?
    let rail: Color
    let glass: Color
    let glassBorder: Color
    /// Lit LEDs, progress segments, focus rings.
    let accent: Color
    let accentDim: Color
    let displayText: Color
    let displayTextDim: Color
    let text: Color
    let textMuted: Color
    let faint: Color
    let ledOff: Color
    let knobTop: Color
    let knobBottom: Color
    let glow: Bool
    /// `nil` follows the system appearance.
    let colorScheme: ColorScheme?
    let displayFontName: [String]
    let displayWeight: Font.Weight
    /// Corner radius for the display, key strip and panels (boxy themes use ~2).
    var cornerRadius: CGFloat = 9
    /// Monospaced faces run wider than DIN/SF; tighten them where space is fixed (source keys).
    var isMonospaced = false

    func displayFont(_ size: CGFloat) -> Font {
        for name in displayFontName where NSFont(name: name, size: size) != nil {
            return .custom(name, size: size)
        }
        return displayFontName.isEmpty
            ? .system(size: size, weight: displayWeight)
            : .system(size: size, weight: displayWeight, design: .monospaced)
    }

    static func == (a: Theme, b: Theme) -> Bool { a.id == b.id }

    /// Graphite faceplate with an amber phosphor display.
    static let receiver = Theme(
        id: .receiver,
        faceplate: Color(hex: 0x25231F),
        rail: Color(hex: 0x2F2C28),
        glass: Color(hex: 0x0E1210),
        glassBorder: .black.opacity(0.7),
        accent: Color(hex: 0xFFB547),
        accentDim: Color(hex: 0x6E5330),
        displayText: Color(hex: 0xFFB547),
        displayTextDim: Color(hex: 0xFFB547).opacity(0.62),
        text: Color(hex: 0xDCD5C8),
        textMuted: Color(hex: 0xDCD5C8).opacity(0.55),
        faint: Color(hex: 0xDCD5C8).opacity(0.08),
        ledOff: .black.opacity(0.45),
        knobTop: Color(hex: 0x3A3631),
        knobBottom: Color(hex: 0x24221F),
        glow: true,
        colorScheme: .dark,
        displayFontName: ["DINAlternate-Bold"],
        displayWeight: .bold
    )

    /// Native macOS: system material, system accent colour, SF Pro; follows light/dark mode.
    static let mac = Theme(
        id: .mac,
        faceplate: nil,
        rail: Color(nsColor: .labelColor).opacity(0.07),
        glass: Color(nsColor: .labelColor).opacity(0.05),
        glassBorder: Color(nsColor: .separatorColor),
        accent: .accentColor,
        accentDim: Color.accentColor.opacity(0.28),
        displayText: Color(nsColor: .labelColor),
        displayTextDim: Color(nsColor: .secondaryLabelColor),
        text: Color(nsColor: .labelColor),
        textMuted: Color(nsColor: .secondaryLabelColor),
        faint: Color(nsColor: .quaternaryLabelColor),
        ledOff: Color(nsColor: .tertiaryLabelColor).opacity(0.5),
        knobTop: Color(nsColor: .controlColor),
        knobBottom: Color(nsColor: .controlColor).opacity(0.85),
        glow: false,
        colorScheme: nil,
        displayFontName: [],
        displayWeight: .semibold
    )

    /// Omarchy's Tokyo Night: storm-blue panel, blue/magenta display, CaskaydiaMono.
    static let tokyoNight = Theme(
        id: .tokyoNight,
        faceplate: Color(hex: 0x1A1B26),
        rail: Color(hex: 0x24283B),
        glass: Color(hex: 0x16161E),
        glassBorder: Color(hex: 0x292E42),
        accent: Color(hex: 0x7AA2F7),
        accentDim: Color(hex: 0x3B4261),
        displayText: Color(hex: 0x7AA2F7),
        displayTextDim: Color(hex: 0xBB9AF7),
        text: Color(hex: 0xC0CAF5),
        textMuted: Color(hex: 0x737AA2),
        faint: Color(hex: 0x292E42),
        ledOff: Color(hex: 0x292E42),
        knobTop: Color(hex: 0x2F334D),
        knobBottom: Color(hex: 0x1F2335),
        glow: true,
        colorScheme: .dark,
        displayFontName: ["CaskaydiaMonoNF-Bold", "CaskaydiaMonoNF-Regular", "JetBrainsMonoNF-Bold", "JetBrainsMonoNF-Regular"],
        displayWeight: .bold,
        isMonospaced: true
    )

    /// Late-90s desktop player (inspired by classic Winamp): gunmetal panel, black LCD with
    /// green text, silver knob, boxy corners, Andale Mono.
    static let classicAmp = Theme(
        id: .classicAmp,
        faceplate: Color(hex: 0x29293A),
        rail: Color(hex: 0x3C3C50),
        glass: Color(hex: 0x000000),
        glassBorder: Color(hex: 0x5C5C74),
        accent: Color(hex: 0x00E000),
        accentDim: Color(hex: 0x0E3A0E),
        displayText: Color(hex: 0x00FF00),
        displayTextDim: Color(hex: 0x00B400),
        text: Color(hex: 0xDADAE4),
        textMuted: Color(hex: 0x9090A8),
        faint: Color(hex: 0x3C3C50),
        ledOff: Color(hex: 0x123018),
        knobTop: Color(hex: 0xC4C4D0),
        knobBottom: Color(hex: 0x5A5A6C),
        glow: true,
        colorScheme: .dark,
        displayFontName: ["AndaleMono", "Monaco"],
        displayWeight: .regular,
        cornerRadius: 2,
        isMonospaced: true
    )

    static let all: [Theme] = [.receiver, .mac, .tokyoNight, .classicAmp]
    static func with(_ id: ID) -> Theme { all.first { $0.id == id } ?? .receiver }

    /// Active theme; set by the store from settings.
    @MainActor static var current: Theme = .receiver
}

extension View {
    /// Applies the theme's forced appearance, or leaves the system appearance alone.
    @ViewBuilder func themedColorScheme(_ theme: Theme) -> some View {
        if let scheme = theme.colorScheme { environment(\.colorScheme, scheme) } else { self }
    }

    /// Panel background: solid faceplate, or system material for the Mac theme.
    @ViewBuilder func themedBackground(_ theme: Theme) -> some View {
        if let faceplate = theme.faceplate { background(faceplate) } else { background(.regularMaterial) }
    }
}
