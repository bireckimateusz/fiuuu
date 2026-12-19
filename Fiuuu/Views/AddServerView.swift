import SwiftUI
import UniformTypeIdentifiers

private enum AddServerAlert: String, Identifiable {
    case ftpWarning
    case validation
    case saveFailure
    case keyImportFailure

    var id: String { rawValue }
}

@MainActor
struct AddServerView: View {
    let library: ServerLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var password = ""
    @State private var authenticationMethod: ServerAuthentication = .password
    @State private var privateKeyText = ""
    @State private var privateKeyPassphrase = ""
    @State private var privateKeyFileName: String?
    @State private var showingPrivateKeyImporter = false
    @State private var remotePath = "/"
    @State private var protocolType: ServerProtocol = .sftp
    @State private var ftpConsentRecorded = false
    @State private var activeAlert: AddServerAlert?

    var body: some View {
        NavigationStack {
            Form {
                Section(Copy.profile) {
                    TextField(Copy.nameExample, text: $name)
                        .textContentType(.organizationName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                    protocolPicker
                    if protocolType == .ftp {
                        ftpWarning
                    }
                }

                Section {
                    TextField(Copy.hostExample, text: $host)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(Copy.port, text: $port)
                        .keyboardType(.numberPad)
                    TextField(Copy.username, text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if protocolType == .sftp {
                        Picker(Copy.authentication, selection: $authenticationMethod) {
                            Text(Copy.authenticationPassword).tag(ServerAuthentication.password)
                            Text(Copy.authenticationPrivateKey).tag(ServerAuthentication.privateKey)
                        }
                    }
                    if protocolType != .sftp || authenticationMethod == .password {
                        SecureField(Copy.password, text: $password)
                            .textContentType(.password)
                    } else {
                        Button {
                            showingPrivateKeyImporter = true
                        } label: {
                            Label(privateKeyFileName ?? Copy.importPrivateKey, systemImage: "key.horizontal")
                        }
                        if !privateKeyText.isEmpty {
                            Label(Copy.privateKeyImported, systemImage: "checkmark.shield")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        SecureField(Copy.privateKeyPassphrase, text: $privateKeyPassphrase)
                            .textContentType(.password)
                        Text(Copy.privateKeyWarning)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    TextField(Copy.folderExample, text: $remotePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(Copy.connection)
                } footer: {
                    Text(Copy.secureStorage)
                }
            }
            .navigationTitle(Copy.addServer)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Copy.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.save, action: saveProfile)
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: protocolType) { oldValue, newValue in
                if port == String(oldValue.defaultPort) {
                    port = String(newValue.defaultPort)
                }
                if newValue != .sftp {
                    authenticationMethod = .password
                    privateKeyText = ""
                    privateKeyPassphrase = ""
                    privateKeyFileName = nil
                }
            }
            .onChange(of: authenticationMethod) { _, newValue in
                if newValue == .password {
                    privateKeyText = ""
                    privateKeyPassphrase = ""
                    privateKeyFileName = nil
                } else {
                    password = ""
                }
            }
            .fileImporter(
                isPresented: $showingPrivateKeyImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false,
                onCompletion: handlePrivateKeyImport
            )
            .alert(item: $activeAlert) { alert in
                switch alert {
                case .ftpWarning:
                    Alert(
                        title: Text(Copy.ftpWarningTitle),
                        message: Text(Copy.ftpWarningMessage),
                        primaryButton: .destructive(Text(Copy.ftpEnable)) {
                            ftpConsentRecorded = true
                            protocolType = .ftp
                        },
                        secondaryButton: .cancel(Text(Copy.cancel))
                    )
                case .validation:
                    Alert(
                        title: Text(Copy.validationTitle),
                        message: Text(Copy.validationMessage),
                        dismissButton: .default(Text("OK"))
                    )
                case .saveFailure:
                    Alert(
                        title: Text(Copy.keychainErrorTitle),
                        message: Text(Copy.genericError),
                        dismissButton: .default(Text("OK"))
                    )
                case .keyImportFailure:
                    Alert(
                        title: Text(Copy.text("Nie można odczytać klucza", "Couldn’t read the key")),
                        message: Text(Copy.invalidPrivateKeyFile),
                        dismissButton: .default(Text("OK"))
                    )
                }
            }
        }
    }

    private var protocolPicker: some View {
        Picker(Copy.protocolName, selection: Binding(
            get: { protocolType },
            set: { selected in
                if selected == .ftp && !ftpConsentRecorded {
                    activeAlert = .ftpWarning
                } else {
                    protocolType = selected
                }
            }
        )) {
            ForEach(ServerProtocol.allCases) { item in
                Text(item.title).tag(item)
            }
        }
    }

    private var ftpWarning: some View {
        Label {
            VStack(alignment: .leading, spacing: 5) {
                Text(Copy.ftpWarningTitle)
                    .font(.subheadline.weight(.semibold))
                Text(Copy.ftpWarningMessage)
                    .font(.footnote)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .foregroundStyle(.red)
        .padding(.vertical, 5)
    }

    private func saveProfile() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPort = Int(port)
        let authMethod = protocolType == .sftp ? authenticationMethod : .password
        let secret = authMethod == .password ? password : privateKeyText
        guard !cleanName.isEmpty,
              !cleanHost.isEmpty,
              let parsedPort,
              (1...65_535).contains(parsedPort),
              !cleanUsername.isEmpty,
              !secret.isEmpty,
              protocolType != .ftp || ftpConsentRecorded else {
            activeAlert = .validation
            return
        }

        let cleanPath = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = ServerProfile(
            name: cleanName,
            host: cleanHost,
            port: parsedPort,
            username: cleanUsername,
            protocolType: protocolType,
            authenticationMethod: authMethod,
            remotePath: cleanPath.isEmpty ? "/" : cleanPath,
            ftpConsentRecorded: protocolType == .ftp && ftpConsentRecorded
        )

        do {
            let passphrase = authMethod == .privateKey ? privateKeyPassphrase : nil
            try library.add(profile, secret: secret, passphrase: passphrase)
            password = ""
            privateKeyText = ""
            privateKeyPassphrase = ""
            privateKeyFileName = nil
            dismiss()
        } catch {
            activeAlert = .saveFailure
        }
    }

    private func handlePrivateKeyImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                guard values.isDirectory != true, let size = values.fileSize, size > 0, size <= 1_048_576,
                      let key = String(data: try Data(contentsOf: url), encoding: .utf8) else {
                    activeAlert = .keyImportFailure
                    return
                }
                privateKeyText = key
                privateKeyFileName = url.lastPathComponent
            } catch {
                activeAlert = .keyImportFailure
            }
        case .failure(let error):
            if (error as NSError).code != CocoaError.userCancelled.rawValue {
                activeAlert = .keyImportFailure
            }
        }
    }
}
