import AppKit
import SwiftUI

/// Whether anybody is looking. What moves stops when the window is covered, minimised or drawn into a picture.
@MainActor @Observable public final class Stage {
    public static let shared = Stage()
    public private(set) var isVisible = true
    /// A picture is always the same instant.
    @ObservationIgnored public var still: Double?

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Stage.shared.look() }
        }
        // An app that starts hidden never changes, so nobody would tell.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.look() }
    }

    private func look() {
        let isVisible = NSApp.occlusionState.contains(.visible)
        if isVisible != self.isVisible { self.isVisible = isVisible }
    }
}

extension GraphicsContext {
    /// The colour as it is right now. A canvas uses each of them hundreds of times per picture, and asking the theme every time is slow.
    public func fixed(_ color: Color) -> Color { Color(color.resolve(in: environment)) }
}

/// Draws its content again and again with the time in seconds. It stands still for people who asked for less motion.
public struct Motion<Content: View>: View {
    let rate: Double, isRunning: Bool
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var isReduced

    public init(rate: Double = 30, isRunning: Bool = true, @ViewBuilder content: @escaping (Double) -> Content) {
        self.rate = rate
        self.isRunning = isRunning
        self.content = content
    }

    public var body: some View {
        if let still = Stage.shared.still { content(still) } else if isReduced { content(4) } else {
            TimelineView(.animation(minimumInterval: 1 / rate, paused: !isRunning || !Stage.shared.isVisible)) { content($0.date.timeIntervalSinceReferenceDate) }
        }
    }
}

/// Adds up a speed that changes, so that what it moves speeds up instead of jumping.
public final class Odometer {
    private var last: Double?, value = 0.0, speed = 0.0
    public init(_ start: Double = 0) { value = start }

    public func advance(to time: Double, speed target: Double) -> Double {
        defer { last = time }
        guard let last, time > last else { speed = target; return value }
        let step = min(time - last, 0.1)
        speed += (target - speed) * min(1, step * 2.5)
        value += speed * step
        return value
    }
}

/// The same noise every time.
public struct Steady: RandomNumberGenerator {
    var state: UInt64
    public init(_ seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// Points of light, always in the same places. Only at night.
public struct Stars: View {
    let count: Int
    @Environment(\.colorScheme) private var scheme
    public init(_ count: Int = 130) { self.count = count }

    public var body: some View {
        Canvas { context, size in
            guard scheme == .dark else { return }
            var noise = Steady(41)
            for _ in 0..<count {
                let x = Double.random(in: 0...1, using: &noise) * size.width, y = Double.random(in: 0...1, using: &noise) * size.height
                let depth = pow(Double.random(in: 0...1, using: &noise), 3), side = 0.7 + depth * 1.3
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: side, height: side)), with: .color(.white.opacity(0.12 + depth * 0.5)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sky behind the window. The more there is going on, the brighter it gets.
public struct Backdrop: View {
    let energy: Double
    @Environment(\.colorScheme) private var scheme
    public init(energy: Double = 0) { self.energy = min(max(energy, 0), 1) }

    public var body: some View {
        let strength = scheme == .dark ? 1.0 : 0.55
        ZStack {
            Theme.backdrop
            RadialGradient(colors: [Theme.glow.opacity((0.20 + energy * 0.22) * strength), .clear], center: UnitPoint(x: 0.02, y: 0.05), startRadius: 0, endRadius: 460)
            RadialGradient(colors: [Theme.counter.opacity((0.10 + energy * 0.12) * strength), .clear], center: UnitPoint(x: 0.0, y: 1.02), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Theme.glow.opacity(0.10 * strength), .clear], center: UnitPoint(x: 1, y: 0), startRadius: 0, endRadius: 520)
            Stars()
        }
        .animation(.easeInOut(duration: 1.2), value: energy)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct Edge: View {
    let radius: CGFloat
    static let top = Color(nsColor: Theme.dynamic(0x1B2030, 0xFFFFFF, alpha: 0.15)), bottom = Color(nsColor: Theme.dynamic(0x1B2030, 0xFFFFFF, alpha: 0.05))
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [Self.top, Self.bottom], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

extension View {
    /// The big surface that floats over the sky, lit from above.
    public func panel(radius: CGFloat = 14) -> some View {
        background(Theme.background)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay { Edge(radius: radius) }
            .background { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black.opacity(0.001)).shadow(color: .black.opacity(0.35), radius: 24, y: 10) }
    }

    /// A smaller surface on top of a panel.
    public func card(radius: CGFloat = 12, isLit: Bool = false, isSolid: Bool = false) -> some View {
        background {
            // Over a sky, so that no star falls among the letters.
            if isSolid { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.background.opacity(0.75)) }
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.hover)
            if isLit { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(LinearGradient(colors: [Theme.glow.opacity(0.16), Theme.glow.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        }
        .overlay { Edge(radius: radius) }
    }

    /// Something that comes to the front: menus of our own, readouts, messages.
    public func floating(radius: CGFloat = 10) -> some View {
        background(Theme.raised, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay { Edge(radius: radius) }
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    /// Light around something. Only at night; by day it would look like dirt.
    public func glow(_ color: Color, radius: CGFloat = 10, _ strength: Double = 0.6) -> some View { modifier(Glow(color: color, radius: radius, strength: strength)) }

    /// Comes in from a little below, each one a moment after the one before.
    public func arrives(_ place: Int = 0) -> some View { modifier(Arrival(place: place)) }

    /// Wide letters, for titles and big figures.
    public func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View { font(.system(size: size, weight: weight).width(.expanded)) }
}

private struct Glow: ViewModifier {
    let color: Color, radius: CGFloat, strength: Double
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.shadow(color: color.opacity(scheme == .dark ? strength : strength * 0.35), radius: radius) }
}

private struct Arrival: ViewModifier {
    let place: Int
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var isReduced
    func body(content: Content) -> some View {
        let isShown = isHere || isReduced || Stage.shared.still != nil
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown ? 0 : 14)
            .onAppear { withAnimation(Theme.ease.delay(Double(place) * 0.045)) { isHere = true } }
    }
}

/// A part of a whole, as a ring of light.
public struct Ring<Center: View>: View {
    let value: Double, tint: Color, width: CGFloat
    @ViewBuilder let center: Center

    public init(_ value: Double, tint: Color = Theme.glow, width: CGFloat = 6, @ViewBuilder center: () -> Center = { EmptyView() }) {
        self.value = min(max(value, 0), 1)
        self.tint = tint
        self.width = width
        self.center = center()
    }

    public var body: some View {
        ZStack {
            Circle().stroke(Theme.pressed, lineWidth: width)
            Circle().trim(from: 0, to: value)
                .stroke(AngularGradient(colors: [tint.opacity(0.45), tint], center: .center, startAngle: .zero, endAngle: .degrees(max(1, 360 * value))), style: .init(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .glow(tint, radius: width * 1.2)
                .animation(Theme.ease, value: value)
            center
        }
        .padding(width / 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Format.percent(value))
    }
}

/// A speed in big letters, that rolls when it changes.
public struct BigSpeed: View {
    let value: Double, size: CGFloat
    public init(_ value: Double, size: CGFloat = 34) { (self.value, self.size) = (value, size) }

    public var body: some View {
        let parts = Format.parts(value)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.16) {
            Text(parts.number).display(size).monospacedDigit().foregroundStyle(Theme.text).contentTransition(.numericText(value: value))
            Text(parts.unit).font(.system(size: max(12, size * 0.4), weight: .medium)).foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .animation(Theme.quick, value: parts.number)
        .accessibilityElement(children: .combine)
    }
}
