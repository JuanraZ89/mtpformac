import XCTest
@testable import MCPKit

final class MCPServerTests: XCTestCase {
    private let server = MCPServer(name: "test", title: "Test", version: "1.2", instructions: "Be nice", tools: [
        MCPTool("look", "Look", .reads, "Looks", ["path": ["type": "string"]], required: ["path"]),
        MCPTool("delete", "Delete", .changes, "Deletes"),
    ]) { name, arguments in name == "look" ? MCPReply("saw \(arguments["path"] ?? "")") : MCPReply("no", isError: true) }

    private func ask(_ text: String) async throws -> [String: Any]? {
        guard let data = await server.answer(Data(text.utf8)) else { return nil }
        XCTAssertFalse(data.contains(0x0A), "a message is one line")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func call(_ parameters: String) async throws -> (text: String?, isError: Bool?) {
        let result = try await ask(#"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":\#(parameters)}"#)?["result"] as? [String: Any]
        return ((result?["content"] as? [[String: Any]])?.first?["text"] as? String, result?["isError"] as? Bool)
    }

    func testAgreesOnAVersion() async throws {
        for (asked, given) in [("2025-06-18", "2025-06-18"), ("2099-01-01", "2025-11-25")] {
            let reply = try await ask(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"\#(asked)","capabilities":{}}}"#)
            let result = try XCTUnwrap(reply?["result"] as? [String: Any])
            XCTAssertEqual(reply?["id"] as? Int, 0)
            XCTAssertEqual(result["protocolVersion"] as? String, given)
            XCTAssertEqual((result["serverInfo"] as? [String: String])?["version"], "1.2")
            XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])
        }
    }

    func testDescribesItsTools() async throws {
        let reply = try await ask(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try XCTUnwrap((reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["look", "delete"])
        XCTAssertEqual((tools[0]["inputSchema"] as? [String: Any])?["required"] as? [String], ["path"])
        XCTAssertEqual(tools.map { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool }, [true, false])
        XCTAssertEqual(tools.map { ($0["annotations"] as? [String: Any])?["destructiveHint"] as? Bool }, [false, true])
    }

    func testCallsThem() async throws {
        let good = try await call(#"{"name":"look","arguments":{"path":"/a"}}"#), refused = try await call(#"{"name":"delete"}"#)
        XCTAssertEqual(good.text, "saw /a"); XCTAssertEqual(good.isError, false)
        XCTAssertEqual(refused.text, "no"); XCTAssertEqual(refused.isError, true)
        let missing = try await call(#"{"name":"look"}"#), unknown = try await call(#"{"name":"look","arguments":{"path":"/a","force":true}}"#)
        XCTAssertEqual(missing.text, "Missing: path"); XCTAssertEqual(missing.isError, true)
        XCTAssertEqual(unknown.isError, true)
    }

    func testSaysWhatIsWrongAndKeepsQuietWhenNobodyAsks() async throws {
        func code(_ text: String) async throws -> Int? { (try await ask(text)?["error"] as? [String: Any])?["code"] as? Int }
        let codes = try await [code("{"), code("[]"), code(#"{"id":1}"#), code(#"{"id":1,"method":"server/discover"}"#), code(#"{"id":1,"method":"tools/call","params":{"name":"x"}}"#)]
        XCTAssertEqual(codes, [-32700, -32600, -32600, -32601, -32602])
        let notification = try await ask(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(notification)
    }

    func testServesLinesUntilTheOtherEndCloses() async throws {
        let input = Pipe(), output = Pipe()
        input.fileHandleForWriting.write(Data("{\"id\":1,\"method\":\"ping\"}\n\n{\"method\":\"notifications/initialized\"}\n{\"id\":2,\"method\":\"pi".utf8))
        input.fileHandleForWriting.write(Data("ng\"}\n".utf8))
        try input.fileHandleForWriting.close()
        await server.serve(input: input.fileHandleForReading, output: output.fileHandleForWriting)
        try output.fileHandleForWriting.close()
        let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").sorted()
        XCTAssertEqual(lines, [#"{"id":1,"jsonrpc":"2.0","result":{}}"#, #"{"id":2,"jsonrpc":"2.0","result":{}}"#])
    }
}

final class LocalLinkTests: XCTestCase {
    private var path = ""
    override func setUp() { path = NSTemporaryDirectory() + "mcp-\(UUID().uuidString.prefix(8))/link" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }

    func testAnswersManyAtOnce() async throws {
        let listener = try LocalListener(path: path) { question in
            try? await Task.sleep(for: .milliseconds(20))
            return question + Data("!".utf8)
        }
        defer { listener.stop() }
        let path = path, long = String(repeating: "x", count: 300_000)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for number in 0..<40 { group.addTask { try await LocalLink.ask(Data("\(number)\(long)".utf8), at: path) == Data("\(number)\(long)!".utf8) } }
            for try await isRight in group { XCTAssertTrue(isRight) }
        }
    }

    func testOnlyItsOwnerCanEnter() throws {
        let listener = try LocalListener(path: path) { $0 }
        defer { listener.stop() }
        func mode(_ path: String) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) }
        XCTAssertEqual(try mode(path), 0o600)
        XCTAssertEqual(try mode((path as NSString).deletingLastPathComponent), 0o700)
    }

    func testNobodyThereAndWhatACrashLeavesBehind() async throws {
        do { _ = try await LocalLink.ask(Data(), at: path); XCTFail("nobody is there") } catch { XCTAssertEqual((error as? LocalLink.Failure)?.isNobodyThere, true) }
        let first = try LocalListener(path: path) { $0 }
        XCTAssertThrowsError(try LocalListener(path: path) { $0 }, "somebody is answering there")
        first.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        let stale = try LocalLink.open()
        XCTAssertEqual(try LocalLink.withAddress(path) { Darwin.bind(stale, $0, $1) }, 0)
        close(stale)
        let second = try LocalListener(path: path) { $0 }
        let answer = try await LocalLink.ask(Data("a".utf8), at: path)
        XCTAssertEqual(answer, Data("a".utf8))
        second.stop()
    }
}
