import AppKit

/// A made-up phone to look around in without plugging anything in.
enum DemoContent {
    static let release = Updater.Release(version: "1.0", notes: ["Copies start sooner on phones with a lot of photos.", "The files of a camera are grouped by day.", "Fixes a copy that never ended on some cables."])

    static func make() throws -> URL {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("mtpformac-demo-5/Pixel 11")
        if files.fileExists(atPath: root.path) { return root }
        for folder in ["Alarms", "Android/data", "DCIM/Camera", "Documents/Invoices", "Download", "Movies", "Music/Summer", "Pictures/Screenshots", "switch"] {
            try files.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        func write(_ path: String, _ size: Int, daysAgo: Double) throws {
            let url = root.appendingPathComponent(path)
            files.createFile(atPath: url.path, contents: nil)
            // Sparse: it reads as zeros and takes no room on the disk.
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
            try files.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
        }
        for index in 0..<24 {
            let url = root.appendingPathComponent("DCIM/Camera/PXL_202612\(String(format: "%02d", 23 - index % 23))_\(1000 + index * 37).jpg")
            try photo(index).write(to: url)
            try files.setAttributes([.modificationDate: Date().addingTimeInterval(Double(-index) * 40_000)], ofItemAtPath: url.path)
        }
        for index in 0..<4 { try photo(30 + index).write(to: root.appendingPathComponent("Pictures/Screenshots/Screenshot_\(index + 1).jpg")) }
        try write("DCIM/Camera/VID_20261221.mp4", 842_000_000, daysAgo: 2)
        try write("Download/trail-map.gpx", 48_200, daysAgo: 1)
        try write("Download/museum-tickets.pdf", 1_240_000, daysAgo: 3)
        try write("Download/notes-backup.zip", 18_600_000, daysAgo: 9)
        try write("Documents/Contract.pdf", 820_000, daysAgo: 60)
        try write("Documents/Invoices/2026-11.pdf", 96_000, daysAgo: 22)
        for (index, name) in ["Open Road", "Shoreline", "Last Light", "Noon"].enumerated() { try write("Music/Summer/0\(index + 1) \(name).flac", 24_000_000 + index * 1_700_000, daysAgo: 140) }
        try write("Read me.txt", 1_200, daysAgo: 300)
        return root
    }

    private static func photo(_ seed: Int) -> Data {
        let size = NSSize(width: 640, height: 480), hue = CGFloat(seed * 47 % 360) / 360
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(starting: NSColor(hue: hue, saturation: 0.35, brightness: 0.95, alpha: 1), ending: NSColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.55, alpha: 1))!.draw(in: NSRect(origin: .zero, size: size), angle: -90)
        NSColor(white: 1, alpha: 0.85).setFill()
        NSBezierPath(ovalIn: NSRect(x: 90 + seed * 31 % 380, y: 260 + seed * 17 % 90, width: 74, height: 74)).fill()
        for layer in 0..<3 {
            NSColor(hue: (hue + 0.05).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.42 - CGFloat(layer) * 0.1, alpha: 1).setFill()
            let hills = NSBezierPath()
            hills.move(to: .zero)
            for x in stride(from: 0, through: 640, by: 16) {
                hills.line(to: NSPoint(x: CGFloat(x), y: 210 - CGFloat(layer) * 62 + 34 * sin(CGFloat(x) / (70 + CGFloat(seed % 5) * 14) + CGFloat(seed + layer * 2))))
            }
            hills.line(to: NSPoint(x: 640, y: 0))
            hills.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) ?? Data()
    }
}
