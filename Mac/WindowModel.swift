import Observation
import SwiftUI

/// The state of one window: a folder on this Mac on the left, a server on the right.
@MainActor
@Observable
final class WindowModel {
    let app: AppModel
    var browser: RemoteBrowser?
    var remotePath = "/"
    var remoteSelection: Set<String> = []
    var localFolder: URL
    var localEntries: [LocalEntry] = []
    var localSelection: Set<URL> = []
    var localProblem: String?
    /// Transfers that wait for an answer about existing files.
    var plans: [TransferPlan] = []
    var problem: Problem?
    var isPreparing = false

    init(app: AppModel) {
        self.app = app
        localFolder = FolderAccess.shared.startFolder.standardizedFileURL
        reloadLocal()
    }

    // MARK: Server

    func open(_ profile: ServerProfile) {
        let browser = app.browser(for: profile)
        self.browser = browser
        remoteSelection = []
        Task {
            await browser.connect()
            if browser.isConnected { await go(to: browser.startFolder) }
        }
    }

    /// Called when the connection becomes ready later, for example after approving the server.
    func didConnect() {
        guard let browser, browser.isConnected, browser.listings.isEmpty else { return }
        Task { await go(to: browser.startFolder) }
    }

    func disconnect() {
        browser?.disconnect()
        browser = nil
        remotePath = "/"
        remoteSelection = []
    }

    func go(to path: String) async {
        guard let browser else { return }
        await browser.load(path)
        if browser.listings[path] != nil {
            remotePath = path
            remoteSelection = []
        } else if let problem = browser.folderProblems[path] {
            self.problem = Problem(tr("Nie można otworzyć folderu", "The folder cannot be opened"), problem)
        }
    }

    func refresh() {
        reloadLocal()
        guard let browser, browser.phase != .connecting else { return }
        if browser.listings.isEmpty {
            open(browser.profile)
        } else {
            // Connects again when the connection is gone.
            Task { await browser.load(remotePath, refresh: true) }
        }
    }

    /// Why the list on the right may be out of date.
    var remoteTrouble: String? {
        guard let browser, !browser.listings.isEmpty else { return nil }
        if case .failed(let reason) = browser.phase { return reason }
        return browser.folderProblems[remotePath]
    }

    var remoteEntries: [RemoteEntry] { browser?.listings[remotePath] ?? [] }
    var selectedRemote: [RemoteEntry] { remoteEntries.filter { remoteSelection.contains($0.path) } }

    // MARK: This Mac

    func reloadLocal() {
        do {
            localEntries = try LocalEntry.list(localFolder)
            localProblem = nil
        } catch {
            localEntries = []
            localProblem = error.localizedDescription
        }
        localSelection = localSelection.filter { url in localEntries.contains { $0.url == url } }
    }

    func goLocal(to folder: URL) {
        localFolder = folder.resolvingSymlinksInPath().standardizedFileURL
        localSelection = []
        reloadLocal()
    }

    // MARK: Transfers

    var canUpload: Bool { browser?.isConnected == true && !localSelection.isEmpty }
    var canDownload: Bool { browser?.isConnected == true && !remoteSelection.isEmpty }

    func uploadSelection() { _ = upload(Array(localSelection)) }
    func downloadSelection() { download(selectedRemote) }

    /// Returns false when nothing will be sent, so that a drop flies back.
    @discardableResult
    func upload(_ urls: [URL], to folder: String? = nil) -> Bool {
        guard !urls.isEmpty else { return false }
        guard let browser, browser.isConnected else {
            problem = Problem(tr("Nie wysłano", "Not uploaded"), tr("Najpierw połącz się z serwerem.", "Connect to a server first."))
            return false
        }
        let target = folder ?? remotePath
        prepare(tr("Nie wysłano", "Not uploaded")) {
            let plan = try await browser.planUpload(urls, to: target)
            await browser.load(target, refresh: true)
            return plan
        }
        return true
    }

    func download(_ entries: [RemoteEntry], to folder: URL? = nil) {
        guard let browser, !entries.isEmpty else { return }
        let target = folder ?? localFolder
        prepare(tr("Nie pobrano", "Not downloaded")) { try await browser.planDownload(entries, to: target) }
    }

    private func prepare(_ failure: String, _ make: @escaping () async throws -> TransferPlan) {
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do {
                app.queue.addOrAsk(try await make(), &plans)
                reloadLocal()
            } catch {
                problem = Problem(failure, error)
            }
        }
    }
}

/// The open file windows, so that the server manager can use the one in front.
@MainActor
enum FileWindows {
    private static let known = NSMapTable<NSWindow, WindowModel>.weakToWeakObjects()

    static func add(_ window: NSWindow, _ model: WindowModel) { known.setObject(model, forKey: window) }

    /// Opens a server in the front window. Returns false when there is none.
    static func open(_ profile: ServerProfile) -> Bool {
        let windows = NSApp.orderedWindows + NSApp.windows.filter(\.isMiniaturized)
        guard let window = windows.first(where: { ($0.isVisible || $0.isMiniaturized) && known.object(forKey: $0) != nil }),
              let model = known.object(forKey: window) else { return false }
        window.makeKeyAndOrderFront(nil)
        model.open(profile)
        return true
    }
}

/// Tells which system window a view ended up in.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    final class Probe: NSView {
        var found: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            if let window { found?(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = found
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {}
}

/// Folders the user let the app use. The sandbox forgets them at quit, so bookmarks keep them.
@MainActor
@Observable
final class FolderAccess {
    static let shared = FolderAccess()
    private(set) var folders: [URL] = []
    private let key = "folderBookmarks"

    private init() {
        let saved = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        for bookmark in saved {
            var isStale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale), url.startAccessingSecurityScopedResource() {
                folders.append(url)
            }
        }
    }

    /// In the sandbox the usual path is a link, and links cannot be listed.
    private var downloads: URL { URL.downloadsDirectory.resolvingSymlinksInPath() }

    /// The last folder the user added, or Downloads, which needs no permission.
    var startFolder: URL {
        #if DEBUG
        if let demo = UserDefaults.standard.string(forKey: "demo-folder") { return URL(filePath: demo) }
        #endif
        return folders.last ?? downloads
    }

    /// What the tree on the left starts from.
    var roots: [URL] {
        let all = folders + [folders.isEmpty ? startFolder : downloads]
        return all.filter { url in !all.contains { $0 != url && url.path.hasPrefix($0.path + "/") } }
    }

    /// Lets the user add a folder, suggesting the home folder, which covers the whole tree.
    func ask() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = getpwuid(getuid()).map { URL(filePath: String(cString: $0.pointee.pw_dir)) }
        panel.prompt = tr("Dodaj folder", "Add Folder")
        panel.message = tr("Wybierz folder, który ma być widoczny w Fiuuu. Folder domowy pokaże wszystkie Twoje pliki.", "Choose a folder to show in Fiuuu. Your home folder shows all your files.")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        if let bookmark = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set((UserDefaults.standard.array(forKey: key) as? [Data] ?? []) + [bookmark], forKey: key)
        }
        folders.append(url)
        return url
    }
}
