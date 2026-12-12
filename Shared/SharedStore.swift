import Foundation

enum SortMethod: String, Codable {
    case library, live, background, share, manual

    var title: String {
        switch self {
        case .library: return "Library sort"
        case .live: return "Live auto-sort"
        case .background: return "Background auto-sort"
        case .share: return "Share extension"
        case .manual: return "Manual label"
        }
    }
}

struct SortRecord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var assetID: String
    var labelKey: String
    var labelName: String
    var filename: String
    var method: SortMethod
    var reason: String
    var date: Date
}

enum RuleField: String, Codable, CaseIterable, Identifiable {
    case filename, anyText
    var id: String { rawValue }
    var title: String { self == .filename ? "Filename" : "Filename + metadata" }
}

struct CustomRule: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var keyword: String
    var labelName: String
    var colorHex: String
    var field: RuleField
    var enabled: Bool

    var label: SourceLabel { SourceLabel.custom(labelName, colorHex: colorHex) }
}

struct StoreData: Codable {
    /// assetID -> label key (latest detection or manual choice)
    var assignments: [String: String] = [:]
    /// assetID -> label key chosen by the user (manual relabel or Share extension). Always wins over detection.
    var manual: [String: String] = [:]
    /// assetID -> label key saved by the Share extension that still needs album placement (e.g. add-only permission).
    var pendingAlbum: [String: String] = [:]
    /// custom label key -> color hex, and "name:<key>" -> display name
    var customColors: [String: String] = [:]
    var history: [SortRecord] = []
    var rules: [CustomRule] = []
    var autoSort: Bool = true
    var useAlbumPrefix: Bool = false
    var deepScan: Bool = true
    var lastRun: Date? = nil
}

/// JSON store shared between the app and the Share extension through the App Group container.
/// Falls back to the app's own Application Support folder if a signer strips the App Group entitlement.
final class SharedStore {
    static let appGroup = "group.com.bobbymedia.mediasort"
    static let shared = SharedStore()

    let usesAppGroup: Bool
    private let url: URL
    private let lock = NSLock()
    private(set) var data: StoreData

    private init() {
        let fm = FileManager.default
        if let c = fm.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroup) {
            url = c.appendingPathComponent("mediasort-store.json")
            usesAppGroup = true
        } else {
            let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
            url = base.appendingPathComponent("mediasort-store.json")
            usesAppGroup = false
        }
        data = SharedStore.load(url)
    }

    private static func load(_ url: URL) -> StoreData {
        guard let d = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(StoreData.self, from: d) else { return StoreData() }
        return s
    }

    @discardableResult
    func reload() -> StoreData {
        lock.lock(); defer { lock.unlock() }
        data = SharedStore.load(url)
        return data
    }

    /// Re-reads the file (to merge changes made by the other process), applies the change and saves.
    func update(_ body: (inout StoreData) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var d = SharedStore.load(url)
        body(&d)
        if d.history.count > 1500 { d.history = Array(d.history.prefix(1500)) }
        if let encoded = try? JSONEncoder().encode(d) {
            try? encoded.write(to: url, options: .atomic)
        }
        data = d
    }

    func label(for key: String) -> SourceLabel {
        SourceLabel.resolve(key, rules: data.rules, customColors: data.customColors)
    }

    /// Every label the app knows about: built-ins, rule labels and custom labels used in the past.
    func allLabels() -> [SourceLabel] {
        var out = SourceLabel.builtins
        var seen = Set(out.map { $0.key })
        for r in data.rules {
            let l = r.label
            if !seen.contains(l.key) { out.append(l); seen.insert(l.key) }
        }
        for key in Set(data.manual.values).union(Set(data.assignments.values)) where key.hasPrefix("custom:") && !seen.contains(key) {
            out.append(label(for: key)); seen.insert(key)
        }
        return out
    }
}
