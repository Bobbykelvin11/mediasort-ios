import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var model: ShareModel!
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let model = ShareModel()
        self.model = model
        model.close = { [weak self] in
            guard let self, !self.finished else { return }
            self.finished = true
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
        let host = UIHostingController(rootView: ShareCardView(model: model))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.load(items) }
    }
}

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
    let name: String
}

@MainActor
final class ShareModel: ObservableObject {
    @Published var files: [SharedFile] = []
    @Published var previews: [UIImage] = []
    @Published var selected: SourceLabel = .other
    @Published var detectedNote = ""
    @Published var status = "Reading what you shared…"
    @Published var busy = true
    @Published var done = false
    @Published var canSave = false
    @Published var customName = ""
    var close: () -> Void = {}
    private var started = false

    var choices: [SourceLabel] {
        var out = SourceLabel.shareChoices
        let store = SharedStore.shared
        for l in store.allLabels() where l.isCustom && !out.contains(where: { $0.key == l.key }) { out.append(l) }
        return out
    }

    func load(_ items: [NSExtensionItem]) async {
        guard !started else { return }
        started = true
        var texts: [String] = []
        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty { texts.append(t) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    if let f = await ShareLoader.file(provider, type: UTType.movie.identifier, isVideo: true) { files.append(f) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let f = await ShareLoader.file(provider, type: UTType.image.identifier, isVideo: false) {
                        files.append(f)
                    } else if let f = await ShareLoader.imageItem(provider) {
                        files.append(f)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let s = await ShareLoader.urlString(provider) { texts.append(s) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let s = await ShareLoader.text(provider) { texts.append(s) }
                }
            }
        }
        let joined = (texts + files.map { $0.name }).joined(separator: " ")

        // A direct media link (…/clip.mp4, …/photo.jpg) can be downloaded right here.
        if files.isEmpty, let direct = ShareLoader.directMediaURL(in: texts) {
            status = "Downloading media…"
            if let f = await ShareLoader.download(direct) { files.append(f) }
        }

        if let guess = SourceDetector.labelFromText(joined) {
            selected = guess
            detectedNote = "Auto-detected \(guess.name) from what you shared"
        } else {
            detectedNote = "Pick the app this came from"
        }
        previews = files.prefix(4).compactMap { ShareLoader.preview($0) }
        busy = false
        if files.isEmpty {
            status = texts.isEmpty ? "Nothing to save was shared." : "Only a link was shared (no photo/video file). Save the video in that app first, or download it with LinkVault AI, then share it here."
            canSave = false
        } else {
            status = "\(files.count) item\(files.count == 1 ? "" : "s") ready"
            canSave = true
        }
    }

    func save() async {
        let custom = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = custom.isEmpty ? selected : SourceLabel.custom(custom)
        busy = true
        self.status = "Saving to \(label.albumName)…"
        let store = SharedStore.shared
        let usePrefix = store.reload().useAlbumPrefix
        var auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if auth == .notDetermined { auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        var fullAccess = auth == .authorized || auth == .limited
        if !fullAccess {
            let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard add == .authorized || add == .limited else {
                busy = false
                self.status = "MediaSort needs Photos access. Open MediaSort once and allow Full Access."
                return
            }
            fullAccess = false
        }
        var album: PHAssetCollection?
        if fullAccess && label.key != "other" {
            album = try? await AlbumManager.album(for: label, usePrefix: usePrefix)
        }
        var saved: [(String, String)] = []
        var failures = 0
        for f in files {
            do {
                if let id = try await AlbumManager.saveFile(f.url, isVideo: f.isVideo, filename: f.name, into: album) {
                    saved.append((id, f.name))
                }
            } catch {
                failures += 1
            }
            try? FileManager.default.removeItem(at: f.url)
        }
        let needsPlacement = album == nil && label.key != "other"
        let records = saved.map { SortRecord(assetID: $0.0, labelKey: label.key, labelName: label.name, filename: $0.1,
                                             method: .share, reason: "Saved via Share → MediaSort", date: Date()) }
        store.update { d in
            for (id, _) in saved {
                d.manual[id] = label.key
                d.assignments[id] = label.key
                if needsPlacement { d.pendingAlbum[id] = label.key }
            }
            if label.isCustom {
                d.customColors[label.key] = label.colorHex
                d.customColors["name:" + label.key] = label.name
            }
            d.history.insert(contentsOf: records, at: 0)
        }
        busy = false
        if saved.isEmpty {
            self.status = "Couldn't save that item (\(failures) failed)."
            return
        }
        done = true
        self.status = album != nil ? "Saved to \(label.albumName) ✓" : "Saved ✓ — MediaSort files it into \(label.albumName) next time it opens."
        try? await Task.sleep(nanoseconds: 900_000_000)
        close()
    }
}

enum ShareLoader {
    static func tempFolder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func file(_ provider: NSItemProvider, type: String, isVideo: Bool) async -> SharedFile? {
        await withCheckedContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { cont.resume(returning: nil); return }
                let dest = tempFolder().appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: SharedFile(url: dest, isVideo: isVideo, name: url.lastPathComponent))
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    static func imageItem(_ provider: NSItemProvider) async -> SharedFile? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { obj, _ in
                let folder = tempFolder()
                if let u = obj as? URL {
                    let dest = folder.appendingPathComponent(u.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: u, to: dest)) != nil {
                        cont.resume(returning: SharedFile(url: dest, isVideo: false, name: u.lastPathComponent)); return
                    }
                }
                var data: Data?
                if let img = obj as? UIImage { data = img.jpegData(compressionQuality: 0.95) }
                if let d = obj as? Data { data = d }
                if let data {
                    let name = "Shared-\(Int(Date().timeIntervalSince1970)).jpg"
                    let dest = folder.appendingPathComponent(name)
                    if (try? data.write(to: dest)) != nil {
                        cont.resume(returning: SharedFile(url: dest, isVideo: false, name: name)); return
                    }
                }
                cont.resume(returning: nil)
            }
        }
    }

    static func urlString(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { obj, _ in
                if let u = obj as? URL { cont.resume(returning: u.absoluteString) }
                else if let s = obj as? String { cont.resume(returning: s) }
                else { cont.resume(returning: nil) }
            }
        }
    }

    static func text(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { obj, _ in
                cont.resume(returning: obj as? String)
            }
        }
    }

    static let mediaExts = ["jpg", "jpeg", "png", "heic", "webp", "gif", "mp4", "mov", "m4v"]

    static func directMediaURL(in texts: [String]) -> URL? {
        for t in texts {
            for token in t.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
                if let u = URL(string: String(token)), u.scheme?.hasPrefix("http") == true,
                   mediaExts.contains(u.pathExtension.lowercased()) { return u }
            }
        }
        return nil
    }

    static func download(_ url: URL) async -> SharedFile? {
        guard let (tmp, _) = try? await URLSession.shared.download(from: url) else { return nil }
        let name = url.lastPathComponent.isEmpty ? "download.\(url.pathExtension)" : url.lastPathComponent
        let dest = tempFolder().appendingPathComponent(name)
        guard (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil else { return nil }
        let isVideo = ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased())
        return SharedFile(url: dest, isVideo: isVideo, name: name)
    }

    static func preview(_ f: SharedFile) -> UIImage? {
        if f.isVideo { return nil }
        guard let src = CGImageSourceCreateWithURL(f.url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 240,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct ShareCardView: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "rectangle.stack.badge.plus").foregroundStyle(.tint)
                    Text("Save to MediaSort").font(.headline)
                    Spacer()
                    Button("Cancel") { model.close() }.font(.subheadline)
                }
                if !model.previews.isEmpty || model.files.contains(where: { $0.isVideo }) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(model.previews.enumerated()), id: \.offset) { entry in
                                Image(uiImage: entry.element).resizable().scaledToFill()
                                    .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            ForEach(model.files.filter { $0.isVideo }) { _ in
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemFill))
                                    Image(systemName: "video.fill")
                                }
                                .frame(width: 64, height: 64)
                            }
                        }
                    }
                }
                Text(model.status).font(.footnote).foregroundStyle(.secondary)
                if model.canSave && !model.done {
                    Text(model.detectedNote).font(.caption.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(model.choices) { l in
                            Button { model.selected = l; model.customName = "" } label: {
                                LabelPill(label: l)
                                    .overlay(Capsule().stroke(Color.primary, lineWidth: model.selected.key == l.key && model.customName.isEmpty ? 2 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    TextField("Or type a custom album name", text: $model.customName)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await model.save() }
                    } label: {
                        Text(model.customName.isEmpty ? "Save to \(model.selected.albumName)" : "Save to \(model.customName)")
                            .bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy)
                }
                if model.busy { ProgressView().frame(maxWidth: .infinity) }
                if model.done {
                    Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.systemBackground)))
            .shadow(radius: 20)
            .padding(12)
        }
        .background(Color.black.opacity(0.25).ignoresSafeArea())
    }
}

/// Small copy of the app's pill so the extension doesn't depend on app-only files.
struct LabelPill: View {
    let label: SourceLabel
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: label.symbol).font(.system(size: 11, weight: .bold))
            Text(label.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .foregroundStyle(label.textColor)
        .background(Capsule().fill(label.color))
    }
}
