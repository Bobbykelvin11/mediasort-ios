import SwiftUI

@main
struct MediaSortApp: App {
    @StateObject private var organizer = MediaOrganizer.shared

    init() {
        BackgroundSorter.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(organizer)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var organizer: MediaOrganizer
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if organizer.hasAccess {
                TabView {
                    AlbumsView()
                        .tabItem { Label("Albums", systemImage: "rectangle.stack.fill") }
                    FeedView()
                        .tabItem { Label("Labeled", systemImage: "tag.fill") }
                    RulesView()
                        .tabItem { Label("Rules", systemImage: "slider.horizontal.3") }
                    ActivityView()
                        .tabItem { Label("Activity", systemImage: "clock.arrow.circlepath") }
                }
            } else {
                PermissionView()
            }
        }
        .task { await organizer.activate() }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                Task { await organizer.activate() }
            case .background:
                BackgroundSorter.schedule()
            default:
                break
            }
        }
        .alert("MediaSort", isPresented: Binding(get: { organizer.banner != nil }, set: { if !$0 { organizer.banner = nil } })) {
            Button("OK", role: .cancel) { organizer.banner = nil }
        } message: {
            Text(organizer.banner ?? "")
        }
    }
}

struct PermissionView: View {
    @EnvironmentObject var organizer: MediaOrganizer

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "rectangle.stack.badge.person.crop.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("MediaSort")
                .font(.largeTitle.bold())
            Text("Automatically files every photo and video into an album for the app it came from — WhatsApp, Snapchat, TikTok, Instagram, X, Telegram, CapCut, Screenshots, Camera and more — and labels it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 28)
            if organizer.auth == .denied || organizer.auth == .restricted {
                Text("Photos access is off. Turn on Full Access for MediaSort in Settings.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    Task { await organizer.requestAccess() }
                } label: {
                    Text("Allow Photos Access").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 40)
                Text("Choose “Allow Full Access” so MediaSort can create and fill albums.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
