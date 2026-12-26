import XCTest
@testable import MCPKit

final class MacPlaceTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("home-\(UUID().uuidString)")
        for folder in ["Downloads", "Library/LaunchAgents", ".ssh"] { try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true) }
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Downloads/agents"), withDestinationURL: home.appendingPathComponent("Library/LaunchAgents"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("Downloads/system"), withDestinationURL: URL(fileURLWithPath: "/usr/local"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func isFine(_ path: String) -> Bool { (try? MacPlace.check(path.hasPrefix("/") ? path : home.path + "/" + path, home: home.path)) != nil }

    func testLetsIntoWhatThePersonSees() {
        for path in ["Downloads", "Downloads/new/deeper", "Pictures/2026", "/Volumes/Disk/Games"] { XCTAssertTrue(isFine(path), path) }
    }

    func testKeepsOutOfTheRest() {
        for path in ["", "Library/LaunchAgents", "library/LaunchAgents/x", "LIBRARY", ".ssh", ".zshrc", "Downloads/.hidden/x", "Downloads/../Library", "Downloads/../.ssh/keys",
                     "Downloads/agents", "Downloads/agents/new", "Downloads/system/bin", "/", "/etc", "/Library/LaunchDaemons", "/Applications", "/Users/somebody/Downloads", "/Volumes", "/Volumes/Disk/.hidden"] {
            XCTAssertFalse(isFine(path), path)
        }
        XCTAssertThrowsError(try MacPlace.check("Downloads", home: home.path), "it has to be a whole path")
    }

    func testTheStartupDiskIsNotAnotherDisk() throws {
        let link = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: "/Volumes").first { (try? FileManager.default.destinationOfSymbolicLink(atPath: "/Volumes/" + $0)) == "/" })
        XCTAssertFalse(isFine("/Volumes/\(link)/etc"))
        XCTAssertFalse(isFine("/Volumes/\(link)\(home.path)/Library/LaunchAgents"))
    }
}
