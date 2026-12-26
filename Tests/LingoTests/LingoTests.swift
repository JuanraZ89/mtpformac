import Foundation
import Testing
@testable import Lingo

@Suite struct LingoTests {
    private func lingo(_ choice: Language, _ table: [String: String] = [:], preferred: [String] = ["en"]) -> Lingo {
        let lingo = Lingo(choice: choice, preferred: preferred)
        lingo.add(table)
        return lingo
    }

    @Test func fillsTheGapsInOrderOrByNumber() {
        let name = "IMG_1.jpg", place = "DCIM"
        #expect(lingo(.en).text("“\(name)” in \(place)") == "“IMG_1.jpg” in DCIM")
        #expect(lingo(.es, ["“%@” in %@": "«%@» en %@"]).text("“\(name)” in \(place)") == "«IMG_1.jpg» en DCIM")
        #expect(lingo(.es, ["“%@” in %@": "En %2$@: «%1$@»"]).text("“\(name)” in \(place)") == "En DCIM: «IMG_1.jpg»")
    }

    @Test func writesNumbersAsEachLanguageDoes() {
        #expect(lingo(.en).text("\(12_345) files") == "12,345 files")
        #expect(lingo(.es, ["%@ files": "%@ archivos"]).text("\(12_345) files") == "12.345 archivos")
    }

    @Test func fallsBackToEnglishAndLeavesPercentsAlone() {
        #expect(lingo(.es).text("Not translated") == "Not translated")
        let name = "100 % %@ real"
        #expect(lingo(.en).text("Open \(name)") == "Open 100 % %@ real")
    }

    @Test func followsTheMac() {
        #expect(Lingo.best(["ca-ES", "en"]) == .es)
        #expect(Lingo.best(["es-419"]) == .es)
        #expect(Lingo.best(["fr-FR", "es-ES"]) == .es)
        #expect(Lingo.best(["fr-FR", "en-GB", "es-ES"]) == .en)
        #expect(Lingo.best(["ja"]) == .en)
        #expect(lingo(.system, preferred: ["es-ES"]).current == .es)
    }
}

/// Reads the sources and checks that nothing the apps say is missing in Spanish.
@Suite struct SpanishTests {
    private static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")

    private static func swiftFiles(_ folder: String) -> [String] {
        let all = FileManager.default.enumerator(at: sources.appendingPathComponent(folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "Spanish.swift" }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    private static func table(_ folder: String) -> [String: String] {
        let text = (try? String(contentsOf: sources.appendingPathComponent(folder + "/Spanish.swift"), encoding: .utf8)) ?? ""
        return Dictionary(text.matches(of: #/(?m)^\s*"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)",$/#).map { (String($0.1), String($0.2)) }, uniquingKeysWith: { $1 })
    }

    /// Every literal given to `t(`, `one:` or `many:`, with each interpolation as a gap.
    static func phrases(in source: String) -> [String] {
        let text = Array(source)
        return source.matches(of: #/(?:\bt\(|\b(?:one|many): )"/#).map { match in
            var place = source.distance(from: source.startIndex, to: match.range.upperBound), phrase = ""
            while text[place] != "\"" {
                if text[place] == "\\", text[place + 1] == "(" {
                    place += 2
                    var depth = 1, isInside = false
                    while depth > 0 {
                        if text[place] == "\"" { isInside.toggle() }
                        if !isInside, text[place] == "(" { depth += 1 }
                        if !isInside, text[place] == ")" { depth -= 1 }
                        place += 1
                    }
                    phrase += "%@"
                } else if text[place] == "\\" {
                    phrase += String(text[place...place + 1])
                    place += 2
                } else {
                    phrase.append(text[place])
                    place += 1
                }
            }
            return phrase
        }
    }

    private static func gaps(_ text: String) -> Int { text.matches(of: #/%(?:\d\$)?@/#).count }

    @Test func findsPhrasesWithCodeInside() {
        #expect(Self.phrases(in: #"Text(t("\(names.map { "(\($0)" }.count) of \(total) files")) + point("no")"#) == ["%@ of %@ files"])
        #expect(Self.phrases(in: #"t(count, one: "1 file", many: "\(count) files")"#) == ["1 file", "%@ files"])
    }

    /// A dictionary with the same key twice stops the app as soon as it opens.
    @Test(arguments: ["MTPforMac", "MTPKit", "MTPforMacUI"])
    func nothingIsTranslatedTwice(_ folder: String) throws {
        let text = try String(contentsOf: Self.sources.appendingPathComponent(folder + "/Spanish.swift"), encoding: .utf8)
        let keys = text.matches(of: #/(?m)^\s*"((?:[^"\\]|\\.)*)": /#).map { String($0.1) }
        let repeated = Dictionary(grouping: keys) { $0 }.filter { $0.value.count > 1 }.keys.sorted()
        #expect(!keys.isEmpty && repeated.isEmpty, "\(repeated)")
    }

    @Test(arguments: [["MTPforMac", "MTPKit", "MTPforMacUI"]])
    func everythingIsInSpanish(_ folders: [String]) {
        let table = folders.map(Self.table).reduce(into: [:]) { $0.merge($1) { $1 } }
        let said = folders.flatMap(Self.swiftFiles).flatMap(Self.phrases)
        #expect(said.count > 100)
        let missing = Set(said).subtracting(table.keys).sorted()
        #expect(missing.isEmpty, "\(missing)")
        let uneven = table.filter { Self.gaps($0.key) != Self.gaps($0.value) }.keys.sorted()
        #expect(uneven.isEmpty, "\(uneven)")
        let unused = Set(Self.table(folders[0]).keys).subtracting(said).sorted()
        #expect(unused.isEmpty, "\(unused)")
    }
}
