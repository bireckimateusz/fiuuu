import QuickLook
import SwiftUI

/// Files downloaded to this device. The same folder is visible in the Files app.
struct DeviceFolder: View {
    let app: AppModel
    let folder: URL
    /// Shown beside a server, where a large title would take over the screen.
    var isPane = false
    @State private var entries: [LocalEntry] = []
    @State private var previewed: URL?
    @State private var renamed: LocalEntry?
    @State private var deleted: LocalEntry?
    @State private var name = ""
    @State private var problem: String?
    @State private var plan: TransferPlan?

    private var isTop: Bool { folder == AppFolders.documents }

    var body: some View {
        List {
            ForEach(entries) { entry in
                row(entry)
                    .swipeActions {
                        Button(tr("Usuń", "Delete"), role: .destructive) { deleted = entry }
                    }
                    .contextMenu {
                        ShareLink(item: entry.url)
                        Button(tr("Zmień nazwę", "Rename"), systemImage: "pencil") {
                            name = entry.name
                            renamed = entry
                        }
                        Button(tr("Usuń", "Delete"), systemImage: "trash", role: .destructive) { deleted = entry }
                    }
                    .draggable(entry.url)
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView(tr("Brak plików", "No files"), systemImage: "arrow.down.circle", description: Text(tr("Tu trafiają pliki pobrane z serwerów. Znajdziesz je też w aplikacji Pliki.", "Files downloaded from your servers appear here. They are also in the Files app.")))
            }
        }
        .navigationTitle(isTop ? tr("Pobrane", "Downloads") : folder.lastPathComponent)
        .navigationBarTitleDisplayMode(isTop && !isPane ? .automatic : .inline)
        .navigationDestination(for: URL.self) { DeviceFolder(app: app, folder: $0, isPane: isPane) }
        .refreshable { reload() }
        .onAppear(perform: reload)
        .onChange(of: app.queue.activeCount) { reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in reload() }
        .quickLookPreview($previewed)
        .dropDestination(for: RemoteDrag.self) { drags, _ in
            download(drags)
            return true
        }
        .conflictDialog($plan, queue: app.queue)
        .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed] in
            guard let renamed else { return }
            attempt { try FileManager.default.moveItem(at: renamed.url, to: folder.appending(path: name)) }
        }
        .alert(tr("Usunąć „\(deleted?.name ?? "")” z urządzenia?", "Delete “\(deleted?.name ?? "")” from this device?"), isPresented: .present($deleted), presenting: deleted) { entry in
            Button(tr("Usuń", "Delete"), role: .destructive) { attempt { try FileManager.default.removeItem(at: entry.url) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .alert(tr("Nie udało się", "That did not work"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
    }

    @ViewBuilder private func row(_ entry: LocalEntry) -> some View {
        let detail = [entry.size?.fileSize, entry.modified?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: ", ")
        if entry.isDirectory {
            NavigationLink(value: entry.url) { FileRow(name: entry.name, symbol: "folder.fill", isFolder: true, detail: detail) }
        } else {
            Button { previewed = entry.url } label: { FileRow(name: entry.name, symbol: fileSymbol(entry.name), isFolder: false, detail: detail) }
                .buttonStyle(.plain)
        }
    }

    private func reload() {
        entries = (try? LocalEntry.list(folder)) ?? []
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
        reload()
    }

    private func download(_ drags: [RemoteDrag]) {
        Task {
            do {
                for drag in drags {
                    guard let profile = app.library.profile(drag.serverID) else { continue }
                    plan = app.queue.addOrAsk(try await app.browser(for: profile).planDownload(drag.entries, to: folder))
                }
            } catch {
                problem = explain(error)
            }
        }
    }
}
