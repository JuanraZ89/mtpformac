import SwiftUI

public struct ActionButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, ghost, danger }
    let kind: Kind, isLarge: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    public init(_ kind: Kind = .secondary, large: Bool = false) { (self.kind, isLarge) = (kind, large) }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: isLarge ? 10 : 7, style: .continuous), isLit = isHovered && isEnabled
        configuration.label
            .font(.system(size: isLarge ? 14 : 13, weight: kind == .primary ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, isLarge ? 18 : 11)
            .frame(height: isLarge ? 38 : 28)
            .background {
                switch kind {
                case .primary:
                    shape.fill(Theme.accentFill)
                    shape.fill(LinearGradient(colors: [.white.opacity(isLit ? 0.30 : 0.18), .clear], startPoint: .top, endPoint: .bottom))
                case .danger:
                    shape.fill(Color(red: 0.76, green: 0.17, blue: 0.21))
                    shape.fill(LinearGradient(colors: [.white.opacity(isLit ? 0.22 : 0.10), .clear], startPoint: .top, endPoint: .bottom))
                case .secondary: shape.fill(configuration.isPressed ? Theme.pressed : isLit ? Theme.pressed : Theme.hover)
                case .ghost: shape.fill(configuration.isPressed ? Theme.pressed : isLit ? Theme.hover : .clear)
                }
            }
            .overlay {
                switch kind {
                case .primary, .danger: shape.strokeBorder(.white.opacity(0.16))
                case .secondary: shape.strokeBorder(Theme.line)
                case .ghost: EmptyView()
                }
            }
            .glow(kind == .primary ? Theme.glow : .clear, radius: isLit ? 14 : 7, isEnabled ? (isLit ? 0.55 : 0.28) : 0)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { isHovered = $0 }
            .animation(Theme.quick, value: isHovered)
            .animation(Theme.quick, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: Theme.onAccent
        case .danger: .white
        case .secondary, .ghost: Theme.text
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    public static func action(_ kind: ActionButtonStyle.Kind = .secondary, large: Bool = false) -> ActionButtonStyle { ActionButtonStyle(kind, large: large) }
}

/// A button that only shrinks a little when pressed; its label draws everything else.
public struct PressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).animation(Theme.quick, value: configuration.isPressed)
    }
}

/// A square button with only an icon. The label is its tooltip and what VoiceOver says.
public struct IconButton: View {
    let symbol: String, label: String, isOn: Bool, action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    public init(_ symbol: String, _ label: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.isOn = isOn
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isOn ? Theme.accentText : isHovered && isEnabled ? Theme.text : Theme.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 28)
                .background(isOn ? Theme.selection : isHovered && isEnabled ? Theme.pressed : .clear, in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A few choices side by side, with a light that slides to the chosen one.
public struct Segments<Value: Hashable>: View {
    let name: String, options: [(value: Value, label: String, symbol: String?)]
    @Binding var choice: Value
    @Namespace private var space

    public init(_ name: String, _ choice: Binding<Value>, _ options: [(value: Value, label: String, symbol: String?)]) {
        self.name = name
        self.options = options
        _choice = choice
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isChosen = option.value == choice
                Button { withAnimation(Theme.spring) { choice = option.value } } label: {
                    Group { if let symbol = option.symbol { Image(systemName: symbol) } else { Text(option.label) } }
                        .font(.system(size: 12.5, weight: isChosen ? .semibold : .medium))
                        .foregroundStyle(isChosen ? Theme.text : Theme.secondary)
                        .padding(.horizontal, option.symbol == nil ? 11 : 9)
                        .frame(height: 24)
                        .background {
                            if isChosen { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.pressed).overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line) }.matchedGeometryEffect(id: "choice", in: space) }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(option.symbol == nil ? "" : option.label)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.hover, in: .rect(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

public struct SidebarLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Theme.tertiary)
            .padding(.leading, 10)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

public struct SidebarRow<Trailing: View>: View {
    let symbol: String, title: String, tint: Color?, isSelected: Bool, action: () -> Void
    @ViewBuilder let trailing: Trailing
    @State private var isHovered = false

    public init(_ symbol: String, _ title: String, tint: Color? = nil, isSelected: Bool = false, action: @escaping () -> Void,
                @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.symbol = symbol
        self.title = title
        self.tint = tint
        self.isSelected = isSelected
        self.action = action
        self.trailing = trailing()
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .medium))
                    .symbolVariant(isSelected ? .fill : .none)
                    .foregroundStyle(tint ?? (isSelected ? Theme.accentText : isHovered ? Theme.text : Theme.secondary))
                    .glow(isSelected ? tint ?? Theme.glow : .clear, radius: 7, 0.7)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.text : Theme.text.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                trailing
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.secondary : Theme.tertiary)
            }
            .padding(.horizontal, 9)
            .frame(height: 31)
            .background {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                if isSelected {
                    shape.fill(LinearGradient(colors: [Theme.glow.opacity(0.20), Theme.glow.opacity(0.06)], startPoint: .leading, endPoint: .trailing))
                        .overlay { shape.strokeBorder(LinearGradient(colors: [Theme.glow.opacity(0.38), Theme.glow.opacity(0.08)], startPoint: .leading, endPoint: .trailing)) }
                } else if isHovered { shape.fill(Theme.hover) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
        .animation(Theme.quick, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// How much of something there is, as a line of light with a bright end.
public struct ProgressLine: View {
    let value: Double, tint: Color, height: CGFloat
    public init(_ value: Double, tint: Color = Theme.glow, height: CGFloat = 5) {
        self.value = min(max(value, 0), 1)
        self.tint = tint
        self.height = height
    }
    public var body: some View {
        GeometryReader { area in
            Capsule().fill(Theme.pressed)
            Capsule().fill(LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .leading, endPoint: .trailing))
                .frame(width: value > 0 ? max(height, area.size.width * value) : 0)
                .glow(tint, radius: height * 1.1, 0.55)
                .animation(Theme.ease, value: value)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Format.percent(value))
    }
}

public struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    public init(_ prompt: String, text: Binding<String>, focus: FocusState<Bool>.Binding) {
        self.prompt = prompt
        _text = text
        self.focus = focus
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(focus.wrappedValue ? Theme.accentText : Theme.tertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focus)
                .onExitCommand { text = ""; focus.wrappedValue = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .field(isFocused: focus.wrappedValue)
    }
}

extension View {
    /// The box around anything you can type in.
    public func field(isFocused: Bool = false, radius: CGFloat = 7) -> some View {
        background(Theme.hover, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(isFocused ? Theme.glow.opacity(0.8) : Theme.line, lineWidth: isFocused ? 1.5 : 1) }
            .glow(isFocused ? Theme.glow : .clear, radius: 8, 0.35)
            .animation(Theme.quick, value: isFocused)
    }
}

public struct EmptyState<Actions: View>: View {
    let symbol: String, title: String, detail: String?
    @ViewBuilder let actions: Actions

    public init(_ symbol: String, _ title: String, detail: String? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.accentText)
                .frame(width: 76, height: 76)
                .background {
                    Circle().fill(RadialGradient(colors: [Theme.glow.opacity(0.24), Theme.glow.opacity(0.03)], center: .center, startRadius: 0, endRadius: 40))
                    Circle().strokeBorder(Theme.glow.opacity(0.28))
                    Circle().strokeBorder(Theme.glow.opacity(0.10)).padding(-12)
                }
                .padding(.bottom, 14)
            Text(title).display(16).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 380) }
            HStack(spacing: 8) { actions }.padding(.top, 8)
        }
        .padding(24)
        .arrives()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The top of a page: its name on the left, what can be done on the right.
public struct PageHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    public init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    public var body: some View {
        HStack(spacing: 6) {
            Text(title).display(16).foregroundStyle(Theme.text).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .frame(height: titleBarHeight)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}

/// A page property, as in Notion: name on the left, value on the right.
public struct PropertyRow<Value: View>: View {
    let name: String
    @ViewBuilder let value: Value
    public init(_ name: String, @ViewBuilder value: () -> Value) {
        self.name = name
        self.value = value()
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).foregroundStyle(Theme.secondary).frame(width: 120, alignment: .leading)
            value.foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13))
        .padding(.vertical, 4.5)
    }
}

/// A row of settings: what it is, what it does, and the control.
public struct SettingRow<Control: View>: View {
    let title: String, detail: String?
    @ViewBuilder let control: Control
    public init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }
    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control.labelsHidden().controlSize(.regular)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
}

public struct SettingsSection<Content: View>: View {
    let title: String, symbol: String?
    @ViewBuilder let content: Content
    public init(_ title: String, _ symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accentText).glow(Theme.glow, radius: 6) }
                Text(title).display(13).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            }
            .padding(.leading, 2)
            // The line over the first row falls outside.
            VStack(alignment: .leading, spacing: 0) { content }.padding(.top, -1).clipShape(.rect(cornerRadius: 12, style: .continuous)).card()
        }
        .padding(.bottom, 28)
    }
}

/// A dialog with one question and its buttons.
public struct Dialog<Content: View, Buttons: View>: View {
    let title: String, width: CGFloat
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons
    public init(_ title: String, width: CGFloat = 430, @ViewBuilder content: () -> Content, @ViewBuilder buttons: () -> Buttons) {
        self.title = title
        self.width = width
        self.content = content()
        self.buttons = buttons()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            content.font(.system(size: 13)).foregroundStyle(Theme.secondary)
            HStack(spacing: 8) { Spacer(); buttons }.padding(.top, 6)
        }
        .padding(22)
        .frame(width: width)
        .sheetSurface()
    }
}

extension View {
    /// What every sheet stands on: raised, with a little of the app's light at the top.
    public func sheetSurface() -> some View {
        background {
            ZStack(alignment: .top) {
                Theme.raised
                RadialGradient(colors: [Theme.glow.opacity(0.13), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
            }
        }
    }
}

public struct TextInput: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var isFocused: Bool
    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }
    public var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .focused($isFocused)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .field(isFocused: isFocused)
    }
}

/// A short message that goes away by itself.
public struct Toast: Identifiable, Equatable {
    public let id = UUID()
    public var text: String
    public var isError: Bool
    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

extension View {
    public func toast(_ toast: Binding<Toast?>) -> some View {
        overlay(alignment: .bottom) {
            if let current = toast.wrappedValue {
                let tint = current.isError ? Theme.danger : Theme.success
                HStack(spacing: 10) {
                    Image(systemName: current.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(tint).glow(tint, radius: 8)
                    Text(current.text).foregroundStyle(Theme.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .floating(radius: 12)
                .frame(maxWidth: 480)
                .padding(.bottom, 56)
                .onTapGesture { toast.wrappedValue = nil }
                .transition(.opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.96)))
                .task(id: current.id) {
                    AccessibilityNotification.Announcement(current.text).post()
                    try? await Task.sleep(for: .seconds(current.isError ? 7 : 3))
                    if toast.wrappedValue?.id == current.id { toast.wrappedValue = nil }
                }
            }
        }
        .animation(Theme.spring, value: toast.wrappedValue)
    }
}

/// Which language and which light.
public struct LookSettings: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.dark
    @Bindable private var lingo = Lingo.shared
    public init() {}
    public var body: some View {
        SettingRow(t("Language")) {
            // Each language in its own name, so that anybody can find the way back.
            Segments(t("Language"), $lingo.choice, [(.system, t("Like the Mac"), nil), (.en, "English", nil), (.es, "Español", nil)])
        }
        SettingRow(t("Theme")) {
            Segments(t("Theme"), $appearance, Appearance.allCases.map { ($0, $0.label, nil) })
        }
        .onChange(of: appearance) { appearance.apply() }
    }
}

/// Height of the bar at the top, where the window's buttons are.
public let titleBarHeight: CGFloat = 52
