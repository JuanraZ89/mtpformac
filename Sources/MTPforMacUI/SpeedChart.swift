import SwiftUI

public struct SpeedSample: Equatable, Sendable {
    public var date: Date, down: Double, up: Double
    public init(date: Date = Date(), down: Double, up: Double = 0) {
        self.date = date
        self.down = down
        self.up = up
    }
}

/// Speed over the last minutes. One scale for both lines; the pointer reads exact values.
public struct SpeedChart: View {
    // The two lights of the app, checked for colour blindness and contrast on both backgrounds.
    public static let down = Theme.glow, up = Theme.counter

    let samples: [SpeedSample], window: TimeInterval, showsUpload: Bool, tint: Color
    @State private var pointer: CGFloat?

    public init(_ samples: [SpeedSample], window: TimeInterval = 300, showsUpload: Bool = true, tint: Color = SpeedChart.down) {
        self.samples = samples
        self.window = window
        self.showsUpload = showsUpload
        self.tint = tint
    }

    private var ceiling: Double {
        let peak = max(samples.map { showsUpload ? max($0.down, $0.up) : $0.down }.max() ?? 0, 10_000)
        let magnitude = pow(10, floor(log10(peak)))
        return [1, 1.5, 2, 3, 4, 6, 8, 10].map { $0 * magnitude }.first { $0 >= peak } ?? peak
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsUpload {
                HStack(spacing: 16) {
                    legend(t("Download"), tint)
                    legend(t("Upload"), Self.up)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                GeometryReader { area in
                    let end = samples.last?.date ?? Date()
                    ZStack(alignment: .topLeading) {
                        ForEach(0..<5) { step in
                            Theme.line.opacity(step == 4 ? 1 : 0.6).frame(height: 1).offset(y: area.size.height * CGFloat(step) / 4)
                        }
                        if showsUpload { series(\.up, Self.up, area.size, end, strength: 0.16) }
                        series(\.down, tint, area.size, end, strength: 0.34)
                        if let pointer, let sample = nearest(pointer, area.size.width, end) { readout(sample, area.size, end) }
                    }
                    .contentShape(.rect)
                    .onContinuousHover { if case .active(let point) = $0 { pointer = point.x } else { pointer = nil } }
                }
                VStack(alignment: .leading) {
                    Text(Format.speed(ceiling)).offset(y: -6)
                    Spacer()
                    Text(Format.speed(ceiling / 2))
                    Spacer()
                    Text("0").offset(y: 6)
                }
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(Theme.tertiary)
                .frame(width: 66, alignment: .leading)
            }
            HStack {
                Text(t("\(Format.duration(window)) ago"))
                Spacer()
                Text(t("now")).padding(.trailing, 74)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Speed"))
        .accessibilityValue(samples.last.map { showsUpload ? t("Download \(Format.speed($0.down)), upload \(Format.speed($0.up))") : Format.speed($0.down) } ?? t("No data"))
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 3).glow(color, radius: 4)
            Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder private func series(_ value: KeyPath<SpeedSample, Double>, _ color: Color, _ size: CGSize, _ end: Date, strength: Double) -> some View {
        line(value, size, end, closed: true).fill(LinearGradient(colors: [color.opacity(strength), color.opacity(0)], startPoint: .top, endPoint: .bottom))
        line(value, size, end).stroke(color, style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round)).glow(color, radius: 7, 0.75)
        if let last = samples.last, samples.count > 1, pointer == nil {
            Circle().fill(color).frame(width: 8, height: 8)
                .background { Circle().fill(color.opacity(0.25)).frame(width: 18, height: 18) }
                .offset(x: size.width - 4, y: y(last[keyPath: value], size.height) - 4)
        }
    }

    private func x(_ sample: SpeedSample, _ width: CGFloat, _ end: Date) -> CGFloat { width * (1 - end.timeIntervalSince(sample.date) / window) }
    private func y(_ value: Double, _ height: CGFloat) -> CGFloat { height * (1 - value / ceiling) }

    private func line(_ value: KeyPath<SpeedSample, Double>, _ size: CGSize, _ end: Date, closed: Bool = false) -> Path {
        let visible = samples.filter { end.timeIntervalSince($0.date) <= window }
        guard visible.count > 1 else { return Path() }
        return Path { path in
            path.addLines(visible.map { CGPoint(x: x($0, size.width, end), y: y($0[keyPath: value], size.height)) })
            if closed {
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.addLine(to: CGPoint(x: x(visible[0], size.width, end), y: size.height))
                path.closeSubpath()
            }
        }
    }

    private func nearest(_ pointer: CGFloat, _ width: CGFloat, _ end: Date) -> SpeedSample? {
        samples.filter { end.timeIntervalSince($0.date) <= window }.min { abs(x($0, width, end) - pointer) < abs(x($1, width, end) - pointer) }
    }

    private func readout(_ sample: SpeedSample, _ size: CGSize, _ end: Date) -> some View {
        let position = x(sample, size.width, end)
        return ZStack(alignment: .topLeading) {
            Theme.secondary.opacity(0.5).frame(width: 1, height: size.height).offset(x: position)
            dot(tint).offset(x: position - 4, y: y(sample.down, size.height) - 4)
            if showsUpload { dot(Self.up).offset(x: position - 4, y: y(sample.up, size.height) - 4) }
            VStack(alignment: .leading, spacing: 3) {
                Text(t("\(Format.duration(end.timeIntervalSince(sample.date))) ago")).foregroundStyle(Theme.secondary)
                HStack(spacing: 5) { Capsule().fill(tint).frame(width: 10, height: 3); Text(Format.speed(sample.down)) }
                if showsUpload { HStack(spacing: 5) { Capsule().fill(Self.up).frame(width: 10, height: 3); Text(Format.speed(sample.up)) } }
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(Theme.text)
            .fixedSize()
            .padding(9)
            .floating(radius: 9)
            .offset(x: position > size.width - 130 ? position - 128 : position + 10, y: 4)
        }
        .allowsHitTesting(false)
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 8, height: 8).background { Circle().fill(Theme.background).frame(width: 12, height: 12) }
    }
}

/// The same idea without axes, for tight places.
public struct Sparkline: View {
    let values: [Double], tint: Color
    public init(_ values: [Double], tint: Color = SpeedChart.down) {
        self.values = values
        self.tint = tint
    }
    public var body: some View {
        GeometryReader { area in
            let top = max(values.max() ?? 0, 1)
            if values.count > 1 {
                let points = values.enumerated().map { index, value in
                    CGPoint(x: area.size.width * CGFloat(index) / CGFloat(values.count - 1), y: 1 + (area.size.height - 2) * (1 - value / top))
                }
                Path { path in
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: area.size.width, y: area.size.height))
                    path.addLine(to: CGPoint(x: 0, y: area.size.height))
                }
                .fill(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { $0.addLines(points) }.stroke(tint, style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round)).glow(tint, radius: 5, 0.6)
            }
        }
        .accessibilityHidden(true)
    }
}
