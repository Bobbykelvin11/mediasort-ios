import Foundation
import Photos

final class MSBox<T> {
    var value: T?
}

/// PhotoKit album helpers shared by the app and the Share extension.
enum AlbumManager {
    static let prefix = "MediaSort · "

    static func title(for label: SourceLabel, usePrefix: Bool) -> String {
        usePrefix ? prefix + label.albumName : label.albumName
    }

    static func findAlbum(titled title: String) -> PHAssetCollection? {
        let all = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var found: PHAssetCollection?
        all.enumerateObjects { c, _, stop in
            if let t = c.localizedTitle, t.caseInsensitiveCompare(title) == .orderedSame {
                found = c
                stop.pointee = true
            }
        }
        return found
    }

    static func ensureAlbum(titled title: String) async throws -> PHAssetCollection {
        if let a = findAlbum(titled: title) { return a }
        let box = MSBox<String>()
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            box.value = req.placeholderForCreatedAssetCollection.localIdentifier
        }
        if let id = box.value, let a = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return a
        }
        if let a = findAlbum(titled: title) { return a }
        throw NSError(domain: "MediaSort", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create the album \(title)."])
    }

    static func album(for label: SourceLabel, usePrefix: Bool) async throws -> PHAssetCollection {
        let wanted = title(for: label, usePrefix: usePrefix)
        if !usePrefix {
            // Reuse an album the source app already created (e.g. "WhatsApp", "Instagram", "CapCut").
            for alias in label.albumAliases {
                if let a = findAlbum(titled: alias) { return a }
            }
        }
        return try await ensureAlbum(titled: wanted)
    }

    static func assetIDs(in album: PHAssetCollection) -> Set<String> {
        var ids = Set<String>()
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
        return ids
    }

    static func add(_ assets: [PHAsset], to album: PHAssetCollection) async throws {
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets as NSArray)
        }
    }

    static func remove(_ assets: [PHAsset], from album: PHAssetCollection) async throws {
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets(assets as NSArray)
        }
    }

    /// Saves a file (photo or video) into the library and, if given, straight into an album. Returns the new asset id.
    static func saveFile(_ url: URL, isVideo: Bool, filename: String?, into album: PHAssetCollection?) async throws -> String? {
        let box = MSBox<String>()
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            if let filename { opts.originalFilename = filename }
            req.addResource(with: isVideo ? .video : .photo, fileURL: url, options: opts)
            if let ph = req.placeholderForCreatedAsset {
                box.value = ph.localIdentifier
                if let album, let change = PHAssetCollectionChangeRequest(for: album) {
                    change.addAssets([ph] as NSArray)
                }
            }
        }
        return box.value
    }

    /// assetID -> label key for every asset already sitting in a source-app album (ours or the app's own).
    static func buildIndex(labels: [SourceLabel]) -> [String: String] {
        var titleMap: [String: String] = [:]
        for l in labels where l.key != "other" {
            for n in l.albumAliases {
                titleMap[n.lowercased()] = l.key
                titleMap[(prefix + n).lowercased()] = l.key
            }
        }
        var index: [String: String] = [:]
        let cols = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        cols.enumerateObjects { c, _, _ in
            guard let t = c.localizedTitle?.lowercased(), let key = titleMap[t] else { return }
            PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in
                if index[a.localIdentifier] == nil { index[a.localIdentifier] = key }
            }
        }
        return index
    }

    /// Every album that represents this label (all aliases, with and without prefix).
    static func albums(for label: SourceLabel) -> [PHAssetCollection] {
        var names = Set<String>()
        for n in label.albumAliases {
            names.insert(n.lowercased())
            names.insert((prefix + n).lowercased())
        }
        var out: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { c, _, _ in
            if let t = c.localizedTitle?.lowercased(), names.contains(t) { out.append(c) }
        }
        return out
    }
}
