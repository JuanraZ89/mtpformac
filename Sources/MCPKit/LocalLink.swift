import Foundation

/// How two processes of the same person talk on this Mac: a socket in a folder that nobody else can enter. Each connection is a question and its answer.
public enum LocalLink {
    public struct Failure: LocalizedError {
        let what: String, code: Int32
        public var isNobodyThere: Bool { code == ENOENT || code == ECONNREFUSED }
        public var errorDescription: String? { "\(what): \(String(cString: strerror(code)))" }
    }

    static let limit = 1 << 20

    /// Waiting for a socket holds a thread, and Swift's own are few: with those taken nothing else would move.
    static let queue = DispatchQueue(label: "mtpformac.link", attributes: .concurrent)

    public static func ask(_ question: Data, at path: String) async throws -> Data {
        try await withCheckedThrowingContinuation { waiting in queue.async { waiting.resume(with: Result { try askNow(question, at: path) }) } }
    }

    private static func askNow(_ question: Data, at path: String) throws -> Data {
        let socket = try open()
        defer { close(socket) }
        let status = try withAddress(path) { connect(socket, $0, $1) }
        guard status == 0 else { throw Failure(what: "connect", code: errno) }
        try send(question, to: socket)
        shutdown(socket, SHUT_WR)
        return try receive(from: socket)
    }

    static func open() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(what: "socket", code: errno) }
        prepare(descriptor)
        return descriptor
    }

    /// Without this, somebody who hangs up while we write would end the whole process.
    static func prepare(_ descriptor: Int32) {
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    }

    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8), room = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < room else { throw Failure(what: path, code: ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    static func send(_ data: Data, to socket: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = write(socket, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw Failure(what: "write", code: errno) }
                sent += count
            }
        }
    }

    /// Everything until the other side has said it all.
    static func receive(from socket: Int32) throws -> Data {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw Failure(what: "read", code: errno) }
            if count == 0 { return data }
            data.append(contentsOf: buffer[..<count])
            guard data.count <= limit else { throw Failure(what: "read", code: EMSGSIZE) }
        }
    }
}

/// The side that answers.
public final class LocalListener: @unchecked Sendable {
    private let path: String, socket: Int32, source: DispatchSourceRead

    public init(path: String, answer: @escaping @Sendable (Data) async -> Data) throws {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)

        // What a process that did not end well left behind is in the way. One that still answers is not ours to remove.
        let probe = try LocalLink.open()
        let isTaken = try LocalLink.withAddress(path) { connect(probe, $0, $1) } == 0
        close(probe)
        if isTaken { throw LocalLink.Failure(what: path, code: EADDRINUSE) }
        var status = stat()
        if lstat(path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFSOCK else { throw LocalLink.Failure(what: path, code: EEXIST) }
            unlink(path)
        }

        let socket = try LocalLink.open()
        guard try LocalLink.withAddress(path, { bind(socket, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(socket, SOMAXCONN) == 0 else {
            let code = errno
            close(socket)
            throw LocalLink.Failure(what: path, code: code)
        }
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        (self.path, self.socket) = (path, socket)
        source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: LocalLink.queue)
        source.setEventHandler {
            while true {
                let caller = accept(socket, nil, nil)
                guard caller >= 0 else { return }
                LocalLink.queue.async { Self.serve(caller, answer) }
            }
        }
        source.setCancelHandler { close(socket) }
        source.resume()
    }

    private static func serve(_ caller: Int32, _ answer: @escaping @Sendable (Data) async -> Data) {
        LocalLink.prepare(caller)
        _ = fcntl(caller, F_SETFL, 0)
        var patience = timeval(tv_sec: 10, tv_usec: 0), user = uid_t(), group = gid_t()
        setsockopt(caller, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(caller, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        guard getpeereid(caller, &user, &group) == 0, user == getuid(), let question = try? LocalLink.receive(from: caller) else { close(caller); return }
        Task {
            let reply = await answer(question)
            LocalLink.queue.async {
                try? LocalLink.send(reply, to: caller)
                close(caller)
            }
        }
    }

    public func stop() {
        guard !source.isCancelled else { return }
        unlink(path)
        source.cancel()
    }

    deinit { stop() }
}
