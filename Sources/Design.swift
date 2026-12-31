import SwiftUI

enum PanelAppearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func toggled(system: ColorScheme) -> Self {
        (colorScheme ?? system) == .dark ? .light : .dark
    }
}

struct PanelTheme {
    let scheme: ColorScheme
    let highContrast: Bool

    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        let rgb = scheme == .dark ? dark : light
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    var canvas: Color { color(0xF7F8F4, 0x1B201F) }
    var surface: Color { color(0xFFFFFF, 0x262D2B) }
    var ink: Color { color(0x212B27, 0xEDF3EF) }
    var muted: Color { color(0x58675F, 0xA8B8AE) }
    var stroke: Color { highContrast ? boundary : color(0xE0E6DE, 0x38443D) }
    var boundary: Color { color(0x65776B, 0x82988B) }
    var track: Color { color(0xE8EEE7, 0x303B35) }
    var selectedSegment: Color { color(0xFFFFFF, 0x3C4A42) }
    var accent: Color { color(0x24694F, 0xA1E0BD) }
    var accentSurface: Color { color(0xDFEEE2, 0x304A3E) }
    var primaryAction: Color { color(0x206247, 0xA4DFBA) }
    var buttonInk: Color { color(0xFFFFFF, 0x172E23) }
    var amethyst: Color { color(0x654575, 0xDEC0EC) }
    var amethystSurface: Color { color(0xF0E8F5, 0x403447) }
    var amethystAction: Color { color(0x70517F, 0xD8BFE7) }
    var amethystButtonInk: Color { color(0xFFFFFF, 0x2D2035) }
    var attention: Color { color(0x875615, 0xF1C584) }
    var warningSurface: Color { color(0xFBF1DF, 0x3D3426) }
    var error: Color { color(0xB42318, 0xFDA4AF) }
    var hero: LinearGradient {
        LinearGradient(colors: [color(0xE0EFDF, 0x294437), color(0xEEE6F2, 0x3B303E)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct PanelButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, support, icon, reading(Color), groupedRow, tab(Bool) }

    let theme: PanelTheme
    var kind: Kind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, theme: theme, kind: kind)
    }

    private struct Surface: View {
        let configuration: ButtonStyle.Configuration
        let theme: PanelTheme
        let kind: Kind

        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hovering = false

        private var style: (ink: Color, background: Color, border: Color, fullWidth: Bool) {
            switch kind {
            case .primary:
                return (theme.buttonInk, theme.primaryAction, .clear, false)
            case .secondary:
                return (theme.accent, theme.surface, theme.boundary, false)
            case .support:
                return (theme.amethystButtonInk, theme.amethystAction, .clear, false)
            case .icon:
                return (theme.accent, .clear, theme.highContrast ? theme.boundary : .clear, false)
            case .reading(let background):
                return (theme.ink, background, theme.stroke, true)
            case .groupedRow:
                return (theme.ink, .clear, .clear, true)
            case .tab(let selected):
                return (selected ? theme.accent : theme.ink, selected ? theme.selectedSegment : .clear,
                        selected && theme.highContrast ? theme.boundary : .clear, true)
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 9)
            let icon = if case .icon = kind { true } else { false }
            let reading = if case .reading = kind { true } else { false }
            configuration.label
                .font(.body.weight(.medium))
                .multilineTextAlignment(.leading)
                .foregroundStyle(enabled ? style.ink : theme.muted)
                .fixedSize(horizontal: false, vertical: reading)
                .padding(.horizontal, icon ? 0 : 10)
                .padding(.vertical, reading ? 10 : icon ? 0 : 6)
                .frame(minWidth: icon ? 34 : nil, maxWidth: style.fullWidth ? .infinity : nil,
                       minHeight: icon ? 34 : 36, maxHeight: reading ? .infinity : nil,
                       alignment: reading ? .topLeading : .center)
                .background(enabled ? style.background : theme.canvas, in: shape)
                .background {
                    if case .tab(true) = kind, !theme.highContrast {
                        shape.fill(.black.opacity(0.08)).offset(y: 2)
                    }
                }
                .overlay {
                    if enabled && (hovering || configuration.isPressed) {
                        shape.fill(style.ink.opacity(configuration.isPressed ? 0.12 : 0.06)).allowsHitTesting(false)
                    }
                }
                .overlay {
                    shape.strokeBorder(focused ? theme.accent : style.border, lineWidth: focused ? 2 : 1)
                        .allowsHitTesting(false)
                }
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

struct PanelCard: ViewModifier {
    let theme: PanelTheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: shape)
            .overlay { shape.strokeBorder(theme.stroke).allowsHitTesting(false) }
    }
}

struct PanelField: ViewModifier {
    let theme: PanelTheme
    let focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        content.textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(theme.surface, in: shape)
            .overlay {
                shape.strokeBorder(focused ? theme.accent : theme.boundary, lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}

struct PanelActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8, content: content).fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6, content: content)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
