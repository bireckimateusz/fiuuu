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
            Button(tr("Folder wyżej", "Enclosing Folder"), systemImage: "arrow.up", action: up)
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

/// `3 foldery, 12 plików. Razem: 45 MB`, or the same about the selection.
private func summary(_ all: [(isDirectory: Bool, size: UInt64?)], selected: [(isDirectory: Bool, size: UInt64?)]) -> String {
    let counted = selected.isEmpty ? all : selected
    let folders = counted.filter(\.isDirectory).count, files = counted.count - folders
    let size = counted.filter { !$0.isDirectory }.compactMap(\.size).total
    var parts: [String] = []
    if folders > 0 { parts.append(count(folders, ("folder", "foldery", "folderów"), ("folder", "folders"))) }
    if files > 0 || folders == 0 { parts.append(fileCount(files)) }
    let text = (selected.isEmpty ? "" : tr("Zaznaczono: ", "Selected: ")) + parts.joined(separator: ", ")
    return files == 0 ? text : tr("\(text). Razem: \(size.fileSize)", "\(text). Total: \(size.fileSize)")
}

private struct PaneFooter: View {
    let text: String

    var body: some View {
        Divider()
        Text(text)
            .font(.callout.monospacedDigit())
            .foregroundStyle(Color.quiet)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 24)
    }
}

/// One line above a list that may be out of date.
private struct TroubleBar: View {
    let text: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.alarm).accessibilityHidden(true)
            Text(text).lineLimit(2).help(text)
            Spacer(minLength: 8)
            Button(action, action: perform).controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.alarm.opacity(0.1))
        Divider()
    }
}

/// Long names lose their middle, because the number of a photo is at the end.
private struct NameCell: View {
    let name: String
    let symbol: String
    let isDirectory: Bool

    var body: some View {
        Label {
            Text(name.shown).lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: symbol).foregroundStyle(isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .help(name.shown)
    }
}

/// What the menu bar can do with the pane that has the keyboard.
struct PaneActions {
    var newFolder: () -> Void
    var rename: (() -> Void)?
    var edit: (() -> Void)?
    var permissions: (() -> Void)?
    var delete: (() -> Void)?
}

private struct TreeItem<Key: Hashable>: Identifiable {
    let id: Key
    let name: String
    let depth: Int
}

/// The folder tree above a list. Arrow keys move through it, and files can be dropped on any folder.
private struct FolderTree<Key: Hashable, Dropped: Transferable, Footer: View>: View {
    let items: [TreeItem<Key>]
    let current: Key
    let open: Set<Key>
    let toggle: (Key) -> Void
    let select: (Key) -> Void
    let drop: ([Dropped], Key) -> Bool
    @ViewBuilder let footer: Footer
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        TreeRow(name: item.name, depth: item.depth, isOpen: open.contains(item.id), isCurrent: item.id == current, hasKeyboard: isFocused) {
                            toggle(item.id)
                        } select: {
                            isFocused = true
                            select(item.id)
                        } drop: {
                            drop($0, item.id)
                        }
                    }
                    footer
                }
                .padding(6)
            }
            .onChange(of: current) {
                // The rows above it open in the same update, so wait for them.
                Task { reader.scrollTo(current) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onMoveCommand(perform: move)
    }

    private func move(_ direction: MoveCommandDirection) {
        guard let index = items.firstIndex(where: { $0.id == current }) else { return }
        switch direction {
        case .up where index > 0: select(items[index - 1].id)
        case .down where index + 1 < items.count: select(items[index + 1].id)
        case .right where !open.contains(current), .left where open.contains(current): toggle(current)
        case .left:
            if let parent = items[..<index].last(where: { $0.depth < items[index].depth }) { select(parent.id) }
        default: break
        }
    }
}

private struct TreeRow<Dropped: Transferable>: View {
    let name: String
    let depth: Int
    let isOpen: Bool
    let isCurrent: Bool
    let hasKeyboard: Bool
    let toggle: () -> Void
    let select: () -> Void
    let drop: ([Dropped]) -> Bool
    @State private var isTargeted = false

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
            Label { Text(name.shown).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: isOpen ? "folder" : "folder.fill").foregroundStyle(.tint) }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
        .frame(height: 22)
        .background(background, in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        .onTapGesture(perform: select)
        .dropDestination(for: Dropped.self) { dropped, _ in drop(dropped) } isTargeted: { isTargeted = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name.shown)
        .accessibilityValue(isOpen ? tr("rozwinięty", "expanded") : tr("zwinięty", "collapsed"))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .accessibilityAction(named: isOpen ? tr("Zwiń", "Collapse") : tr("Rozwiń", "Expand"), toggle)
    }

    private var background: AnyShapeStyle {
        if isTargeted { return AnyShapeStyle(.tint.opacity(0.3)) }
        guard isCurrent else { return AnyShapeStyle(.clear) }
        return hasKeyboard ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(Color.primary.opacity(0.08))
    }
}

/// Takes files dropped on an empty folder. A table takes a drop only through its rows, and here it has none.
private struct EmptyDropArea<Dropped: Transferable, Menu: View>: View {
    let drop: ([Dropped]) -> Bool
    @ViewBuilder let menu: Menu

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .dropDestination(for: Dropped.self) { dropped, _ in drop(dropped) }
            .contextMenu { menu }
            .accessibilityHidden(true)
    }
}

// MARK: - This Mac

struct LocalPane: View {
    @Bindable var window: WindowModel
    @State private var order = [KeyPathComparator(\LocalEntry.name, comparator: .localizedStandard)]
    @State private var isNaming = false
    @State private var renamed: LocalEntry?
    @State private var name = ""
    @State private var trashed: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            PathBar(title: tr("Ten Mac:", "This Mac:"), path: window.localFolder.path, isEnabled: true) { path in
                window.goLocal(to: URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory))
            } up: {
                window.goLocal(to: window.localFolder.deletingLastPathComponent())
            }
            Divider()
            VSplitView {
                LocalTree(window: window) { receive($0, in: $1) }
                    .frame(minHeight: 60, idealHeight: 130, maxHeight: 320)
                table.frame(minHeight: 120).layoutPriority(1)
            }
            PaneFooter(text: summary(window.localEntries.map { ($0.isDirectory, $0.size) }, selected: selected.map { ($0.isDirectory, $0.size) }))
        }
        .focusedValue(\.paneActions, PaneActions(
            newFolder: askForFolder,
            rename: selected.count == 1 ? { rename(selected[0]) } : nil,
            delete: selected.isEmpty ? nil : { trashed = selected.map(\.url) }
        ))
        .alert(
            trashed.count == 1 ? tr("Przenieść „\(trashed[0].lastPathComponent.shown)” do Kosza?", "Move “\(trashed[0].lastPathComponent.shown)” to the Trash?") : tr("Przenieść do Kosza \(itemCount(trashed.count))?", "Move \(itemCount(trashed.count)) to the Trash?"),
            isPresented: Binding(get: { !trashed.isEmpty }, set: { if !$0 { trashed = [] } })
        ) {
            Button(tr("Przenieś do Kosza", "Move to Trash")) { [trashed] in
                attempt { for url in trashed { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } }
            }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .nameDialog(tr("Nowy folder", "New Folder"), isPresented: $isNaming, name: $name, action: tr("Utwórz", "Create")) {
            attempt { try FileManager.default.createDirectory(at: window.localFolder.appending(path: name), withIntermediateDirectories: false) }
        }
        .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed] in
            guard let renamed else { return }
            attempt { try FileManager.default.moveItem(at: renamed.url, to: renamed.url.deletingLastPathComponent().appending(path: name)) }
        }
    }

    private var selected: [LocalEntry] { window.localEntries.filter { window.localSelection.contains($0.url) } }

    private func askForFolder() {
        name = ""
        isNaming = true
    }

    private func rename(_ entry: LocalEntry) {
        name = entry.name
        renamed = entry
    }

    private func receive(_ drags: [RemoteDrag], in folder: URL? = nil) -> Bool {
        // The other window's server is not this one's.
        guard let server = window.browser?.profile.id, drags.allSatisfy({ $0.serverID == server }) else { return false }
        // Every dragged row carries the whole selection.
        var seen: Set<String> = []
        window.download(drags.flatMap(\.entries).filter { seen.insert($0.path).inserted }, to: folder)
        return true
    }

    private var sorted: [LocalEntry] {
        let entries = window.localEntries.sorted(using: order)
        return entries.filter(\.isDirectory) + entries.filter { !$0.isDirectory }
    }

    private var table: some View {
        Table(of: LocalEntry.self, selection: $window.localSelection, sortOrder: $order) {
            TableColumn(tr("Nazwa", "Name"), value: \.name, comparator: .localizedStandard) { entry in
                NameCell(name: entry.name, symbol: entry.isDirectory ? "folder.fill" : fileSymbol(entry.name), isDirectory: entry.isDirectory)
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
                if entry.isDirectory {
                    TableRow(entry)
                        .itemProvider { NSItemProvider(object: entry.url as NSURL) }
                        .dropDestination(for: RemoteDrag.self) { _ = receive($0, in: entry.url) }
                } else {
                    TableRow(entry).itemProvider { NSItemProvider(object: entry.url as NSURL) }
                }
            }
            .dropDestination(for: RemoteDrag.self) { _ = receive($1) }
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
        .onDeleteCommand { trashed = selected.map(\.url) }
        .overlay {
            if window.localEntries.isEmpty, window.localProblem == nil {
                EmptyDropArea { receive($0) } menu: { menu(for: []) }
            }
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
            Button(tr("Pokaż w Finderze", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
            if urls.count == 1, let entry = window.localEntries.first(where: { urls.contains($0.url) }) {
                Button(tr("Zmień nazwę…", "Rename…")) { rename(entry) }
            }
            Button(tr("Przenieś do Kosza…", "Move to Trash…")) { trashed = Array(urls) }
            Divider()
        }
        Button(tr("Nowy folder…", "New Folder…"), action: askForFolder)
        Button(tr("Odśwież", "Refresh")) { window.reloadLocal() }
        Divider()
        Button(tr("Dodaj folder z tego Maca…", "Add Folder From This Mac…"), action: addFolder)
    }

    private func addFolder() {
        if let url = FolderAccess.shared.ask() { window.goLocal(to: url) }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { window.problem = Problem(tr("Nie zmieniono plików na tym Macu", "The files on this Mac were not changed"), error.localizedDescription) }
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
    let receive: ([RemoteDrag], URL) -> Bool
    @State private var open: Set<URL> = []

    var body: some View {
        FolderTree(items: items, current: window.localFolder, open: open) {
            open.formSymmetricDifference([$0])
        } select: {
            window.goLocal(to: $0)
        } drop: { (drags: [RemoteDrag], folder) in
            receive(drags, folder)
        } footer: {
            Button(tr("Dodaj folder…", "Add Folder…"), systemImage: "plus") {
                if let url = FolderAccess.shared.ask() { window.goLocal(to: url) }
            }
            .buttonStyle(.link)
            .padding(.leading, 6)
            .padding(.top, 4)
        }
        .onAppear(perform: revealCurrent)
        .onChange(of: window.localFolder, revealCurrent)
    }

    private var items: [TreeItem<URL>] {
        var result: [TreeItem<URL>] = []
        func add(_ url: URL, _ depth: Int) {
            result.append(TreeItem(id: url, name: FileManager.default.displayName(atPath: url.path), depth: depth))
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
            if let trouble = window.remoteTrouble {
                TroubleBar(text: trouble, action: window.browser?.isConnected == true ? tr("Spróbuj ponownie", "Try Again") : tr("Połącz ponownie", "Connect Again")) { window.refresh() }
            }
            if let browser = window.browser, browser.isConnected || !browser.listings.isEmpty {
                VSplitView {
                    RemoteTree(window: window, browser: browser).frame(minHeight: 60, idealHeight: 130, maxHeight: 320)
                    table(browser).frame(minHeight: 120).layoutPriority(1)
                }
            } else {
                placeholder
            }
            PaneFooter(text: footer)
        }
        .focusedValue(\.paneActions, window.browser?.isConnected == true ? actions(for: window.selectedRemote) : nil)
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

    private var footer: String {
        switch window.browser?.phase {
        case .ready: summary(window.remoteEntries.map { ($0.isDirectory, $0.size) }, selected: window.selectedRemote.map { ($0.isDirectory, $0.size) })
        case .connecting: tr("Łączenie…", "Connecting…")
        default: tr("Brak połączenia", "Not connected")
        }
    }

    private func actions(for entries: [RemoteEntry]) -> PaneActions {
        var actions = PaneActions(newFolder: askForFolder)
        if entries.count == 1 {
            actions.rename = { rename(entries[0]) }
            actions.permissions = { permissions = entries[0] }
            if !entries[0].isDirectory, canBeText(entries[0].name) { actions.edit = { edited = entries[0] } }
        }
        if !entries.isEmpty { actions.delete = { deleted = entries } }
        return actions
    }

    private func askForFolder() {
        name = ""
        isNaming = true
    }

    private func rename(_ entry: RemoteEntry) {
        name = entry.name
        renamed = entry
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
                    Button(tr("Menedżer serwerów…", "Server Manager…")) { openWindow(id: "sites") }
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
                NameCell(name: entry.name, symbol: entry.symbol, isDirectory: entry.isDirectory)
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
                let drag = RemoteDrag(window.remoteSelection.contains(entry.path) ? window.selectedRemote : [entry], from: browser.profile)
                if entry.isDirectory {
                    TableRow(entry)
                        .draggable(drag)
                        .dropDestination(for: URL.self) { window.upload($0.filter(\.isFileURL), to: entry.path) }
                } else {
                    TableRow(entry).draggable(drag)
                }
            }
            .dropDestination(for: URL.self) { window.upload($1.filter(\.isFileURL)) }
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
        .overlay {
            if window.remoteEntries.isEmpty {
                EmptyDropArea { window.upload($0.filter(\.isFileURL)) } menu: { menu(for: []) }
            }
        }
        .overlay {
            if browser.loading.contains(window.remotePath), window.remoteEntries.isEmpty { ProgressView() }
        }
    }

    @ViewBuilder private func menu(for entries: [RemoteEntry]) -> some View {
        if !entries.isEmpty {
            Button(tr("Pobierz", "Download")) { window.download(entries) }
            if entries.count == 1, let entry = entries.first {
                if !entry.isDirectory, canBeText(entry.name) { Button(tr("Edytuj…", "Edit…")) { edited = entry } }
                Button(tr("Zmień nazwę…", "Rename…")) { rename(entry) }
                Button(tr("Uprawnienia…", "Permissions…")) { permissions = entry }
                Button(tr("Kopiuj ścieżkę", "Copy Path")) { copyText(entry.path) }
            }
            Divider()
            Button(tr("Usuń…", "Delete…"), role: .destructive) { deleted = entries }
            Divider()
        }
        Button(tr("Nowy folder…", "New Folder…"), action: askForFolder)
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

    var body: some View {
        FolderTree(items: items, current: window.remotePath, open: open) { path in
            if open.remove(path) == nil {
                open.insert(path)
                Task { await browser.load(path) }
            }
        } select: { path in
            Task { await window.go(to: path) }
        } drop: { (urls: [URL], path) in
            window.upload(urls.filter(\.isFileURL), to: path)
        } footer: {}
        .onAppear(perform: revealCurrent)
        .onChange(of: window.remotePath, revealCurrent)
    }

    /// Known folders below each open one. Parents that were never listed show just the way down.
    private var items: [TreeItem<String>] {
        var result: [TreeItem<String>] = []
        func add(_ path: String, _ depth: Int) {
            result.append(TreeItem(id: path, name: path == "/" ? "/" : (path as NSString).lastPathComponent, depth: depth))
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
