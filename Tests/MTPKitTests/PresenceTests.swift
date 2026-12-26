import XCTest
@testable import MTPKit

final class PresenceTests: XCTestCase {
    private let console = PresenceTests.device(1, "Nintendo Switch 2"), phone = PresenceTests.device(2, "Pixel"), demo = DetectedDevice.simulated(root: URL(fileURLWithPath: "/tmp"))
    private var presence = Presence()
    private var now = Date(timeIntervalSince1970: 0)

    private static func device(_ id: UInt64, _ name: String, owner: String? = nil) -> DetectedDevice {
        DetectedDevice(id: id, name: name, serial: "", vendorID: 0x057E, productID: 0, linkSpeed: 480, owner: owner, ownerPID: owner == nil ? 0 : 99)
    }

    private func next(_ found: [DetectedDevice], _ current: DetectedDevice? = nil, _ link: Presence.Link = .idle, takesOver: Bool = true) -> Presence.Action {
        presence.next(found: found, current: current, link: link, takesOver: takesOver, now: now)
    }

    func testConnectsToWhatIsAlreadyThereAndToWhatArrives() {
        XCTAssertEqual(next([]), .stay)
        XCTAssertEqual(next([console]), .connect(console, quietly: false))
        XCTAssertEqual(next([console], console, .busy), .stay)
        XCTAssertEqual(next([console, phone], console, .busy), .stay)
    }

    func testLeavesWhenItIsUnpluggedAndTakesTheOther() {
        XCTAssertEqual(next([], console, .busy), .forget)
        XCTAssertEqual(next([], console, .failed), .forget)
        XCTAssertEqual(next([phone], console, .busy), .connect(phone, quietly: false))
    }

    func testWhatWasLetGoWaitsUntilItIsPluggedInAgainOrChosen() {
        presence.letGo([console.id])
        XCTAssertEqual(next([console]), .stay)
        XCTAssertEqual(next([console, phone]), .connect(phone, quietly: false))
        // Plugged in again, macOS gives it another number.
        let again = Self.device(7, "Nintendo Switch 2")
        XCTAssertEqual(next([again]), .connect(again, quietly: false))
        presence.letGo([again.id])
        presence.choose(again.id)
        XCTAssertEqual(next([again]), .connect(again, quietly: false))
    }

    func testTriesAgainByItselfLessAndLessOften() {
        var waits: [TimeInterval] = []
        for _ in 0..<8 {
            presence.failed(now: now)
            let start = now
            while next([console], console, .failed) == .stay { now += 0.5 }
            XCTAssertEqual(next([console], console, .failed), .connect(console, quietly: true))
            waits.append(now.timeIntervalSince(start))
        }
        XCTAssertEqual(waits.first!, 2)
        XCTAssertEqual(waits, waits.sorted())
        XCTAssertEqual(waits.last!, 15)
        presence.failed(now: now)
        presence.hurry()
        XCTAssertEqual(next([console], console, .failed), .connect(console, quietly: true))
        presence.connected()
        presence.failed(now: now)
        now += 2
        XCTAssertEqual(next([console], console, .failed), .connect(console, quietly: true))
    }

    func testWaitsForAnotherProgramToFinish() {
        let held = Self.device(1, "Nintendo Switch 2", owner: "OpenMTP"), camera = Self.device(1, "Nintendo Switch 2", owner: "ptpcamerad")
        XCTAssertEqual(next([held], held, .inUse), .stay)
        XCTAssertEqual(next([camera], held, .inUse, takesOver: false), .stay)
        XCTAssertEqual(next([camera], held, .inUse), .connect(camera, quietly: true))
        XCTAssertEqual(next([console], held, .inUse, takesOver: false), .connect(console, quietly: true))
    }

    func testARealDeviceEndsTheDemo() {
        XCTAssertEqual(next([], demo, .busy), .stay)
        XCTAssertEqual(next([console], demo, .busy), .connect(console, quietly: false))
        presence.letGo([console.id])
        XCTAssertEqual(next([console], demo, .busy), .stay)
    }
}
