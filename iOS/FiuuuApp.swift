import SwiftUI

@main
struct FiuuuApp: App {
    @State private var app = AppModel()
    @State private var background: BackgroundTransfers?
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .modifier(AppCover(lock: app.lock))
                .onAppear { if background == nil { background = BackgroundTransfers(queue: app.queue) } }
                .onChange(of: app.queue.activeCount) { old, new in
                    if old == 0, new > 0 { background?.transfersStarted() }
                }
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .background: background?.enter()
            case .active:
                background?.leave()
                // The list cannot be read while the device is locked.
                if app.library.loadError != nil { app.library.reload() }
            default: break
            }
        }
    }
}

enum AppTab: String { case servers, device, transfers, settings }

struct RootView: View {
    let app: AppModel
    @State private var tab = AppTab.servers

    var body: some View {
        TabView(selection: $tab) {
            ServersScreen(app: app, showTransfers: { tab = .transfers })
                .tabItem { Label(tr("Serwery", "Servers"), systemImage: "server.rack") }
                .tag(AppTab.servers)
            DownloadsScreen(app: app)
                .tabItem { Label(tr("Pobrane", "Downloads"), systemImage: "folder") }
                .tag(AppTab.device)
            TransfersScreen(queue: app.queue)
                .tabItem { Label(tr("Transfery", "Transfers"), systemImage: "arrow.up.arrow.down") }
                .tag(AppTab.transfers)
                .badge(app.queue.unfinishedCount)
            NavigationStack {
                Form { SettingsRows(app: app) }
                    .navigationTitle(tr("Ustawienia", "Settings"))
            }
            .tabItem { Label(tr("Ustawienia", "Settings"), systemImage: "gearshape") }
            .tag(AppTab.settings)
        }
        .modifier(ReplaceQuestion(queue: app.queue))
        #if DEBUG
        .onAppear { if let start = UserDefaults.standard.string(forKey: "demo-tab").flatMap(AppTab.init) { tab = start } }
        #endif
    }
}
