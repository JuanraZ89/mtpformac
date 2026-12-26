import MTPforMacUI
import SwiftUI

/// The cable, made of light. Its strands leave the port tied together and open like an aurora, and what is copied runs along them: the faster it goes, the faster they fly.
/// It is always night around it, whatever the theme.
struct LightCable: View {
    enum Route {
        /// From a port, in points, that looks this way, up to the sky, without going lower than the floor or, where there is room, further left than the wall.
        case sky(port: CGPoint, angle: Angle, floor: CGFloat, wall: CGFloat)
        /// From one side to the other.
        case bridge
    }

    let route: Route
    /// Bytes per second.
    var toMac = 0.0, toDevice = 0.0
    var isAlarmed = false
    /// How thick the strands are when they are only a few, for the icon.
    var plain: Double?
    @State private var arriving = Odometer()
    @State private var leaving = Odometer()

    private static let ice = Color(red: 0.78, green: 0.89, blue: 1), blush = Color(red: 1, green: 0.80, blue: 0.88)
    /// 1 MB/s crawls and 400 MB/s flies, so the scale is logarithmic.
    private static func pace(_ speed: Double) -> Double { speed > 0 ? 0.05 + 0.13 * log10(1 + speed / 1e6) : 0 }

    /// The line in the middle of the bundle, and how far from it the strands go.
    private struct Course {
        let points: [CGPoint], width: Double, isBridge: Bool, time: Double

        func place(_ lane: Double, _ part: Double) -> CGPoint {
            let rest = 1 - part, (a, b, c, d) = (points[0], points[1], points[2], points[3])
            func mix(_ value: KeyPath<CGPoint, CGFloat>) -> Double {
                rest * rest * rest * a[keyPath: value] + 3 * rest * rest * part * b[keyPath: value] + 3 * rest * part * part * c[keyPath: value] + part * part * part * d[keyPath: value]
            }
            func slope(_ value: KeyPath<CGPoint, CGFloat>) -> Double {
                3 * rest * rest * (b[keyPath: value] - a[keyPath: value]) + 6 * rest * part * (c[keyPath: value] - b[keyPath: value]) + 3 * part * part * (d[keyPath: value] - c[keyPath: value])
            }
            let across = CGVector(dx: -slope(\.y), dy: slope(\.x)), length = max(hypot(across.dx, across.dy), 0.001)
            let open = isBridge ? pow(sin(part * .pi), 0.8) : pow(part, 1.45)
            // The curtain folds over itself as it sways.
            let fold = lane + 0.34 * sin(lane * 3.1 + part * 4.2 + time * 0.34) + 0.13 * sin(lane * 7 - part * 6 + time * 0.5)
            let away = fold * open * width + lane * 1.6
            return CGPoint(x: mix(\.x) + across.dx / length * away, y: mix(\.y) + across.dy / length * away)
        }
    }

    var body: some View {
        Motion(rate: toMac + toDevice > 0 ? 30 : 20) { time in
            Canvas { context, area in
                draw(&context, course(area, time), arriving.advance(to: time, speed: Self.pace(toMac)), leaving.advance(to: time, speed: Self.pace(toDevice)))
            }
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func course(_ area: CGSize, _ time: Double) -> Course {
        switch route {
        case .bridge:
            let y = area.height / 2
            return Course(points: [CGPoint(x: 0, y: y), CGPoint(x: area.width * 0.33, y: y), CGPoint(x: area.width * 0.67, y: y), CGPoint(x: area.width, y: y)], width: area.height * 0.34, isBridge: true, time: time)
        case .sky(let port, let angle, let floor, let wall):
            let reach = area.height, down = CGVector(dx: -sin(angle.radians), dy: cos(angle.radians)), room = max(floor - port.y, 0)
            let dip = min(reach * 0.42, room * 2), side = reach * min(1, max(0.45, (port.x - wall) / reach))
            return Course(points: [port, CGPoint(x: port.x + down.dx * dip, y: port.y + down.dy * dip), CGPoint(x: port.x - side * 0.98, y: port.y + min(reach * 0.20, room)), CGPoint(x: port.x - side * 0.62, y: -reach * 0.22)],
                          width: side * 0.46, isBridge: false, time: time)
        }
    }

    private func draw(_ context: inout GraphicsContext, _ course: Course, _ arriving: Double, _ leaving: Double) {
        let glow = context.fixed(isAlarmed ? Theme.danger : Theme.glow), counter = context.fixed(isAlarmed ? Theme.danger : Theme.counter)
        let start = course.points[0], end = course.points[3], steps = 46
        let stops: [Gradient.Stop] = course.isBridge
            ? [.init(color: glow, location: 0), .init(color: glow.opacity(0.8), location: 0.4), .init(color: counter.opacity(0.8), location: 0.6), .init(color: counter, location: 1)]
            : [.init(color: Self.ice, location: 0), .init(color: glow, location: 0.10), .init(color: glow.opacity(0.85), location: 0.40), .init(color: counter.opacity(0.75), location: 0.78), .init(color: counter.opacity(0.25), location: 1)]
        // Along the way it goes: up for the aurora, sideways for the bridge.
        let shading = GraphicsContext.Shading.linearGradient(Gradient(stops: stops), startPoint: start, endPoint: course.isBridge ? end : CGPoint(x: (start.x + end.x) / 2, y: end.y))

        // The light between the strands.
        for band in 0..<(plain == nil ? 7 : 1) {
            let left = -1 + Double(band) * 0.24, right = plain == nil ? left + 0.62 : 1
            let curtain = Path { path in
                path.addLines((0...steps).map { course.place(left, Double($0) / Double(steps)) } + (0...steps).reversed().map { course.place(right, Double($0) / Double(steps)) })
                path.closeSubpath()
            }
            var layer = context
            layer.opacity = plain == nil ? 0.055 : 0.30
            layer.fill(curtain, with: shading)
        }

        var strands = Path()
        let count = plain == nil ? 34 : 5
        for strand in 0..<count {
            let lane = Double(strand) / Double(count - 1) * 2 - 1
            strands.addLines((0...steps).map { course.place(lane, Double($0) / Double(steps)) })
        }
        for (width, opacity) in plain.map({ [($0 * 2.6, 0.16), ($0, 1)] }) ?? [(6.0, 0.045), (2.8, 0.11), (0.9, 0.62)] {
            var layer = context
            layer.opacity = opacity
            layer.stroke(strands, with: shading, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        if plain == nil { files(&context, course, arriving, leaving, glow, counter) }
    }

    /// Blue comes to the Mac, pink goes to the device.
    private func files(_ context: inout GraphicsContext, _ course: Course, _ arriving: Double, _ leaving: Double, _ glow: Color, _ counter: Color) {
        var noise = Steady(77)
        for index in 0..<240 {
            let isArriving = index < 120, start = Double.random(in: 0...1, using: &noise), haste = Double.random(in: 0.7...1.4, using: &noise), weight = Double.random(in: 0...1, using: &noise), lane = Double.random(in: -1...1, using: &noise)
            guard isArriving ? toMac > 0 : toDevice > 0 else { continue }
            let way = (start + (isArriving ? arriving : leaving) * haste).truncatingRemainder(dividingBy: 1)
            // The sky starts at the device and the bridge at the Mac.
            let isForward = isArriving != course.isBridge, tail = max(0, way - 0.035)
            let head = course.place(lane, isForward ? way : 1 - way), back = course.place(lane, isForward ? tail : 1 - tail)
            let fade = min(1, way * 7) * min(1, (1 - way) * 6), color = isArriving ? glow : counter, bright = isArriving ? Self.ice : Self.blush, dot = 0.9 + weight * 1.7
            context.stroke(Path { $0.move(to: back); $0.addLine(to: head) }, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.95 * fade)]), startPoint: back, endPoint: head), style: .init(lineWidth: dot * 1.2, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: head.x - dot * 3.2, y: head.y - dot * 3.2, width: dot * 6.4, height: dot * 6.4)), with: .radialGradient(Gradient(colors: [color.opacity(0.6 * fade), .clear]), center: head, startRadius: 0, endRadius: dot * 3.2))
            context.fill(Path(ellipseIn: CGRect(x: head.x - dot, y: head.y - dot, width: dot * 2, height: dot * 2)), with: .color(bright.opacity(fade)))
        }
    }
}

/// Deep space, to put the device on.
struct NightSky: View {
    let center: UnitPoint
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.024, green: 0.031, blue: 0.075), Color(red: 0.047, green: 0.055, blue: 0.125)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.15, green: 0.26, blue: 0.62).opacity(0.50), .clear], center: center, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.55, green: 0.16, blue: 0.38).opacity(0.28), .clear], center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 460)
            Stars(190)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

/// The device, plugged into its cable of light. When there is none, its outline waits over the plug.
struct DeviceScene: View {
    let kind: DeviceArt.Kind?
    var isAwake = true
    var toMac = 0.0, toDevice = 0.0
    var isAlarmed = false
    var plain: Double?
    /// Where the device is, and how tall a phone would be as a part of the height.
    var center = UnitPoint(x: 0.5, y: 0.5), size = 0.66
    /// How low the cable goes, as a part of the height, and how far to the left, in points.
    var floor = 1.0, wall = -CGFloat.infinity

    var body: some View {
        GeometryReader { area in
            let shape = kind ?? .phone, angle = shape.lean, height = area.size.height * size * shape.scale, plug = area.size.height * size * 0.085
            let middle = CGPoint(x: area.size.width * center.x, y: area.size.height * center.y), down = CGVector(dx: -sin(angle.radians), dy: cos(angle.radians))
            // Away from the port along the cable.
            let along = { (distance: Double) in CGPoint(x: middle.x + down.dx * (height / 2 + distance), y: middle.y + down.dy * (height / 2 + distance)) }
            let gap = kind == nil ? plug * 1.5 : -plug * 0.30
            ZStack {
                RadialGradient(colors: [(isAlarmed ? Theme.danger : Theme.glow).opacity(0.34), .clear], center: center, startRadius: 0, endRadius: height * 1.15)
                LightCable(route: .sky(port: along(gap + plug * 1.75), angle: angle, floor: area.size.height * floor, wall: wall), toMac: toMac, toDevice: toDevice, isAlarmed: isAlarmed, plain: plain)
                Plug(isAlarmed: isAlarmed).frame(width: plug, height: plug * 1.9).rotationEffect(angle).position(along(gap + plug * 0.95))
                if let kind {
                    DeviceArt(kind: kind, isAwake: isAwake)
                        .background { DeviceArt(kind: kind, isAwake: false).brightness(-0.22).offset(x: -height * 0.012, y: height * 0.010) }
                        .frame(height: height)
                        .rotationEffect(angle)
                        .shadow(color: .black.opacity(plain == nil ? 0.55 : 0.30), radius: height * 0.10, x: -height * 0.03, y: height * 0.06)
                        .glow(isAlarmed ? Theme.danger : Theme.glow, radius: height * 0.12, isAwake ? 0.55 : 0.25)
                        .position(middle)
                        .transition(.scale(scale: 1.12).combined(with: .opacity))
                } else {
                    RoundedRectangle(cornerRadius: height * 0.09, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Theme.glow.opacity(0.25), Color.white.opacity(0.75)], startPoint: .top, endPoint: .bottom), style: .init(lineWidth: 1.5, dash: [7, 6]))
                        .background { RoundedRectangle(cornerRadius: height * 0.09, style: .continuous).fill(Theme.glow.opacity(0.06)) }
                        .frame(width: height * 0.48, height: height)
                        .rotationEffect(angle)
                        .position(middle)
                        .transition(.opacity)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

/// The end of a USB-C cable, looking up.
private struct Plug: View {
    let isAlarmed: Bool
    var body: some View {
        Canvas { context, size in
            let tip = CGRect(x: size.width * 0.17, y: 0, width: size.width * 0.66, height: size.height * 0.42), body = CGRect(x: 0, y: size.height * 0.34, width: size.width, height: size.height * 0.66)
            func metal(_ rect: CGRect, _ bright: Double, _ dark: Double) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: [Color(white: dark), Color(white: bright), Color(white: dark * 0.8)]), startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0))
            }
            context.fill(Path(roundedRect: tip, cornerRadius: size.width * 0.14), with: metal(tip, 0.92, 0.48))
            context.fill(Path(roundedRect: body, cornerRadius: size.width * 0.20, style: .continuous), with: metal(body, 0.98, 0.62))
        }
        .glow(isAlarmed ? Theme.danger : Theme.glow, radius: 14, 0.9)
    }
}
