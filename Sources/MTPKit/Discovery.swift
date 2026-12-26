import AppKit
import Lingo
import USBBridge

/// A device that is plugged in, connected or not.
public struct DetectedDevice: Sendable, Identifiable, Hashable {
    public let id: UInt64
    public var name: String
    public var serial: String
    public var vendorID: Int
    public var productID: Int
    public var linkSpeed: Int
    /// Another program that has the device open.
    public var owner: String?
    var ownerPID: Int32
    /// A folder on this Mac that plays the part of a device.
    var simulatedRoot: URL?
    var isShowcase = false
    public var isSimulated: Bool { simulatedRoot != nil }

    /// Apple's camera helpers grab anything that looks like a camera, and start again by themselves when needed.
    public var isHeldBySystem: Bool { owner.map { ["ptpcamerad", "mscamerad-xpc", "mscamerad", "icdd"].contains($0) } ?? false }

    /// A device made of a local folder: to try the app, and to test it. The one of the showcase has the speed and the space of a real phone.
    public static func simulated(root: URL, name: String = "Demo", isShowcase: Bool = false) -> DetectedDevice {
        DetectedDevice(id: 0, name: name, serial: "demo", vendorID: 0, productID: 0, linkSpeed: 5000, owner: nil, ownerPID: 0, simulatedRoot: root, isShowcase: isShowcase)
    }
}

public enum Discovery {
    public static func devices() -> [DetectedDevice] {
        USBChannel.connectedInterfaces().map { info in
            let product = info.productName.trimmingCharacters(in: .whitespaces), vendor = info.vendorName.trimmingCharacters(in: .whitespaces)
            return DetectedDevice(id: info.registryID, name: [product, vendor].first { !$0.isEmpty } ?? t("USB device"), serial: info.serialNumber,
                                  vendorID: Int(info.vendorID), productID: Int(info.productID), linkSpeed: Int(info.linkSpeed),
                                  owner: info.ownerName, ownerPID: info.ownerPID)
        }
    }

    /// `handler` runs on the main queue each time something is plugged in or out.
    public static func monitor(_ handler: @escaping @Sendable () -> Void) { USBChannel.startMonitoring(handler) }

    /// Opens the device. When only macOS's own camera helper has it, asks the helper to quit and takes its turn.
    public static func connect(_ device: DetectedDevice) async throws -> MTPDevice {
        if let root = device.simulatedRoot {
            let phone = SimulatedDevice.Behaviour(speed: 90_000_000, space: (256_000_000_000, 158_400_000_000))
            return try await MTPDevice.connect(pipe: SimulatedDevice(root: root, behaviour: device.isShowcase ? phone : .init()), fallbackName: device.name, linkSpeed: device.linkSpeed)
        }
        var lastError: MTPError = .disconnected
        for attempt in 0..<12 {
            let current = devices().first { $0.id == device.id }
            guard let current else { throw MTPError.disconnected }
            if let owner = current.owner {
                // Ours, and still saying goodbye: it takes a moment.
                if current.ownerPID == getpid() { lastError = .inUse(by: nil); try await Task.sleep(for: .milliseconds(250)); continue }
                guard current.isHeldBySystem, current.ownerPID > 0 else { throw MTPError.inUse(by: owner) }
                kill(current.ownerPID, SIGTERM)
                try await Task.sleep(for: .milliseconds(60))
            }
            do {
                let pipe = try USBPipe(registryID: device.id)
                return try await MTPDevice.connect(pipe: pipe, fallbackName: device.name, linkSpeed: device.linkSpeed)
            } catch {
                lastError = MTPError.from(error)
                // Another program can win the race; a phone can need a moment after being plugged in.
                guard attempt < 11 else { break }
                switch lastError {
                case .inUse: try await Task.sleep(for: .milliseconds(80))
                case .disconnected, .timedOut, .usb: try await Task.sleep(for: .milliseconds(400)); if attempt > 3 { throw lastError }
                default: throw lastError
                }
            }
        }
        if case .inUse = lastError { throw MTPError.inUse(by: devices().first { $0.id == device.id }?.owner) }
        throw lastError
    }
}
