import Photos
import SwiftUI
import UIKit

struct LabelPill: View {
    let label: SourceLabel
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: label.symbol)
                .font(.system(size: compact ? 9 : 11, weight: .bold))
            Text(label.name)
                .font(.system(size: compact ? 10 : 12, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, compact ? 6 : 9)
        .padding(.vertical, compact ? 3 : 5)
        .foregroundStyle(label.textColor)
        .background(Capsule().fill(label.color))
        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
    }
}

enum ThumbLoader {
    static func load(_ id: String, side: CGFloat) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        opts.isSynchronous = false
        let scale = UIScreen.main.scale
        let target = CGSize(width: side * scale, height: side * scale)
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFill, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
    }
}

struct AssetThumb: View {
    let id: String
    var side: CGFloat = 140
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .clipped()
        .task(id: id) { image = await ThumbLoader.load(id, side: side) }
    }
}

struct FeedCell: View {
    let item: FeedItem

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(AssetThumb(id: item.id))
            .overlay(alignment: .bottomLeading) {
                LabelPill(label: item.label, compact: true).padding(4)
            }
            .overlay(alignment: .topTrailing) {
                if item.isVideo {
                    Image(systemName: "video.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct LabelPicker: View {
    let labels: [SourceLabel]
    let current: SourceLabel
    let onPick: (SourceLabel) -> Void
    @State private var customName = ""
    @State private var customColor = SourceLabel.palette[7]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(labels) { l in
                    Button { onPick(l) } label: {
                        LabelPill(label: l)
                            .overlay(Capsule().stroke(Color.primary, lineWidth: l.key == current.key ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                TextField("New custom label", text: $customName)
                    .textFieldStyle(.roundedBorder)
                Button("Use") {
                    let n = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty else { return }
                    onPick(SourceLabel.custom(n, colorHex: customColor))
                }
                .buttonStyle(.bordered)
            }
            ColorRow(selected: $customColor)
        }
    }
}

struct ColorRow: View {
    @Binding var selected: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SourceLabel.palette, id: \.self) { hex in
                    Circle()
                        .fill(Color(uiColor: UIColor(mediaSortHex: hex)))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Color.primary, lineWidth: selected == hex ? 2.5 : 0))
                        .onTapGesture { selected = hex }
                }
            }
            .padding(.vertical, 2)
        }
    }
}
