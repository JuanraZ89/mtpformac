import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An MTP device made of a folder on this Mac. It speaks the real protocol, packet boundaries included, so what works here only
/// has the cable left to prove. Used by the demo, the command line tool and the tests.
final class SimulatedDevice: BulkPipe, @unchecked Sendable {
    struct Behaviour {
        var hasPropList = true
        var hasPartialReads = true
        var canRename = true
        /// Some devices send the 12-byte header in a packet of its own.
        var splitsHeader = false
        /// Refuses names that are not plain ASCII, like the Switch's SD card.
        var asciiOnly = false
        /// Bytes per second, 0 for no limit.
        var speed = 0
        /// What it says about its storage. nil: what the Mac's disk has.
        var space: (total: Int, free: Int)?
        /// Pulls the cable after this many bytes received.
        var unplugAfter: Int?
    }

    let maxPacketSize: Int
    private let root: URL
    private let behaviour: Behaviour
    private let lock = NSCondition()

    // Host to device: one entry per USB request. nil is a zero-length packet.
    private var inbox: [Data] = []
    // Device to host: whole transfers, and the reads that wait for them.
    private var outbox: [(data: Data, offset: Int)] = []
    private var waitingReads: [(NSMutableData, (Error?, Int) -> Void)] = []
    private var isClosed = false
    private var cancelRequested = false
    private var received = 0

    private var handles: [String: UInt32] = [:]
    private var paths: [UInt32: String] = [:]
    private var nextHandle: UInt32 = 1
    private var pending: (path: String, size: UInt64?, handle: UInt32)?
    private(set) var operationCounts: [UInt16: Int] = [:]

    private static let storage: UInt32 = 0x0001_0001

    init(root: URL, behaviour: Behaviour = .init(), maxPacketSize: Int = 1024) {
        self.root = root.resolvingSymlinksInPath()
        self.behaviour = behaviour
        self.maxPacketSize = maxPacketSize
        Thread.detachNewThread { [self] in serve() }
    }

    // MARK: The host's side

    func makeBuffer(_ capacity: Int) -> NSMutableData { NSMutableData(length: capacity)! }

    func write(_ data: NSMutableData?, completion: @escaping (Error?, Int) -> Void) {
        let copy = data.map { Data(bytes: $0.bytes, count: $0.length) } ?? Data()
        if behaviour.speed > 0 { Thread.sleep(forTimeInterval: Double(copy.count) / Double(behaviour.speed)) }
        lock.lock()
        received += copy.count
        if let limit = behaviour.unplugAfter, received > limit { isClosed = true; failReads() }
        let closed = isClosed
        if !closed { inbox.append(copy); lock.broadcast() }
        lock.unlock()
        completion(closed ? MTPError.disconnected : nil, closed ? 0 : copy.count)
    }

    func read(into data: NSMutableData, completion: @escaping (Error?, Int) -> Void) {
        lock.lock()
        if isClosed {
            lock.unlock()
            return completion(MTPError.disconnected, 0)
        }
        waitingReads.append((data, completion))
        lock.broadcast()
        lock.unlock()
        deliver()
    }

    /// Hands queued transfers to waiting reads the way a controller does: a read ends when it is full or when the transfer ends.
    private func deliver() {
        lock.lock()
        while !waitingReads.isEmpty, !outbox.isEmpty {
            let (buffer, completion) = waitingReads.removeFirst()
            let (transfer, offset) = outbox[0], count = min(buffer.length, transfer.count - offset)
            transfer.withUnsafeBytes { if count > 0 { buffer.mutableBytes.copyMemory(from: $0.baseAddress! + offset, byteCount: count) } }
            // A transfer that fills its last packet is followed by an empty one, which takes a read of its own.
            let endsHere = count < buffer.length || (offset + count == transfer.count && count % maxPacketSize != 0)
            if endsHere { outbox.removeFirst() } else { outbox[0].offset += count }
            lock.broadcast()
            lock.unlock()
            if behaviour.speed > 0 { Thread.sleep(forTimeInterval: Double(count) / Double(behaviour.speed)) }
            completion(nil, count)
            lock.lock()
        }
        lock.unlock()
    }

    func cancelTransaction(_ id: UInt32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return false }
        cancelRequested = true
        inbox.removeAll()
        outbox.removeAll()
        failReads()
        lock.broadcast()
        while cancelRequested, !isClosed { if !lock.wait(until: Date() + 2) { return false } }
        return true
    }

    private func failReads() {
        let reads = waitingReads
        waitingReads = []
        for (_, completion) in reads { completion(MTPError.cancelled, 0) }
    }

    func abort() { lock.withLock { failReads() } }
    func observeEvents(_ handler: @escaping (Data) -> Void) {}

    func close() {
        lock.withLock {
            isClosed = true
            failReads()
            lock.broadcast()
        }
    }

    // MARK: The device's side

    private struct Stop: Error {}
    private struct Failure: Error { var code: UInt16 }
    private struct Command { var code: UInt16; var transaction: UInt32; var parameters: [UInt32] }

    private func serve() {
        while true {
            do {
                let command = try readCommand()
                operationCounts[command.code, default: 0] += 1
                var parameters: [UInt32] = []
                var code = ResponseCode.ok
                do { parameters = try answer(command) } catch let failure as Failure { code = failure.code }
                var response = WireWriter()
                response.integer(UInt32(12 + parameters.count * 4))
                response.integer(UInt16(3))
                response.integer(code)
                response.integer(command.transaction)
                parameters.forEach { response.integer($0) }
                try send(response.data)
            } catch {
                let stop = lock.withLock { () -> Bool in
                    if isClosed { return true }
                    cancelRequested = false
                    pending = nil
                    lock.broadcast()
                    return false
                }
                if stop { return }
            }
        }
    }

    private func receive() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        while inbox.isEmpty, !isClosed, !cancelRequested { lock.wait() }
        if isClosed || cancelRequested { throw Stop() }
        return inbox.removeFirst()
    }

    private func send(_ transfer: Data) throws {
        lock.lock()
        while outbox.reduce(0, { $0 + $1.data.count - $1.offset }) > 32 << 20, !isClosed, !cancelRequested { lock.wait() }
        if isClosed || cancelRequested { lock.unlock(); throw Stop() }
        outbox.append((transfer, 0))
        lock.unlock()
        deliver()
    }

    private func readCommand() throws -> Command {
        var reader = WireReader(try receive())
        let length: UInt32 = try reader.integer(), type: UInt16 = try reader.integer()
        precondition(type == 1 && length >= 12 && length <= 32, "the host sent something that is not a command")
        return Command(code: try reader.integer(), transaction: try reader.integer(), parameters: try (0..<(length - 12) / 4).map { _ in try reader.integer() })
    }

    /// Reads until a short or empty packet, like real devices do: a host that forgets the empty packet hangs here.
    private func receiveData(_ consume: (Data) throws -> Void) throws {
        var isFirst = true
        while true {
            let block = try receive()
            if !block.isEmpty { try consume(isFirst ? block.dropFirst(12) : block) }
            isFirst = false
            if block.count % maxPacketSize != 0 || block.isEmpty { return }
        }
    }

    private func receiveDataset() throws -> Data {
        var data = Data()
        try receiveData { data.append($0) }
        return data
    }

    private func sendData(_ command: Command, _ payload: Data) throws {
        var head = WireWriter()
        head.integer(UInt32(12 + payload.count))
        head.integer(UInt16(2))
        head.integer(command.code)
        head.integer(command.transaction)
        if behaviour.splitsHeader {
            try send(head.data)
            if !payload.isEmpty { try send(payload) }
        } else {
            try send(head.data + payload)
        }
    }

    private func path(_ handle: UInt32) throws -> String {
        if handle == 0 || handle == Folder.rootHandle { return "" }
        guard let path = paths[handle], FileManager.default.fileExists(atPath: url(path).path) else { throw Failure(code: 0x2009) }
        return path
    }

    private func url(_ path: String) -> URL { path.isEmpty ? root : root.appendingPathComponent(path) }

    private func handle(for path: String) -> UInt32 {
        if let known = handles[path] { return known }
        defer { nextHandle += 1 }
        handles[path] = nextHandle
        paths[nextHandle] = path
        return nextHandle
    }

    private func children(of path: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url(path).path)) ?? []
        return names.filter { $0 != ".DS_Store" }.sorted().map { path.isEmpty ? $0 : path + "/" + $0 }
    }

    private func attributes(_ path: String) -> (size: UInt64, isFolder: Bool, modified: Date) {
        let values = try? FileManager.default.attributesOfItem(atPath: url(path).path)
        return ((values?[.size] as? UInt64) ?? 0, (values?[.type] as? FileAttributeType) == .typeDirectory, (values?[.modificationDate] as? Date) ?? Date())
    }

    private var operations: [UInt16] {
        var all: [UInt16] = [0x1001, 0x1002, 0x1003, 0x1004, 0x1005, 0x1007, 0x1008, 0x1009, 0x100A, 0x100B, 0x100C, 0x100D, 0x1015, 0x1019, 0x9803]
        if behaviour.hasPropList { all += [0x9805] }
        if behaviour.hasPartialReads { all += [0x95C1] }
        if behaviour.canRename { all += [0x9804] }
        return all
    }

    private func answer(_ command: Command) throws -> [UInt32] {
        let p = command.parameters + [0, 0, 0, 0, 0]
        switch Operation(rawValue: command.code) {
        case .openSession, .closeSession: return []
        case .getDeviceInfo:
            var w = WireWriter()
            w.integer(UInt16(100)); w.integer(UInt32(6)); w.integer(UInt16(100)); w.string("microsoft.com: 1.0; android.com: 1.0;"); w.integer(UInt16(0))
            w.array(operations); w.array([UInt16]()); w.array([DeviceProperty.battery, DeviceProperty.friendlyName]); w.array([UInt16]()); w.array([UInt16(0x3000)])
            w.string("MTP for Mac"); w.string("Demo"); w.string("1.0"); w.string("demo")
            try sendData(command, w.data)
        case .getDevicePropValue:
            var w = WireWriter()
            if p[0] == UInt32(DeviceProperty.battery) { w.integer(UInt8(82)) } else { w.string(root.lastPathComponent) }
            try sendData(command, w.data)
        case .getStorageIDs:
            var w = WireWriter()
            w.array([Self.storage])
            try sendData(command, w.data)
        case .getStorageInfo:
            let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
            var w = WireWriter()
            w.integer(UInt16(3)); w.integer(UInt16(2)); w.integer(UInt16(0))
            w.integer(UInt64(behaviour.space?.total ?? values?.volumeTotalCapacity ?? 0)); w.integer(UInt64(behaviour.space?.free ?? values?.volumeAvailableCapacity ?? 0)); w.integer(UInt32.max)
            w.string("Internal storage"); w.string("")
            try sendData(command, w.data)
        case .getObjectHandles:
            var w = WireWriter()
            w.array(children(of: try path(p[2])).map(handle))
            try sendData(command, w.data)
        case .getObjectInfo: try sendData(command, objectInfo(path(p[0])))
        case .getObjectPropValue:
            var w = WireWriter()
            w.integer(attributes(try path(p[0])).size)
            try sendData(command, w.data)
        case .getObjectPropList where behaviour.hasPropList: try sendData(command, propList(of: children(of: path(p[0]))))
        case .getThumb: try sendData(command, thumbnail(path(p[0])))
        case .getObject: try sendFile(command, path(p[0]), offset: 0, length: .max)
        case .getPartialObject64: try sendFile(command, path(p[0]), offset: UInt64(p[1]) | UInt64(p[2]) << 32, length: UInt64(p[3]))
        case .deleteObject:
            let path = try path(p[0])
            guard !path.isEmpty else { throw Failure(code: 0x200F) }
            try io { try FileManager.default.removeItem(at: url(path)) }
        case .moveObject:
            let path = try path(p[0]), parent = try self.path(p[2]), name = (path as NSString).lastPathComponent
            let target = parent.isEmpty ? name : parent + "/" + name
            try io { try FileManager.default.moveItem(at: url(path), to: url(target)) }
            rekey(path, to: target)
        case .setObjectPropValue:
            var reader = WireReader(try receiveDataset())
            let path = try path(p[0]), name = try reader.string(), parent = (path as NSString).deletingLastPathComponent
            try checkName(name)
            let target = parent.isEmpty ? name : parent + "/" + name
            try io { try FileManager.default.moveItem(at: url(path), to: url(target)) }
            rekey(path, to: target)
        case .sendObjectInfo:
            var reader = WireReader(try receiveDataset())
            let parent = try path(p[1])
            try reader.skip(4)
            let format: UInt16 = try reader.integer()
            try reader.skip(2)
            let size: UInt32 = try reader.integer()
            try reader.skip(40)
            let name = try reader.string()
            try checkName(name)
            let target = parent.isEmpty ? name : parent + "/" + name
            guard !FileManager.default.fileExists(atPath: url(target).path) else { throw Failure(code: 0x2002) }
            if format == ObjectFormat.folder {
                try io { try FileManager.default.createDirectory(at: url(target), withIntermediateDirectories: false) }
            } else {
                guard FileManager.default.createFile(atPath: url(target).path, contents: nil) else { throw Failure(code: 0x200F) }
                pending = (target, size == .max ? nil : UInt64(size), handle(for: target))
            }
            return [Self.storage, p[1], handle(for: target)]
        case .sendObject:
            guard let pending else { try receiveData { _ in }; throw Failure(code: 0x2015) }
            let file = try FileHandle(forWritingTo: url(pending.path))
            defer { try? file.close() }
            var written: UInt64 = 0
            try receiveData { written += UInt64($0.count); try file.write(contentsOf: $0) }
            self.pending = nil
            if let size = pending.size, size != written { throw Failure(code: 0x2007) }
        default: throw Failure(code: ResponseCode.operationNotSupported)
        }
        return []
    }

    private func io(_ work: () throws -> Void) throws {
        do { try work() } catch { throw Failure(code: 0x2002) }
    }

    private func checkName(_ name: String) throws {
        if name.isEmpty || name.contains("/") || (behaviour.asciiOnly && !name.allSatisfy(\.isASCII)) { throw Failure(code: 0x2002) }
    }

    private func rekey(_ old: String, to new: String) {
        for (path, handle) in handles where path == old || path.hasPrefix(old + "/") {
            let moved = new + path.dropFirst(old.count)
            handles[path] = nil
            handles[moved] = handle
            paths[handle] = moved
        }
    }

    private func objectInfo(_ path: String) -> Data {
        let item = attributes(path), name = (path as NSString).lastPathComponent
        var w = WireWriter()
        w.integer(Self.storage); w.integer(item.isFolder ? ObjectFormat.folder : ObjectFormat.forFile(named: name)); w.integer(UInt16(0))
        w.integer(item.size >= UInt64(UInt32.max) ? UInt32.max : UInt32(item.size)); w.integer(UInt16(0))
        for _ in 0..<7 { w.integer(UInt32(0)) }
        w.integer(UInt16(item.isFolder ? 1 : 0)); w.integer(UInt32(0)); w.integer(UInt32(0))
        w.string(name); w.string(""); w.string(WireDate.format(item.modified)); w.string("")
        return w.data
    }

    private func propList(of paths: [String]) -> Data {
        var w = WireWriter()
        w.integer(UInt32(paths.count * 5))
        for path in paths {
            let item = attributes(path), name = (path as NSString).lastPathComponent, id = handle(for: path)
            func start(_ property: UInt16, _ type: UInt16) { w.integer(id); w.integer(property); w.integer(type) }
            start(ObjectProperty.storage, 6); w.integer(Self.storage)
            start(ObjectProperty.format, 4); w.integer(item.isFolder ? ObjectFormat.folder : ObjectFormat.forFile(named: name))
            start(ObjectProperty.size, 8); w.integer(item.size)
            start(ObjectProperty.fileName, 0xFFFF); w.string(name)
            start(ObjectProperty.modified, 0xFFFF); w.string(WireDate.format(item.modified))
        }
        return w.data
    }

    private func sendFile(_ command: Command, _ path: String, offset: UInt64, length: UInt64) throws {
        let file = try FileHandle(forReadingFrom: url(path))
        defer { try? file.close() }
        let size = attributes(path).size
        guard offset <= size else { throw Failure(code: 0x201D) }
        try file.seek(toOffset: offset)
        try sendData(command, try file.read(upToCount: Int(min(length, size - offset))) ?? Data())
    }

    private func thumbnail(_ path: String) throws -> Data {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url(path) as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw Failure(code: 0x2010)
        }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure(code: 0x2010) }
        CGImageDestinationAddImage(target, image, nil)
        CGImageDestinationFinalize(target)
        return data as Data
    }
}
