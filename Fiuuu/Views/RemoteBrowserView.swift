import SwiftUI
import UniformTypeIdentifiers

private struct RemoteBrowserAlert: Identifiable {
    enum Kind {
        case firstTrust(String)
        case changedKey(expected: String, presented: String)
        case error(String)
    }

    let id = UUID()
    let kind: Kind
}

private enum RemoteNamePrompt {
    case folder
    case rename(RemoteEntry)
}

extension RemoteEntry: Sendable {}

@MainActor
struct RemoteBrowserView: View {
    let library: ServerLibrary
    let profile: ServerProfile
    let localFiles: LocalFileLibrary
    let transfers: TransferLibrary

    @State private var remotePath: String
    @State private var trustedHostKey: String?
    @State private var entries: [RemoteEntry] = []
    @State private var isLoading = false
    @State private var isImportingUploads = false
    @State private var hasLoaded = false
    @State private var activeAlert: RemoteBrowserAlert?
    @State private var showingUploadPicker = false
    @State private var showingNamePrompt = false
    @State private var showingDeleteConfirmation = false
    @State private var namePrompt: RemoteNamePrompt = .folder
    @State private var nameInput = ""
    @State private var itemToDelete: RemoteEntry?

    init(library: ServerLibrary, profile: ServerProfile, localFiles: LocalFileLibrary, transfers: TransferLibrary) {
        self.library = library
        self.profile = profile
        self.localFiles = localFiles
        self.transfers = transfers
        _remotePath = State(initialValue: profile.remotePath.isEmpty ? "/" : profile.remotePath)
        _trustedHostKey = State(initialValue: profile.pinnedHostKeyFingerprint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar

            if profile.protocolType != .sftp {
                ContentUnavailableView {
                    Label(Copy.protocolNotReady, systemImage: profile.protocolType.symbol)
                } description: {
                    Text(Copy.text("W tej wersji działa przeglądanie SFTP.", "SFTP browsing is available in this build."))
                }
                .padding(.vertical, 10)
            } else if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(Copy.loading).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
            } else if !hasLoaded {
                ContentUnavailableView {
                    Label(Copy.sftpOnlyStatus, systemImage: "lock.shield")
                } description: {
                    Text(Copy.text("Odczytaj klucz hosta, sprawdź jego odcisk i dopiero potem zaloguj się.", "Read and verify the host key before signing in."))
                } actions: {
                    Button(Copy.connectToServer, systemImage: "arrow.up.right.circle") {
                        probeOrLoad()
                    }
                    .buttonStyle(FiuuuPrimaryButtonStyle())
                }
                .padding(.vertical, 10)
            } else if entries.isEmpty {
                ContentUnavailableView {
                    Label(Copy.emptyRemoteFolder, systemImage: "folder")
                }
                .frame(maxWidth: .infinity, minHeight: 64)
            } else {
                ForEach(entries, id: \.path) { entry in
                    entryRow(entry)
                    if entry.path != entries.last?.path {
                        Divider().padding(.leading, 42)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .fileImporter(
            isPresented: $showingUploadPicker,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true,
            onCompletion: handleUploadSelection
        )
        .sheet(isPresented: $showingNamePrompt) {
            namePromptSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            Copy.deleteRemoteConfirmation,
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(Copy.deleteRemote, role: .destructive) {
                if let itemToDelete { delete(itemToDelete) }
                itemToDelete = nil
            }
            Button(Copy.cancel, role: .cancel) { itemToDelete = nil }
        }
        .alert(item: $activeAlert) { alert in
            switch alert.kind {
            case .firstTrust(let fingerprint):
                Alert(
                    title: Text(Copy.trustHostTitle),
                    message: Text("\(Copy.trustHostMessage)\n\n\(fingerprint)"),
                    primaryButton: .default(Text(Copy.trustHostAction), action: acceptFirstKey),
                    secondaryButton: .cancel(Text(Copy.cancel))
                )
            case .changedKey(let expected, let presented):
                Alert(
                    title: Text(Copy.hostKeyChangedTitle),
                    message: Text("\(Copy.hostKeyChangedMessage)\n\n\(Copy.text("Zapamiętany", "Previous")): \(expected)\n\(Copy.text("Nowy", "New")): \(presented)"),
                    primaryButton: .destructive(Text(Copy.updateTrustedKey), action: acceptChangedKey),
                    secondaryButton: .cancel(Text(Copy.cancel))
                )
            case .error(let message):
                Alert(
                    title: Text(Copy.operationFailedTitle),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
        .id(profile.id)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                if hasLoaded {
                    loadDirectory()
                } else {
                    probeOrLoad()
                }
            } label: {
                if hasLoaded {
                    Image(systemName: "arrow.clockwise")
                } else {
                    Label(Copy.connectToServer, systemImage: "arrow.up.right.circle")
                }
            }
            .accessibilityLabel(hasLoaded ? Copy.refresh : Copy.connectToServer)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(isLoading || profile.protocolType != .sftp)

            Button {
                if hasLoaded { navigateToParent() }
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel(Copy.parentFolder)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(!hasLoaded || isLoading || remotePath == "/")

            Text(remotePath)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)

            if hasLoaded && profile.protocolType == .sftp {
                Menu {
                    Button(Copy.upload, systemImage: "arrow.up.doc") { showingUploadPicker = true }
                    Button(Copy.newFolder, systemImage: "folder.badge.plus") { beginNamePrompt(.folder) }
                } label: {
                    Group {
                        if isImportingUploads {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "plus")
                                .font(.body.weight(.semibold))
                        }
                    }
                            .frame(width: 44, height: 44)
                        .background(FiuuuStyle.amber.opacity(0.35), in: Circle())
                }
                .accessibilityLabel(Copy.text("Nowa operacja", "New operation"))
                .disabled(isLoading || isImportingUploads)
            }
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 4)
    }

    private func entryRow(_ entry: RemoteEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isSymlink ? "arrow.turn.up.right" : entry.isDirectory ? "folder.fill" : "doc")
                .foregroundStyle(entry.isSymlink ? .secondary : entry.isDirectory ? FiuuuStyle.control : .secondary)
                .frame(width: 28)

            Button {
                guard entry.isDirectory, !entry.isSymlink else { return }
                remotePath = entry.path
                loadDirectory()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    Text(entry.isDirectory ? Copy.folder : byteCount(entry.size))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!entry.isDirectory || entry.isSymlink || isLoading)

            if !entry.isSymlink {
                Menu {
                    if !entry.isDirectory {
                        Button(Copy.download, systemImage: "arrow.down.doc") { download(entry) }
                    }
                    Button(Copy.rename, systemImage: "pencil") { beginNamePrompt(.rename(entry)) }
                    Button(Copy.deleteRemote, systemImage: "trash", role: .destructive) {
                        itemToDelete = entry
                        showingDeleteConfirmation = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Copy.text("Operacje na pliku", "File actions"))
                .disabled(isLoading)
            }
        }
    }

    private var namePromptSheet: some View {
        NavigationStack {
            Form {
                TextField(namePromptTitle, text: $nameInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle(namePromptTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Copy.cancel) { showingNamePrompt = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.save) { commitNamePrompt() }
                        .disabled(nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var namePromptTitle: String {
        switch namePrompt {
        case .folder: Copy.newFolder
        case .rename: Copy.rename
        }
    }

    private func probeOrLoad() {
        guard let port = UInt16(exactly: profile.port) else {
            showError(Copy.text("Nieprawidłowy port.", "The port is invalid."))
            return
        }
        if trustedHostKey != nil {
            loadDirectory()
            return
        }

        isLoading = true
        let host = profile.host
        Task {
            do {
                let fingerprint = try await Task.detached(priority: .userInitiated) {
                    try probeSftpHostKey(host: host, port: port)
                }.value
                activeAlert = RemoteBrowserAlert(kind: .firstTrust(fingerprint))
            } catch {
                present(error)
            }
            isLoading = false
        }
    }

    private func acceptFirstKey() {
        guard case .firstTrust(let fingerprint) = activeAlert?.kind else { return }
        do {
            try library.pinHostKey(fingerprint, for: profile)
            trustedHostKey = fingerprint
            activeAlert = nil
            loadDirectory()
        } catch {
            showError(Copy.genericError)
        }
    }

    private func acceptChangedKey() {
        guard case .changedKey(_, let presented) = activeAlert?.kind else { return }
        do {
            try library.pinHostKey(presented, for: profile)
            trustedHostKey = presented
            activeAlert = nil
            loadDirectory()
        } catch {
            showError(Copy.genericError)
        }
    }

    private func loadDirectory() {
        guard let port = UInt16(exactly: profile.port), let fingerprint = trustedHostKey else {
            probeOrLoad()
            return
        }
        let host = profile.host
        let username = profile.username
        let path = remotePath
        let auth: SftpAuth
        do {
            auth = makeSftpAuth(try library.credentials(for: profile))
        } catch {
            showError(Copy.text("Brak zapisanych danych logowania. Usuń i dodaj konto ponownie.", "Saved credentials are missing. Remove and add this server account again."))
            return
        }

        isLoading = true
        Task {
            do {
                let loadedEntries = try await Task.detached(priority: .userInitiated) {
                    try listSftp(
                        host: host,
                        port: port,
                        username: username,
                        auth: auth,
                        remotePath: path,
                        pinnedHostKey: fingerprint
                    )
                }.value
                entries = loadedEntries
                hasLoaded = true
            } catch {
                present(error)
            }
            isLoading = false
        }
    }

    private func navigateToParent() {
        guard remotePath != "/" else { return }
        let parent = (remotePath as NSString).deletingLastPathComponent
        remotePath = parent.isEmpty ? "/" : parent
        loadDirectory()
    }

    private func beginNamePrompt(_ prompt: RemoteNamePrompt) {
        namePrompt = prompt
        if case .rename(let entry) = prompt { nameInput = entry.name }
        else { nameInput = "" }
        showingNamePrompt = true
    }

    private func commitNamePrompt() {
        let name = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            showingNamePrompt = false
            showError(Copy.invalidRemoteName)
            return
        }
        let directory = remotePath
        let destinationDirectory = joinedPath(directory, name)
        showingNamePrompt = false
        switch namePrompt {
        case .folder:
            performRemoteAction {
                try createSftpDirectory(
                    host: $0.host,
                    port: $0.port,
                    username: $0.username,
                    auth: $0.auth,
                    remotePath: destinationDirectory,
                    pinnedHostKey: $0.fingerprint
                )
            }
        case .rename(let entry):
            performRemoteAction {
                try renameSftpItem(
                    host: $0.host,
                    port: $0.port,
                    username: $0.username,
                    auth: $0.auth,
                    remotePath: entry.path,
                    destinationName: name,
                    pinnedHostKey: $0.fingerprint
                )
            }
        }
    }

    private func delete(_ entry: RemoteEntry) {
        performRemoteAction {
            try deleteSftpItem(
                host: $0.host,
                port: $0.port,
                username: $0.username,
                auth: $0.auth,
                remotePath: entry.path,
                pinnedHostKey: $0.fingerprint
            )
        }
    }

    private func download(_ entry: RemoteEntry) {
        do {
            let destination = try localFiles.newDownloadDestination(named: entry.name)
            let transferID = transfers.begin(fileName: entry.name, direction: .download)
            performRemoteAction(refreshAfter: true, transferID: transferID) {
                try downloadSftpFile(
                    host: $0.host,
                    port: $0.port,
                    username: $0.username,
                    auth: $0.auth,
                    remotePath: entry.path,
                    localDestination: destination.path,
                    pinnedHostKey: $0.fingerprint
                )
            } completion: {
                try localFiles.registerDownloadedFile(named: entry.name, at: destination)
            }
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func handleUploadSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            isImportingUploads = true
            Task { @MainActor in
                defer { isImportingUploads = false }
                do {
                    let records = try await localFiles.importFiles(urls)
                    upload(records)
                } catch {
                    showError(error.localizedDescription)
                }
            }
        case .failure(let error):
            showError(error.localizedDescription)
        }
    }

    private func upload(_ records: [LocalFileRecord]) {
        guard !records.isEmpty else { return }
        isLoading = true
        Task {
            do {
                for record in records {
                    let transferID = transfers.begin(fileName: record.name, direction: .upload)
                    do {
                        let auth = makeSftpAuth(try library.credentials(for: profile))
                        let host = profile.host
                        guard let port = UInt16(exactly: profile.port), let fingerprint = trustedHostKey else {
                            throw ServerLibraryError.profileUnavailable
                        }
                        let username = profile.username
                        let source = localFiles.fileURL(for: record).path
                        let directory = remotePath
                        let name = record.name
                        try await Task.detached(priority: .userInitiated) {
                            try uploadSftpFile(
                                host: host,
                                port: port,
                                username: username,
                                auth: auth,
                                localPath: source,
                                remoteDirectory: directory,
                                remoteName: name,
                                pinnedHostKey: fingerprint
                            )
                        }.value
                        transfers.complete(transferID)
                    } catch {
                        transfers.fail(transferID, message: error.localizedDescription)
                        throw error
                    }
                }
                loadDirectory()
            } catch {
                present(error)
            }
            isLoading = false
        }
    }

    private func performRemoteAction(
        refreshAfter: Bool = true,
        transferID: UUID? = nil,
        operation: @escaping @Sendable (RemoteOperationCredentials) throws -> Void,
        completion: @escaping @MainActor () throws -> Void = {}
    ) {
        guard let port = UInt16(exactly: profile.port), let fingerprint = trustedHostKey else {
            if let transferID { transfers.fail(transferID, message: Copy.text("Nie można zweryfikować klucza serwera.", "The server key is not trusted.")) }
            probeOrLoad()
            return
        }
        let credentials: RemoteOperationCredentials
        do {
            credentials = RemoteOperationCredentials(
                host: profile.host,
                port: port,
                username: profile.username,
                auth: makeSftpAuth(try library.credentials(for: profile)),
                fingerprint: fingerprint
            )
        } catch {
            if let transferID { transfers.fail(transferID, message: Copy.text("Brak zapisanych danych logowania.", "Saved credentials are missing.")) }
            showError(Copy.text("Brak zapisanych danych logowania.", "Saved credentials are missing."))
            return
        }
        isLoading = true
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try operation(credentials)
                }.value
                try completion()
                if let transferID { transfers.complete(transferID) }
                if refreshAfter { loadDirectory() }
            } catch {
                if let transferID { transfers.fail(transferID, message: error.localizedDescription) }
                present(error)
            }
            isLoading = false
        }
    }

    private func present(_ error: Error) {
        switch error {
        case FiuuuError.HostKeyNeedsApproval(let fingerprint):
            activeAlert = RemoteBrowserAlert(kind: .firstTrust(fingerprint))
        case FiuuuError.HostKeyChanged(let expected, let presented):
            activeAlert = RemoteBrowserAlert(kind: .changedKey(expected: expected, presented: presented))
        case FiuuuError.AuthenticationRejected:
            showError(Copy.text("Logowanie odrzucone. Sprawdź login i dane logowania.", "The server rejected the login. Check the user name and credential."))
        case FiuuuError.OperationFailed(let message):
            showError(message)
        default:
            showError(error.localizedDescription)
        }
    }

    private func showError(_ message: String) {
        activeAlert = RemoteBrowserAlert(kind: .error(message))
    }

    private func joinedPath(_ directory: String, _ name: String) -> String {
        "\(directory.hasSuffix("/") ? String(directory.dropLast()) : directory)/\(name)"
    }

    private func makeSftpAuth(_ credentials: ServerCredentials) -> SftpAuth {
        SftpAuth(
            method: credentials.method == .password ? .password : .privateKey,
            secret: credentials.secret,
            passphrase: credentials.passphrase
        )
    }

    private func byteCount(_ size: UInt64?) -> String {
        guard let size else { return Copy.text("Rozmiar niedostępny", "Size unavailable") }
        return Int64(clamping: size).formatted(.byteCount(style: .file))
    }
}

private struct RemoteOperationCredentials: Sendable {
    let host: String
    let port: UInt16
    let username: String
    let auth: SftpAuth
    let fingerprint: String
}
