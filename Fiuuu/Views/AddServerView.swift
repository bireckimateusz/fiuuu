import SwiftUI

private enum AddServerAlert: String, Identifiable {
    case ftpWarning
    case validation
    case saveFailure

    var id: String { rawValue }
}

struct AddServerView: View {
    let library: ServerLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var password = ""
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

                Section(Copy.connection) {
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
                    SecureField(Copy.password, text: $password)
                        .textContentType(.password)
                    TextField(Copy.folderExample, text: $remotePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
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
            }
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
        guard !cleanName.isEmpty,
              !cleanHost.isEmpty,
              let parsedPort,
              (1...65_535).contains(parsedPort),
              !cleanUsername.isEmpty,
              !password.isEmpty,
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
            remotePath: cleanPath.isEmpty ? "/" : cleanPath,
            ftpConsentRecorded: protocolType == .ftp && ftpConsentRecorded
        )

        do {
            try library.add(profile, password: password)
            dismiss()
        } catch {
            activeAlert = .saveFailure
        }
    }
}
