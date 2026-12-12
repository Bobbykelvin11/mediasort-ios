import Foundation
import Photos
import SwiftUI
import UIKit

struct FeedItem: Identifiable, Hashable {
    let id: String
    var label: SourceLabel
    var filename: String
    var isVideo: Bool
    var date: Date?
    var reason: String
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0 ..< Swift.min($0 + size, count)]) }
    }
}

/// Sorts photos & videos into per-app Photos albums, watches the library live, and keeps history.
@MainActor
final class MediaOrganizer: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    static let shared = MediaOrganizer()

    let store = SharedStore.shared

    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var isSorting = false
    @Published var progress: Double = 0
    @Published var progressText = ""
    @Published var breakdown: [String: Int] = [:]
    @Published var albumCounts: [String: Int] = [:]
    @Published var feed: [FeedItem] = []
    @Published var feedLoading = false
    @Published var history: [SortRecord] = []
    @Published var rules: [CustomRule] = []
    @Published var lastRun: Date?
    @Published var banner: String?

    @Published var autoSort: Bool = true {
        didSet { if oldValue != autoSort { store.update { $0.autoSort = autoSort } } }
    }
    @Published var useAlbumPrefix: Bool = false {
        didSet { if oldValue != useAlbumPrefix { store.update { $0.useAlbumPrefix = useAlbumPrefix } } }
    }
    @Published var deepScan: Bool = true {
        didSet { if oldValue != deepScan { store.update { $0.deepScan = deepScan } } }
    }

    private var allAssets: PHFetchResult<PHAsset>?
    private var observing = false
    private var sortTask: Task<Void, Never>?

    private override init() {
        super.init()
        let d = store.reload()
        autoSort = d.autoSort
        useAlbumPrefix = d.useAlbumPrefix
        deepScan = d.deepScan
        history = d.history
        rules = d.rules
        lastRun = d.lastRun
    }

    var hasAccess: Bool { auth == .authorized || auth == .limited }
    var allLabels: [SourceLabel] { store.allLabels() }
    var appGroupActive: Bool { store.usesAppGroup }

    // MARK: Lifecycle

    func requestAccess() async {
        auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await activate()
    }

    func activate() async {
        auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        syncFromStore()
        guard hasAccess else { return }
        startObserving()
        await applyPending()
        if autoSort && !isSorting {
            await sortNew(method: .live)
        }
        await loadFeed()
        refreshCounts()
    }

    func syncFromStore() {
        let d = store.reload()
        history = d.history
        rules = d.rules
        lastRun = d.lastRun
    }

    private func startObserving() {
        guard !observing else { return }
        observing = true
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        allAssets = PHAsset.fetchAssets(with: opts)
        PHPhotoLibrary.shared().register(self)
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            self.handleChange(changeInstance)
        }
    }

    private func handleChange(_ change: PHChange) {
        guard let current = allAssets, let details = change.changeDetails(for: current) else { return }
        allAssets = details.fetchResultAfterChanges
        let inserted = details.insertedObjects
        guard !inserted.isEmpty else { return }
        if autoSort {
            Task {
                // Give the saving app a moment to finish writing its own album first.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await self.sort(assets: inserted, method: .live, only: nil)
                await self.loadFeed()
                self.refreshCounts()
            }
        } else {
            Task { await self.loadFeed() }
        }
    }

    // MARK: Sorting

    private func fetchAll() -> [PHAsset] {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var out: [PHAsset] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    func startLibrarySort(only: String? = nil) {
        guard hasAccess, !isSorting else { return }
        sortTask = Task {
            let assets = fetchAll()
            _ = await sort(assets: assets, method: .library, only: only)
            store.update { $0.lastRun = Date() }
            lastRun = Date()
            await loadFeed()
            refreshCounts()
        }
    }

    func cancelSort() { sortTask?.cancel() }

    /// Sorts everything created or modified since the last run (used on launch, live and in background).
    @discardableResult
    func sortNew(method: SortMethod) async -> Int {
        guard hasAccess || PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return 0 }
        let since = store.data.lastRun ?? Date(timeIntervalSinceNow: -3 * 24 * 3600)
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "(creationDate > %@ OR modificationDate > %@) AND (mediaType == %d OR mediaType == %d)",
                                     since as NSDate, since as NSDate, PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in assets.append(a) }
        let start = Date()
        let placed = assets.isEmpty ? 0 : (await sort(assets: assets, method: method, only: nil)).values.reduce(0, +)
        store.update { $0.lastRun = start }
        lastRun = start
        return placed
    }

    /// Core sorter: detect each asset's source, then add it to that app's album. Returns newly placed counts per label.
    @discardableResult
    func sort(assets: [PHAsset], method: SortMethod, only: String?) async -> [String: Int] {
        guard !assets.isEmpty else { return [:] }
        let showProgress = method == .library
        if showProgress {
            isSorting = true
            progress = 0
            progressText = "Scanning \(assets.count) items…"
            breakdown = [:]
        }
        defer { if showProgress { isSorting = false } }

        let data = store.reload()
        let labels = store.allLabels()
        let index = AlbumManager.buildIndex(labels: labels)
        var groups: [String: [PHAsset]] = [:]
        var results: [String: DetectionResult] = [:]
        var assignments: [String: String] = [:]
        var counts: [String: Int] = [:]

        for (i, asset) in assets.enumerated() {
            if Task.isCancelled { break }
            let id = asset.localIdentifier
            let result: DetectionResult
            if let mk = data.manual[id] {
                let l = store.label(for: mk)
                result = DetectionResult(label: l, reason: "Your label", filename: SourceDetector.quickFacts(for: asset).filename)
            } else {
                let hint = index[id].map { store.label(for: $0) }
                result = await SourceDetector.detect(asset: asset, deep: data.deepScan, albumHint: hint, rules: data.rules)
            }
            let key = result.label.key
            assignments[id] = key
            counts[key, default: 0] += 1
            if only == nil || only == key {
                groups[key, default: []].append(asset)
                results[id] = result
            }
            if showProgress && (i % 10 == 0 || i == assets.count - 1) {
                progress = Double(i + 1) / Double(assets.count) * 0.85
                progressText = "Detected \(i + 1) of \(assets.count)"
                breakdown = counts
            }
        }

        var placed: [String: Int] = [:]
        var records: [SortRecord] = []
        let groupKeys = Array(groups.keys)
        for (gi, key) in groupKeys.enumerated() {
            guard key != "other", let list = groups[key] else { continue }
            let label = store.label(for: key)
            if showProgress { progressText = "Filing into \(label.albumName)…" }
            guard let album = try? await AlbumManager.album(for: label, usePrefix: useAlbumPrefix) else { continue }
            let existing = AlbumManager.assetIDs(in: album)
            let missing = list.filter { !existing.contains($0.localIdentifier) }
            for chunk in missing.chunked(400) {
                do { try await AlbumManager.add(chunk, to: album) } catch { banner = "Couldn't add to \(label.albumName): \(error.localizedDescription)" }
            }
            placed[key] = missing.count
            for a in missing {
                let r = results[a.localIdentifier]
                records.append(SortRecord(assetID: a.localIdentifier, labelKey: key, labelName: label.name,
                                          filename: r?.filename ?? "", method: method, reason: r?.reason ?? "", date: Date()))
            }
            if showProgress { progress = 0.85 + 0.15 * Double(gi + 1) / Double(max(groupKeys.count, 1)) }
        }

        let newRecords = records.sorted { $0.date > $1.date }
        store.update { d in
            for (k, v) in assignments { d.assignments[k] = v }
            d.history.insert(contentsOf: newRecords, at: 0)
        }
        history = store.data.history
        if showProgress {
            progress = 1
            let total = placed.values.reduce(0, +)
            progressText = "Done — \(assets.count) scanned, \(total) newly filed"
            breakdown = counts
        }
        return placed
    }

    /// Moves Share-extension saves into their album if the extension only had add-only access.
    func applyPending() async {
        let pending = store.reload().pendingAlbum
        guard !pending.isEmpty else { return }
        var done: [String] = []
        for (id, key) in pending {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { done.append(id); continue }
            let label = store.label(for: key)
            if key != "other", let album = try? await AlbumManager.album(for: label, usePrefix: useAlbumPrefix) {
                try? await AlbumManager.add([asset], to: album)
            }
            done.append(id)
        }
        store.update { d in for id in done { d.pendingAlbum.removeValue(forKey: id) } }
    }

    // MARK: Manual labels

    func relabel(_ item: FeedItem, to label: SourceLabel) async {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
        let old = item.label
        if old.key != label.key {
            for album in AlbumManager.albums(for: old) {
                try? await AlbumManager.remove([asset], from: album)
            }
        }
        if label.key != "other", let album = try? await AlbumManager.album(for: label, usePrefix: useAlbumPrefix) {
            try? await AlbumManager.add([asset], to: album)
        }
        let record = SortRecord(assetID: item.id, labelKey: label.key, labelName: label.name, filename: item.filename,
                                method: .manual, reason: "You changed it from \(old.name)", date: Date())
        store.update { d in
            d.manual[item.id] = label.key
            d.assignments[item.id] = label.key
            if label.isCustom {
                d.customColors[label.key] = label.colorHex
                d.customColors["name:" + label.key] = label.name
            }
            d.history.insert(record, at: 0)
        }
        history = store.data.history
        if let i = feed.firstIndex(where: { $0.id == item.id }) {
            feed[i].label = label
            feed[i].reason = "Your label"
        }
        refreshCounts()
    }

    func exportWithBadge(_ item: FeedItem) async {
        do {
            _ = try await LabelStamper.exportStamped(assetID: item.id, label: item.label, usePrefix: useAlbumPrefix)
            banner = "Saved a copy with the \(item.label.name) badge to the \(item.label.albumName) album."
        } catch {
            banner = error.localizedDescription
        }
    }

    // MARK: Rules

    func addRule(keyword: String, labelName: String, colorHex: String, field: RuleField) {
        let rule = CustomRule(keyword: keyword, labelName: labelName, colorHex: colorHex, field: field, enabled: true)
        store.update { $0.rules.append(rule) }
        rules = store.data.rules
    }

    func setRule(_ id: UUID, enabled: Bool) {
        store.update { d in
            if let i = d.rules.firstIndex(where: { $0.id == id }) { d.rules[i].enabled = enabled }
        }
        rules = store.data.rules
    }

    func deleteRules(at offsets: IndexSet) {
        let ids = offsets.map { rules[$0].id }
        store.update { d in d.rules.removeAll { ids.contains($0.id) } }
        rules = store.data.rules
    }

    func clearHistory() {
        store.update { $0.history = [] }
        history = []
    }

    // MARK: Feed & counts

    func loadFeed() async {
        guard hasAccess else { return }
        feedLoading = true
        let data = store.reload()
        let labels = store.allLabels()
        let st = store
        let items: [FeedItem] = await Task.detached(priority: .userInitiated) {
            let index = AlbumManager.buildIndex(labels: labels)
            let opts = PHFetchOptions()
            opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            opts.fetchLimit = 1200
            var out: [FeedItem] = []
            PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in
                let id = a.localIdentifier
                let facts = SourceDetector.quickFacts(for: a)
                var label: SourceLabel
                var reason: String
                if let k = data.manual[id] {
                    label = st.label(for: k); reason = "Your label"
                } else if let k = data.assignments[id] {
                    label = st.label(for: k); reason = "Sorted by MediaSort"
                } else {
                    let hint = index[id].map { st.label(for: $0) }
                    let r = SourceDetector.classify(facts, albumHint: hint, rules: data.rules)
                    label = r.label; reason = r.reason + " (quick scan)"
                }
                out.append(FeedItem(id: id, label: label, filename: facts.filename, isVideo: a.mediaType == .video, date: a.creationDate, reason: reason))
            }
            return out
        }.value
        feed = items
        feedLoading = false
    }

    func refreshCounts() {
        guard hasAccess else { return }
        let index = AlbumManager.buildIndex(labels: store.allLabels())
        var c: [String: Int] = [:]
        for (_, k) in index { c[k, default: 0] += 1 }
        c["other"] = feed.filter { $0.label.key == "other" }.count
        albumCounts = c
    }
}
