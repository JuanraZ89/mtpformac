import Foundation
import USBBridge

/// The USB side of an MTP connection: one bulk pipe each way. The real one is `USBPipe`; `SimulatedDevice` provides another.
/// Requests complete in the order they were submitted.
protocol BulkPipe: AnyObject, Sendable {
    var maxPacketSize: Int { get }
    func makeBuffer(_ capacity: Int) -> NSMutableData
    /// nil sends a zero-length packet.
    func write(_ data: NSMutableData?, completion: @escaping (Error?, Int) -> Void)
    /// Completes when the buffer is full or a short packet arrives.
    func read(into data: NSMutableData, completion: @escaping (Error?, Int) -> Void)
    /// Asks the device to drop the current transaction. False when it does not know how.
    func cancelTransaction(_ id: UInt32) -> Bool
    func abort()
    func observeEvents(_ handler: @escaping (Data) -> Void)
    func close()
}

final class USBPipe: BulkPipe, @unchecked Sendable {
    private let channel: USBChannel

    init(registryID: UInt64) throws { channel = try USBChannel(registryID: registryID) }

    var maxPacketSize: Int { max(Int(channel.maxPacketSize), 64) }

    func makeBuffer(_ capacity: Int) -> NSMutableData {
        channel.transferBuffer(withCapacity: UInt(capacity)) ?? NSMutableData(length: capacity)!
    }

    func write(_ data: NSMutableData?, completion: @escaping (Error?, Int) -> Void) {
        channel.write(data) { completion($0, Int($1)) }
    }

    func read(into data: NSMutableData, completion: @escaping (Error?, Int) -> Void) {
        channel.read(into: data) { completion($0, Int($1)) }
    }

    /// Still Image class requests: Cancel (0x64), then Get Device Status (0x67) until the device says it is ready.
    func cancelTransaction(_ id: UInt32) -> Bool {
        var request = WireWriter()
        request.integer(UInt16(0x4001))
        request.integer(id)
        guard channel.sendClassRequest(0x64, toHost: false, data: NSMutableData(data: request.data)) >= 0 else { return false }
        channel.abortTransfers()
        channel.clearStalls()
        for _ in 0..<30 {
            let status = NSMutableData(length: 32)!
            guard channel.sendClassRequest(0x67, toHost: true, data: status) >= 4 else { return false }
            if status.bytes.loadUnaligned(fromByteOffset: 2, as: UInt16.self).littleEndian != ResponseCode.deviceBusy { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    func abort() { channel.abortTransfers() }
    func observeEvents(_ handler: @escaping (Data) -> Void) { channel.readEvents(handler: handler) }
    func close() { channel.close() }
}
