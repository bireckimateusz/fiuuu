import SwiftUI
import UniformTypeIdentifiers

/// Saved servers on the left, their details on the right.
struct SiteManager: View {
    let app: AppModel
    @State private var selection: UUID?
    @State private var draft: ServerDraft?
    @State private var problem: String?
    @State private var removed: ServerProfile?
    @State private var isImporting = false
    @State private var importedCount: Int?
    @FocusedValue(\.mainWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(app.library.profiles) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.displayName)
                        Text(profile.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .tag(profile.id)
                }
                if let draft, draft.isNew { Text(tr("Nowy serwer", "New site")).italic().tag(draft.id) }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .onDeleteCommand { removed = app.library.profile(selection) }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(tr("Nowy serwer", "New Site"), systemImage: "plus") { startNew() }
                    Spacer()
                    Menu(tr("Więcej", "More"), systemImage: "ellipsis.circle") {
                        Button(tr("Importuj z FileZilli…", "Import From FileZilla…")) { isImporting = true }
                        Button(tr("Usuń serwer…", "Delete Site…"), role: .destructive) { removed = app.library.profile(selection) }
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
            } else {
                ContentUnavailableView {
                    Label(tr("Brak serwerów", "No sites yet"), systemImage: "server.rack")
                } description: {
                    Text(tr("Dodaj serwer albo przenieś listę z FileZilli.", "Add a server, or bring your list over from FileZilla."))
                } actions: {
                    Button(tr("Nowy serwer", "New Site")) { startNew() }
                    Button(tr("Importuj z FileZilli…", "Import From FileZilla…")) { isImporting = true }
                }
            }
        }
        .onAppear { if selection == nil { selection = app.library.profiles.first?.id } }
        .onChange(of: selection) { _, id in
            if draft?.id != id { draft = app.library.profile(id).map(ServerDraft.init) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.xml]) { importServers($0) }
        .fileDialogDefaultDirectory(getpwuid(getuid()).map { URL(filePath: String(cString: $0.pointee.pw_dir)).appending(path: ".config/filezilla") })
        .fileDialogBrowserOptions(.includeHiddenFiles)
        .alert(tr("Nie udało się", "That did not work"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
        .alert(tr("Zaimportowano serwery: \(importedCount ?? 0)", "Imported sites: \(importedCount ?? 0)"), isPresented: .present($importedCount)) {} message: {
            Text(tr("Hasła są teraz w pęku kluczy. FileZilla trzyma je w pliku, który może przeczytać każdy program na tym Macu. Usuń je tam, jeśli już jej nie używasz.", "The passwords are now in the keychain. FileZilla keeps them in a file that any program on this Mac can read. Delete them there if you no longer use it."))
        }
        .alert(tr("Usunąć serwer „\(removed?.displayName ?? "")” z listy?", "Delete “\(removed?.displayName ?? "")” from the list?"), isPresented: .present($removed)) { [removed] in
            Button(tr("Usuń", "Delete"), role: .destructive) { if let removed { remove(removed) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Zniknie też zapisane hasło lub klucz. Pliki na serwerze zostaną.", "The saved password or key is deleted too. Files on the server stay."))
        }
    }

    private func startNew() {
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
            problem = explain(error)
            return nil
        }
    }

    private func connect(_ profile: ServerProfile) {
        app.requestedServer = profile
        openWindow(id: "main")
        dismissWindow(id: "sites")
    }

    private func remove(_ profile: ServerProfile) {
        do {
            app.forget(profile.id)
            try app.library.remove(profile)
            draft = nil
            selection = app.library.profiles.first?.id
        } catch {
            problem = explain(error)
        }
    }

    private func importServers(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            importedCount = try app.importFileZilla(Data(contentsOf: url))
            selection = app.library.profiles.first?.id
        } catch {
            problem = explain(error)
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
