import Foundation

/// Something that an assistant can do, as the Model Context Protocol describes it.
public struct MCPTool {
    public enum Effect { case reads, adds, changes }

    public let name: String, title: String, summary: String, effect: Effect
    let properties: [String: Any], required: [String]

    public init(_ name: String, _ title: String, _ effect: Effect, _ summary: String, _ properties: [String: Any] = [:], required: [String] = []) {
        (self.name, self.title, self.effect, self.summary, self.properties, self.required) = (name, title, effect, summary, properties, required)
    }

    var description: [String: Any] {
        ["name": name, "title": title, "description": summary,
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any],
         "annotations": ["title": title, "readOnlyHint": effect == .reads, "destructiveHint": effect == .changes, "openWorldHint": false] as [String: Any]]
    }
}

public struct MCPReply: Codable, Equatable, Sendable {
    public var text: String, isError: Bool
    public init(_ text: String, isError: Bool = false) { (self.text, self.isError) = (text, isError) }
}

/// The Model Context Protocol, from one line of JSON to the next. It knows nothing about devices or about how the lines travel.
/// It speaks the versions that start with `initialize`. Newer clients try `server/discover` first and fall back to it.
public struct MCPServer {
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let name: String, title: String, version: String, instructions: String, tools: [MCPTool]
    let call: (String, [String: Any]) async -> MCPReply

    public init(name: String, title: String, version: String, instructions: String, tools: [MCPTool], call: @escaping (String, [String: Any]) async -> MCPReply) {
        (self.name, self.title, self.version, self.instructions, self.tools, self.call) = (name, title, version, instructions, tools, call)
    }

    /// The answer to one message, or nil when it does not want any.
    public func answer(_ line: Data) async -> Data? {
        guard let parsed = try? JSONSerialization.jsonObject(with: line) else { return Self.failure(NSNull(), -32700, "This is not JSON") }
        guard let message = parsed as? [String: Any] else { return Self.failure(NSNull(), -32600, "One message for each line") }
        guard let id = message["id"], !(id is NSNull) else { return nil }
        guard let method = message["method"] as? String else { return message["result"] == nil && message["error"] == nil ? Self.failure(id, -32600, "The method is missing") : nil }
        let parameters = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let asked = parameters["protocolVersion"] as? String ?? ""
            return Self.success(id, ["protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0], "capabilities": ["tools": [String: Any]()],
                                     "serverInfo": ["name": name, "title": title, "version": version], "instructions": instructions])
        case "ping": return Self.success(id, [:])
        case "tools/list": return Self.success(id, ["tools": tools.map(\.description)])
        case "tools/call":
            guard let tool = tools.first(where: { $0.name == parameters["name"] as? String }) else { return Self.failure(id, -32602, "There is no tool with that name") }
            let arguments = parameters["arguments"] as? [String: Any] ?? [:]
            let missing = tool.required.filter { arguments[$0] == nil }, unknown = arguments.keys.filter { tool.properties[$0] == nil }.sorted()
            let reply = if !missing.isEmpty { MCPReply("Missing: \(missing.joined(separator: ", "))", isError: true) }
                else if !unknown.isEmpty { MCPReply("\(tool.name) does not take: \(unknown.joined(separator: ", "))", isError: true) }
                else { await call(tool.name, arguments) }
            return Self.success(id, ["content": [["type": "text", "text": reply.text]], "isError": reply.isError])
        default: return Self.failure(id, -32601, "Method not found: \(method)")
        }
    }

    private static func success(_ id: Any, _ result: [String: Any]) -> Data { line(["jsonrpc": "2.0", "id": id, "result": result]) }
    private static func failure(_ id: Any, _ code: Int, _ message: String) -> Data { line(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]) }
    private static func line(_ message: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data() }
}

extension MCPServer {
    /// Serves whoever started this process, until they close the other end.
    public func serve(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) async {
        let writing = NSLock()
        await withTaskGroup(of: Void.self) { group in
            for await line in Self.lines(of: input) {
                group.addTask { [self] in
                    guard let reply = await answer(line) else { return }
                    writing.withLock { try? output.write(contentsOf: reply + Data("\n".utf8)) }
                }
            }
        }
    }

    private static func lines(of input: FileHandle) -> AsyncStream<Data> {
        AsyncStream { stream in
            Thread.detachNewThread {
                var pending = Data()
                while true {
                    let block = input.availableData
                    if block.isEmpty { break }
                    pending += block
                    while let end = pending.firstIndex(of: 0x0A) {
                        let line = pending[pending.startIndex..<end]
                        if !line.isEmpty { stream.yield(Data(line)) }
                        pending = Data(pending[pending.index(after: end)...])
                    }
                }
                stream.finish()
            }
        }
    }
}
