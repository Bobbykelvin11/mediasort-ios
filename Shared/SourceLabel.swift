import SwiftUI
import UIKit

/// A source-app label (built-in app like WhatsApp, or a user-created custom label).
struct SourceLabel: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var symbol: String
    var colorHex: String

    var id: String { key }
    var isCustom: Bool { key.hasPrefix("custom:") }
    var uiColor: UIColor { UIColor(mediaSortHex: colorHex) }
    var color: Color { Color(uiColor: uiColor) }
    var textUIColor: UIColor { uiColor.mediaSortLuminance > 0.62 ? UIColor.black : UIColor.white }
    var textColor: Color { Color(uiColor: textUIColor) }

    /// Title used for the Photos album.
    var albumName: String {
        switch key {
        case "x": return "X (Twitter)"
        case "safari": return "Safari & Downloads"
        case "other": return "Unlabeled"
        default: return name
        }
    }

    /// Album titles that count as this source (lets MediaSort reuse albums made by WhatsApp, Instagram, CapCut, etc.).
    var albumAliases: [String] {
        var a: [String] = [name, albumName]
        if key == "x" { a.append(contentsOf: ["Twitter", "X"]) }
        if key == "safari" { a.append(contentsOf: ["Downloads", "Safari"]) }
        if key == "capcut" { a.append("CapCut") }
        return Array(Set(a))
    }

    static let whatsapp = SourceLabel(key: "whatsapp", name: "WhatsApp", symbol: "message.fill", colorHex: "#25D366")
    static let snapchat = SourceLabel(key: "snapchat", name: "Snapchat", symbol: "face.smiling.inverse", colorHex: "#FFFC00")
    static let tiktok = SourceLabel(key: "tiktok", name: "TikTok", symbol: "music.note", colorHex: "#111111")
    static let instagram = SourceLabel(key: "instagram", name: "Instagram", symbol: "camera.circle.fill", colorHex: "#E1306C")
    static let x = SourceLabel(key: "x", name: "X", symbol: "xmark", colorHex: "#1D1D1F")
    static let telegram = SourceLabel(key: "telegram", name: "Telegram", symbol: "paperplane.fill", colorHex: "#2AABEE")
    static let facebook = SourceLabel(key: "facebook", name: "Facebook", symbol: "f.cursive.circle.fill", colorHex: "#1877F2")
    static let capcut = SourceLabel(key: "capcut", name: "CapCut", symbol: "scissors", colorHex: "#00C2B8")
    static let screenshots = SourceLabel(key: "screenshots", name: "Screenshots", symbol: "camera.viewfinder", colorHex: "#5856D6")
    static let screenRecordings = SourceLabel(key: "screenrecordings", name: "Screen Recordings", symbol: "record.circle", colorHex: "#FF3B30")
    static let camera = SourceLabel(key: "camera", name: "Camera", symbol: "camera.fill", colorHex: "#8E8E93")
    static let safari = SourceLabel(key: "safari", name: "Safari", symbol: "safari.fill", colorHex: "#0A84FF")
    static let other = SourceLabel(key: "other", name: "Unlabeled", symbol: "questionmark.circle.fill", colorHex: "#C7C7CC")

    static let builtins: [SourceLabel] = [.whatsapp, .snapchat, .tiktok, .instagram, .x, .telegram, .facebook, .capcut, .screenshots, .screenRecordings, .camera, .safari, .other]
    static let shareChoices: [SourceLabel] = [.whatsapp, .snapchat, .tiktok, .instagram, .x, .telegram, .facebook, .capcut, .safari, .camera, .other]
    static let palette: [String] = ["#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#00C7BE", "#0A84FF", "#5856D6", "#AF52DE", "#FF2D55", "#A2845E", "#1D1D1F", "#8E8E93"]

    static func custom(_ name: String, colorHex: String = "#AF52DE") -> SourceLabel {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let b = builtins.first(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame || $0.albumName.caseInsensitiveCompare(clean) == .orderedSame }) {
            return b
        }
        return SourceLabel(key: "custom:" + clean.lowercased(), name: clean, symbol: "tag.fill", colorHex: colorHex)
    }

    static func resolve(_ key: String, rules: [CustomRule] = [], customColors: [String: String] = [:]) -> SourceLabel {
        if let b = builtins.first(where: { $0.key == key }) { return b }
        if let r = rules.first(where: { $0.label.key == key }) { return r.label }
        if key.hasPrefix("custom:") {
            let raw = String(key.dropFirst(7))
            let name = customColors["name:" + key] ?? raw.capitalized
            return SourceLabel(key: key, name: name, symbol: "tag.fill", colorHex: customColors[key] ?? "#AF52DE")
        }
        return .other
    }
}

extension UIColor {
    convenience init(mediaSortHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if s.count == 3 { s = s.map { String([$0, $0]) }.joined() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255.0,
                  green: CGFloat((v >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(v & 0xFF) / 255.0,
                  alpha: 1)
    }

    var mediaSortLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}
