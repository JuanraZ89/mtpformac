import Foundation

/// Where Claude may read and write on the Mac: what the person sees in the Finder. A file name on a device can carry somebody else's words,
/// and those should never reach a hidden folder or the Library, where the Mac keeps what it runs by itself.
public enum MacPlace {
    public struct Refusal: LocalizedError { public let errorDescription: String? }

    public static func check(_ path: String) throws -> URL { try check(path, home: NSHomeDirectory()) }

    static func check(_ path: String, home: String) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { throw Refusal(errorDescription: "“\(path)” has to be a whole path, or start with ~.") }
        // Follow the links of the part that exists, so none leads somewhere else.
        var existing = URL(fileURLWithPath: expanded).standardizedFileURL, missing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        let real = missing.reduce(existing.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
        let home = URL(fileURLWithPath: home).resolvingSymlinksInPath().pathComponents, parts = real.pathComponents
        let inside: ArraySlice<String>
        if parts.count > home.count, Array(parts.prefix(home.count)) == home { inside = parts.dropFirst(home.count) }
        else if parts.count > 2, parts[1] == "Volumes" { inside = parts.dropFirst(2) }
        else { throw Refusal(errorDescription: "Claude can only use the person's own folders and other disks, not “\(real.path)”.") }
        guard inside.first?.lowercased() != "library", !inside.contains(where: { $0.hasPrefix(".") }) else { throw Refusal(errorDescription: "Claude cannot use hidden folders or the Library: “\(real.path)”.") }
        return real
    }
}
