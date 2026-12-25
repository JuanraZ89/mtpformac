import AirlockUI
import MTPKit
import SwiftUI

/// What is plugged in, drawn. The screen lights up when it is connected.
struct DeviceArt: View {
    enum Kind {
        case handheld, phone, camera, laptop

        init(_ device: DetectedDevice?) {
            let cameras = [0x04A9, 0x04B0, 0x04CB, 0x054C, 0x04DA, 0x07B4], phoneWords = ["xperia", "phone"]
            guard let device else { self = .phone; return }
            if device.vendorID == 0x057E { self = .handheld } else if cameras.contains(device.vendorID), !phoneWords.contains(where: device.name.lowercased().contains) { self = .camera } else { self = .phone }
        }

        var ratio: CGFloat {
            switch self {
            case .handheld: 2.3
            case .phone: 0.5
            case .camera: 1.42
            case .laptop: 1.56
            }
        }
    }

    let kind: Kind, isAwake: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            // Everything is measured in hundredths of the height.
            let unit = size.height / 100
            context.scaleBy(x: unit, y: unit)
            switch kind {
            case .handheld: handheld(&context)
            case .phone: phone(&context)
            case .camera: camera(&context)
            case .laptop: laptop(&context)
            }
        }
        .aspectRatio(kind.ratio, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var shell: Gradient { scheme == .dark ? Gradient(colors: [Color(white: 0.27), Color(white: 0.12)]) : Gradient(colors: [Color(white: 0.42), Color(white: 0.22)]) }

    private func casing(_ context: inout GraphicsContext, _ rect: CGRect, _ radius: CGFloat) {
        let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        context.fill(shape, with: .linearGradient(shell, startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), cornerRadius: radius, style: .continuous), with: .linearGradient(Gradient(colors: [.white.opacity(0.45), .white.opacity(0.06)]), startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)), lineWidth: 1.2)
    }

    /// A planet coming up over the hills.
    private func screen(_ context: inout GraphicsContext, _ rect: CGRect, _ radius: CGFloat) {
        var glass = context
        glass.clip(to: Path(roundedRect: rect, cornerRadius: radius, style: .continuous))
        guard isAwake else {
            glass.fill(Path(rect), with: .color(Color(white: 0.05)))
            glass.fill(Path { $0.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX + rect.width * 0.55, y: rect.minY), CGPoint(x: rect.minX + rect.width * 0.2, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]) }, with: .color(.white.opacity(0.04)))
            return
        }
        glass.fill(Path(rect), with: .linearGradient(Gradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.18), Color(red: 0.20, green: 0.14, blue: 0.30), Theme.glow]), startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        var noise = Steady(5)
        for _ in 0..<22 { glass.fill(Path(ellipseIn: CGRect(x: .random(in: rect.minX...rect.maxX, using: &noise), y: .random(in: rect.minY...rect.midY, using: &noise), width: 0.9, height: 0.9)), with: .color(.white.opacity(0.75))) }
        let sun = min(rect.width, rect.height) * 0.42, place = CGRect(x: rect.midX - sun / 2, y: rect.minY + rect.height * 0.36, width: sun, height: sun)
        glass.fill(Path(ellipseIn: place), with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.93, blue: 0.80), Theme.glow]), startPoint: CGPoint(x: place.midX, y: place.minY), endPoint: CGPoint(x: place.midX, y: place.maxY)))
        for layer in 0..<2 {
            let base = rect.minY + rect.height * (0.70 + Double(layer) * 0.14)
            glass.fill(Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                for step in 0...24 {
                    let part = Double(step) / 24
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: base + sin(part * 7 + Double(layer) * 2.4) * rect.height * 0.05))
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            }, with: .color(Color(red: 0.09, green: 0.07, blue: 0.16).opacity(layer == 0 ? 0.75 : 1)))
        }
        glass.fill(Path { $0.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX + rect.width * 0.42, y: rect.minY), CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]) }, with: .color(.white.opacity(0.07)))
    }

    private func dot(_ context: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
    }

    private func stick(_ context: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ ring: Color) {
        dot(&context, x, y, 10, Color(white: 0.07))
        context.stroke(Path(ellipseIn: CGRect(x: x - 9.4, y: y - 9.4, width: 18.8, height: 18.8)), with: .color(ring.opacity(0.9)), lineWidth: 1.2)
        dot(&context, x, y, 6.4, Color(white: 0.24))
        dot(&context, x, y - 0.8, 4.2, Color(white: 0.17))
    }

    private func handheld(_ context: inout GraphicsContext) {
        casing(&context, CGRect(x: 0, y: 2, width: 230, height: 96), 20)
        // The light where each controller holds on to the console.
        context.fill(Path(CGRect(x: 38.5, y: 3.5, width: 1.8, height: 93)), with: .color(Theme.counter))
        context.fill(Path(CGRect(x: 189.7, y: 3.5, width: 1.8, height: 93)), with: .color(Theme.glow))
        screen(&context, CGRect(x: 47, y: 10, width: 136, height: 80), 3)
        stick(&context, 19.5, 30, Theme.counter)
        stick(&context, 210.5, 62, Theme.glow)
        for (x, y) in [(0.0, -7.5), (7.5, 0.0), (0.0, 7.5), (-7.5, 0.0)] {
            dot(&context, 19.5 + x, 62 + y, 3.3, Color(white: 0.07))
            dot(&context, 210.5 + x, 30 + y, 3.3, Color(white: 0.07))
        }
        context.fill(Path(CGRect(x: 25, y: 13, width: 7, height: 1.6)), with: .color(Color(white: 0.07)))
        context.fill(Path { $0.addRect(CGRect(x: 198, y: 13, width: 7, height: 1.6)); $0.addRect(CGRect(x: 200.7, y: 10.3, width: 1.6, height: 7)) }, with: .color(Color(white: 0.07)))
    }

    private func phone(_ context: inout GraphicsContext) {
        casing(&context, CGRect(x: 1, y: 0, width: 48, height: 100), 9)
        screen(&context, CGRect(x: 3.4, y: 2.4, width: 43.2, height: 95.2), 7)
        dot(&context, 25, 7, 1.6, .black)
        if isAwake { context.fill(Path(roundedRect: CGRect(x: 17, y: 93.4, width: 16, height: 1.3), cornerRadius: 0.6), with: .color(.white.opacity(0.7))) }
    }

    private func camera(_ context: inout GraphicsContext) {
        casing(&context, CGRect(x: 46, y: 4, width: 46, height: 30), 7)
        casing(&context, CGRect(x: 18, y: 11, width: 18, height: 12), 4)
        casing(&context, CGRect(x: 0, y: 18, width: 142, height: 80), 13)
        dot(&context, 71, 58, 33, Color(white: 0.05))
        context.stroke(Path(ellipseIn: CGRect(x: 40, y: 27, width: 62, height: 62)), with: .color(Theme.glow.opacity(isAwake ? 0.9 : 0.3)), lineWidth: 1.6)
        context.fill(Path(ellipseIn: CGRect(x: 48, y: 35, width: 46, height: 46)), with: .radialGradient(Gradient(colors: isAwake ? [Theme.counter, Color(red: 0.08, green: 0.10, blue: 0.24), .black] : [Color(white: 0.15), .black]), center: CGPoint(x: 64, y: 50), startRadius: 0, endRadius: 32))
        dot(&context, 60, 47, 5, .white.opacity(0.35))
        dot(&context, 124, 32, 3.4, isAwake ? Theme.success : Color(white: 0.2))
    }

    private func laptop(_ context: inout GraphicsContext) {
        casing(&context, CGRect(x: 18, y: 6, width: 120, height: 80), 6)
        screen(&context, CGRect(x: 21.5, y: 9.5, width: 113, height: 73), 3)
        let base = Path { path in
            path.addRoundedRect(in: CGRect(x: 2, y: 86, width: 152, height: 7), cornerSize: CGSize(width: 3.5, height: 3.5))
        }
        context.fill(base, with: .linearGradient(shell, startPoint: CGPoint(x: 0, y: 84), endPoint: CGPoint(x: 0, y: 96)))
        context.fill(Path(CGRect(x: 4, y: 86, width: 148, height: 1)), with: .color(.white.opacity(0.4)))
        context.fill(Path(roundedRect: CGRect(x: 64, y: 86, width: 28, height: 2.6), cornerRadius: 1.3), with: .color(.black.opacity(0.4)))
    }
}

/// Files on their way from one side to the other, through the door. The faster the copy, the faster they fly.
struct FlowTunnel: View {
    let isUpload: Bool, speed: Double, isRunning: Bool
    @State private var odometer = Odometer()
    @Environment(\.colorScheme) private var scheme

    /// 1 MB/s crawls and 400 MB/s flies, so the scale is logarithmic.
    private var pace: Double { isRunning ? 0.07 + 0.17 * log10(1 + speed / 1e6) : 0 }

    var body: some View {
        Motion(rate: 40, isRunning: isRunning) { time in
            Canvas { context, size in draw(&context, size, odometer.advance(to: time, speed: pace), time) }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ travel: Double, _ time: Double) {
        let glow = context.fixed(Theme.glow), counter = context.fixed(Theme.counter)
        let middle = CGPoint(x: size.width / 2, y: size.height / 2), tall = size.height * 0.46, wide = tall * 0.30
        let gate = CGRect(x: middle.x - wide, y: middle.y - tall, width: wide * 2, height: tall * 2)
        func half(_ isFront: Bool) -> Path {
            Path { path in
                let turn = CGAffineTransform(translationX: middle.x, y: middle.y).scaledBy(x: wide, y: tall)
                path.addArc(center: .zero, radius: 1, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: !isFront, transform: turn)
            }
        }
        func ring(_ isFront: Bool) {
            let steel = scheme == .dark ? [Color(white: 0.42), Color(white: 0.16)] : [Color(white: 0.80), Color(white: 0.52)]
            context.stroke(half(isFront), with: .linearGradient(Gradient(colors: steel), startPoint: CGPoint(x: 0, y: gate.minY), endPoint: CGPoint(x: 0, y: gate.maxY)), style: .init(lineWidth: size.height * 0.075, lineCap: .butt))
            for lamp in 0..<14 {
                let angle = (Double(lamp) + 0.5) / 14 * .pi - .pi / 2, side: Double = isFront ? 1 : -1
                let place = CGPoint(x: middle.x + cos(angle) * wide * side, y: middle.y + sin(angle) * tall), level = isRunning ? 0.45 + 0.55 * sin(time * 5 + Double(lamp) * 0.9) : 0.2
                context.fill(Path(ellipseIn: CGRect(x: place.x - 1.8, y: place.y - 1.8, width: 3.6, height: 3.6)), with: .color(glow.opacity(max(0.15, level))))
            }
        }
        context.fill(Path(ellipseIn: gate.insetBy(dx: -wide * 2.4, dy: -tall * 0.25)), with: .radialGradient(Gradient(colors: [glow.opacity(isRunning ? 0.26 : 0.08), .clear]), center: middle, startRadius: 0, endRadius: tall * 1.1))
        ring(false)

        var noise = Steady(23)
        var bright: [(CGPoint, CGFloat, CGFloat, Color)] = []
        for _ in 0..<150 {
            let lane = Double.random(in: -1...1, using: &noise), start = Double.random(in: 0...1, using: &noise), haste = Double.random(in: 0.75...1.35, using: &noise), weight = Double.random(in: 0...1, using: &noise)
            let way = (start + travel * haste).truncatingRemainder(dividingBy: 1), part = isUpload ? way : 1 - way
            let squeeze = 0.17 + 0.83 * pow(abs(2 * part - 1), 1.5)
            let place = CGPoint(x: part * size.width, y: middle.y + lane * squeeze * size.height * 0.42)
            // The Mac is on the left, in its cold light; the device on the right, in the warm one.
            let color = part < 0.5 ? counter : glow, fade = min(1, sin(way * .pi) * 2.2), length = (5 + 22 * min(1, pace * 2.4)) * (0.5 + weight), thick = 1.2 + weight * 1.8
            let streak = CGRect(x: isUpload ? place.x - length : place.x, y: place.y - thick / 2, width: length, height: thick)
            let ends = [color.opacity(0), color.opacity((0.35 + weight * 0.65) * fade)]
            context.fill(Path(roundedRect: streak, cornerRadius: thick / 2), with: .linearGradient(Gradient(colors: isUpload ? ends : ends.reversed()), startPoint: CGPoint(x: streak.minX, y: 0), endPoint: CGPoint(x: streak.maxX, y: 0)))
            if weight > 0.72, fade > 0.5 { bright.append((place, thick, 3.4, color)) }
        }
        if scheme == .dark {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 4))
                for (place, thick, reach, color) in bright { layer.fill(Path(ellipseIn: CGRect(x: place.x - thick * reach / 2, y: place.y - thick * reach / 2, width: thick * reach, height: thick * reach)), with: .color(color.opacity(0.9))) }
            }
        }
        for (place, thick, _, _) in bright { context.fill(Path(ellipseIn: CGRect(x: place.x - thick * 0.7, y: place.y - thick * 0.7, width: thick * 1.4, height: thick * 1.4)), with: .color(scheme == .dark ? .white.opacity(0.95) : glow)) }
        ring(true)
    }
}
