import AirlockUI
import AppKit
import SwiftUI

/// The icon, drawn with the app's own art: `Airlock --icon Resources/Airlock.iconset` (scripts/icon.sh packs it).
@MainActor enum AppIcon {
    static func write(to folder: URL) throws {
        Stage.shared.still = 2
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = CGFloat(size * scale), canvas: CGFloat = pixels <= 64 ? 128 : 256
                let renderer = ImageRenderer(content: IconArt(isSmall: pixels <= 64).frame(width: canvas, height: canvas).environment(\.colorScheme, .dark))
                renderer.scale = pixels / canvas
                guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }
}

private struct IconArt: View {
    let isSmall: Bool

    var body: some View {
        GeometryReader { area in
            let side = area.size.width * 0.805, shape = RoundedRectangle(cornerRadius: side * 0.2255, style: .continuous)
            ZStack {
                LinearGradient(colors: [Color(red: 0.22, green: 0.20, blue: 0.18), Color(red: 0.07, green: 0.065, blue: 0.06)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.glow.opacity(0.55), .clear], center: .top, startRadius: 0, endRadius: side * 0.75)
                Hatch(openness: isSmall ? 0.62 : 0.46, mood: .waiting).padding(side * 0.055)
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: side * 0.006) }
            .background { shape.fill(.black).shadow(color: .black.opacity(0.35), radius: side * 0.02, y: side * 0.012) }
            .frame(width: area.size.width, height: area.size.height)
        }
    }
}
