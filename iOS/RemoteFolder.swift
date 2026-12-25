import PhotosUI
import SwiftUI

enum FileOrder: String, CaseIterable, Identifiable {
    case name, newest, largest

    var id: Self { self }
    var title: String {
        switch self {
        case .name: tr("Nazwa", "Name")
        case .newest: tr("Najnowsze", "Newest")
        case .largest: tr("Największe", "Largest")
        }
    }

    func sort(_ entries: [RemoteEntry]) -> [RemoteEntry] {
        let folders = entries.filter(\.isDirectory), files = entries.filter { !$0.isDirectory }
        let byName: (RemoteEntry, RemoteEntry) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        switch self {
        case .name: return folders.sorted(by: byName) + files.sorted(by: byName)
        case .newest:
            let byDate: (RemoteEntry, RemoteEntry) -> Bool = { ($0.modifiedAt ?? 0) > ($1.modifiedAt ?? 0) }
            return folders.sorted(by: byDate) + files.sorted(by: byDate)
        case .largest: return folders.sorted(by: byName) + files.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        }
    }
}

/// One folder on the server.
struct RemoteFolder: View {
    let app: AppModel
    let browser: RemoteBrowser
    let folder: String
    let isTop: Bool
    let replacePath: (String) -> Void
    /// Only where there is room for the files on this device.
    let devicePane: Binding<Bool>?

    @Environment(\.horizontalSizeClass) private var width
    @AppStorage("fileOrder") private var order = FileOrder.name
    @State private var search = ""
    @State private var selection: Set<String> = []
    @State private var editMode = EditMode.inactive
    @State private var isPickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var isPickingFiles = false
    @State private var isNaming = false
    @State private var isGoing = false
    @State private var renamed: RemoteEntry?
    @State private var name = ""
    @State private var deleted: [RemoteEntry] = []
    @State private var permissions: RemoteEntry?
    @State private var edited: RemoteEntry?
    @State private var previewed: RemoteEntry?
    @State private var plans: [TransferPlan] = []
    /// What the app is doing for the user right now, for example deleting.
    @State private var working: String?
    @State private var problem: Problem?

    private var entries: [RemoteEntry] {
        let all = order.sort(browser.listings[folder] ?? [])
        return search.isEmpty ? all : all.filter { $0.name.localizedStandardContains(search) }
    }

    /// The folder itself has nothing in it, as opposed to a search that found nothing.
    private var isEmpty: Bool { search.isEmpty && browser.listings[folder]?.isEmpty == true }

    var body: some View {
        // Outside of selecting, a selection would swallow the taps that open folders.
        List(selection: editMode.isEditing ? $selection : nil) {
            if browser.listings[folder] != nil, let reason = browser.folderProblems[folder] {
                VStack(alignment: .leading, spacing: 4) {
                    IconText(tr("Nie odświeżono. To ostatnio wczytana lista.", "Not refreshed. This is the last list that loaded."), "exclamationmark.triangle.fill").foregroundStyle(Color.alarm)
                    Text(reason).foregroundStyle(Color.quiet)
                    Button(tr("Spróbuj ponownie", "Try Again")) { Task { await browser.load(folder, refresh: true) } }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
                .font(.footnote)
                .selectionDisabled()
            }
            Section {
                if isEmpty {
                    emptyState
                        .emptyFolderRow()
                        .dropDestination(for: URL.self) { urls, _ in
                            send { try OutgoingFiles.copy(urls) }
                            return true
                        }
                }
                ForEach(entries) { entry in
                    row(entry)
                        .swipeActions {
                            Button(tr("Usuń", "Delete"), role: .destructive) { deleted = [entry] }
                            Button(tr("Pobierz", "Download")) { download([entry]) }.tint(.blue)
                        }
                        .contextMenu { menu(for: entry) }
                        .modifier(DragToDevice(item: devicePane == nil ? nil : RemoteDrag([entry], from: browser.profile)))
                }
                .dropDestination(for: URL.self) { urls, _ in send { try OutgoingFiles.copy(urls) } }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    TrustLabel(profile: browser.profile)
                    ExactText(folder).foregroundStyle(Color.quiet).lineLimit(2).truncationMode(.head)
                }
                .font(.footnote)
                .textCase(nil)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("ServerFiles")
        .environment(\.editMode, $editMode)
        .overlay { if !isEmpty { emptyState } }
        .overlay(alignment: .bottom) { workingNote }
        .searchable(text: $search, prompt: tr("Szukaj w tym folderze", "Search this folder"))
        .refreshable { await browser.load(folder, refresh: true) }
        .task { await browser.load(folder) }
        .onChange(of: app.queue.changes(in: folder, on: browser.profile.id)) { Task { await browser.load(folder, refresh: true) } }
        .navigationTitle(editMode.isEditing ? tr("Zaznaczono: \(selection.count)", "\(selection.count) Selected") : isTop ? browser.profile.displayName : (folder as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(isTop && width == .compact ? .automatic : .inline)
        .toolbar { toolbar }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, preferredItemEncoding: .current)
        .onChange(of: photos) { _, chosen in
            guard !chosen.isEmpty else { return }
            photos = []
            send { try await OutgoingFiles.copy(chosen) }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            send { try OutgoingFiles.copy(urls) }
        }
        .modifier(dialogs)
        .conflictDialog($plans, queue: app.queue)
        .sheet(item: $permissions) { entry in PermissionsEditor(entry: entry) { mode in Task { await browser.setPermissions(mode, for: entry) } } }
        .sheet(item: $edited) { RemoteTextEditor(browser: browser, entry: $0) }
        .sheet(item: $previewed) { RemotePreview(library: app.library, profile: browser.profile, entry: $0) }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ entry: RemoteEntry) -> some View {
        if entry.isDirectory {
            NavigationLink(value: entry.path) { FileRow(name: entry.name.shown, symbol: entry.symbol, isFolder: true, detail: date(entry)) }
        } else {
            Button { show(entry) } label: {
                FileRow(name: entry.name.shown, symbol: entry.symbol, isFolder: false, detail: [entry.size?.fileSize, date(entry)].compactMap { $0 }.joined(separator: ", "))
            }
            .buttonStyle(.plain)
            .tag(entry.path)
        }
    }

    private func date(_ entry: RemoteEntry) -> String? {
        entry.modified?.formatted(date: .abbreviated, time: .shortened)
    }

    private func show(_ entry: RemoteEntry) {
        if fileSymbol(entry.name).hasPrefix("chevron") || ["txt", "md", "log", "csv", "htaccess"].contains((entry.name as NSString).pathExtension.lowercased()) || entry.name.hasPrefix(".") {
            edited = entry
        } else {
            previewed = entry
        }
    }

    @ViewBuilder private func menu(for entry: RemoteEntry) -> some View {
        Button(tr("Pobierz", "Download"), systemImage: "arrow.down.circle") { download([entry]) }
        if !entry.isDirectory {
            Button(tr("Podgląd", "Preview"), systemImage: "eye") { previewed = entry }
            if canBeText(entry.name) { Button(tr("Edytuj jako tekst", "Edit as Text"), systemImage: "square.and.pencil") { edited = entry } }
        }
        Divider()
        Button(tr("Zmień nazwę", "Rename"), systemImage: "pencil") {
            name = entry.name
            renamed = entry
        }
        Button(tr("Uprawnienia", "Permissions"), systemImage: "person.badge.key") { permissions = entry }
        Button(tr("Kopiuj ścieżkę", "Copy Path"), systemImage: "doc.on.doc") { copyText(entry.path) }
        Divider()
        Button(tr("Usuń", "Delete"), systemImage: "trash", role: .destructive) { deleted = [entry] }
    }

    @ViewBuilder private var emptyState: some View {
        if browser.listings[folder] == nil {
            if let problem = browser.folderProblems[folder] {
                ContentUnavailableView {
                    Label(tr("Nie można otworzyć folderu", "The folder cannot be opened"), systemImage: "folder.badge.questionmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button(tr("Spróbuj ponownie", "Try Again")) { Task { await browser.load(folder, refresh: true) } }
                }
            } else {
                ProgressView()
            }
        } else if entries.isEmpty {
            if search.isEmpty {
                ContentUnavailableView {
                    Label(tr("Folder jest pusty", "This folder is empty"), systemImage: "folder")
                } actions: {
                    Button(tr("Wyślij zdjęcia", "Upload Photos")) { isPickingPhotos = true }
                    Button(tr("Wyślij pliki", "Upload Files")) { isPickingFiles = true }
                }
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    @ViewBuilder private var workingNote: some View {
        if let working {
            HStack(spacing: 10) {
                ProgressView()
                Text(working).font(.subheadline)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
            .padding(.bottom, 12)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if editMode.isEditing {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("Gotowe", "Done")) {
                    editMode = .inactive
                    selection = []
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button(tr("Pobierz", "Download")) { download(chosen) }.disabled(chosen.isEmpty)
                Spacer()
                Button(tr("Zaznacz wszystko", "Select All")) { selection = Set(entries.map(\.path)) }
                Spacer()
                Button(tr("Usuń", "Delete"), role: .destructive) { deleted = chosen }.disabled(chosen.isEmpty)
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu(tr("Wyślij", "Upload"), systemImage: "arrow.up") {
                    Button(tr("Zdjęcia i filmy", "Photos and Videos"), systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                    Button(tr("Pliki i foldery", "Files and Folders"), systemImage: "folder") { isPickingFiles = true }
                }
                Menu(tr("Więcej", "More"), systemImage: "ellipsis") {
                    Button(tr("Zaznacz", "Select"), systemImage: "checkmark.circle") { editMode = .active }
                    Button(tr("Nowy folder", "New Folder"), systemImage: "folder.badge.plus") {
                        name = ""
                        isNaming = true
                    }
                    Button(tr("Przejdź do ścieżki", "Go to Path"), systemImage: "arrow.right.circle") {
                        name = folder
                        isGoing = true
                    }
                    Picker(tr("Sortuj", "Sort by"), selection: $order) {
                        ForEach(FileOrder.allCases) { Text($0.title).tag($0) }
                    }
                    Divider()
                    Button(tr("Rozłącz", "Disconnect"), systemImage: "xmark.circle") { browser.disconnect() }
                }
                if let devicePane {
                    Toggle(tr("Pliki na urządzeniu", "Files on this device"), systemImage: "sidebar.trailing", isOn: devicePane)
                }
            }
        }
    }

    private var chosen: [RemoteEntry] { entries.filter { selection.contains($0.path) } }

    private var dialogs: some ViewModifier {
        FolderDialogs(
            isNaming: $isNaming, isGoing: $isGoing, renamed: $renamed, name: $name, deleted: $deleted, problem: $problem, browser: browser,
            create: { name in during(tr("Tworzenie folderu…", "Creating the folder…")) { await browser.createFolder(name, in: folder) } },
            rename: { entry, name in during(tr("Zmiana nazwy…", "Renaming…")) { await browser.rename(entry, to: name) } },
            go: { path in
                during(tr("Otwieranie folderu…", "Opening the folder…")) {
                    let target = path.hasPrefix("/") ? path : "/\(path)"
                    await browser.load(target)
                    if browser.listings[target] != nil { replacePath(target) } else if let reason = browser.folderProblems[target] { problem = Problem(tr("Nie można otworzyć folderu", "The folder cannot be opened"), reason) }
                }
            },
            delete: { entries in
                editMode = .inactive
                selection = []
                during(tr("Usuwanie…", "Deleting…")) { await browser.delete(entries) }
            }
        )
    }

    /// Runs `work` with a note at the bottom, because a server can take its time.
    private func during(_ note: String, _ work: @escaping () async -> Void) {
        working = note
        Task {
            await work()
            working = nil
        }
    }

    // MARK: Transfers

    private func send(_ files: @escaping () async throws -> [URL]) {
        during(tr("Przygotowywanie plików…", "Preparing files…")) {
            do {
                let urls = try await files()
                app.queue.addOrAsk(try await browser.planUpload(urls, to: folder), &plans)
            } catch {
                problem = Problem(tr("Nie wysłano", "Not uploaded"), error)
            }
        }
    }

    private func download(_ entries: [RemoteEntry]) {
        during(tr("Przygotowywanie pobierania…", "Preparing the download…")) {
            do {
                app.queue.addOrAsk(try await browser.planDownload(entries, to: AppFolders.documents), &plans)
                editMode = .inactive
                selection = []
            } catch {
                problem = Problem(tr("Nie pobrano", "Not downloaded"), error)
            }
        }
    }
}

/// A file from the server can only be dropped on the files of this device, so without them there is no dragging.
private struct DragToDevice: ViewModifier {
    let item: RemoteDrag?

    func body(content: Content) -> some View {
        if let item { content.draggable(item) } else { content }
    }
}

private struct FolderDialogs: ViewModifier {
    @Binding var isNaming: Bool
    @Binding var isGoing: Bool
    @Binding var renamed: RemoteEntry?
    @Binding var name: String
    @Binding var deleted: [RemoteEntry]
    @Binding var problem: Problem?
    let browser: RemoteBrowser
    let create: (String) -> Void
    let rename: (RemoteEntry, String) -> Void
    let go: (String) -> Void
    let delete: ([RemoteEntry]) -> Void

    func body(content: Content) -> some View {
        content
            .nameDialog(tr("Nowy folder", "New Folder"), isPresented: $isNaming, name: $name, action: tr("Utwórz", "Create")) { create(name) }
            .nameDialog(tr("Przejdź do ścieżki", "Go to Path"), isPresented: $isGoing, name: $name, action: tr("Przejdź", "Go")) { go(name) }
            .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed] in
                if let renamed { rename(renamed, name) }
            }
            .alert(
                deleted.count == 1 ? tr("Usunąć „\(deleted[0].name.shown)” z serwera?", "Delete “\(deleted[0].name.shown)” from the server?") : tr("Usunąć z serwera \(itemCount(deleted.count))?", "Delete \(itemCount(deleted.count)) from the server?"),
                isPresented: Binding(get: { !deleted.isEmpty }, set: { if !$0 { deleted = [] } })
            ) {
                Button(tr("Usuń", "Delete"), role: .destructive) { [deleted] in delete(deleted) }
                Button(tr("Anuluj", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Na serwerze nie ma kosza, więc tego nie da się cofnąć.", "The server has no trash, so this cannot be undone.")
                    + (deleted.contains(where: \.isDirectory) ? tr(" Foldery znikną razem z zawartością.", " Folders are deleted with everything in them.") : ""))
            }
            .problemAlert(Binding(get: { problem ?? browser.problem }, set: {
                problem = $0
                browser.problem = nil
            }))
    }
}
