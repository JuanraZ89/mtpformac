import MTPforMacUI
import AppKit
import SwiftUI

/// The icon, drawn with the app's own art: `MTPforMac --icon Resources/MTPforMac.iconset` (scripts/icon.sh packs it).
@MainActor enum AppIcon {
    static func write(to folder: URL) throws {
        Stage.shared.still = 2
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = CGFloat(size * scale), canvas: CGFloat = pixels <= 64 ? 128 : 256
                let renderer = ImageRenderer(content: IconArt(isSmall: pixels <= 64).frame(width: canvas, height: canvas).environment(\.colorScheme, .dark))
                renderer.scale = pixels / canvas
                guard let image = renderer.cgImage.flatMap(light), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }

    /// The renderer gives 16 bits per colour, which look the same as 8 and weigh four times more.
    private static func light(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3), let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

private struct IconArt: View {
    let isSmall: Bool

    var body: some View {
        GeometryReader { area in
            let side = area.size.width * 0.805, shape = RoundedRectangle(cornerRadius: side * 0.2255, style: .continuous)
            ZStack {
                LinearGradient(colors: [Color(red: 0.03, green: 0.05, blue: 0.14), Color(red: 0.07, green: 0.10, blue: 0.28)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.counter.opacity(0.42), .clear], center: .topLeading, startRadius: 0, endRadius: side * 0.80)
                DeviceScene(kind: .phone, plain: side * (isSmall ? 0.032 : 0.017), center: UnitPoint(x: 0.64, y: 0.44), size: isSmall ? 0.74 : 0.70, floor: 0.97, wall: side * 0.02)
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: side * 0.006) }
            .background { shape.fill(.black).shadow(color: .black.opacity(0.35), radius: side * 0.02, y: side * 0.012) }
            .frame(width: area.size.width, height: area.size.height)
        }
    }
}
