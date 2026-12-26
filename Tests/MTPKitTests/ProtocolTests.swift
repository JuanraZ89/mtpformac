import CryptoKit
import XCTest
@testable import MTPKit

final class ProtocolTests: XCTestCase {
    private var base: URL!
    private var phone: URL!
    private var mac: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("mtp-\(UUID().uuidString)")
        phone = base.appendingPathComponent("phone")
        mac = base.appendingPathComponent("mac")
        for folder in [phone!, mac!] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    private func connect(_ behaviour: SimulatedDevice.Behaviour = .init(), packet: Int = 1024) async throws -> (MTPDevice, SimulatedDevice, Folder) {
        let pipe = SimulatedDevice(root: phone, behaviour: behaviour, maxPacketSize: packet)
        let device = try await MTPDevice.connect(pipe: pipe)
        let storage = try await device.storages()[0]
        return (device, pipe, storage.root)
    }

    @discardableResult
    private func file(_ name: String, _ size: Int, in folder: URL) throws -> Data {
        var data = Data(count: size)
        data.withUnsafeMutableBytes { if size > 0 { arc4random_buf($0.baseAddress!, size) } }
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return data
    }

    // Sizes around every boundary: packet, first read, chunk.
    private let edgeSizes = [0, 1, 500, 512, 1011, 1012, 1013, 1024, 2036, 524_276, 524_277, 524_288, 4_194_292, 4_194_293, 4_194_304, 8_388_596, 8_388_608, 9_000_000]

    func testEverySizeSurvivesTheTripBothWays() async throws {
        for (splits, packet) in [(false, 1024), (true, 1024), (false, 512), (true, 512)] {
            let (device, _, root) = try await connect(.init(splitsHeader: splits), packet: packet)
            for size in edgeSizes {
                let name = "f\(size)-\(splits)-\(packet)"
                let data = try file(name, size, in: mac)
                let sent = try await device.upload(mac.appendingPathComponent(name), as: name, to: root)
                XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent(name)), data, name)
                let back = mac.appendingPathComponent("back")
                try await device.download(sent, to: back)
                XCTAssertEqual(try Data(contentsOf: back), data, name)
            }
            device.disconnect()
        }
    }

    func testListingAgreesWithAndWithoutPropertyLists() async throws {
        for index in 0..<150 { try file("carpeta/foto \(index).jpg", index, in: phone) }
        try file("canción ñ.mp3", 10, in: phone)
        var results: [Set<String>] = []
        for hasPropList in [true, false] {
            let (device, pipe, root) = try await connect(.init(hasPropList: hasPropList))
            let top = try await device.list(root)
            XCTAssertEqual(Set(top.map(\.name)), ["carpeta", "canción ñ.mp3"].map(\.precomposedStringWithCanonicalMapping).reduce(into: []) { $0.insert($1) })
            let photos = try await device.list(top.first { $0.isFolder }!.folder)
            results.append(Set(photos.map { "\($0.name)|\($0.size)|\($0.isFolder)|\($0.modified!)" }))
            if hasPropList { XCTAssertLessThan(pipe.operationCounts[0x1008] ?? 0, 5, "one request should have been enough") }
        }
        XCTAssertEqual(results[0], results[1])
        XCTAssertEqual(results[0].count, 150)
    }

    func testCopyingAFolderAsksOncePerFolderNotOncePerFile() async throws {
        for index in 0..<300 { try file("game/Graphics/\(index).png", 100, in: mac) }
        try file("game/Graphics/old.png", 100, in: phone)
        let (device, pipe, root) = try await connect()
        let plan = try await device.planUpload([mac.appendingPathComponent("game")], to: root)
        XCTAssertEqual(plan.fileCount, 300)
        let result = await device.run(plan, policy: .update) { _ in }
        XCTAssertEqual(result.failures.count, 0)
        XCTAssertNil(result.stoppedBy)
        XCTAssertEqual(result.progress.filesDone, 300)
        XCTAssertLessThanOrEqual(pipe.operationCounts[0x1007] ?? 0, 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: phone.appendingPathComponent("game/Graphics").path).count, 301)

        // Again: everything is already there.
        let second = try await device.planUpload([mac.appendingPathComponent("game")], to: root)
        XCTAssertEqual(second.identicalCount, 300)
        let repeated = await device.run(second, policy: .update) { _ in }
        XCTAssertEqual(repeated.progress.filesSkipped, 300)
        XCTAssertEqual(repeated.progress.filesDone, 0)
    }

    func testConflictPolicies() async throws {
        let new = try file("a.txt", 300, in: mac), old = try file("a.txt", 200, in: phone)
        let (device, _, root) = try await connect()
        func copy(_ policy: ConflictPolicy) async throws -> TransferResult {
            await device.run(try await device.planUpload([mac.appendingPathComponent("a.txt")], to: root), policy: policy, verify: true) { _ in }
        }
        var result = try await copy(.skip)
        XCTAssertEqual(result.progress.filesSkipped, 1)
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent("a.txt")), old)
        result = try await copy(.keepBoth)
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent("a 2.txt")), new)
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent("a.txt")), old)
        result = try await copy(.replace)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent("a.txt")), new)
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: phone.path)), ["a.txt", "a 2.txt"], "nothing temporary stays behind")
    }

    func testAPulledCableNeverCostsTheOldFile() async throws {
        try file("save.dat", 9_000_000, in: mac)
        let old = try file("save.dat", 5000, in: phone)
        let (device, _, root) = try await connect(.init(unplugAfter: 5_000_000))
        let result = await device.run(try await device.planUpload([mac.appendingPathComponent("save.dat")], to: root), policy: .replace) { _ in }
        XCTAssertEqual(result.stoppedBy, .disconnected)
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent("save.dat")), old)
    }

    /// What was chosen about the files already there still holds when the cable comes back.
    func testGoingOnAfterAPulledCableRespectsTheChoice() async throws {
        for policy in ConflictPolicy.allCases {
            for folder in [phone!, mac!] { try FileManager.default.removeItem(at: folder); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let names = ["a.txt", "b.bin", "c.txt"], sources = names.map { mac.appendingPathComponent($0) }
            let new = try [file("a.txt", 300, in: mac), file("b.bin", 9_000_000, in: mac), file("c.txt", 400, in: mac)]
            let old = try [file("a.txt", 200, in: phone), file("c.txt", 100, in: phone)]

            let (first, _, before) = try await connect(.init(unplugAfter: 5_000_000))
            let cut = await first.run(try await first.planUpload(sources, to: before), policy: policy) { _ in }
            XCTAssertEqual(cut.stoppedBy, .disconnected)
            // Some devices keep the half that arrived.
            try new[1].prefix(4_000_000).write(to: phone.appendingPathComponent("b.bin"))

            let (second, _, after) = try await connect()
            let result = await second.run(try await second.planUpload(sources, to: after), policy: policy, memory: cut.memory) { _ in }
            XCTAssertNil(result.stoppedBy)
            XCTAssertTrue(result.failures.isEmpty)
            func there(_ name: String) throws -> Data { try Data(contentsOf: phone.appendingPathComponent(name)) }
            XCTAssertEqual(try there("b.bin"), new[1], "\(policy)")
            let keepsOld = policy == .skip || policy == .keepBoth
            XCTAssertEqual(try there("a.txt"), keepsOld ? old[0] : new[0], "\(policy)")
            XCTAssertEqual(try there("c.txt"), keepsOld ? old[1] : new[2], "\(policy)")
            XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: phone.path)), Set(names + (policy == .keepBoth ? ["a 2.txt", "c 2.txt"] : [])), "\(policy)")
        }
    }

    func testOneRefusedFileDoesNotStopTheRest() async throws {
        try file("in/bien.txt", 10, in: mac)
        try file("in/año.txt", 10, in: mac)
        try file("in/también/dentro.txt", 10, in: mac)
        let (device, _, root) = try await connect(.init(asciiOnly: true))
        let result = await device.run(try await device.planUpload([mac.appendingPathComponent("in")], to: root), policy: .update) { _ in }
        XCTAssertNil(result.stoppedBy)
        XCTAssertEqual(Set(result.failures.map(\.path)), ["in/año.txt", "también", "in/también/dentro.txt"].map(\.precomposedStringWithCanonicalMapping).reduce(into: []) { $0.insert($1) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.appendingPathComponent("in/bien.txt").path))
    }

    func testCancellingAnUploadLeavesNoTraceAndTheConnectionAlive() async throws {
        try file("big.bin", 60_000_000, in: mac)
        let (device, _, root) = try await connect()
        let control = TransferControl()
        var seen = 0
        do {
            try await device.upload(mac.appendingPathComponent("big.bin"), as: "big.bin", to: root, control: control) { seen += $0.count; if seen > 10_000_000 { control.cancel() } }
            XCTFail("it should have been cancelled")
        } catch { XCTAssertEqual(MTPError.from(error), .cancelled) }
        let left = try await device.list(root)
        XCTAssertEqual(left, [])
    }

    func testAnInterruptedDownloadGoesOnWhereItStopped() async throws {
        let data = try file("video.mp4", 150_000_000, in: phone)
        let (first, pipe, root) = try await connect()
        let object = try await first.list(root)[0]
        let target = mac.appendingPathComponent("video.mp4")
        var seen = 0
        do {
            try await first.download(object, to: target) { seen += $0.count; if seen > 70_000_000 { pipe.close() } }
            XCTFail("the cable was pulled")
        } catch { XCTAssertTrue(MTPError.from(error).endsConnection) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))

        let (second, _, _) = try await connect()
        let again = try await second.list(root)[0]
        var resumedAt: UInt64 = 0
        try await second.download(again, to: target, onResume: { resumedAt = $0 })
        XCTAssertGreaterThan(resumedAt, 60_000_000)
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: target)), SHA256.hash(data: data))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: mac.path), ["video.mp4"])
    }

    func testRenameMoveDeleteAndFolders() async throws {
        try file("a.txt", 10, in: phone)
        let (device, _, root) = try await connect()
        let folder = try await device.makeFolder("Nueva", in: root)
        let object = try await device.list(root).first { $0.name == "a.txt" }!
        try await device.rename(object, to: "b.txt")
        try await device.move(object, to: folder.folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.appendingPathComponent("Nueva/b.txt").path))
        try await device.delete(folder)
        let left = try await device.list(root)
        XCTAssertEqual(left, [])
    }

    func testADeviceCannotWriteOutsideTheChosenFolder() {
        XCTAssertEqual(MTPDevice.localName("../../.zshrc"), "..:..:.zshrc")
        XCTAssertEqual(MTPDevice.localName(".."), "_")
        XCTAssertEqual(MTPDevice.localName(""), "_")
    }

    func testDatesAndStrings() throws {
        let date = WireDate.parse("20261223T213005.0")!
        XCTAssertEqual(WireDate.format(date), "20261223T213005")
        XCTAssertEqual(WireDate.parse("20261223T213005Z")!.timeIntervalSince1970, 1_798_061_405)
        XCTAssertNil(WireDate.parse("garbage"))
        var writer = WireWriter()
        writer.string("ñandú 🎮")
        var reader = WireReader(writer.data)
        XCTAssertEqual(try reader.string(), "ñandú 🎮")
        XCTAssertThrowsError(try reader.integer(UInt8.self))
    }
}
