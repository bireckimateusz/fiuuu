import SwiftUI
import UniformTypeIdentifiers

/// Saved servers on the left, their details on the right.
struct SiteManager: View {
    let app: AppModel
    @State private var selection: UUID?
    @State private var draft: ServerDraft?
    @State private var problem: Problem?
    @State private var removed: ServerProfile?
    @State private var isImporting = false
    @State private var imported: FileZillaImport.Result?
    /// Where the user wanted to go while the form still had unsaved changes.
    @State private var next: Next?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    private enum Next { case server(UUID?), new }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(app.library.profiles) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.displayName)
                        Text(profile.address).font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
                    }
                    .tag(profile.id)
                }
                if let draft, draft.isNew { Text(tr("Nowy serwer", "New Server")).italic().tag(draft.id) }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .onDeleteCommand { removed = app.library.profile(selection) }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(tr("Nowy serwer", "New Server"), systemImage: "plus") { startNew() }
                    Spacer()
                    Menu(tr("Więcej", "More"), systemImage: "ellipsis.circle") {
                        Button(tr("Importuj z FileZilli…", "Import From FileZilla…")) { isImporting = true }
                        Button(tr("Usuń serwer…", "Delete Server…"), role: .destructive) { removed = app.library.profile(selection) }
                            .disabled(app.library.profile(selection) == nil)
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                }
                .buttonStyle(.borderless)
                .padding(10)
            }
        } detail: {
            if let draft {
                VStack(spacing: 0) {
                    ServerForm(library: app.library, draft: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }))
                        .id(draft.id)
                    Divider()
                    HStack {
                        Text(self.draft?.missing(in: app.library) ?? "").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(tr("Zapisz", "Save")) { save() }
                        Button(tr("Połącz", "Connect")) { if let profile = save() { connect(profile) } }
                            .keyboardShortcut(.defaultAction)
                    }
                    .disabled(self.draft?.missing(in: app.library) != nil)
                    .padding(12)
                }
            } else if app.library.loadError != nil {
                UnreadableServers(library: app.library)
            } else {
                ContentUnavailableView {
                    Label(tr("Brak serwerów", "No servers yet"), systemImage: "server.rack")
                } description: {
                    Text(tr("Dodaj serwer albo przenieś listę z FileZilli.", "Add a server, or bring your list over from FileZilla."))
                } actions: {
                    Button(tr("Nowy serwer", "New Server")) { startNew() }
                    Button(tr("Importuj z FileZilli…", "Import From FileZilla…")) { isImporting = true }
                }
            }
        }
        .onAppear { if selection == nil { selection = app.library.profiles.first?.id } }
        .onChange(of: selection) { _, id in
            guard draft?.id != id else { return }
            if let draft, draft.hasChanges(in: app.library) {
                next = .server(id)
                selection = draft.id
            } else {
                draft = app.library.profile(id).map(ServerDraft.init)
            }
        }
        .alert(tr("Zapisać zmiany w „\(draftName)”?", "Save the changes to “\(draftName)”?"), isPresented: .present($next), presenting: next) { next in
            if draft?.missing(in: app.library) == nil {
                Button(tr("Zapisz", "Save")) { if save() != nil { go(to: next) } }
            }
            Button(tr("Nie zapisuj", "Don’t Save"), role: .destructive) { go(to: next) }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(draft?.missing(in: app.library).map { tr("Nie da się jeszcze zapisać. \($0)", "It cannot be saved yet. \($0)") } ?? "")
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.xml]) { importServers($0) }
        .fileDialogDefaultDirectory(getpwuid(getuid()).map { URL(filePath: String(cString: $0.pointee.pw_dir)).appending(path: ".config/filezilla") })
        .fileDialogBrowserOptions(.includeHiddenFiles)
        .problemAlert($problem)
        .alert(imported?.title ?? "", isPresented: .present($imported), presenting: imported) { _ in } message: {
            Text($0.message(tr("Hasła są teraz w pęku kluczy. FileZilla trzyma je w pliku, który może przeczytać każdy program na tym Macu. Usuń je tam, jeśli już jej nie używasz.", "The passwords are now in the keychain. FileZilla keeps them in a file that any program on this Mac can read. Delete them there if you no longer use it.")))
        }
        .alert(tr("Usunąć serwer „\(removed?.displayName ?? "")” z listy?", "Delete “\(removed?.displayName ?? "")” from the list?"), isPresented: .present($removed)) { [removed] in
            Button(tr("Usuń", "Delete"), role: .destructive) { if let removed { remove(removed) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Zniknie też zapisane hasło lub klucz. Pliki na serwerze zostaną.", "The saved password or key is deleted too. Files on the server stay."))
        }
    }

    private var draftName: String {
        guard let profile = draft?.profile else { return "" }
        return profile.name.isEmpty && profile.host.isEmpty ? tr("Nowy serwer", "New Server") : profile.displayName
    }

    private func go(to next: Next) {
        draft = nil
        switch next {
        case .new: startNew()
        case .server(let id):
            draft = app.library.profile(id).map(ServerDraft.init)
            selection = id
        }
    }

    private func startNew() {
        if let draft, draft.hasChanges(in: app.library) {
            next = .new
            return
        }
        let new = ServerDraft()
        draft = new
        selection = new.id
    }

    @discardableResult
    private func save() -> ServerProfile? {
        guard let draft else { return nil }
        do {
            try draft.save(in: app.library)
            app.forget(draft.id)
            self.draft = app.library.profile(draft.id).map(ServerDraft.init)
            return app.library.profile(draft.id)
        } catch {
            problem = Problem(tr("Nie zapisano", "Not saved"), error)
            return nil
        }
    }

    private func connect(_ profile: ServerProfile) {
        if !FileWindows.open(profile) {
            app.requestedServer = profile
            openWindow(id: "main")
        }
        dismissWindow(id: "sites")
    }

    private func remove(_ profile: ServerProfile) {
        do {
            app.forget(profile.id)
            try app.library.remove(profile)
            draft = nil
            selection = app.library.profiles.first?.id
        } catch {
            problem = Problem(tr("Nie usunięto serwera", "The server was not deleted"), error)
        }
    }

    private func importServers(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            imported = try app.importFileZilla(Data(contentsOf: url))
            selection = app.library.profiles.first?.id
        } catch {
            problem = Problem(tr("Nie zaimportowano serwerów", "The servers were not imported"), error)
        }
    }
}

struct MacSettings: View {
    let app: AppModel

    var body: some View {
        Form { SettingsRows(app: app) }
            .formStyle(.grouped)
            .frame(width: 480)
            .fixedSize(horizontal: false, vertical: true)
    }
}
