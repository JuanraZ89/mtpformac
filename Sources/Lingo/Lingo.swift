import Foundation
import Observation

/// The languages the apps speak. English is the language of the code; every other one is a table from English.
public enum Language: String, CaseIterable, Identifiable, Sendable {
    case system, en, es
    public var id: String { rawValue }
}

/// Which language is on. Views that call `t` redraw by themselves when it changes.
@Observable public final class Lingo: @unchecked Sendable {
    public static let shared = Lingo()
    public static let key = "language"

    public var choice: Language {
        didSet {
            guard choice != oldValue, isSaving else { return }
            UserDefaults.standard.set(choice.rawValue, forKey: Self.key)
            // The menus and panels that macOS draws take theirs from here, the next time the app opens.
            if choice == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([choice.rawValue], forKey: "AppleLanguages") }
        }
    }

    @ObservationIgnored public var isSaving = true
    /// English to Spanish, from every module. Filled once at launch.
    @ObservationIgnored private var spanish: [String: String] = [:]
    @ObservationIgnored private let preferred: Language

    init(choice: Language? = nil, preferred: [String] = Locale.preferredLanguages) {
        self.choice = choice ?? Language(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
        self.preferred = Self.best(preferred)
    }

    /// Catalan, Galician and Basque speakers read Spanish; anybody else, English.
    static func best(_ preferred: [String]) -> Language {
        for tag in preferred {
            switch tag.prefix(2) {
            case "en": return .en
            case "es", "ca", "gl", "eu": return .es
            default: continue
            }
        }
        return .en
    }

    public var current: Language { choice == .system ? preferred : choice }

    public var locale: Locale {
        let current = current.rawValue
        return Locale.current.language.languageCode?.identifier == current ? .current : Locale(identifier: current == "es" ? "es_ES" : "en_US")
    }

    public func add(_ table: [String: String]) { spanish.merge(table) { $1 } }

    func text(_ phrase: Phrase) -> String { phrase.filled(current == .es ? spanish[phrase.key] ?? phrase.key : phrase.key, locale) }
}

/// A sentence with gaps. "Copy \(name) here" looks itself up as "Copy %@ here".
public struct Phrase: ExpressibleByStringInterpolation, Sendable {
    var key: String, values: [Value]

    enum Value: Sendable { case text(String), number(Int) }

    public init(stringLiteral value: String) { (key, values) = (value, []) }
    public init(stringInterpolation parts: Parts) { (key, values) = (parts.key, parts.values) }

    public struct Parts: StringInterpolationProtocol {
        var key = "", values: [Value] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + interpolationCount * 2) }
        public mutating func appendLiteral(_ literal: String) { key += literal }
        public mutating func appendInterpolation(_ text: String) { key += "%@"; values.append(.text(text)) }
        public mutating func appendInterpolation(_ number: Int) { key += "%@"; values.append(.number(number)) }
    }

    /// Gaps in order (%@), or by number (%2$@) when the other language needs another order.
    func filled(_ template: String, _ locale: Locale) -> String {
        guard !values.isEmpty else { return template }
        var result = "", rest = template[...], next = 0
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            rest = rest[mark...]
            if rest.hasPrefix("%@") {
                result += value(next, locale)
                next += 1
                rest = rest.dropFirst(2)
            } else if rest.dropFirst().first?.isNumber == true, rest.dropFirst(2).hasPrefix("$@"), let place = rest.dropFirst().first?.wholeNumberValue {
                result += value(place - 1, locale)
                rest = rest.dropFirst(4)
            } else {
                result += "%"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }

    private func value(_ place: Int, _ locale: Locale) -> String {
        guard values.indices.contains(place) else { return "" }
        return switch values[place] {
        case .text(let text): text
        case .number(let number): number.formatted(.number.locale(locale))
        }
    }
}

/// The sentence in the language that is on.
public func t(_ phrase: Phrase) -> String { Lingo.shared.text(phrase) }
/// The same, for things that are counted.
public func t(_ count: Int, one: Phrase, many: Phrase) -> String { Lingo.shared.text(count == 1 ? one : many) }
