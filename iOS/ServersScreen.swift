import SwiftUI
import UniformTypeIdentifiers

/// Saved servers. On an iPad the list stays beside the open folder, and a wide one also shows the files on the device.
struct ServersScreen: View {
    let app: AppModel
    let showTransfers: () -> Void
    @State private var selection: UUID?
    @State private var draft: ServerDraft?
    @State private var removed: ServerProfile?
    @State private var isImporting = false
    @State private var imported: FileZillaImport.Result?
    @State private var problem: Problem?
    @AppStorage("showsDevicePane") private var showsDevicePane = true
    @State private var available = 0.0
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase

    private var browser: RemoteBrowser? { app.library.profile(selection).map(app.browser(for:)) }
    private var hasRoomForPane: Bool { width == .regular && available >= 1_100 }

    var body: some View {
        // An open folder replaces the whole last column of the split view, so what has to stay in view is outside it.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                columns
                if browser != nil, hasRoomForPane, showsDevicePane {
                    Divider()
                    DevicePane(app: app).frame(width: min(420, available * 0.3))
                }
            }
            ActiveTransferRow(queue: app.queue, open: showTransfers)
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { available = $0 }
        .identityQuestion(for: browser)
        .onChange(of: phase) { _, phase in
            if phase == .active, let browser { Task { await browser.refreshAfterBreak(browser.path.last ?? browser.startFolder) } }
        }
        .sheet(item: $draft) { ServerEditor(app: app, draft: $0) }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.xml]) { importServers($0) }
        .problemAlert($problem)
        .alert(imported?.title ?? "", isPresented: .present($imported), presenting: imported) { _ in } message: {
            Text($0.message(tr("Hasła są teraz w pęku kluczy. Usuń plik eksportu, bo zapisano w nim hasła, które każdy może odczytać.", "The passwords are now in the keychain. Delete the export file, because anyone can read the passwords in it.")))
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-connect") { selection = app.library.profiles.first?.id } }
        #endif
    }

    private var columns: some View {
        NavigationSplitView {
            list
                .navigationTitle(tr("Serwery", "Servers"))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Menu(tr("Dodaj", "Add"), systemImage: "plus") {
                            Button(tr("Nowy serwer", "New Server"), systemImage: "server.rack") { draft = ServerDraft() }
                            Button(tr("Importuj z FileZilli", "Import From FileZilla"), systemImage: "square.and.arrow.down") { isImporting = true }
                        }
                    }
                }
        } detail: {
            if let profile = app.library.profile(selection) {
                ServerFiles(app: app, browser: app.browser(for: profile), edit: { draft = ServerDraft(profile) }, devicePane: hasRoomForPane ? $showsDevicePane : nil)
                    .id(profile)
            } else if !app.library.profiles.isEmpty {
                ContentUnavailableView(tr("Wybierz serwer", "Choose a server"), systemImage: "server.rack")
            }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(app.library.profiles) { profile in
                NavigationLink(value: profile.id) { ServerRow(profile: profile, isConnected: app.browser(for: profile).isConnected) }
                    .swipeActions {
                        Button(tr("Usuń", "Delete"), role: .destructive) { removed = profile }
                        Button(tr("Edytuj", "Edit")) { draft = ServerDraft(profile) }
                    }
                    .contextMenu {
                        Button(tr("Edytuj", "Edit"), systemImage: "pencil") { draft = ServerDraft(profile) }
                        Button(tr("Usuń", "Delete"), systemImage: "trash", role: .destructive) { removed = profile }
                    }
            }
        }
        .overlay {
            if app.library.loadError != nil {
                UnreadableServers(library: app.library)
            } else if app.library.profiles.isEmpty {
                ContentUnavailableView {
                    Label { Text(tr("Dodaj pierwszy serwer", "Add your first server")) } icon: {
                        Image("FiuuuMark").resizable().scaledToFit().frame(width: 72, height: 72)
                    }
                } description: {
                    Text(tr("SFTP, FTPS i FTP. Adres i hasło dostaniesz od firmy hostingowej, agencji albo administratora.", "SFTP, FTPS and FTP. Your hosting company, agency or administrator gives you the address and password."))
                } actions: {
                    Button(tr("Nowy serwer", "New Server")) { draft = ServerDraft() }.buttonStyle(.mainAction)
                    Button(tr("Importuj z FileZilli", "Import From FileZilla")) { isImporting = true }.frame(minHeight: 44)
                }
            }
        }
        .alert(tr("Usunąć serwer „\(removed?.displayName ?? "")”?", "Delete “\(removed?.displayName ?? "")”?"), isPresented: .present($removed), presenting: removed) { profile in
            Button(tr("Usuń", "Delete"), role: .destructive) { remove(profile) }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(tr("Zniknie też zapisane hasło lub klucz. Pliki na serwerze zostaną.", "The saved password or key is deleted too. Files on the server stay."))
        }
    }

    private func remove(_ profile: ServerProfile) {
        do {
            if selection == profile.id { selection = nil }
            app.forget(profile.id)
            try app.library.remove(profile)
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
        } catch {
            problem = Problem(tr("Nie zaimportowano serwerów", "The servers were not imported"), error)
        }
    }
}

private struct ServerRow: View {
    let profile: ServerProfile
    let isConnected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Fixed colours: a selected row would otherwise turn dark blue on grey.
            Text(profile.displayName).font(.headline).foregroundStyle(Color.primary)
            ExactText(profile.address).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { state }
                VStack(alignment: .leading, spacing: 4) { state }
            }
            .font(.footnote)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var state: some View {
        if profile.protocolType.isEncrypted {
            IconText(profile.protocolType.title, "lock.fill").foregroundStyle(Color.quiet)
        } else {
            IconText(tr("FTP bez szyfrowania", "FTP, not encrypted"), "exclamationmark.triangle.fill").foregroundStyle(Color.alarm)
        }
        if isConnected { Text(tr("Połączono", "Connected")).foregroundStyle(Color.quiet) }
    }
}

private struct ServerEditor: View {
    let app: AppModel
    @State var draft: ServerDraft
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ServerForm(library: app.library, draft: $draft)
                .navigationTitle(draft.isNew ? tr("Nowy serwer", "New Server") : tr("Dane serwera", "Server Details"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Anuluj", "Cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button(tr("Zapisz", "Save"), action: save) }
                }
                .alert(tr("Nie zapisano", "Not saved"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
        }
        .interactiveDismissDisabled()
    }

    private func save() {
        if let missing = draft.missing(in: app.library) {
            problem = missing
            return
        }
        do {
            try draft.save(in: app.library)
            app.forget(draft.id)
            dismiss()
        } catch {
            problem = explain(error)
        }
    }
}
