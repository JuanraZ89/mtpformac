import Foundation
import Lingo
import os
import USBBridge

public struct DeviceInfo: Sendable, Equatable {
    public var manufacturer = ""
    public var model = ""
    public var version = ""
    public var serial = ""
    var operations: Set<UInt16> = []
    var properties: Set<UInt16> = []

    func supports(_ operation: Operation) -> Bool { operations.contains(operation.rawValue) }
}

public struct Storage: Sendable, Identifiable, Hashable {
    public let id: UInt32
    public var name: String
    public var capacity: UInt64
    public var free: UInt64
    public var isReadOnly: Bool
    public var root: Folder { Folder(storage: id, handle: Folder.rootHandle) }
}

/// Where things live: a folder, or the top of a storage.
public struct Folder: Sendable, Hashable {
    static let rootHandle: UInt32 = 0xFFFF_FFFF
    public let storage: UInt32
    public let handle: UInt32

    public init(storage: UInt32, handle: UInt32) {
        self.storage = storage
        self.handle = handle
    }

    public var isRoot: Bool { handle == Self.rootHandle }
}

public struct MTPObject: Sendable, Identifiable, Hashable {
    public let id: UInt32
    public var storage: UInt32
    public var name: String
    public var size: UInt64
    public var isFolder: Bool
    public var modified: Date?
    public var folder: Folder { Folder(storage: storage, handle: id) }
}

/// A flag that another thread can raise.
public final class Flag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public var isSet: Bool { state.withLock { $0 } }
    public func set(_ value: Bool = true) { state.withLock { $0 = value } }
}

/// A connected phone, camera or console. Calls line up on one background queue, because MTP does one thing at a time.
public final class MTPDevice: @unchecked Sendable {
    public let info: DeviceInfo
    /// The name its owner gave it, or the model.
    public let name: String
    /// Link speed in Mbit/s, 0 when unknown.
    public let linkSpeed: Int

    private let session: Session
    private let queue: DispatchQueue
    private let propListRejected = Flag()
    private let segmentsRejected = Flag()

    /// Downloads go in pieces, so they can be cancelled and resumed without breaking the connection.
    private static let segment: UInt64 = 64 << 20

    // MARK: Connecting

    static func connect(pipe: BulkPipe, fallbackName: String = "", linkSpeed: Int = 0) async throws -> MTPDevice {
        let queue = DispatchQueue(label: "mtpformac.mtp", qos: .userInitiated)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try MTPDevice(pipe: pipe, queue: queue, fallbackName: fallbackName, linkSpeed: linkSpeed) })
            }
        }
    }

    private init(pipe: BulkPipe, queue: DispatchQueue, fallbackName: String, linkSpeed: Int) throws {
        self.queue = queue
        self.linkSpeed = linkSpeed
        session = Session(pipe: pipe)
        do {
            session.timeout = 15
            do { try session.run(.openSession, [1]) } catch MTPError.response(ResponseCode.sessionAlreadyOpen) {}
            var reader = WireReader(try session.data(.getDeviceInfo))
            try reader.skip(8)                                // standard version, vendor extension id and version
            _ = try reader.string()
            try reader.skip(2)                                // functional mode
            var info = DeviceInfo()
            info.operations = Set(try reader.array(of: UInt16.self))
            _ = try reader.array(of: UInt16.self)             // events
            info.properties = Set(try reader.array(of: UInt16.self))
            _ = try reader.array(of: UInt16.self)             // capture formats
            _ = try reader.array(of: UInt16.self)             // playback formats
            info.manufacturer = try reader.string()
            info.model = try reader.string()
            info.version = try reader.string()
            info.serial = (try? reader.string()) ?? ""
            self.info = info
            var name = ""
            if info.properties.contains(DeviceProperty.friendlyName),
               let data = try? session.data(.getDevicePropValue, [UInt32(DeviceProperty.friendlyName)]) {
                var reader = WireReader(data)
                name = (try? reader.string()) ?? ""
            }
            self.name = [name, info.model, fallbackName].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Dispositivo"
            session.timeout = 120
        } catch {
            pipe.close()
            throw error
        }
    }

    /// Ends the session. The device forgets about us, and other programs can use it.
    public func disconnect() {
        queue.async { [session] in
            if !session.isBroken {
                session.timeout = 2
                _ = try? session.run(.closeSession)
            }
            session.pipe.close()
        }
    }

    /// Calls back when the device says its files or storages changed by themselves (a photo was taken, the phone was unlocked).
    public func observeChanges(_ handler: @escaping @Sendable () -> Void) {
        session.pipe.observeEvents { event in
            var reader = WireReader(event)
            guard (try? reader.skip(6)) != nil, let code = try? reader.integer(UInt16.self) else { return }
            if (0x4002...0x4005).contains(code) || code == 0x4007 { handler() }
        }
    }

    private func perform<T>(_ work: @escaping (Session) throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [session] in continuation.resume(with: Result { try work(session) }.mapError(MTPError.from)) }
        }
    }

    // MARK: Looking around

    public var canRename: Bool { info.supports(.setObjectPropValue) }
    public var canMove: Bool { info.supports(.moveObject) }
    public var canWrite: Bool { info.supports(.sendObjectInfo) && info.supports(.sendObject) }

    /// Empty while a phone is locked or set to "charge only".
    public func storages() async throws -> [Storage] {
        try await perform { session in
            var reader = WireReader(try session.data(.getStorageIDs))
            return try reader.array(of: UInt32.self).filter { $0 & 0xFFFF != 0 }.compactMap { id in
                guard let data = try? session.data(.getStorageInfo, [id]) else {
                    if session.isBroken { throw MTPError.disconnected }
                    return nil
                }
                var reader = WireReader(data)
                try reader.skip(4)                            // storage type, filesystem type
                let access: UInt16 = try reader.integer()
                let capacity: UInt64 = try reader.integer(), free: UInt64 = try reader.integer()
                try reader.skip(4)
                let description = (try? reader.string()) ?? "", label = (try? reader.string()) ?? ""
                let name = [description, label].first { !$0.isEmpty } ?? "Almacenamiento"
                return Storage(id: id, name: name, capacity: capacity, free: min(free, capacity), isReadOnly: access != 0)
            }
        }
    }

    /// 0...100, or nil when the device does not say.
    public func batteryLevel() async -> Int? {
        guard info.properties.contains(DeviceProperty.battery) else { return nil }
        let data = try? await perform { try $0.data(.getDevicePropValue, [UInt32(DeviceProperty.battery)]) }
        return data?.first.map(Int.init)
    }

    /// The folder's contents. `onProgress` gets what is known so far, for devices that must be asked item by item.
    public func list(_ folder: Folder, onProgress: (@Sendable ([MTPObject], _ total: Int) -> Void)? = nil) async throws -> [MTPObject] {
        let handles = try await perform { session in
            var reader = WireReader(try session.data(.getObjectHandles, [folder.storage, 0, folder.handle]))
            return try reader.array(of: UInt32.self)
        }
        guard !handles.isEmpty else { return [] }

        // One request for everything, when the device can. The handles above stay the truth: some devices answer with too little.
        var known: [UInt32: MTPObject] = [:]
        if handles.count > 3, info.supports(.getObjectPropList), !propListRejected.isSet {
            do {
                let parent = folder.isRoot ? 0 : folder.handle
                known = try await perform { session in
                    try Self.parsePropList(session.data(.getObjectPropList, [parent, 0, 0xFFFF_FFFF, 0, 1]), storage: folder.storage)
                }
            } catch let error as MTPError {
                if error.endsConnection || error == .cancelled { throw error }
                if case .response(let code) = error, code == ResponseCode.operationNotSupported || code >= 0xA800 { propListRejected.set() }
                if case .malformed = error { propListRejected.set() }
            }
        }

        var objects: [MTPObject] = []
        objects.reserveCapacity(handles.count)
        for start in stride(from: 0, to: handles.count, by: 64) {
            let batch = handles[start..<min(start + 64, handles.count)]
            if batch.allSatisfy({ known[$0] != nil }) {
                objects.append(contentsOf: batch.map { known[$0]! })
                continue
            }
            let found = known
            objects += try await perform { session in
                try batch.compactMap { handle in
                    if let object = found[handle] { return object }
                    do { return try Self.objectInfo(handle, session) } catch MTPError.response { return nil }   // gone since the listing
                }
            }
            onProgress?(objects, handles.count)
        }
        return objects
    }

    public func refresh(_ object: MTPObject) async throws -> MTPObject {
        try await perform { try Self.objectInfo(object.id, $0) }
    }

    /// The small JPEG that the device keeps for photos and videos.
    public func thumbnail(of object: MTPObject) async throws -> Data {
        guard info.supports(.getThumb) else { throw MTPError.unsupported(t("thumbnails")) }
        return try await perform { try $0.data(.getThumb, [object.id]) }
    }

    private static func objectInfo(_ handle: UInt32, _ session: Session) throws -> MTPObject {
        var reader = WireReader(try session.data(.getObjectInfo, [handle]))
        let storage: UInt32 = try reader.integer(), format: UInt16 = try reader.integer()
        try reader.skip(2)
        let shortSize: UInt32 = try reader.integer()
        try reader.skip(30)                                   // thumbnail and image sizes, parent
        let association: UInt16 = try reader.integer()
        try reader.skip(8)
        let name = try reader.string()
        _ = try? reader.string()
        let modified = (try? reader.string()).flatMap(WireDate.parse)
        var size = UInt64(shortSize)
        if shortSize == .max, let data = try? session.data(.getObjectPropValue, [handle, UInt32(ObjectProperty.size)]) {
            var value = WireReader(data)
            size = (try? value.integer(UInt64.self)) ?? size
        }
        let isFolder = format == ObjectFormat.folder || (format == ObjectFormat.undefined && association == 1)
        return MTPObject(id: handle, storage: storage, name: name, size: isFolder ? 0 : size, isFolder: isFolder, modified: modified)
    }

    static func parsePropList(_ data: Data, storage: UInt32) throws -> [UInt32: MTPObject] {
        struct Partial { var name: String?, size: UInt64?, format: UInt16?, storage: UInt32?, modified: Date? }
        var partials: [UInt32: Partial] = [:]
        var reader = WireReader(data)
        for _ in 0..<(try reader.integer(UInt32.self)) {
            let handle: UInt32 = try reader.integer(), property: UInt16 = try reader.integer(), type: UInt16 = try reader.integer()
            let value = try reader.value(ofType: type)
            switch (property, value) {
            case (ObjectProperty.fileName, .text(let text)): partials[handle, default: Partial()].name = text
            case (ObjectProperty.size, .number(let number)): partials[handle, default: Partial()].size = number
            case (ObjectProperty.format, .number(let number)): partials[handle, default: Partial()].format = UInt16(truncatingIfNeeded: number)
            case (ObjectProperty.storage, .number(let number)): partials[handle, default: Partial()].storage = UInt32(truncatingIfNeeded: number)
            case (ObjectProperty.modified, .text(let text)): partials[handle, default: Partial()].modified = WireDate.parse(text)
            default: break
            }
        }
        var objects: [UInt32: MTPObject] = [:]
        for (handle, partial) in partials {
            // Incomplete entries are asked for one by one.
            guard let name = partial.name, let format = partial.format, let size = partial.size, partial.storage ?? storage == storage else { continue }
            let isFolder = format == ObjectFormat.folder
            // Devices that report sizes in 32 bits say "all ones" for anything larger.
            if !isFolder, size == UInt64(UInt32.max) { continue }
            objects[handle] = MTPObject(id: handle, storage: storage, name: name, size: isFolder ? 0 : size, isFolder: isFolder, modified: partial.modified)
        }
        return objects
    }

    // MARK: Changing things

    public func delete(_ object: MTPObject) async throws {
        try await perform { _ = try $0.run(.deleteObject, [object.id, 0]) }
    }

    public func rename(_ object: MTPObject, to name: String) async throws {
        guard canRename else { throw MTPError.unsupported(t("renaming")) }
        try await perform { try Self.rename(object.id, to: name, $0) }
    }

    private static func rename(_ handle: UInt32, to name: String, _ session: Session) throws {
        var writer = WireWriter()
        writer.string(name.precomposedStringWithCanonicalMapping)
        try session.run(.setObjectPropValue, [handle, UInt32(ObjectProperty.fileName)], send: .init(writer.data))
    }

    public func move(_ object: MTPObject, to folder: Folder) async throws {
        guard canMove else { throw MTPError.unsupported(t("moving files")) }
        try await perform { _ = try $0.run(.moveObject, [object.id, folder.storage, folder.isRoot ? 0 : folder.handle]) }
    }

    @discardableResult
    public func makeFolder(_ name: String, in folder: Folder) async throws -> MTPObject {
        let name = name.precomposedStringWithCanonicalMapping
        let handle = try await perform { try Self.announce(name, size: 0, modified: nil, isFolder: true, in: folder, supports64: false, $0) }
        return MTPObject(id: handle, storage: folder.storage, name: name, size: 0, isFolder: true, modified: Date())
    }

    /// Tells the device what comes next, and returns the handle it gives it.
    private static func announce(_ name: String, size: UInt64, modified: Date?, isFolder: Bool, in folder: Folder, supports64: Bool,
                                 _ session: Session) throws -> UInt32 {
        let format = isFolder ? ObjectFormat.folder : ObjectFormat.forFile(named: name)
        if size >= UInt64(UInt32.max), supports64 {
            var list = WireWriter()
            list.integer(UInt32(1))
            list.integer(UInt32(0))
            list.integer(ObjectProperty.fileName)
            list.integer(UInt16(0xFFFF))
            list.string(name)
            let answer = try session.run(.sendObjectPropList, [folder.storage, folder.handle, UInt32(format), UInt32(size >> 32), UInt32(truncatingIfNeeded: size)],
                                         send: .init(list.data))
            guard answer.count >= 3 else { throw MTPError.malformed(t("the file has no identifier")) }
            return answer[2]
        }
        var info = WireWriter()
        info.integer(folder.storage)
        info.integer(format)
        info.integer(UInt16(0))
        info.integer(size >= UInt64(UInt32.max) ? UInt32.max : UInt32(size))
        info.integer(UInt16(0))                               // thumbnail format
        for _ in 0..<6 { info.integer(UInt32(0)) }            // thumbnail and image sizes
        info.integer(folder.isRoot ? UInt32(0) : folder.handle)
        info.integer(UInt16(isFolder ? 1 : 0))
        info.integer(UInt32(0))
        info.integer(UInt32(0))
        info.string(name)
        info.string("")
        info.string(modified.map(WireDate.format) ?? "")
        info.string("")
        let answer = try session.run(.sendObjectInfo, [folder.storage, folder.handle], send: .init(info.data))
        guard answer.count >= 3 else { throw MTPError.malformed(t("the file has no identifier")) }
        return answer[2]
    }

    /// Copies a file to the device under a name that is not taken. `onBytes` gets each block as it leaves.
    /// A cancelled or failed copy is removed from the device.
    @discardableResult
    public func upload(_ file: URL, as name: String, to folder: Folder, control: TransferControl = .init(),
                       onBytes: @escaping (UnsafeRawBufferPointer) -> Void = { _ in }) async throws -> MTPObject {
        let supports64 = info.supports(.sendObjectPropList)
        let name = name.precomposedStringWithCanonicalMapping
        return try await perform { session in
            let descriptor = open(file.path, O_RDONLY)
            guard descriptor >= 0 else { throw MTPError.local(t("“\(file.lastPathComponent)” cannot be read: \(String(cString: strerror(errno))).")) }
            defer { Darwin.close(descriptor) }
            var status = stat()
            fstat(descriptor, &status)
            let size = UInt64(status.st_size)
            let modified = Date(timeIntervalSince1970: TimeInterval(status.st_mtimespec.tv_sec))
            let handle = try Self.announce(name, size: size, modified: modified, isFolder: false, in: folder, supports64: supports64, session)
            var left = size
            do {
                try session.run(.sendObject, send: .init(size: size) { buffer in
                    control.waitWhilePaused()
                    var filled = 0
                    while filled < buffer.count {
                        let count = Darwin.read(descriptor, buffer.baseAddress! + filled, buffer.count - filled)
                        guard count > 0 else { throw MTPError.local(t("“\(file.lastPathComponent)” changed while it was being copied.")) }
                        filled += count
                    }
                    left -= UInt64(filled)
                    onBytes(UnsafeRawBufferPointer(buffer))
                }, isCancelled: { control.isCancelled && left > 16 << 20 })   // near the end it is cleaner to finish and delete
                if control.isCancelled { throw MTPError.cancelled }
            } catch {
                if !session.isBroken { _ = try? session.run(.deleteObject, [handle, 0]) }
                throw error
            }
            return MTPObject(id: handle, storage: folder.storage, name: name, size: size, isFolder: false, modified: modified)
        }
    }

    /// Reads a file from `offset` to its end.
    public func read(_ object: MTPObject, from offset: UInt64 = 0, control: TransferControl = .init(),
                     consume: @escaping (UnsafeRawBufferPointer) throws -> Void) async throws {
        let has64 = info.supports(.getPartialObject64), has32 = info.supports(.getPartialObject)
        var position = offset
        let usesSegments = !segmentsRejected.isSet && object.size > Self.segment && (has64 || (has32 && object.size < UInt64(UInt32.max)))
        if usesSegments || offset > 0 {
            while position < object.size {
                control.waitWhilePaused()
                if control.isCancelled { throw MTPError.cancelled }
                let length = min(Self.segment, object.size - position), start = position
                do {
                    let received = try await perform { session in
                        var received: UInt64 = 0
                        let parameters = has64 ? [object.id, UInt32(truncatingIfNeeded: start), UInt32(start >> 32), UInt32(length)] : [object.id, UInt32(start), UInt32(length)]
                        try session.run(has64 ? .getPartialObject64 : .getPartialObject, parameters, receive: .init(expectedSize: length) {
                            received += UInt64($0.count)
                            try consume($0)
                        })
                        return received
                    }
                    guard received > 0 else { throw MTPError.malformed(t("the file ended too soon")) }
                    position += received
                } catch MTPError.response(let code) where position == 0 && offset == 0 && code != 0x2009 {
                    segmentsRejected.set()                    // says it can, but cannot
                    break
                }
            }
            if position >= object.size { return }
        }
        try await perform { session in
            var received: UInt64 = 0
            try session.run(.getObject, [object.id], receive: .init(expectedSize: object.size) {
                control.waitWhilePaused()
                received += UInt64($0.count)
                try consume($0)
            }, isCancelled: { control.isCancelled && object.size - min(received, object.size) > 16 << 20 })
            if control.isCancelled { throw MTPError.cancelled }
            guard received == object.size else { throw MTPError.malformed(t("its size is not the one announced")) }
        }
    }

    public var canResumeDownloads: Bool { info.supports(.getPartialObject64) || info.supports(.getPartialObject) }

    /// Puts `new` in the place of `old`. The old file stays until the new one carries its name.
    func swap(_ old: MTPObject, with new: MTPObject, name: String) async throws {
        try await perform { session in
            let backup = ".old-\(old.id)-\(name)".prefix(200)
            try Self.rename(old.id, to: String(backup), session)
            do { try Self.rename(new.id, to: name, session) } catch {
                _ = try? Self.rename(old.id, to: name, session)
                throw error
            }
            try session.run(.deleteObject, [old.id, 0])
        }
    }
}

/// Pause and cancel, from any thread.
public final class TransferControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool { condition.withLock { cancelled } }
    public var isPaused: Bool { condition.withLock { paused } }

    public func pause() { condition.withLock { paused = true } }
    public func resume() { condition.withLock { paused = false; condition.broadcast() } }
    public func cancel() { condition.withLock { cancelled = true; condition.broadcast() } }

    func waitWhilePaused() {
        condition.withLock { while paused && !cancelled { condition.wait() } }
    }
}
