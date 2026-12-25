import AppKit
import SwiftUI

/// The shape of everything here: a metal plate with its corners cut.
public struct Plate: InsettableShape {
    var cut: CGFloat, inset: CGFloat = 0
    public init(_ cut: CGFloat) { self.cut = cut }

    public func path(in rect: CGRect) -> Path { Path(Self.outline(rect.insetBy(dx: inset, dy: inset), cut: cut - inset * 0.59)) }
    public func inset(by amount: CGFloat) -> Plate { var plate = self; plate.inset += amount; return plate }

    static func outline(_ rect: CGRect, cut: CGFloat) -> CGPath {
        let cut = max(0, min(cut, min(rect.width, rect.height) / 2)), path = CGMutablePath()
        path.addLines(between: [CGPoint(x: rect.minX + cut, y: rect.minY), CGPoint(x: rect.maxX - cut, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY + cut), CGPoint(x: rect.maxX, y: rect.maxY - cut),
                                CGPoint(x: rect.maxX - cut, y: rect.maxY), CGPoint(x: rect.minX + cut, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY - cut), CGPoint(x: rect.minX, y: rect.minY + cut)])
        path.closeSubpath()
        return path
    }
}

extension NSBezierPath {
    convenience init(plate rect: NSRect, cut: CGFloat) { self.init(cgPath: Plate.outline(rect, cut: cut)) }
}

/// The stripes painted around a door that opens to nothing.
public struct Hazard: View {
    let tint: Color, step: CGFloat
    public init(_ tint: Color = Theme.glow, step: CGFloat = 7) { (self.tint, self.step) = (tint, step) }

    public var body: some View {
        Canvas { context, size in
            var stripes = Path(), x = -size.height
            while x < size.width {
                stripes.addLines([CGPoint(x: x, y: size.height), CGPoint(x: x + size.height, y: 0), CGPoint(x: x + size.height + step, y: 0), CGPoint(x: x + step, y: size.height)])
                stripes.closeSubpath()
                x += step * 2
            }
            context.fill(stripes, with: .color(tint))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The lines the plates were drawn with, and a cross where the big ones meet.
public struct Blueprint: View {
    public init() {}

    public var body: some View {
        Canvas { context, size in
            let step: CGFloat = 26, every = 4
            var thin = Path(), crosses = Path()
            for (index, x) in stride(from: step / 2, to: size.width, by: step).enumerated() {
                thin.addRect(CGRect(x: x, y: 0, width: 0.5, height: size.height))
                guard index % every == 1 else { continue }
                for (row, y) in stride(from: step / 2, to: size.height, by: step).enumerated() where row % every == 1 {
                    crosses.addRect(CGRect(x: x - 3, y: y - 0.25, width: 6.5, height: 1))
                    crosses.addRect(CGRect(x: x - 0.25, y: y - 3, width: 1, height: 6.5))
                }
            }
            for y in stride(from: step / 2, to: size.height, by: step) { thin.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.5)) }
            context.fill(thin, with: .color(Theme.text.opacity(0.035)))
            context.fill(crosses, with: .color(Theme.text.opacity(0.11)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A gauge made of cells: the lit ones are what there is.
struct Cells: Shape {
    var width: CGFloat = 5, gap: CGFloat = 2.5
    func path(in rect: CGRect) -> Path {
        let lean = min(rect.height * 0.35, 3)
        return Path { path in
            for x in stride(from: rect.minX, to: rect.maxX - width + 0.5, by: width + gap) {
                path.addLines([CGPoint(x: x + lean, y: rect.minY), CGPoint(x: x + width + lean, y: rect.minY), CGPoint(x: x + width, y: rect.maxY), CGPoint(x: x, y: rect.maxY)])
                path.closeSubpath()
            }
        }
    }
}
