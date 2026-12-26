import AppKit
import SwiftUI

/// Draws a window into a PNG without ever showing it, to check the design from a script:
/// `MTPforMac --snapshot out.png [--size 1180x760] [--light] [--language es]`.
@MainActor public enum Snapshot {
    public static func argument(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        return arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    public static var output: String? { argument("--snapshot") }

    /// Runs `steps` once the view is up, waiting after each, then saves the picture and quits.
    public static func run(_ view: some View, to path: String, steps: [() -> Void]) {
        let size = (argument("--size") ?? "1180x760").split(separator: "x").compactMap { Double($0) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        Stage.shared.still = argument("--time").flatMap(Double.init) ?? 4.2
        Lingo.shared.isSaving = false
        Lingo.shared.choice = argument("--language").flatMap(Language.init) ?? .en
        NSApp.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size[0], height: size[1]), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.wantsLayer = true
        window.contentView = host
        window.setContentSize(NSSize(width: size[0], height: size[1]))
        Task {
            for step in steps {
                step()
                try? await Task.sleep(for: .seconds(1.2))
            }
            let target = window.contentView!
            target.layoutSubtreeIfNeeded()
            if CommandLine.arguments.contains("--dump") { dump(target, 0) }
            hidePockets(target)
            bakeTints(target.layer!)
            window.displayIfNeeded()
            CATransaction.flush()
            let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size[0] * 2), pixelsHigh: Int(size[1] * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let context = NSGraphicsContext(bitmapImageRep: picture)!.cgContext
            context.scaleBy(x: 2, y: 2)
            if target.isFlipped {
                context.translateBy(x: 0, y: size[1])
                context.scaleBy(x: 1, y: -1)
            }
            // The layers, not `cacheDisplay`: that one draws every view into one bitmap and a clear background wipes what is behind it.
            NSApp.appearance?.performAsCurrentDrawingAppearance { target.layer!.render(in: context) }
            try? picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
        NSApp.run()
    }

    /// The blur macOS 26 puts under scroll edges only works in the real compositor; in a picture it wipes the whole table.
    private static func hidePockets(_ view: NSView) {
        if view.className.contains("Pocket") || view.className == "BackdropView" { view.isHidden = true }
        view.subviews.forEach(hidePockets)
    }

    /// SwiftUI tints some symbols with a filter that only the compositor applies: in a picture they would come out white.
    private static func bakeTints(_ layer: CALayer) {
        layer.sublayers?.forEach(bakeTints)
        guard let tint = (layer.filters as? [NSObject])?.first(where: { "\($0)".contains("multiplyColor") }), let color = tint.value(forKey: "inputColor"), CFGetTypeID(color as CFTypeRef) == CGColor.typeID,
              let parts = layer.sublayers, let first = parts.first else { return }
        let area = parts.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -1, dy: -1), scale: CGFloat = 2
        guard let context = CGContext(data: nil, width: Int(area.width * scale), height: Int(area.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        // Layers that count from the top, on a bitmap that counts from the bottom.
        context.translateBy(x: 0, y: area.height * scale)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        layer.filters = nil
        layer.render(in: context)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color as! CGColor)
        context.fill(area)
        let baked = CALayer()
        baked.contents = context.makeImage()
        baked.frame = area
        layer.sublayers = [baked]
    }

    private static func dump(_ view: NSView, _ depth: Int) {
        print(String(repeating: " ", count: depth), type(of: view), view.frame, view.isHidden ? "hidden" : "", view.wantsLayer ? "layer" : "")
        if let field = view as? NSTextField { print(String(repeating: " ", count: depth), "text:", field.stringValue, "placeholder:", field.placeholderAttributedString ?? field.placeholderString ?? "") }
        view.subviews.forEach { dump($0, depth + 1) }
    }
}
