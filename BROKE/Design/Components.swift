// BROKE/Design/Components.swift
// Direction C kit: double-bezel cards, pills, island buttons. Colours come only from ThemeManager.
import SwiftUI

// MARK: - Press

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Bezel

/// Outer tray: shell tint, hairline ring, 5 pt padding, 28 pt radius.
struct BezelShell<Content: View>: View {
    @EnvironmentObject var theme: ThemeManager
    let title: String?
    let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.jakarta(13, .bold))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            }
            content
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(theme.shell))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(theme.ring, lineWidth: 1))
    }
}

private struct BezelCoreBackground: ViewModifier {
    @EnvironmentObject var theme: ThemeManager
    let fill: Color?

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(fill ?? theme.core)
                .overlay(
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [theme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                )
        )
    }
}

extension View {
    /// Inner plate of a bezel: core fill, 23 pt radius, top highlight.
    func bezelCore(fill: Color? = nil) -> some View {
        modifier(BezelCoreBackground(fill: fill))
    }
}

/// Shell + one core: the standard C card.
struct BezelCard<Content: View>: View {
    let title: String?
    let padding: CGFloat
    /// Draw the theme's faint pattern (Penguin ice, Dragon scales) behind the content.
    let textured: Bool
    let content: Content

    init(title: String? = nil, padding: CGFloat = 16, textured: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.padding = padding
        self.textured = textured
        self.content = content()
    }

    var body: some View {
        BezelShell(title: title) {
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { if textured { ThemeTexture() } }
                .bezelCore()
        }
    }
}

// MARK: - Labels

struct Eyebrow: View {
    enum Tone { case neutral, ok, warn }
    @EnvironmentObject var theme: ThemeManager
    let text: String
    let tone: Tone

    init(_ text: String, tone: Tone = .neutral) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Text(text.uppercased())
            .font(.jakarta(10, .semibold))
            // Letter-spacing pulls Thai vowel and tone marks off their consonants, so track Latin only.
            .tracking(text.allSatisfy(\.isASCII) ? 1.6 : 0)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(tone == .ok ? theme.okFg : tone == .warn ? theme.warnFg : theme.muted)
            .background(Capsule().fill(tone == .ok ? theme.okBg : tone == .warn ? theme.warnBg : theme.pillBg))
    }
}

// MARK: - Buttons

/// Primary action: ink capsule with a trailing accent circle.
struct IslandButton: View {
    @EnvironmentObject var theme: ThemeManager
    let title: String
    let systemImage: String
    let isBusy: Bool
    let action: () -> Void

    init(_ title: String, systemImage: String, isBusy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isBusy = isBusy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.jakarta(16, .bold))
                Spacer(minLength: 12)
                ZStack {
                    Circle().fill(theme.accent)
                    if isBusy {
                        ProgressView().tint(theme.onAccent).transition(.opacity)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(theme.onAccent)
                            .transition(.opacity)
                    }
                }
                .frame(width: 48, height: 48)
                .motion(Motion.snappy, value: isBusy)
            }
            .padding(.leading, 24)
            .padding(.trailing, 6)
            .frame(height: 60)
            .foregroundStyle(theme.bg)
            .background(Capsule().fill(theme.ink))
            .shadow(color: .black.opacity(0.18), radius: 20, y: 12)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(isBusy)
    }
}

/// Secondary action: soft capsule.
struct PillButton: View {
    @EnvironmentObject var theme: ThemeManager
    let title: String
    let systemImage: String?
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .medium)) }
                Text(title).font(.jakarta(13, .semibold))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(theme.ink)
            .background(Capsule().fill(theme.pillBg))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

/// Hide-keyboard + one action, floating on top of the keyboard over a soft fade. Stands in for the
/// system keyboard toolbar, whose iOS 26 glass bubbles sit see-through over the form.
struct KeyboardBar: View {
    @EnvironmentObject var theme: ThemeManager
    let title: String
    let systemImage: String
    let isDisabled: Bool
    let onDone: () -> Void
    let action: () -> Void

    var body: some View {
        HStack {
            Button(action: onDone) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(theme.core))
                    .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Hide keyboard")
            Spacer()
            Button(action: action) {
                HStack(spacing: 8) {
                    Text(title).font(.jakarta(15, .bold))
                    Image(systemName: systemImage).font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(theme.onAccent)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(Capsule().fill(theme.accent))
                .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.5 : 1)
            // Opaque backing so the dimmed pill doesn't show the form scrolling under it.
            .background(Capsule().fill(theme.bg))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .background {
            // Fade the form out under the buttons instead of cutting it off with a hard edge.
            LinearGradient(stops: [.init(color: theme.bg.opacity(0), location: 0),
                                   .init(color: theme.bg, location: 0.55)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Segmented

struct PillSegmented<T: Hashable>: View {
    @EnvironmentObject var theme: ThemeManager
    @Binding var selection: T
    let options: [(T, String)]
    @Namespace private var ns
    @State private var tick = 0

    init(selection: Binding<T>, options: [(T, String)]) {
        self._selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let value = options[i].0
                let selected = value == selection
                Button {
                    guard !selected else { return }
                    withMotion(Motion.snappy) { selection = value }
                    tick += 1
                } label: {
                    Text(options[i].1)
                        .font(.jakarta(14, .semibold))
                        .lineLimit(1)
                        .foregroundStyle(selected ? theme.ink : theme.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(theme.core)
                                    .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                                    .padding(.vertical, 2)
                                    .matchedGeometryEffect(id: "thumb", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Capsule().fill(theme.shell))
        .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: tick)
    }
}

// MARK: - Switch

struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        PillSwitch(configuration: configuration)
    }
}

private struct PillSwitch: View {
    @EnvironmentObject var theme: ThemeManager
    let configuration: ToggleStyleConfiguration

    var body: some View {
        let isOn = configuration.isOn
        Button {
            withMotion(Motion.snappy) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                Capsule()
                    .fill(isOn ? theme.accent : theme.bar)
                    .frame(width: 52, height: 32)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                            .frame(width: 26, height: 26)
                            .padding(3)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - Category icon

struct CategoryIcon: View {
    let systemImage: String
    let hex: String
    let size: CGFloat
    let selected: Bool

    init(systemImage: String, hex: String, size: CGFloat = 38, selected: Bool = false) {
        self.systemImage = systemImage
        self.hex = hex
        self.size = size
        self.selected = selected
    }

    var body: some View {
        let color = Color(hex: hex)
        ZStack {
            Circle().fill(selected ? color : color.opacity(0.2))
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(selected ? Color.white : color)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .overlay {
            if selected {
                Circle().strokeBorder(color, lineWidth: 2).padding(-5)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("C kit") {
    struct Demo: View {
        @State var type = 0
        @State var on = true
        @State var busy = false
        var body: some View {
            ScrollView {
                VStack(spacing: 14) {
                    PillSegmented(selection: $type, options: [(0, "Expense"), (1, "Income"), (2, "Transfer")])
                    BezelCard {
                        Eyebrow("Net this month")
                        Text("฿35,660").font(.jakarta(50, .heavy))
                    }
                    BezelCard(title: "Options") {
                        Toggle("Annual expense", isOn: $on).toggleStyle(PillSwitchStyle())
                    }
                    HStack {
                        CategoryIcon(systemImage: "fork.knife", hex: ExpenseCategory.food.hex)
                        CategoryIcon(systemImage: "car.fill", hex: ExpenseCategory.transport.hex, selected: true)
                        Eyebrow("8% below avg", tone: .ok)
                        Eyebrow("Paid back soon", tone: .warn)
                    }
                    PillButton("Paste a list", systemImage: "doc.on.clipboard") {}
                    IslandButton("Save transaction", systemImage: "checkmark", isBusy: busy) { withMotion { busy.toggle() } }
                }
                .padding(16)
            }
        }
    }
    let theme = ThemeManager()
    return Demo().environmentObject(theme).background(theme.bg)
}
