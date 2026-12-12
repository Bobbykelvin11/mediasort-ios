import SwiftUI

struct FeedView: View {
    @EnvironmentObject var organizer: MediaOrganizer
    @State private var filter: String?
    @State private var search = ""
    @State private var selected: FeedItem?

    var presentLabels: [SourceLabel] {
        var seen = Set<String>()
        var out: [SourceLabel] = []
        for i in organizer.feed where !seen.contains(i.label.key) {
            seen.insert(i.label.key); out.append(i.label)
        }
        return out.sorted { $0.name < $1.name }
    }

    var items: [FeedItem] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return organizer.feed.filter { item in
            (filter == nil || item.label.key == filter) &&
            (q.isEmpty || item.label.name.lowercased().contains(q) || item.filename.lowercased().contains(q) || item.reason.lowercased().contains(q))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button { filter = nil } label: {
                            Text("All \(organizer.feed.count)")
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(filter == nil ? Color.accentColor : Color(.tertiarySystemFill)))
                                .foregroundStyle(filter == nil ? Color.white : Color.primary)
                        }
                        ForEach(presentLabels) { l in
                            Button { filter = (filter == l.key ? nil : l.key) } label: {
                                LabelPill(label: l)
                                    .opacity(filter == nil || filter == l.key ? 1 : 0.45)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .buttonStyle(.plain)
                if organizer.feedLoading && organizer.feed.isEmpty {
                    ProgressView("Labeling your recent photos…").padding(40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 4)], spacing: 4) {
                    ForEach(items) { item in
                        FeedCell(item: item).onTapGesture { selected = item }
                    }
                }
                .padding(4)
            }
            .navigationTitle("Labeled")
            .searchable(text: $search, prompt: "Search app, filename…")
            .refreshable { await organizer.loadFeed() }
            .sheet(item: $selected) { item in
                ItemDetailView(item: item)
            }
        }
    }
}

struct ItemDetailView: View {
    @EnvironmentObject var organizer: MediaOrganizer
    @Environment(\.dismiss) private var dismiss
    let item: FeedItem
    @State private var working = false

    var current: FeedItem { organizer.feed.first(where: { $0.id == item.id }) ?? item }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AssetThumb(id: item.id, side: 600)
                        .frame(maxWidth: .infinity)
                        .frame(height: 340)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(alignment: .bottomTrailing) { LabelPill(label: current.label).padding(10) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Source: \(current.label.name)").font(.headline)
                        Text(current.reason).font(.footnote).foregroundStyle(.secondary)
                        if !current.filename.isEmpty {
                            Text(current.filename).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        if let d = current.date {
                            Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !item.isVideo {
                        Button {
                            working = true
                            Task { await organizer.exportWithBadge(current); working = false }
                        } label: {
                            Label("Save copy with label badge", systemImage: "seal.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(working)
                    }
                    Text("Wrong app? Tap the right label — MediaSort moves it to that album:")
                        .font(.subheadline.bold())
                    LabelPicker(labels: organizer.allLabels, current: current.label) { label in
                        working = true
                        Task {
                            await organizer.relabel(current, to: label)
                            working = false
                        }
                    }
                    .disabled(working)
                }
                .padding()
            }
            .navigationTitle("Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
