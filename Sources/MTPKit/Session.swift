import Foundation
import Lingo

/// Runs MTP transactions, one at a time, over a pair of bulk pipes. Blocking: call it from one background queue only.
///
/// Files move in 4 MiB USB requests with several in flight, so the cable stays busy while the disk works.
final class Session: @unchecked Sendable {
    struct Outgoing {
        var size: UInt64
        /// Must fill the whole buffer.
        var fill: (UnsafeMutableRawBufferPointer) throws -> Void

        init(size: UInt64, fill: @escaping (UnsafeMutableRawBufferPointer) throws -> Void) {
            self.size = size
            self.fill = fill
        }

        init(_ data: Data) {
            var offset = 0
            self.init(size: UInt64(data.count)) { buffer in
                data.copyBytes(to: buffer, from: offset..<offset + buffer.count)
                offset += buffer.count
            }
        }
    }

    struct Incoming {
        /// For replies larger than 4 GiB, whose length does not fit in the header.
        var expectedSize: UInt64?
        var consume: (UnsafeRawBufferPointer) throws -> Void
    }

    static let headerSize = 12
    private static let unknownLength = UInt32.max
    private let chunk = 4 << 20
    private let depth = 3
    /// Enough for a phone that is slow to list a huge folder. A stuck device must not hang the app for ever.
    var timeout: TimeInterval = 120

    let pipe: BulkPipe
    private var transaction: UInt32 = 0
    private var pool: [NSMutableData] = []
    private var firstRead: NSMutableData?
    /// Bytes that arrived behind the end of a data phase: the start of the response.
    private var leftover = Data()
    /// Set after a failure that leaves the two sides out of step.
    private(set) var isBroken = false

    init(pipe: BulkPipe) { self.pipe = pipe }

    /// Sends a command, moves its data, and returns the response's parameters. Any other answer than OK is thrown.
    @discardableResult
    func run(_ operation: Operation, _ parameters: [UInt32] = [], send: Outgoing? = nil, receive: Incoming? = nil,
             isCancelled: () -> Bool = { false }) throws -> [UInt32] {
        guard !isBroken else { throw MTPError.disconnected }
        for attempt in 0... {
            do {
                return try attemptRun(operation, parameters, send: send, receive: receive, isCancelled: isCancelled)
            } catch MTPError.response(ResponseCode.deviceBusy) where attempt < 5 && send == nil {
                Thread.sleep(forTimeInterval: 0.1 * Double(attempt + 1))
            }
        }
        fatalError("unreachable")
    }

    func data(_ operation: Operation, _ parameters: [UInt32] = []) throws -> Data {
        var result = Data()
        try run(operation, parameters, receive: Incoming { result.append(contentsOf: $0) })
        return result
    }

    private func attemptRun(_ operation: Operation, _ parameters: [UInt32], send: Outgoing?, receive: Incoming?,
                            isCancelled: () -> Bool) throws -> [UInt32] {
        // OpenSession is always transaction 0.
        transaction = operation == .openSession ? 0 : (transaction == .max - 1 ? 1 : transaction + 1)
        leftover = Data()
        do {
            try sendCommand(operation, parameters)
            if let send { try sendData(operation, send, isCancelled: isCancelled) }
            if let receive, let early = try receiveData(receive, isCancelled: isCancelled) { return try check(early) }
            return try check(readResponse())
        } catch let error as MTPError {
            if case .response = error { throw error }
            recover(after: error)
            throw error
        } catch {
            // The disk failed, or a dataset made no sense: the transaction is still open on the device.
            let error = MTPError.from(error)
            recover(after: error)
            throw error
        }
    }

    private struct Response { var code: UInt16; var parameters: [UInt32] }

    private func check(_ response: Response) throws -> [UInt32] {
        guard response.code == ResponseCode.ok else { throw MTPError.response(response.code) }
        return response.parameters
    }

    private func recover(after error: MTPError) {
        if error == .disconnected || !pipe.cancelTransaction(transaction) {
            isBroken = true
            pipe.abort()
        }
    }

    // MARK: Requests in flight

    private final class Pending {
        let buffer: NSMutableData?
        private let done = DispatchSemaphore(value: 0)
        private var error: Error?
        private var count = 0

        init(_ buffer: NSMutableData?) { self.buffer = buffer }

        func finish(_ error: Error?, _ count: Int) {
            self.error = error
            self.count = count
            done.signal()
        }

        func wait(_ timeout: TimeInterval) throws -> Int {
            guard done.wait(timeout: .now() + timeout) == .success else { throw MTPError.timedOut }
            if let error { throw MTPError.from(error) }
            return count
        }
    }

    private func submitWrite(_ buffer: NSMutableData?) -> Pending {
        let pending = Pending(buffer)
        pipe.write(buffer) { pending.finish($0, $1) }
        return pending
    }

    private func submitRead(_ buffer: NSMutableData) -> Pending {
        let pending = Pending(buffer)
        pipe.read(into: buffer) { pending.finish($0, $1) }
        return pending
    }

    /// Whole chunks come from a pool the controller can use directly; anything smaller is a plain buffer.
    private func buffer(_ size: Int) -> NSMutableData {
        if size == chunk { return pool.popLast() ?? pipe.makeBuffer(chunk) }
        return NSMutableData(length: size)!
    }

    private func recycle(_ buffer: NSMutableData?) {
        if let buffer, buffer.length == chunk, pool.count < depth { pool.append(buffer) }
    }

    // MARK: Host to device

    private func header(_ length: UInt32, type: UInt16, code: UInt16) -> WireWriter {
        var writer = WireWriter()
        writer.integer(length)
        writer.integer(type)
        writer.integer(code)
        writer.integer(transaction)
        return writer
    }

    private func sendCommand(_ operation: Operation, _ parameters: [UInt32]) throws {
        var command = header(UInt32(Self.headerSize + parameters.count * 4), type: 1, code: operation.rawValue)
        parameters.forEach { command.integer($0) }
        _ = try submitWrite(NSMutableData(data: command.data)).wait(timeout)
    }

    private func sendData(_ operation: Operation, _ source: Outgoing, isCancelled: () -> Bool) throws {
        let total = source.size + UInt64(Self.headerSize)
        let head = header(total > UInt64(UInt32.max) ? Self.unknownLength : UInt32(total), type: 2, code: operation.rawValue).data
        var sent: UInt64 = 0
        var inFlight: [Pending] = []
        while sent < total {
            if isCancelled() { throw MTPError.cancelled }
            let size = Int(min(UInt64(chunk), total - sent))
            let block = buffer(size)
            var payload = UnsafeMutableRawBufferPointer(start: block.mutableBytes, count: size)
            if sent == 0 {
                head.copyBytes(to: payload)
                payload = UnsafeMutableRawBufferPointer(rebasing: payload[Self.headerSize...])
            }
            if !payload.isEmpty { try source.fill(payload) }
            inFlight.append(submitWrite(block))
            sent += UInt64(size)
            if inFlight.count == depth { try finishOldestWrite(&inFlight) }
        }
        // A transfer that ends exactly on a packet needs an empty packet to mark its end.
        if total % UInt64(pipe.maxPacketSize) == 0 { inFlight.append(submitWrite(nil)) }
        while !inFlight.isEmpty { try finishOldestWrite(&inFlight) }
    }

    private func finishOldestWrite(_ inFlight: inout [Pending]) throws {
        let oldest = inFlight.removeFirst()
        _ = try oldest.wait(timeout)
        recycle(oldest.buffer)
    }

    // MARK: Device to host

    private struct Container { var length: UInt32; var type: UInt16; var code: UInt16; var transaction: UInt32 }

    private func parseHeader(_ data: Data) throws -> Container {
        var reader = WireReader(data)
        return Container(length: try reader.integer(), type: try reader.integer(), code: try reader.integer(), transaction: try reader.integer())
    }

    /// Returns the response when the device answers with one instead of data, which is how it reports an error.
    private func receiveData(_ sink: Incoming, isCancelled: () -> Bool) throws -> Response? {
        let first = firstRead ?? pipe.makeBuffer(512 << 10)
        firstRead = first
        var count = 0
        for _ in 0..<3 where count == 0 { count = try submitRead(first).wait(timeout) }
        guard count >= Self.headerSize else { throw MTPError.malformed("cabecera corta") }
        let head = try parseHeader(Data(bytes: first.bytes, count: Self.headerSize))
        if head.type == 3 { return try parseResponse(Data(bytes: first.bytes, count: count)) }
        guard head.type == 2 else { throw MTPError.malformed(t("container of type \(Int(head.type))")) }

        var total: UInt64? = head.length == Self.unknownLength ? sink.expectedSize.map { $0 + UInt64(Self.headerSize) } : UInt64(head.length)
        if let known = total, known < UInt64(Self.headerSize) { total = sink.expectedSize.map { $0 + UInt64(Self.headerSize) } }
        let inFirst = Int(min(UInt64(count), total ?? .max))
        if inFirst > Self.headerSize {
            try sink.consume(UnsafeRawBufferPointer(start: first.bytes + Self.headerSize, count: inFirst - Self.headerSize))
        }
        if count > inFirst { leftover = Data(bytes: first.bytes + inFirst, count: count - inFirst) }

        guard let total else {
            // Length unknown: the data ends with the first short packet.
            var last = count, requested = first.length
            while last == requested {
                if isCancelled() { throw MTPError.cancelled }
                let block = buffer(chunk)
                last = try submitRead(block).wait(timeout)
                requested = chunk
                if last > 0 { try sink.consume(UnsafeRawBufferPointer(start: block.bytes, count: last)) }
                recycle(block)
            }
            return nil
        }

        var remaining = total - UInt64(inFirst)   // not received yet
        var covered: UInt64 = 0                   // asked for by requests in flight
        var inFlight: [Pending] = []
        var emptyReads = 0
        while remaining > 0 {
            if isCancelled() { throw MTPError.cancelled }
            while covered < remaining, inFlight.count < depth {
                let packets = UInt64(pipe.maxPacketSize)
                let size = Int(min(UInt64(chunk), (remaining - covered + packets - 1) / packets * packets))
                inFlight.append(submitRead(buffer(size)))
                covered += UInt64(size)
            }
            let oldest = inFlight.removeFirst()
            let block = oldest.buffer!
            let got = try oldest.wait(timeout)
            covered -= UInt64(block.length)
            emptyReads = got == 0 ? emptyReads + 1 : 0
            guard emptyReads < 4 else { throw MTPError.malformed("faltan datos") }
            let useful = Int(min(UInt64(got), remaining))
            if useful > 0 { try sink.consume(UnsafeRawBufferPointer(start: block.bytes, count: useful)) }
            if got > useful { leftover = Data(bytes: block.bytes + useful, count: got - useful) }
            remaining -= UInt64(useful)
            recycle(block)
        }
        return nil
    }

    private func readResponse() throws -> Response {
        for _ in 0..<4 {
            var data = leftover
            leftover = Data()
            if data.isEmpty {
                let block = NSMutableData(length: max(pipe.maxPacketSize, 512))!
                let count = try submitRead(block).wait(timeout)
                data = Data(bytes: block.bytes, count: count)
            }
            if data.isEmpty { continue }   // the empty packet that closed the data phase
            let head = try parseHeader(data)
            if head.type == 3, head.transaction == transaction || head.transaction == 0 { return try parseResponse(data) }
        }
        throw MTPError.malformed(t("the answer did not arrive"))
    }

    private func parseResponse(_ data: Data) throws -> Response {
        var reader = WireReader(data)
        let length = Int(try reader.integer(UInt32.self))
        try reader.skip(2)
        let code: UInt16 = try reader.integer()
        try reader.skip(4)
        let count = max(0, min(5, (min(length, data.count) - Self.headerSize) / 4))
        return Response(code: code, parameters: try (0..<count).map { _ in try reader.integer() })
    }
}
