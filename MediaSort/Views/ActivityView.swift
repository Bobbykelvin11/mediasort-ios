import SwiftUI
import Photos

struct ActivityView: View {
    @EnvironmentObject var organizer: MediaOrganizer

    var body: some View {
        NavigationStack {
            List {
                Section("Status") {
                    LabeledContent("Photos access", value: accessText)
                    LabeledContent("Share extension link", value: organizer.appGroupActive ? "App Group active" : "Fallback mode")
                    LabeledContent("Last auto-sort", value: organizer.lastRun.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                    if organizer.auth == .limited {
                        Text("You gave Limited access — MediaSort can only sort the photos you picked. Choose Full Access in Settings to sort everything.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }

                Section {
                    if organizer.history.isEmpty {
                        Text("Nothing sorted yet. Tap Sort Now on the Albums tab.").foregroundStyle(.secondary)
                    }
                    ForEach(organizer.history.prefix(200)) { rec in
                        HStack(spacing: 10) {
                            AssetThumb(id: rec.assetID, side: 44)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    LabelPill(label: organizer.store.label(for: rec.labelKey), compact: true)
                                    Text(rec.method.title).font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(rec.filename.isEmpty ? rec.reason : rec.filename).font(.caption).lineLimit(1)
                                Text(rec.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recently sorted")
                        Spacer()
                        if !organizer.history.isEmpty {
                            Button("Clear") { organizer.clearHistory() }.font(.caption)
                        }
                    }
                }

                Section("Setup & notes") {
                    note("1. Photos", "Allow Full Access so MediaSort can create albums like WhatsApp, TikTok and Snapchat and move items into them.")
                    note("2. Share → MediaSort", "In any app tap Share, scroll the app row to More, and turn on MediaSort. Sharing a photo/video saves it straight into the album you pick (it auto-picks the app when it can tell).")
                    note("3. Background", "Keep Background App Refresh on for MediaSort. iOS decides when background sorting runs; opening the app sorts new saves instantly.")
                    note("Honest iOS note", "iOS does not tell apps which app saved a photo. MediaSort figures it out from filenames, metadata and the albums apps create (WhatsApp, Instagram, CapCut…). Some apps strip everything, so those land in Unlabeled — tap one and choose the right label, and it moves to that album. Using Share → MediaSort is the most reliable way.")
                    note("Signing", "When you sign this IPA keep the PlugIns folder and the App Group group.com.bobbymedia.mediasort, or the Share extension disappears / runs in fallback mode.")
                }
            }
            .navigationTitle("Activity")
            .refreshable { organizer.syncFromStore() }
        }
    }

    private var accessText: String {
        switch organizer.auth {
        case .authorized: return "Full Access"
        case .limited: return "Limited"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        @unknown default: return "Unknown"
        }
    }

    private func note(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold())
            Text(body).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
