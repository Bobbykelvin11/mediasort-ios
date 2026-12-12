import SwiftUI

struct AlbumsView: View {
    @EnvironmentObject var organizer: MediaOrganizer

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sortCard
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(organizer.allLabels) { label in
                            AlbumCard(label: label, count: organizer.albumCounts[label.key] ?? 0)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Albums")
            .navigationDestination(for: SourceLabel.self) { label in
                AlbumDetailView(label: label)
            }
            .refreshable {
                await organizer.loadFeed()
                organizer.refreshCounts()
            }
        }
    }

    private var sortCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "wand.and.stars").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Sort Entire Library").font(.headline)
                    Text(organizer.autoSort ? "Live auto-sort is ON — new saves are filed automatically." : "Live auto-sort is off (turn it on in Rules).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if organizer.isSorting {
                ProgressView(value: organizer.progress)
                Text(organizer.progressText).font(.caption).foregroundStyle(.secondary)
                Button("Stop", role: .destructive) { organizer.cancelSort() }
                    .buttonStyle(.bordered)
            } else {
                Button {
                    organizer.startLibrarySort()
                } label: {
                    Label("Sort Now", systemImage: "arrow.triangle.branch").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                if !organizer.progressText.isEmpty {
                    Text(organizer.progressText).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !organizer.breakdown.isEmpty {
                let rows = organizer.breakdown.sorted { $0.value > $1.value }
                FlowPills(items: rows.map { (organizer.store.label(for: $0.key), $0.value) })
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
    }
}

struct FlowPills: View {
    let items: [(SourceLabel, Int)]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { entry in
                let pair = entry.element
                HStack(spacing: 4) {
                    LabelPill(label: pair.0, compact: true)
                    Text("\(pair.1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AlbumCard: View {
    @EnvironmentObject var organizer: MediaOrganizer
    let label: SourceLabel
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: label) {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(label.color)
                        Image(systemName: label.symbol)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(label.textColor)
                    }
                    .frame(width: 48, height: 48)
                    Text(label.albumName).font(.subheadline.bold()).lineLimit(1).foregroundStyle(.primary)
                    Text("\(count) item\(count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if label.key != "other" {
                Button {
                    organizer.startLibrarySort(only: label.key)
                } label: {
                    Text("Sort Now").font(.caption.bold()).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(organizer.isSorting)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject var organizer: MediaOrganizer
    let label: SourceLabel
    @State private var selected: FeedItem?

    var items: [FeedItem] { organizer.feed.filter { $0.label.key == label.key } }

    var body: some View {
        ScrollView {
            if items.isEmpty {
                Text(label.key == "other" ? "Nothing unlabeled right now." : "No recent items in \(label.albumName) yet. Tap Sort Now on the Albums tab.")
                    .foregroundStyle(.secondary)
                    .padding(40)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 4)], spacing: 4) {
                ForEach(items) { item in
                    FeedCell(item: item).onTapGesture { selected = item }
                }
            }
            .padding(4)
        }
        .navigationTitle(label.albumName)
        .sheet(item: $selected) { item in
            ItemDetailView(item: item)
        }
    }
}
