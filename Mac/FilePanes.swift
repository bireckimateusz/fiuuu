import SwiftUI

/// The path field above a file list. Return goes there; the arrow goes up.
private struct PathBar: View {
    let title: String
    let path: String
    let isEnabled: Bool
    let go: (String) -> Void
    let up: () -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(title).fixedSize().accessibilityHidden(true)
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .onSubmit { go(text) }
                .accessibilityLabel(title)
            Button(tr("Folder wyżej", "Enclosing folder"), systemImage: "arrow.up", action: up)
                .labelStyle(.iconOnly)
                .disabled(path == "/")
                .help(tr("Przejdź do folderu wyżej", "Go to the enclosing folder"))
        }
        .disabled(!isEnabled)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .onAppear { text = path }
        .onChange(of: path) { text = path }
    }
}

/// `3 foldery, 12 plików. Razem: 45 MB`
private func summary(files: Int, folders: Int, size: UInt64) -> String {
    var parts: [String] = []
    if folders > 0 { parts.append(count(folders, ("folder", "foldery", "folderów"), ("folder", "folders"))) }
    if files > 0 || folders == 0 { parts.append(fileCount(files)) }
    let text = parts.joined(separator: ", ")
    return files == 0 ? text : tr("\(text). Razem: \(size.fileSize)", "\(text). Total: \(size.fileSize)")
}

private struct PaneFooter: View {
    let text: String

    var body: some View {
        Divider()
        Text(text)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 24)
    }
}

/// Keeps the current folder in view.
private struct TreeScroll<ID: Hashable, Content: View>: View {
    let current: ID
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { reader in
            ScrollView { content }
                .onChange(of: current) {
                    // The rows above it open in the same update, so wait for them.
                    Task { reader.scrollTo(current, anchor: .center) }
                }
        }
    }
}

/// One folder in a tree. Children are read when it opens.
private struct TreeRow<Key: Hashable>: View {
    let key: Key
    let name: String
    let depth: Int
    let isOpen: Bool
    let isCurrent: Bool
    let toggle: () -> Void
    let select: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 16, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isOpen ? tr("Zwiń", "Collapse") : tr("Rozwiń", "Expand"))
            Label { Text(name).lineLimit(1) } icon: { Image(systemName: isOpen ? "folder" : "folder.fill").foregroundStyle(.tint) }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
        .frame(height: 22)
        .background(isCurrent ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        .onTapGesture(perform: select)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }
}

// MARK: - This Mac

struct LocalPane: View {
    @Bindable var window: WindowModel
    @State private var order = [KeyPathComparator(\LocalEntry.name, comparator: .localizedStandard)]
    @State private var isNaming = false
    @State private var renamed: LocalEntry?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            PathBar(title: tr("Ten Mac:", "This Mac:"), path: window.localFolder.path, isEnabled: true) { path in
                window.goLocal(to: URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory))
            } up: {
                window.goLocal(to: window.localFolder.deletingLastPathComponent())
            }
            Divider()
            VSplitView {
                LocalTree(window: window).frame(minHeight: 60, idealHeight: 130, maxHeight: 320)
                table.frame(minHeight: 120).layoutPriority(1)
            }
            let files = window.localEntries.filter { !$0.isDirectory }
            PaneFooter(text: summary(files: files.count, folders: window.localEntries.count - files.count, size: files.compactMap(\.size).total))
        }
        .nameDialog(tr("Nowy folder", "New Folder"), isPresented: $isNaming, name: $name, action: tr("Utwórz", "Create")) {
            attempt { try FileManager.default.createDirectory(at: window.localFolder.appending(path: name), withIntermediateDirectories: false) }
        }
        .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed] in
            guard let renamed else { return }
            attempt { try FileManager.default.moveItem(at: renamed.url, to: renamed.url.deletingLastPathComponent().appending(path: name)) }
        }
    }

    private var sorted: [LocalEntry] {
        let entries = window.localEntries.sorted(using: order)
        return entries.filter(\.isDirectory) + entries.filter { !$0.isDirectory }
    }

    private var table: some View {
        Table(of: LocalEntry.self, selection: $window.localSelection, sortOrder: $order) {
            TableColumn(tr("Nazwa", "Name"), value: \.name, comparator: .localizedStandard) { entry in
                Label { Text(entry.name.shown) } icon: { Image(systemName: entry.isDirectory ? "folder.fill" : fileSymbol(entry.name)).foregroundStyle(entry.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)) }
            }
            .width(min: 140, ideal: 240)
            TableColumn(tr("Rozmiar", "Size"), value: \.size.orZero) { Text($0.size?.fileSize ?? "").monospacedDigit() }
                .width(min: 60, ideal: 80)
            TableColumn(tr("Zmieniono", "Modified"), value: \.modified.orDistantPast) { entry in
                if let date = entry.modified { Text(date, format: .dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute()).monospacedDigit() }
            }
            .width(min: 100, ideal: 140)
        } rows: {
            ForEach(sorted) { entry in
                TableRow(entry).itemProvider { NSItemProvider(object: entry.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            menu(for: urls)
        } primaryAction: { urls in
            // Like FileZilla: a double click opens a folder and sends a file.
            if urls.count == 1, let entry = window.localEntries.first(where: { urls.contains($0.url) }), entry.isDirectory {
                window.goLocal(to: entry.url)
            } else {
                window.upload(Array(urls))
            }
        }
        .dropDestination(for: RemoteDrag.self) { drags, _ in
            // The other window's server is not this one's.
            guard let server = window.browser?.profile.id, drags.allSatisfy({ $0.serverID == server }) else { return false }
            window.download(drags.flatMap(\.entries))
            return true
        }
        .overlay {
            if let problem = window.localProblem {
                ContentUnavailableView {
                    Label(tr("Brak dostępu do folderu", "No access to this folder"), systemImage: "folder.badge.questionmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button(tr("Dodaj folder…", "Add Folder…"), action: addFolder)
                }
            }
        }
    }

    @ViewBuilder private func menu(for urls: Set<URL>) -> some View {
        if !urls.isEmpty {
            Button(tr("Wyślij", "Upload")) { window.upload(Array(urls)) }
                .disabled(window.browser?.isConnected != true)
            Button(tr("Pokaż w Finderze", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
            if urls.count == 1, let entry = window.localEntries.first(where: { urls.contains($0.url) }) {
                Button(tr("Zmień nazwę…", "Rename…")) {
                    name = entry.name
                    renamed = entry
                }
            }
            Button(tr("Przenieś do Kosza", "Move to Trash")) {
                attempt { for url in urls { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } }
            }
            Divider()
        }
        Button(tr("Nowy folder…", "New Folder…")) {
            name = ""
            isNaming = true
        }
        Button(tr("Odśwież", "Refresh")) { window.reloadLocal() }
        Divider()
        Button(tr("Dodaj folder z tego Maca…", "Add Folder From This Mac…"), action: addFolder)
    }

    private func addFolder() {
        if let url = FolderAccess.shared.ask() { window.goLocal(to: url) }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { window.problem = error.localizedDescription }
        window.reloadLocal()
    }
}

private extension Optional where Wrapped == UInt64 {
    var orZero: UInt64 { self ?? 0 }
}

private extension Optional where Wrapped == Date {
    var orDistantPast: Date { self ?? .distantPast }
}

private struct LocalTree: View {
    let window: WindowModel
    @State private var open: Set<URL> = []

    private struct Row: Identifiable {
        let url: URL
        let name: String
        let depth: Int
        var id: URL { url }
    }

    var body: some View {
        TreeScroll(current: window.localFolder) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    TreeRow(key: row.url, name: row.name, depth: row.depth, isOpen: open.contains(row.url), isCurrent: row.url.path == window.localFolder.path) {
                        open.formSymmetricDifference([row.url])
                    } select: {
                        window.goLocal(to: row.url)
                    }
                }
                Button(tr("Dodaj folder…", "Add Folder…"), systemImage: "plus") {
                    if let url = FolderAccess.shared.ask() { window.goLocal(to: url) }
                }
                .buttonStyle(.link)
                .padding(.leading, 6)
                .padding(.top, 4)
            }
            .padding(6)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear(perform: revealCurrent)
        .onChange(of: window.localFolder, revealCurrent)
    }

    private var rows: [Row] {
        var result: [Row] = []
        func add(_ url: URL, _ depth: Int) {
            result.append(Row(url: url, name: FileManager.default.displayName(atPath: url.path), depth: depth))
            guard open.contains(url), depth < 40 else { return }
            for child in (try? LocalEntry.list(url)) ?? [] where child.isDirectory && !child.name.hasPrefix(".") { add(child.url, depth + 1) }
        }
        for root in FolderAccess.shared.roots { add(root.standardizedFileURL, 0) }
        return result
    }

    private func revealCurrent() {
        for root in FolderAccess.shared.roots.map(\.standardizedFileURL) where window.localFolder.path.hasPrefix(root.path) {
            var url = window.localFolder.standardizedFileURL
            while url.path.count > root.path.count {
                url = url.deletingLastPathComponent().standardizedFileURL
                open.insert(url)
            }
        }
    }
}

// MARK: - The server

struct RemotePane: View {
    @Bindable var window: WindowModel
    @State private var order = [KeyPathComparator(\RemoteEntry.name, comparator: .localizedStandard)]
    @State private var isNaming = false
    @State private var renamed: RemoteEntry?
    @State private var name = ""
    @State private var deleted: [RemoteEntry] = []
    @State private var permissions: RemoteEntry?
    @State private var edited: RemoteEntry?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            PathBar(title: tr("Serwer:", "Server:"), path: window.remotePath, isEnabled: window.browser?.isConnected == true) { path in
                Task { await window.go(to: path.hasPrefix("/") ? path : "/\(path)") }
            } up: {
                Task { await window.go(to: remoteParent(path: window.remotePath)) }
            }
            Divider()
            if let browser = window.browser, browser.isConnected || !browser.listings.isEmpty {
                VSplitView {
                    RemoteTree(window: window, browser: browser).frame(minHeight: 60, idealHeight: 130, maxHeight: 320)
                    table(browser).frame(minHeight: 120).layoutPriority(1)
                }
            } else {
                placeholder
            }
            let files = window.remoteEntries.filter { !$0.isDirectory }
            PaneFooter(text: window.browser?.isConnected == true ? summary(files: files.count, folders: window.remoteEntries.count - files.count, size: files.compactMap(\.size).total) : tr("Brak połączenia", "Not connected"))
        }
        .nameDialog(tr("Nowy folder", "New Folder"), isPresented: $isNaming, name: $name, action: tr("Utwórz", "Create")) { [name] in
            change { await $0.createFolder(name, in: window.remotePath) }
        }
        .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed, name] in
            if let renamed { change { await $0.rename(renamed, to: name) } }
        }
        .alert(
            deleted.count == 1 ? tr("Usunąć „\(deleted[0].name.shown)” z serwera?", "Delete “\(deleted[0].name.shown)” from the server?") : tr("Usunąć z serwera \(itemCount(deleted.count))?", "Delete \(itemCount(deleted.count)) from the server?"),
            isPresented: Binding(get: { !deleted.isEmpty }, set: { if !$0 { deleted = [] } })
        ) {
            Button(tr("Usuń", "Delete"), role: .destructive) { [deleted] in change { await $0.delete(deleted) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Na serwerze nie ma kosza, więc tego nie da się cofnąć. Foldery znikną razem z zawartością.", "The server has no trash, so this cannot be undone. Folders are deleted with everything in them."))
        }
        .sheet(item: $permissions) { entry in
            PermissionsEditor(entry: entry) { mode in change { await $0.setPermissions(mode, for: entry) } }
        }
        .sheet(item: $edited) { entry in
            if let browser = window.browser { RemoteTextEditor(browser: browser, entry: entry) }
        }
        .onChange(of: window.browser.map { window.app.queue.changes(in: window.remotePath, on: $0.profile.id) }) {
            if let browser = window.browser, browser.isConnected { Task { await browser.load(window.remotePath, refresh: true) } }
        }
    }

    @ViewBuilder private var placeholder: some View {
        Group {
            switch window.browser?.phase {
            case .connecting:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(tr("Łączenie…", "Connecting…")).foregroundStyle(.secondary)
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label(tr("Nie połączono", "Not connected"), systemImage: "bolt.horizontal.circle")
                } description: {
                    Text(message)
                } actions: {
                    Button(tr("Połącz ponownie", "Connect Again")) { if let browser = window.browser { window.open(browser.profile) } }
                    if let browser = window.browser, !window.app.library.isTemporary(browser.profile) {
                        Button(tr("Dane serwera…", "Server Details…")) { openWindow(id: "sites") }
                    }
                }
            default:
                ContentUnavailableView {
                    Label(tr("Brak połączenia z serwerem", "Not connected to a server"), systemImage: "server.rack")
                } description: {
                    Text(tr("Wpisz adres na pasku u góry albo wybierz zapisany serwer.", "Enter an address in the bar above or choose a saved server."))
                } actions: {
                    Button(tr("Menedżer serwerów…", "Site Manager…")) { openWindow(id: "sites") }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var sorted: [RemoteEntry] {
        let entries = window.remoteEntries.sorted(using: order)
        return entries.filter(\.isDirectory) + entries.filter { !$0.isDirectory }
    }

    private func table(_ browser: RemoteBrowser) -> some View {
        Table(of: RemoteEntry.self, selection: $window.remoteSelection, sortOrder: $order) {
            TableColumn(tr("Nazwa", "Name"), value: \.name, comparator: .localizedStandard) { entry in
                Label { Text(entry.name.shown) } icon: { Image(systemName: entry.symbol).foregroundStyle(entry.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)) }
            }
            .width(min: 140, ideal: 220)
            TableColumn(tr("Rozmiar", "Size"), value: \.size.orZero) { Text($0.size?.fileSize ?? "").monospacedDigit() }
                .width(min: 60, ideal: 80)
            TableColumn(tr("Zmieniono", "Modified"), value: \.modified.orDistantPast) { entry in
                if let date = entry.modified { Text(date, format: .dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute()).monospacedDigit() }
            }
            .width(min: 100, ideal: 130)
            TableColumn(tr("Uprawnienia", "Permissions"), value: \.permissionText) { Text($0.permissionText).monospaced() }
                .width(min: 70, ideal: 90)
        } rows: {
            ForEach(sorted) { entry in
                TableRow(entry).draggable(RemoteDrag(window.remoteSelection.contains(entry.path) ? window.selectedRemote : [entry], from: browser.profile))
            }
        }
        .contextMenu(forSelectionType: String.self) { paths in
            menu(for: window.remoteEntries.filter { paths.contains($0.path) })
        } primaryAction: { paths in
            let entries = window.remoteEntries.filter { paths.contains($0.path) }
            if entries.count == 1, entries[0].isDirectory {
                Task { await window.go(to: entries[0].path) }
            } else {
                window.download(entries)
            }
        }
        .onDeleteCommand { deleted = window.selectedRemote }
        .dropDestination(for: URL.self) { urls, _ in
            window.upload(urls.filter(\.isFileURL))
            return true
        }
        .overlay {
            if browser.loading.contains(window.remotePath), window.remoteEntries.isEmpty { ProgressView() }
        }
    }

    @ViewBuilder private func menu(for entries: [RemoteEntry]) -> some View {
        if !entries.isEmpty {
            Button(tr("Pobierz", "Download")) { window.download(entries) }
            if entries.count == 1, let entry = entries.first {
                if !entry.isDirectory { Button(tr("Edytuj…", "Edit…")) { edited = entry } }
                Button(tr("Zmień nazwę…", "Rename…")) {
                    name = entry.name
                    renamed = entry
                }
                Button(tr("Uprawnienia…", "Permissions…")) { permissions = entry }
                Button(tr("Kopiuj ścieżkę", "Copy Path")) { copyText(entry.path) }
            }
            Divider()
            Button(tr("Usuń…", "Delete…"), role: .destructive) { deleted = entries }
            Divider()
        }
        Button(tr("Nowy folder…", "New Folder…")) {
            name = ""
            isNaming = true
        }
        Button(tr("Odśwież", "Refresh")) { window.refresh() }
    }

    private func change(_ work: @escaping (RemoteBrowser) async -> Void) {
        guard let browser = window.browser else { return }
        Task { await work(browser) }
    }
}

private struct RemoteTree: View {
    let window: WindowModel
    let browser: RemoteBrowser
    @State private var open: Set<String> = ["/"]

    private struct Row: Identifiable {
        let path: String
        let depth: Int
        var id: String { path }
        var name: String { path == "/" ? "/" : (path as NSString).lastPathComponent }
    }

    var body: some View {
        TreeScroll(current: window.remotePath) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    TreeRow(key: row.path, name: row.name, depth: row.depth, isOpen: open.contains(row.path), isCurrent: row.path == window.remotePath) {
                        if open.remove(row.path) == nil {
                            open.insert(row.path)
                            Task { await browser.load(row.path) }
                        }
                    } select: {
                        Task { await window.go(to: row.path) }
                    }
                }
            }
            .padding(6)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear(perform: revealCurrent)
        .onChange(of: window.remotePath, revealCurrent)
    }

    /// Known folders below each open one. Parents that were never listed show just the way down.
    private var rows: [Row] {
        var result: [Row] = []
        func add(_ path: String, _ depth: Int) {
            result.append(Row(path: path, depth: depth))
            guard open.contains(path), depth < 64 else { return }
            var children = Set((browser.listings[path] ?? []).filter(\.isDirectory).map(\.path))
            let prefix = path == "/" ? "/" : path + "/"
            if window.remotePath.hasPrefix(prefix), let next = window.remotePath.dropFirst(prefix.count).split(separator: "/").first {
                children.insert(prefix + next)
            }
            for child in children.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) { add(child, depth + 1) }
        }
        add("/", 0)
        return result
    }

    private func revealCurrent() {
        var path = window.remotePath
        while path != "/" {
            path = remoteParent(path: path)
            open.insert(path)
        }
    }
}
