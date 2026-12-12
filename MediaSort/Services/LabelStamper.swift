import Photos
import UIKit

/// Burns a sleek source-app badge onto a copy of a photo.
enum LabelStamper {
    static func stamp(_ image: UIImage, label: SourceLabel) -> UIImage {
        let size = image.size
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            let short = min(size.width, size.height)
            let fontSize = max(14, short * 0.042)
            let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: label.textUIColor]
            let text = label.name as NSString
            let ts = text.size(withAttributes: attrs)
            let padH = fontSize * 0.8
            let padV = fontSize * 0.42
            let dot = fontSize * 0.55
            let gap = fontSize * 0.45
            let margin = short * 0.035
            let w = padH + dot + gap + ts.width + padH
            let h = ts.height + padV * 2
            let rect = CGRect(x: size.width - w - margin, y: size.height - h - margin, width: w, height: h)
            let cg = ctx.cgContext
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: fontSize * 0.12), blur: fontSize * 0.5, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            label.uiColor.withAlphaComponent(0.94).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: h / 2).fill()
            cg.restoreGState()
            label.textUIColor.withAlphaComponent(0.9).setFill()
            UIBezierPath(ovalIn: CGRect(x: rect.minX + padH, y: rect.midY - dot / 2, width: dot, height: dot)).fill()
            text.draw(at: CGPoint(x: rect.minX + padH + dot + gap, y: rect.minY + padV), withAttributes: attrs)
        }
    }

    static func loadFullImage(_ asset: PHAsset) async -> UIImage? {
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        opts.isSynchronous = false
        opts.resizeMode = .none
        let target = CGSize(width: min(CGFloat(asset.pixelWidth), 4096), height: min(CGFloat(asset.pixelHeight), 4096))
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
    }

    static func exportStamped(assetID: String, label: SourceLabel, usePrefix: Bool) async throws -> String? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            throw NSError(domain: "MediaSort", code: 2, userInfo: [NSLocalizedDescriptionKey: "That item is no longer in your library."])
        }
        guard asset.mediaType == .image else {
            throw NSError(domain: "MediaSort", code: 3, userInfo: [NSLocalizedDescriptionKey: "Burned-in badges work on photos. Videos keep their label through the album."])
        }
        guard let image = await loadFullImage(asset) else {
            throw NSError(domain: "MediaSort", code: 4, userInfo: [NSLocalizedDescriptionKey: "Couldn't load the full photo."])
        }
        let stamped = stamp(image, label: label)
        guard let jpeg = stamped.jpegData(compressionQuality: 0.92) else {
            throw NSError(domain: "MediaSort", code: 5, userInfo: [NSLocalizedDescriptionKey: "Couldn't encode the labeled photo."])
        }
        let name = "MediaSort-\(label.name.replacingOccurrences(of: " ", with: ""))-\(Int(Date().timeIntervalSince1970)).jpg"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try jpeg.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let album: PHAssetCollection? = label.key == "other" ? nil : try await AlbumManager.album(for: label, usePrefix: usePrefix)
        let newID = try await AlbumManager.saveFile(url, isVideo: false, filename: name, into: album)
        if let newID {
            SharedStore.shared.update { d in
                d.manual[newID] = label.key
                d.assignments[newID] = label.key
            }
        }
        return newID
    }
}
