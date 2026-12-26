import AppKit
@_exported import Lingo
import SwiftUI

/// Night, and two lights: blue is what comes to the Mac, pink what goes to the device. Each token has a light and a dark value chosen together.
public enum Theme {
    public enum NS {
        public static let backdrop = dynamic(0xE6EAF3, 0x060911)
        /// The surface the content sits on.
        public static let background = dynamic(0xFFFFFF, 0x0D111C)
        public static let raised = dynamic(0xFFFFFF, 0x161C2B)
        public static let hover = dynamic(0x1B2030, 0xFFFFFF, alpha: 0.05)
        public static let pressed = dynamic(0x1B2030, 0xFFFFFF, alpha: 0.095)
        public static let line = dynamic(0x1B2030, 0xFFFFFF, alpha: 0.085)
        public static let text = dynamic(0x191D28, 0xECEEF4)
        public static let secondary = dynamic(0x565D70, 0xA3AABA)
        public static let tertiary = dynamic(0x6C7386, 0x7F8799)
        public static let success = dynamic(0x1C7846, 0x55D392)
        public static let warning = dynamic(0x8A5A00, 0xF4CE55)
        public static let danger = dynamic(0xC02C36, 0xFF7E82)
        public static let accent = dynamic(0x1F5FD0, 0x86B6FF)
        public static let accentFill = dynamic(0x2563EB, 0x2F6EEB)
        public static let onAccent = dynamic(0xFFFFFF, 0xFFFFFF)
        public static let selection = dynamic(0x1F66E0, 0x3E8BFF, alpha: 0.16)
        /// The main light, and the one that answers it.
        public static let glow = dynamic(0x1F66E0, 0x3E8BFF)
        public static let counter = dynamic(0xC93A68, 0xE0527E)
        public static let folder = glow
    }

    public static let backdrop = Color(nsColor: NS.backdrop), background = Color(nsColor: NS.background), raised = Color(nsColor: NS.raised)
    public static let hover = Color(nsColor: NS.hover), pressed = Color(nsColor: NS.pressed), line = Color(nsColor: NS.line)
    public static let text = Color(nsColor: NS.text), secondary = Color(nsColor: NS.secondary), tertiary = Color(nsColor: NS.tertiary)
    public static let success = Color(nsColor: NS.success), warning = Color(nsColor: NS.warning), danger = Color(nsColor: NS.danger)
    public static let accentText = Color(nsColor: NS.accent), accentFill = Color(nsColor: NS.accentFill), onAccent = Color(nsColor: NS.onAccent)
    public static let selection = Color(nsColor: NS.selection), glow = Color(nsColor: NS.glow), counter = Color(nsColor: NS.counter)

    public static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark, alpha) : color(light, alpha) }
    }

    private static func color(_ hex: UInt32, _ alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    // MARK: Motion

    /// Things arrive fast and settle slowly.
    public static let ease = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.45)
    public static let quick = Animation.easeOut(duration: 0.14)
    public static let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)
}

/// Dark unless the user says otherwise.
public enum Appearance: String, CaseIterable, Identifiable {
    case dark, light, system
    public static let key = "appearance"
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .dark: t("Dark")
        case .light: t("Light")
        case .system: t("Like the Mac")
        }
    }

    @MainActor public func apply() {
        NSApp.appearance = switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }

    @MainActor public static func applySaved() { (Appearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .dark).apply() }
}

public enum Format {
    private static var locale: Locale { Lingo.shared.locale }

    public static func bytes(_ count: UInt64) -> String { Int64(clamping: count).formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)) }
    public static func bytes(_ count: Int64) -> String { bytes(UInt64(max(0, count))) }
    public static func speed(_ bytesPerSecond: Double) -> String { bytesPerSecond < 1 ? "0 kB/s" : bytes(UInt64(bytesPerSecond)) + "/s" }
    public static func speed(_ bytesPerSecond: Int) -> String { speed(Double(bytesPerSecond)) }
    public static func count(_ number: Int) -> String { number.formatted(.number.locale(locale)) }
    public static func decimal(_ number: Double, _ digits: Int = 2) -> String { number.formatted(.number.precision(.fractionLength(digits)).locale(locale)) }
    /// Without the zeros that say nothing: 2, 1.5.
    public static func plain(_ number: Double) -> String { number.formatted(.number.locale(locale)) }

    /// 99.9 % is not 100 %: it only says so when it is true.
    public static func percent(_ value: Double) -> String {
        if value >= 1 { return "100 %" }
        let shown = (max(0, value) * 1000).rounded(.down) / 10
        return shown < 10 && shown > 0 ? decimal(shown, 1) + " %" : "\(Int(shown)) %"
    }

    /// The number and its unit apart, for the big figures.
    public static func parts(_ bytesPerSecond: Double) -> (number: String, unit: String) {
        let text = speed(bytesPerSecond), cut = text.lastIndex { $0 == " " || $0 == "\u{A0}" || $0 == "\u{202F}" }
        return cut.map { (String(text[..<$0]), String(text[text.index(after: $0)...])) } ?? (text, "")
    }

    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 100 * 86_400 else { return "" }
        let total = Int(seconds.rounded(.up))
        if total < 60 { return "\(total) s" }
        if total < 3600 { return total < 600 && total % 60 > 0 ? "\(total / 60) min \(total % 60) s" : "\(total / 60) min" }
        if total < 86_400 { return "\(total / 3600) h \(total % 3600 / 60) min" }
        return "\(total / 86_400) d \(total % 86_400 / 3600) h"
    }

    public static func date(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale)) + "  " + date.formatted(.dateTime.hour().minute().locale(locale))
    }
}
