import CryptoKit
import Foundation
import Lingo

public enum ConflictPolicy: String, Sendable, CaseIterable {
    /// Leaves files that are already there with the same size and are not older; replaces the rest.
    case update
    case replace
    case keepBoth
    case skip
}

/// What a copy will do, worked out before anything moves.
public struct TransferPlan: Sendable {
    public enum Direction: Sendable { case toDevice, toMac }

    struct FolderNode: Sendable { var name: String; var parent: Int; var remote: Folder?; var local: URL? }
    struct Item: Sendable {
        var name: String
        var size: UInt64
        var modified: Date?
        var folder: Int
        var local: URL?
        var remote: MTPObject?
        /// The remote file, or for downloads the local file, already has the same contents as far as size and date can tell.
        var exists = false
        var looksIdentical = false
    }

    public let direction: Direction
    public let title: String
    var folders: [FolderNode]
    var items: [Item]
    /// Names in each destination folder, lowercased: phones and SD cards do not tell "A" from "a".
    var taken: [Int: Set<String>] = [:]

    public var fileCount: Int { items.count }
    public var byteCount: UInt64 { items.reduce(0) { $0 + $1.size } }
    public var folderCount: Int { folders.count - 1 }
    public var conflictCount: Int { items.count { $0.exists } }
    public var identicalCount: Int { items.count { $0.looksIdentical } }
    /// Relative paths of the files that `update` would copy.
    public var changedPaths: [String] { items.filter { !$0.looksIdentical }.map { path(of: $0) } }

    func path(of item: Item) -> String {
        var parts = [item.name], index = item.folder
        while index > 0 { parts.append(folders[index].name); index = folders[index].parent }
        return parts.reversed().joined(separator: "/")
    }
}

public struct TransferProgress: Sendable, Equatable {
    public var filesDone = 0
    public var filesTotal = 0
    public var filesSkipped = 0
    public var bytesDone: UInt64 = 0
    public var bytesTotal: UInt64 = 0
    public var currentName = ""
    public var isVerifying = false
    public init() {}

    public var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        return filesTotal > 0 ? Double(filesDone) / Double(filesTotal) : 0
    }
}

public struct TransferFailure: Sendable, Identifiable {
    public let id = UUID()
    public let path: String
    public let error: MTPError
}

/// What the earlier tries of a copy did, so the next one goes on with it.
public struct TransferMemory: Sendable {
    /// Already copied.
    var finished: Set<String> = []
    /// The files that were in the way before the first try. Any other is what a pulled cable left half done.
    var inTheWay: Set<String>?
    public init() {}
    public var isEmpty: Bool { inTheWay == nil }
}

public struct TransferResult: Sendable {
    public var progress: TransferProgress
    public var failures: [TransferFailure]
    public var memory: TransferMemory
    /// Set when the copy could not go on: cancelled or unplugged.
    public var stoppedBy: MTPError?
}

// MARK: Planning

extension MTPDevice {
    private static let ignoredNames: Set<String> = [".DS_Store", ".localized", "Thumbs.db", "desktop.ini"]

    /// Looks at what is already on the device. Each destination folder is listed once, however many files go into it.
    public func planUpload(_ sources: [URL], to destination: Folder, contentsOnly: Bool = false) async throws -> TransferPlan {
        var folders = [TransferPlan.FolderNode(name: "", parent: 0, remote: destination)]
        var items: [TransferPlan.Item] = []
        var taken: [Int: Set<String>] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]

        var waiting: [(urls: [URL], folder: Int)] = [(contentsOnly ? try sources.flatMap(Self.contents) : sources, 0)]
        while let (urls, index) = waiting.popLast() {
            try Task.checkCancellation()
            var existing: [String: MTPObject] = [:]
            if let remote = folders[index].remote {
                for object in try await list(remote) { existing[object.name.lowercased()] = object }
            }
            taken[index] = Set(existing.keys)
            for url in urls {
                let values = try url.resourceValues(forKeys: Set(keys))
                let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
                if values.isSymbolicLink == true || Self.ignoredNames.contains(name) || name.hasPrefix("._") { continue }
                let match = existing[name.lowercased()]
                if values.isDirectory == true {
                    folders.append(.init(name: name, parent: index, remote: match.flatMap { $0.isFolder ? $0.folder : nil }))
                    waiting.append((try Self.contents(of: url), folders.count - 1))
                    continue
                }
                let size = UInt64(values.fileSize ?? 0), old = match.flatMap { $0.isFolder ? nil : $0 }
                let isOlder = old?.modified.flatMap { there in values.contentModificationDate.map { there < $0 - 2 } } ?? false
                items.append(.init(name: name, size: size, modified: values.contentModificationDate, folder: index, local: url, remote: old,
                                   exists: old != nil, looksIdentical: old?.size == size && !isOlder))
            }
        }
        let title = sources.count == 1 ? sources[0].lastPathComponent : "\(sources.count) elementos"
        return TransferPlan(direction: .toDevice, title: title, folders: folders, items: items, taken: taken)
    }

    private static func contents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func planDownload(_ objects: [MTPObject], to destination: URL) async throws -> TransferPlan {
        var folders = [TransferPlan.FolderNode(name: "", parent: 0, local: destination)]
        var items: [TransferPlan.Item] = []
        var waiting: [(objects: [MTPObject], folder: Int)] = [(objects, 0)]
        while let (objects, index) = waiting.popLast() {
            try Task.checkCancellation()
            let target = folders[index].local!
            for object in objects {
                let name = Self.localName(object.name), url = target.appendingPathComponent(name)
                if object.isFolder {
                    folders.append(.init(name: name, parent: index, local: url))
                    waiting.append((try await list(object.folder), folders.count - 1))
                    continue
                }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let isOlder = values?.contentModificationDate.flatMap { here in object.modified.map { here < $0 - 2 } } ?? false
                items.append(.init(name: name, size: object.size, modified: object.modified, folder: index, local: url, remote: object,
                                   exists: values != nil, looksIdentical: values?.fileSize.map(UInt64.init) == object.size && !isOlder))
            }
        }
        let title = objects.count == 1 ? objects[0].name : "\(objects.count) elementos"
        return TransferPlan(direction: .toMac, title: title, folders: folders, items: items)
    }

    /// A device cannot make this Mac write outside the chosen folder.
    static func localName(_ name: String) -> String {
        let safe = name.replacingOccurrences(of: "/", with: ":").replacingOccurrences(of: "\0", with: "")
        return ["", ".", ".."].contains(safe) ? "_" : safe
    }

    // MARK: Copying

    /// Carries out a plan. One file that fails does not stop the rest; `failures` says which and why.
    public func run(_ plan: TransferPlan, policy: ConflictPolicy, verify: Bool = false, memory: TransferMemory = .init(), control: TransferControl = .init(),
                    onProgress: @escaping @Sendable (TransferProgress) -> Void) async -> TransferResult {
        var plan = plan
        var failures: [TransferFailure] = []
        let meter = ProgressMeter(onProgress)
        var memory = memory
        let inTheWay = memory.inTheWay ?? Set(plan.items.filter(\.exists).map(plan.path))
        memory.inTheWay = inTheWay
        var work: [(item: TransferPlan.Item, path: String, policy: ConflictPolicy)] = []
        for item in plan.items {
            let path = plan.path(of: item), policy = inTheWay.contains(path) ? policy : .update
            let leave = switch policy {
            case _ where memory.finished.contains(path): true
            case .update: item.looksIdentical
            case .skip: item.exists
            case .replace, .keepBoth: false
            }
            if leave { meter.progress.filesSkipped += 1 } else { work.append((item, path, policy)) }
        }
        meter.progress.filesTotal = work.count
        meter.progress.bytesTotal = work.reduce(0) { $0 + $1.item.size }
        meter.report(force: true)

        func finish(_ stoppedBy: MTPError? = nil) -> TransferResult {
            meter.report(force: true)
            return TransferResult(progress: meter.progress, failures: failures, memory: memory, stoppedBy: stoppedBy)
        }

        // Folders first, parents before children. Files of a folder that could not be made fail with its reason.
        var broken: [Int: MTPError] = [:]
        for index in plan.folders.indices.dropFirst() {
            if control.isCancelled { return finish(.cancelled) }
            let node = plan.folders[index]
            if let reason = broken[node.parent] { broken[index] = reason; continue }
            do {
                if plan.direction == .toMac {
                    do { try FileManager.default.createDirectory(at: node.local!, withIntermediateDirectories: true) }
                    catch { throw MTPError.local(error.localizedDescription) }
                } else if node.remote == nil {
                    plan.folders[index].remote = try await makeFolder(node.name, in: plan.folders[node.parent].remote!).folder
                    plan.taken[node.parent, default: []].insert(node.name.lowercased())
                }
            } catch {
                let error = MTPError.from(error)
                if error.endsConnection { return finish(error) }
                broken[index] = error
                failures.append(TransferFailure(path: node.name, error: error))
            }
        }

        for (item, path, policy) in work {
            control.waitWhilePaused()
            if control.isCancelled || Task.isCancelled { return finish(.cancelled) }
            meter.progress.currentName = item.name
            meter.report()
            let before = meter.progress.bytesDone
            do {
                if let reason = broken[item.folder] { throw reason }
                switch plan.direction {
                case .toDevice: try await send(item, plan: &plan, policy: policy, verify: verify, control: control, meter: meter)
                case .toMac: try await fetch(item, policy: policy, verify: verify, control: control, meter: meter)
                }
                memory.finished.insert(path)
            } catch {
                let error = MTPError.from(error)
                if error == .cancelled || error.endsConnection { return finish(error) }
                failures.append(TransferFailure(path: path, error: error))
            }
            meter.progress.isVerifying = false
            meter.progress.bytesDone = before + item.size
            meter.progress.filesDone += 1
            meter.report()
        }
        return finish()
    }

    private func send(_ item: TransferPlan.Item, plan: inout TransferPlan, policy: ConflictPolicy, verify: Bool, control: TransferControl,
                      meter: ProgressMeter) async throws {
        let folder = plan.folders[item.folder].remote!
        var name = item.name
        var taken = plan.taken[item.folder] ?? []
        var replaced = item.remote
        if taken.contains(name.lowercased()), policy == .keepBoth || replaced == nil {
            name = Self.freeName(name) { taken.contains($0.lowercased()) }
            replaced = nil
        }
        var hash = SHA256()
        let onBytes: (UnsafeRawBufferPointer) -> Void = { block in
            if verify { hash.update(bufferPointer: block) }
            meter.add(block.count)
        }
        var sent: MTPObject
        if let old = replaced, canRename {
            // The new copy arrives under another name, so the old file survives a pulled cable.
            sent = try await upload(item.local!, as: ".new-\(old.id)-\(name)", to: folder, control: control, onBytes: onBytes)
        } else {
            if let old = replaced { try await delete(old); replaced = nil }
            sent = try await upload(item.local!, as: name, to: folder, control: control, onBytes: onBytes)
        }
        if verify {
            meter.progress.isVerifying = true
            meter.report(force: true)
            var copy = SHA256()
            try await read(sent, control: control) { copy.update(bufferPointer: $0) }
            guard copy.finalize() == hash.finalize() else {
                try? await delete(sent)
                throw MTPError.verificationFailed
            }
        }
        if let old = replaced { try await swap(old, with: sent, name: old.name) }
        taken.insert(name.lowercased())
        plan.taken[item.folder] = taken
    }

    private func fetch(_ item: TransferPlan.Item, policy: ConflictPolicy, verify: Bool, control: TransferControl, meter: ProgressMeter) async throws {
        let object = item.remote!
        var target = item.local!
        let files = FileManager.default
        if policy == .keepBoth, files.fileExists(atPath: target.path) {
            let folder = target.deletingLastPathComponent()
            target = folder.appendingPathComponent(Self.freeName(item.name) { files.fileExists(atPath: folder.appendingPathComponent($0).path) })
        }
        try await download(object, to: target, control: control, onResume: { meter.progress.bytesDone += $0 }) { meter.add($0.count) }
        if verify {
            meter.progress.isVerifying = true
            meter.report(force: true)
            // What is on disk, against a second reading of the device.
            var second = SHA256()
            try await read(object, control: control) { second.update(bufferPointer: $0) }
            guard try Self.fileHash(target) == second.finalize() else { throw MTPError.verificationFailed }
        }
    }

    /// Copies one file to this Mac. It grows under a temporary name; if the cable is pulled, the next try goes on from there.
    public func download(_ object: MTPObject, to target: URL, control: TransferControl = .init(), onResume: (UInt64) -> Void = { _ in },
                         onBytes: @escaping (UnsafeRawBufferPointer) -> Void = { _ in }) async throws {
        let partial = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent.prefix(200)).mtpformac-part")
        let mark = "\(object.storage)|\(object.size)|\(object.modified?.timeIntervalSince1970 ?? 0)|\(object.name)"
        let descriptor = open(partial.path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0 else { throw MTPError.local(t("“\(target.deletingLastPathComponent().lastPathComponent)” cannot be written to: \(String(cString: strerror(errno))).")) }
        defer { close(descriptor) }

        var offset: UInt64 = 0
        var status = stat()
        fstat(descriptor, &status)
        if status.st_size > 0, canResumeDownloads, Self.readMark(descriptor) == mark, UInt64(status.st_size) < object.size {
            offset = UInt64(status.st_size) & ~UInt64((1 << 20) - 1)
        }
        ftruncate(descriptor, off_t(offset))
        lseek(descriptor, off_t(offset), SEEK_SET)
        _ = mark.withCString { fsetxattr(descriptor, "com.juanraz89.mtpformac.source", $0, strlen($0), 0, 0) }
        if offset > 0 { onResume(offset) }

        do {
            try await read(object, from: offset, control: control) { block in
                var written = 0
                while written < block.count {
                    let count = Darwin.write(descriptor, block.baseAddress! + written, block.count - written)
                    guard count > 0 else { throw MTPError.local(t("The Mac cannot be written to: \(String(cString: strerror(errno))).")) }
                    written += count
                }
                onBytes(block)
            }
        } catch {
            // Only an interruption is worth keeping for later.
            if !MTPError.from(error).endsConnection { unlink(partial.path) }
            throw error
        }
        fremovexattr(descriptor, "com.juanraz89.mtpformac.source", 0)
        if let modified = object.modified {
            var times = [timespec(tv_sec: Int(modified.timeIntervalSince1970), tv_nsec: 0), timespec(tv_sec: Int(modified.timeIntervalSince1970), tv_nsec: 0)]
            futimens(descriptor, &times)
        }
        guard Darwin.rename(partial.path, target.path) == 0 else {
            throw MTPError.local(t("“\(target.lastPathComponent)” cannot be saved: \(String(cString: strerror(errno)))."))
        }
    }

    private static func readMark(_ descriptor: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        let count = fgetxattr(descriptor, "com.juanraz89.mtpformac.source", &buffer, buffer.count, 0, 0)
        return count > 0 ? String(decoding: buffer[..<count], as: UTF8.self) : nil
    }

    private static func fileHash(_ url: URL) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let block = try file.read(upToCount: 4 << 20), !block.isEmpty { hash.update(data: block) }
        return hash.finalize()
    }

    /// "foto.jpg", "foto 2.jpg", "foto 3.jpg"...
    static func freeName(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let suffix = (name as NSString).pathExtension, stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        return (2...).lazy.map { suffix.isEmpty ? "\(stem) \($0)" : "\(stem) \($0).\(suffix)" }.first { !isTaken($0) }!
    }
}

/// Counts bytes from the USB thread and reports at most ten times a second.
private final class ProgressMeter: @unchecked Sendable {
    var progress = TransferProgress()
    private let handler: @Sendable (TransferProgress) -> Void
    private var last = Date.distantPast

    init(_ handler: @escaping @Sendable (TransferProgress) -> Void) { self.handler = handler }

    func add(_ count: Int) {
        progress.bytesDone += UInt64(count)
        report()
    }

    func report(force: Bool = false) {
        guard force || Date().timeIntervalSince(last) > 0.1 else { return }
        last = Date()
        handler(progress)
    }
}
