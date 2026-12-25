import AirlockUI
import SwiftUI

/// The door between the two ships: an iris of steel blades that opens when a device docks.
struct Hatch: View, Animatable {
    enum Mood { case waiting, working, alarm }
    /// 0 is shut, 1 is wide open.
    var openness: Double
    let mood: Mood
    var animatableData: Double { get { openness } set { openness = newValue } }

    @Environment(\.colorScheme) private var scheme
    private static let blades = 9

    var body: some View {
        Motion(rate: mood == .waiting ? 20 : 30) { time in
            Canvas { context, size in draw(&context, size, time) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var light: Color {
        switch mood {
        case .waiting: Theme.glow
        case .working: Theme.counter
        case .alarm: Theme.danger
        }
    }

    /// Steel, from its shadow (0) to its shine (1).
    private func steel(_ shine: Double) -> Color {
        let shine = min(max(shine, 0), 1)
        return scheme == .dark ? Color(hue: 0.09, saturation: 0.16 - shine * 0.08, brightness: 0.09 + shine * 0.21) : Color(hue: 0.09, saturation: 0.07 - shine * 0.05, brightness: 0.68 + shine * 0.30)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2
        func circle(_ part: Double) -> Path { Path(ellipseIn: CGRect(x: center.x - radius * part, y: center.y - radius * part, width: radius * part * 2, height: radius * part * 2)) }
        func at(_ angle: Double, _ part: Double) -> CGPoint { CGPoint(x: center.x + cos(angle) * radius * part, y: center.y + sin(angle) * radius * part) }
        func band(_ from: Double, _ to: Double, _ inner: Double, _ outer: Double, lean: Double = 0) -> Path {
            Path { path in
                path.addArc(center: center, radius: radius * outer, startAngle: .radians(from + lean), endAngle: .radians(to + lean), clockwise: false)
                path.addArc(center: center, radius: radius * inner, startAngle: .radians(to), endAngle: .radians(from), clockwise: true)
                path.closeSubpath()
            }
        }
        let topLight = GraphicsContext.Shading.linearGradient(Gradient(colors: [steel(1), steel(0.35), steel(0.1)]), startPoint: at(-2.2, 1), endPoint: at(0.94, 1))

        // The frame, bolted to the hull.
        context.fill(circle(0.985), with: topLight)
        context.stroke(circle(0.98), with: .color(.white.opacity(scheme == .dark ? 0.16 : 0.9)), lineWidth: 1)
        context.fill(circle(0.80), with: .linearGradient(Gradient(colors: [steel(0), steel(0.55)]), startPoint: at(-2.2, 0.8), endPoint: at(0.94, 0.8)))
        for tick in 0..<120 {
            let angle = Double(tick) / 120 * 2 * .pi + time * 0.03, isLong = tick % 10 == 0
            context.stroke(Path { $0.move(to: at(angle, 0.965)); $0.addLine(to: at(angle, isLong ? 0.925 : 0.945)) }, with: .color((scheme == .dark ? Color.white : .black).opacity(isLong ? 0.42 : 0.16)), lineWidth: 1)
        }
        for side in [0.0, .pi] {
            for stripe in 0..<9 {
                let start = side - 0.33 + Double(stripe) * 0.0733
                context.fill(band(start, start + 0.0366, 0.825, 0.90, lean: 0.05), with: .color(mood == .alarm ? Theme.danger : Theme.glow.opacity(0.92)))
            }
        }
        for bolt in [0.62, 1.05, 1.5708, 2.09, 2.52] {
            for angle in [bolt, bolt + .pi] {
                let place = at(angle, 0.862), side = radius * 0.026
                context.fill(Path(ellipseIn: CGRect(x: place.x - side, y: place.y - side, width: side * 2, height: side * 2)), with: .linearGradient(Gradient(colors: [steel(1), steel(0.1)]), startPoint: CGPoint(x: place.x - side, y: place.y - side), endPoint: CGPoint(x: place.x + side, y: place.y + side)))
                context.stroke(Path { $0.move(to: CGPoint(x: place.x - side * 0.5, y: place.y + side * 0.4)); $0.addLine(to: CGPoint(x: place.x + side * 0.5, y: place.y - side * 0.4)) }, with: .color(.black.opacity(0.45)), lineWidth: 1)
            }
        }

        // Lights that run around while something is going on.
        let lamps = 48, head = time * (mood == .working ? 0.75 : 0.22)
        var beams: [(Path, Double)] = []
        for lamp in 0..<lamps {
            let place = Double(lamp) / Double(lamps), angle = place * 2 * .pi
            var level = 0.1
            if mood == .alarm { level = 0.35 + 0.35 * sin(time * 3) } else {
                for tail in 0..<2 {
                    let behind = (head + Double(tail) / 2 - place).truncatingRemainder(dividingBy: 1), distance = behind < 0 ? behind + 1 : behind
                    level = max(level, 1 - distance * 4.2)
                }
            }
            let shape = band(angle + 0.022, angle + 2 * .pi / Double(lamps) - 0.022, 0.745, 0.772)
            context.fill(shape, with: .color(light.opacity(max(0.12, level))))
            if level > 0.3 { beams.append((shape, level)) }
        }
        if scheme == .dark {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: radius * 0.035))
                for (shape, level) in beams { layer.fill(shape, with: .color(light.opacity(level))) }
            }
        }

        // The other side: cold light, and a tunnel that goes away.
        let mouth = 0.705, open = radius * mouth * 0.93 * min(max(openness, 0), 1)
        var inside = context
        inside.clip(to: circle(mouth))
        inside.fill(circle(mouth), with: .radialGradient(Gradient(colors: [Color.white, Theme.counter, Color(hue: 0.60, saturation: 0.85, brightness: 0.22)]), center: center, startRadius: 0, endRadius: radius * mouth))
        for step in 0..<7 {
            let depth = (Double(step) / 7 + time * 0.09).truncatingRemainder(dividingBy: 1)
            inside.stroke(circle(mouth * pow(depth, 1.7)), with: .color(.white.opacity(0.42 * depth)), lineWidth: 1 + depth * 2)
        }

        // The blades.
        let count = Self.blades, turn = 2 * .pi / Double(count), twist = 0.35 - openness * 1.15, far = radius * 2
        func corner(_ blade: Int) -> CGPoint {
            let angle = twist + turn * Double(blade), reach = open / cos(turn / 2)
            return CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach)
        }
        var seams = Path()
        for blade in 0..<count {
            let first = twist + turn * (Double(blade) + 0.5) + .pi / 2, second = first + turn, tip = corner(blade + 1), next = corner(blade + 2)
            let edge = CGPoint(x: tip.x + cos(first) * far, y: tip.y + sin(first) * far)
            let shape = Path { path in
                path.move(to: tip)
                path.addLine(to: edge)
                path.addLine(to: CGPoint(x: center.x + cos(first + turn / 2 - 0.6) * far * 1.5, y: center.y + sin(first + turn / 2 - 0.6) * far * 1.5))
                path.addLine(to: CGPoint(x: next.x + cos(second) * far, y: next.y + sin(second) * far))
                path.closeSubpath()
            }
            let shine = 0.42 + 0.34 * cos(first + 1.1)
            inside.fill(shape, with: .linearGradient(Gradient(colors: [steel(shine + 0.28), steel(shine - 0.05), steel(shine - 0.28)]), startPoint: tip, endPoint: CGPoint(x: center.x + cos(first + 0.35) * radius * mouth, y: center.y + sin(first + 0.35) * radius * mouth)))
            let line = Path { $0.move(to: tip); $0.addLine(to: edge) }
            inside.stroke(line, with: .color(.black.opacity(scheme == .dark ? 0.6 : 0.28)), lineWidth: 2.5)
            inside.stroke(line, with: .color(.white.opacity(scheme == .dark ? 0.20 : 0.85)), lineWidth: 0.8)
            seams.addPath(line)
        }
        // What leaks between the blades.
        let breath = mood == .alarm ? 0.5 + 0.4 * sin(time * 3) : 0.55 + 0.25 * sin(time * 1.3)
        inside.drawLayer { layer in
            layer.addFilter(.blur(radius: radius * 0.018))
            layer.stroke(seams, with: .radialGradient(Gradient(colors: [light.opacity(breath), light.opacity(0)]), center: center, startRadius: 0, endRadius: radius * mouth * 0.95), lineWidth: radius * 0.022)
        }
        context.stroke(circle(mouth), with: .color(.black.opacity(scheme == .dark ? 0.7 : 0.25)), lineWidth: radius * 0.02)
        context.stroke(circle(mouth + 0.012), with: .linearGradient(Gradient(colors: [.white.opacity(0.05), .white.opacity(scheme == .dark ? 0.28 : 0.95)]), startPoint: at(-1.57, mouth), endPoint: at(1.57, mouth)), lineWidth: 1.2)
    }
}
