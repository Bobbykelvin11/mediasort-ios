import Foundation
import Photos
import ImageIO
import AVFoundation

struct AssetFacts {
    var filename: String = ""
    var isVideo = false
    var isScreenshot = false
    var cameraSubtype = false
    var metadataLoaded = false
    var metadataText: [String] = []
    var make: String?
    var model: String?
    var lensModel: String?
    var software: String?
    var hasMakerApple = false
}

struct DetectionResult {
    var label: SourceLabel
    var reason: String
    var filename: String
}

/// Works out which app a photo/video came from using filename patterns, media subtypes,
/// EXIF/TIFF/IPTC/PNG metadata, QuickTime metadata and existing source-app album membership.
enum SourceDetector {

    // MARK: Facts

    static func quickFacts(for asset: PHAsset) -> AssetFacts {
        var f = AssetFacts()
        let resources = PHAssetResource.assetResources(for: asset)
        let primaryTypes: [PHAssetResourceType] = [.photo, .video, .fullSizePhoto, .fullSizeVideo]
        let primary = resources.first(where: { primaryTypes.contains($0.type) }) ?? resources.first
        f.filename = primary?.originalFilename ?? ""
        f.isVideo = asset.mediaType == .video
        f.isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        var camSubs: PHAssetMediaSubtype = [.photoHDR, .photoPanorama, .photoDepthEffect, .videoHighFrameRate, .videoTimelapse]
        if #available(iOS 15.0, *) { camSubs.insert(.videoCinematic) }
        f.cameraSubtype = !asset.mediaSubtypes.intersection(camSubs).isEmpty
        return f
    }

    static func deepFacts(for asset: PHAsset) async -> AssetFacts {
        var f = quickFacts(for: asset)
        if asset.mediaType == .image {
            let opts = PHImageRequestOptions()
            opts.isNetworkAccessAllowed = false
            opts.version = .original
            opts.deliveryMode = .highQualityFormat
            opts.isSynchronous = false
            let data: Data? = await withCheckedContinuation { cont in
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, _ in
                    cont.resume(returning: data)
                }
            }
            if let data, let src = CGImageSourceCreateWithData(data as CFData, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] {
                f.metadataLoaded = true
                let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
                let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
                f.make = tiff?[kCGImagePropertyTIFFMake as String] as? String
                f.model = tiff?[kCGImagePropertyTIFFModel as String] as? String
                f.software = tiff?[kCGImagePropertyTIFFSoftware as String] as? String
                f.lensModel = exif?[kCGImagePropertyExifLensModel as String] as? String
                f.hasMakerApple = props[kCGImagePropertyMakerAppleDictionary as String] != nil
                var strings: [String] = []
                collectStrings(props, into: &strings, depth: 0)
                f.metadataText = strings
            }
        } else if asset.mediaType == .video {
            let vopts = PHVideoRequestOptions()
            vopts.isNetworkAccessAllowed = false
            vopts.version = .original
            let av: AVAsset? = await withCheckedContinuation { cont in
                PHImageManager.default().requestAVAsset(forVideo: asset, options: vopts) { a, _, _ in
                    cont.resume(returning: a)
                }
            }
            if let av {
                f.metadataLoaded = true
                var items: [AVMetadataItem] = []
                if let c = try? await av.load(.commonMetadata) { items.append(contentsOf: c) }
                if let m = try? await av.load(.metadata) { items.append(contentsOf: m) }
                var strings: [String] = []
                for item in items {
                    let key = (item.identifier?.rawValue ?? "").lowercased()
                    guard let s = try? await item.load(.stringValue), !s.isEmpty else { continue }
                    strings.append(s)
                    if key.contains("software") || key.contains("encoder") { f.software = s }
                    if key.hasSuffix("make") { f.make = s }
                    if key.hasSuffix("model") { f.model = s }
                }
                f.metadataText = strings
            }
        }
        return f
    }

    private static func collectStrings(_ value: Any, into out: inout [String], depth: Int) {
        guard depth < 4, out.count < 80 else { return }
        if let s = value as? String {
            if !s.isEmpty && s.count < 400 { out.append(s) }
        } else if let d = value as? [String: Any] {
            for (_, v) in d { collectStrings(v, into: &out, depth: depth + 1) }
        } else if let a = value as? [Any] {
            for v in a.prefix(20) { collectStrings(v, into: &out, depth: depth + 1) }
        }
    }

    // MARK: Detection

    static func detect(asset: PHAsset, deep: Bool, albumHint: SourceLabel?, rules: [CustomRule]) async -> DetectionResult {
        let quick = quickFacts(for: asset)
        // Cheap pass first; only load metadata when the filename alone isn't conclusive.
        let first = classify(quick, albumHint: albumHint, rules: rules)
        let conclusive = first.label.key != "other" && first.label.key != "safari" && !(first.label.key == "camera" && !quick.cameraSubtype)
        if conclusive || !deep { return first }
        let facts = await deepFacts(for: asset)
        return classify(facts, albumHint: albumHint, rules: rules)
    }

    static func classify(_ f: AssetFacts, albumHint: SourceLabel?, rules: [CustomRule]) -> DetectionResult {
        let name = f.filename.lowercased()
        let meta = f.metadataText.joined(separator: " ").lowercased()
        func r(_ l: SourceLabel, _ why: String) -> DetectionResult { DetectionResult(label: l, reason: why, filename: f.filename) }

        for rule in rules where rule.enabled {
            let k = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !k.isEmpty else { continue }
            let hay = rule.field == .filename ? name : name + " " + meta
            if hay.contains(k) { return r(rule.label, "Your rule: contains “\(rule.keyword)”") }
        }
        if f.isScreenshot { return r(.screenshots, "iOS marked it as a screenshot") }
        if name.hasPrefix("rpreplay") || meta.contains("replaykit") { return r(.screenRecordings, "iOS screen recording (RPReplay)") }
        if let l = matchFilename(name) { return r(l, "Filename pattern (\(f.filename))") }
        if let l = matchMetadata(meta) { return r(l, "App name found in embedded metadata") }
        if let hint = albumHint, hint.key != "other" { return r(hint, "Already in the \(hint.albumName) album") }

        let make = (f.make ?? "").lowercased()
        let software = (f.software ?? "").lowercased()
        if make.contains("apple") && (f.lensModel != nil || f.hasMakerApple) {
            return r(.camera, "Apple camera EXIF (\(f.model ?? "iPhone"))")
        }
        if f.cameraSubtype { return r(.camera, "Captured with iPhone camera mode (HDR/Portrait/Slo-mo…)") }
        let ext = (name as NSString).pathExtension
        if !f.metadataLoaded && name.hasPrefix("img_") && ["heic", "heif", "dng", "mov"].contains(ext) {
            return r(.camera, "Camera-style filename")
        }
        if !software.isEmpty && !make.contains("apple") && software.contains("photoshop") == false && software.contains("lavf") {
            return r(.safari, "Downloaded/re-encoded web video")
        }
        if ["webp", "gif"].contains(ext) { return r(.safari, "Web image format (\(ext.uppercased()))") }
        if !name.isEmpty && !isGenericIOSName(name) { return r(.safari, "Downloaded file name") }
        return r(.other, "No source info — the app stripped its metadata")
    }

    private static func re(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func isGenericIOSName(_ name: String) -> Bool {
        re(name, "^img_e?\\d+") || re(name, "^fullsizerender") || re(name, "^trim\\.") ||
        re(name, "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}") ||
        re(name, "^(image|video|photo)\\.(jpe?g|png|heic|mp4|mov)$")
    }

    static func matchFilename(_ n: String) -> SourceLabel? {
        if n.isEmpty { return nil }
        if n.contains("whatsapp") || re(n, "-wa\\d{3,}") || re(n, "^wa\\d{3,}") || re(n, "^(img|vid|aud|ptt)-\\d{8}-wa") { return .whatsapp }
        if n.contains("snapchat") || re(n, "^snap-\\d") { return .snapchat }
        if n.contains("capcut") || n.hasPrefix("lv_0_") || n.contains("viamaker") { return .capcut }
        if n.contains("tiktok") || n.contains("snaptik") || n.contains("ssstik") || n.contains("musicallydown") || n.contains("aweme") ||
            re(n, "^v(09|10|12|14|15|16|19|26)044") || re(n, "^\\d{19}(_\\d+)?\\.(mp4|mov|jpe?g|png|webp)$") { return .tiktok }
        if n.contains("instagram") || n.hasPrefix("ig_") || n.contains("insta") || n.contains("reels") || re(n, "^\\d+_\\d+_\\d+_n\\.") { return .instagram }
        if n.hasPrefix("fb_img_") || n.hasPrefix("fb_vid_") || n.contains("facebook") { return .facebook }
        if n.contains("telegram") || n.hasPrefix("tg_") || re(n, "^(photo|video|file)_\\d{4}-\\d{2}-\\d{2}") { return .telegram }
        if n.contains("twitter") || n.contains("x_media") || n.contains("twimg") || re(n, "^[fg][a-z0-9_-]{14}\\.(jpe?g|png|mp4)$") { return .x }
        if n.hasPrefix("rpreplay") { return .screenRecordings }
        return nil
    }

    static func matchMetadata(_ m: String) -> SourceLabel? {
        if m.isEmpty { return nil }
        if m.contains("whatsapp") { return .whatsapp }
        if m.contains("snapchat") { return .snapchat }
        if m.contains("capcut") || m.contains("viamaker") { return .capcut }
        if m.contains("tiktok") || m.contains("bytedance") || m.contains("musical.ly") || m.contains("aweme") { return .tiktok }
        if m.contains("instagram") { return .instagram }
        if m.contains("facebook") { return .facebook }
        if m.contains("telegram") { return .telegram }
        if m.contains("twitter") { return .x }
        return nil
    }

    /// Guesses the source app from shared text, links or filenames (used by the Share extension).
    static func labelFromText(_ text: String) -> SourceLabel? {
        let lower = text.lowercased()
        let tokens = lower.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        for t in tokens {
            guard let u = URL(string: String(t)), let host = u.host?.lowercased() else { continue }
            let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if h.hasSuffix("tiktok.com") || h.hasSuffix("tiktokv.com") { return .tiktok }
            if h.hasSuffix("instagram.com") || h == "instagr.am" { return .instagram }
            if h.hasSuffix("whatsapp.com") || h.hasSuffix("whatsapp.net") || h == "wa.me" { return .whatsapp }
            if h.hasSuffix("snapchat.com") { return .snapchat }
            if h == "x.com" || h.hasSuffix(".x.com") || h.hasSuffix("twitter.com") || h == "t.co" || h.hasSuffix("twimg.com") { return .x }
            if h == "t.me" || h.hasSuffix("telegram.org") || h.hasSuffix("telegram.me") { return .telegram }
            if h.hasSuffix("facebook.com") || h == "fb.watch" || h == "fb.com" || h.hasSuffix("fbcdn.net") { return .facebook }
            if h.hasSuffix("capcut.com") { return .capcut }
        }
        for t in tokens {
            if let l = matchFilename(String(t)) { return l }
        }
        if let l = matchMetadata(lower) { return l }
        if lower.contains("http") { return .safari }
        return nil
    }
}
