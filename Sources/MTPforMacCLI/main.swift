import Foundation
import MTPKit

let usage = """
mtpformac: files on phones and consoles over USB, from the terminal

  mtpformac devices                          what is plugged in
  mtpformac ls [PATH]                        what a folder has
  mtpformac put FILE... FOLDER               copies to the device (only what is new or different)
  mtpformac get PATH... FOLDER               copies to the Mac (only what is new or different; goes on where it stopped)
  mtpformac rm PATH...                       deletes
  mtpformac mkdir PATH                       makes a folder, and the ones missing on the way
  mtpformac mv PATH NAME                     renames
  mtpformac bench [FOLDER] [MiB]             measures the speed with a temporary file

Paths on the device start with /. With several storages, --storage N picks one (1 is the first).

  --replace     replaces even what is the same   --verify    reads each copy back and compares it
  --keep-both   keeps both                       --demo DIR  uses a folder of the Mac as if it were a device
"""

struct Failure: Error { var message: String }

func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

func bytes(_ count: UInt64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: Int64(clamping: count))
}

func resolve(_ path: String, on device: MTPDevice, in storage: Storage) async throws -> MTPObject? {
    var folder = storage.root
    var found: MTPObject?
    for part in path.split(separator: "/") {
        let name = String(part).precomposedStringWithCanonicalMapping.lowercased()
        guard let match = try await device.list(folder).first(where: { $0.name.lowercased() == name }) else { throw Failure(message: "There is no “\(path)” on the device.") }
        found = match
        folder = match.folder
    }
    return found
}

func folder(_ path: String, on device: MTPDevice, in storage: Storage, create: Bool) async throws -> Folder {
    var folder = storage.root
    for part in path.split(separator: "/") {
        let name = String(part).precomposedStringWithCanonicalMapping
        if let match = try await device.list(folder).first(where: { $0.name.lowercased() == name.lowercased() }) {
            guard match.isFolder else { throw Failure(message: "“\(name)” is a file, not a folder.") }
            folder = match.folder
        } else if create {
            folder = try await device.makeFolder(name, in: folder).folder
        } else {
            throw Failure(message: "There is no folder “\(path)” on the device.")
        }
    }
    return folder
}

func copy(_ plan: TransferPlan, on device: MTPDevice, policy: ConflictPolicy, verify: Bool) async throws {
    let start = Date()
    let isTerminal = isatty(2) == 1
    let result = await device.run(plan, policy: policy, verify: verify) { progress in
        guard isTerminal else { return }
        let speed = Double(progress.bytesDone) / max(Date().timeIntervalSince(start), 0.001)
        let line = "\r\u{1B}[K\(Int(progress.fraction * 100)) %  \(progress.filesDone)/\(progress.filesTotal)  \(bytes(UInt64(speed)))/s  \(progress.currentName.prefix(50))"
        FileHandle.standardError.write(Data(line.utf8))
    }
    if isTerminal { say("") }
    let seconds = Date().timeIntervalSince(start), done = result.progress
    say(String(format: "%d copied, %d already there, %d failed · %@ in %.1f s (%@/s, %.0f files/s)", done.filesDone - result.failures.count, done.filesSkipped,
               result.failures.count, bytes(done.bytesDone), seconds, bytes(UInt64(Double(done.bytesDone) / max(seconds, 0.001))), Double(done.filesDone) / max(seconds, 0.001)))
    for failure in result.failures { say("  \(failure.path): \(failure.error.localizedDescription)") }
    if let reason = result.stoppedBy { throw reason }
    if !result.failures.isEmpty { exit(1) }
}

func main(_ input: [String]) async throws {
    var arguments: [String] = [], policy = ConflictPolicy.update, verify = false, demo: String?, storageNumber = 1
    var rest = input[...]
    while let argument = rest.popFirst() {
        switch argument {
        case "--replace": policy = .replace
        case "--keep-both": policy = .keepBoth
        case "--verify": verify = true
        case "--demo": demo = rest.popFirst()
        case "--storage": storageNumber = rest.popFirst().flatMap { Int($0) } ?? 1
        case "-h", "--help": print(usage); return
        default: arguments.append(argument)
        }
    }
    guard let command = arguments.first else { print(usage); return }
    arguments.removeFirst()

    let detected = demo.map { [DetectedDevice.simulated(root: URL(fileURLWithPath: $0))] } ?? Discovery.devices()
    if command == "devices" {
        if detected.isEmpty { say("No MTP device is plugged in.") }
        for device in detected {
            print(String(format: "%@  %04x:%04x  %@%@", device.name, device.vendorID, device.productID, device.linkSpeed > 0 ? "\(device.linkSpeed) Mbit/s" : "",
                         device.owner.map { "  (used by \($0))" } ?? ""))
        }
        return
    }
    guard ["ls", "put", "get", "rm", "mkdir", "mv", "bench"].contains(command) else { throw Failure(message: "I do not know “\(command)”.\n\n\(usage)") }
    guard let first = detected.first else { throw Failure(message: "No MTP device is plugged in.") }

    let device = try await Discovery.connect(first)
    defer { device.disconnect() }
    let storages = try await device.storages()
    guard !storages.isEmpty else { throw Failure(message: "The device shows nothing. Unlock it and choose “File transfer” in its USB notification.") }
    guard storages.indices.contains(storageNumber - 1) else { throw Failure(message: "There are only \(storages.count) storages.") }
    let storage = storages[storageNumber - 1]

    switch command {
    case "ls":
        let target = try await folder(arguments.first ?? "/", on: device, in: storage, create: false)
        let objects = try await device.list(target).sorted { ($0.isFolder ? 0 : 1, $0.name.lowercased()) < ($1.isFolder ? 0 : 1, $1.name.lowercased()) }
        let dates = DateFormatter()
        dates.dateFormat = "yyyy-MM-dd HH:mm"
        for object in objects {
            let size = object.isFolder ? "-" : bytes(object.size), date = object.modified.map(dates.string) ?? ""
            print(size.padding(toLength: 12, withPad: " ", startingAt: 0), date.padding(toLength: 17, withPad: " ", startingAt: 0), object.name + (object.isFolder ? "/" : ""))
        }
    case "put":
        guard arguments.count >= 2 else { throw Failure(message: "The file or the destination folder is missing.") }
        let target = try await folder(arguments.removeLast(), on: device, in: storage, create: true)
        try await copy(device.planUpload(arguments.map { URL(fileURLWithPath: $0) }, to: target), on: device, policy: policy, verify: verify)
    case "get":
        guard arguments.count >= 2 else { throw Failure(message: "The file or the destination folder is missing.") }
        let target = URL(fileURLWithPath: arguments.removeLast())
        var objects: [MTPObject] = []
        for path in arguments {
            if let object = try await resolve(path, on: device, in: storage) { objects.append(object) } else { objects += try await device.list(storage.root) }
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try await copy(device.planDownload(objects, to: target), on: device, policy: policy, verify: verify)
    case "rm":
        for path in arguments {
            guard let object = try await resolve(path, on: device, in: storage) else { throw Failure(message: "The whole storage cannot be deleted.") }
            try await device.delete(object)
        }
    case "mkdir":
        for path in arguments { _ = try await folder(path, on: device, in: storage, create: true) }
    case "mv":
        guard arguments.count == 2, let object = try await resolve(arguments[0], on: device, in: storage) else { throw Failure(message: "Usage: mtpformac mv PATH NAME") }
        try await device.rename(object, to: arguments[1])
    default:   // bench
        let target = try await folder(arguments.first ?? "/", on: device, in: storage, create: false)
        let size = (arguments.count > 1 ? Int(arguments[1]) ?? 256 : 256) << 20
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mtpformac-bench-\(getpid()).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        var random = Data(count: 1 << 20)
        random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        for _ in 0..<(size >> 20) { try handle.write(contentsOf: random) }
        try handle.close()
        func measure(_ label: String, _ work: () async throws -> Void) async throws {
            let start = Date()
            try await work()
            print(String(format: "%@ %.1f MB/s", label, Double(size) / 1e6 / Date().timeIntervalSince(start)))
        }
        var sent: MTPObject?
        try await measure("Up  ") { sent = try await device.upload(file, as: file.lastPathComponent, to: target) }
        try await measure("Down") { try await device.read(sent!) { _ in } }
        try await device.delete(sent!)
    }
}

do {
    try await main(Array(CommandLine.arguments.dropFirst()))
} catch let failure as Failure {
    say(failure.message)
    exit(1)
} catch {
    say(error.localizedDescription)
    exit(1)
}
// Lets the session close on the device before the process ends.
try? await Task.sleep(for: .milliseconds(100))
