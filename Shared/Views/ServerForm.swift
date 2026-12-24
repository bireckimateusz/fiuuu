import SwiftUI
import UniformTypeIdentifiers

/// The details of one server. New and existing servers use the same form.
struct ServerForm: View {
    let library: ServerLibrary
    @Binding var draft: ServerDraft
    @State private var isImportingKey = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Field(tr("Nazwa", "Name")) {
                    TextField(tr("Nazwa", "Name"), text: $draft.profile.name, prompt: Text(tr("Opcjonalnie", "Optional")))
                }
                Picker(tr("Protokół", "Protocol"), selection: protocolType) {
                    ForEach(ServerProtocol.allCases) { Text($0.title).tag($0) }
                }
                if draft.profile.protocolType == .ftp { plainFTPWarning }
            }

            Section(tr("Adres", "Address")) {
                Field("Host") {
                    TextField("Host", text: $draft.profile.host, prompt: Text("ftp.example.com"))
                        .plainTextEntry(.address)
                }
                Field("Port") {
                    TextField("Port", value: $draft.profile.port, format: .number.grouping(.never))
                        .plainTextEntry(.number)
                }
                Field(tr("Folder startowy", "Starting folder")) {
                    TextField(tr("Folder startowy", "Starting folder"), text: $draft.profile.startFolder, prompt: Text(tr("Opcjonalnie", "Optional")))
                        .plainTextEntry(.path)
                }
            }

            Section {
                Field(tr("Użytkownik", "Username")) {
                    TextField(tr("Użytkownik", "Username"), text: $draft.profile.username, prompt: Text(tr("Wymagany", "Required")))
                        .plainTextEntry(.path)
                }
                if draft.profile.protocolType == .sftp {
                    Picker(tr("Metoda", "Method"), selection: $draft.profile.signInMethod) {
                        ForEach(SignInMethod.allCases.filter { $0 != .deviceKey || DeviceKey.isSupported }) { Text($0.title).tag($0) }
                    }
                }
                switch draft.method {
                case .password: passwordField
                case .privateKey: privateKeyFields
                case .deviceKey: DeviceKeyRows()
                }
            } header: {
                Text(tr("Logowanie", "Sign in"))
            } footer: {
                Text(secretNote).footer()
            }

            Section {
                Toggle(tr("Serwer nie pozwala zmieniać nazw", "The server does not allow renaming"), isOn: $draft.profile.writesDirectly)
            } footer: {
                Text(tr("Włącz, jeśli serwer agencji odrzuca wysłane pliki. Przerwane wysyłanie zacznie się wtedy od początku.", "Turn this on if an agency server rejects your uploads. An interrupted upload then starts from the beginning.")).footer()
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isImportingKey, allowedContentTypes: [.item], onCompletion: importKey)
        .alert(tr("Nie udało się dodać klucza", "The key could not be added"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
    }

    private var protocolType: Binding<ServerProtocol> {
        Binding(get: { draft.profile.protocolType }, set: { new in
            if draft.profile.port == draft.profile.protocolType.defaultPort { draft.profile.port = new.defaultPort }
            draft.profile.protocolType = new
        })
    }

    @ViewBuilder private var plainFTPWarning: some View {
        Label(tr("FTP nie szyfruje. Każdy w tej samej sieci może odczytać hasło i pliki. Jeśli serwer ma SFTP lub FTPS, wybierz jedno z nich.", "FTP is not encrypted. Anyone on the same network can read the password and the files. If the server offers SFTP or FTPS, choose one of them."), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(Color.alarm)
        Toggle(tr("Rozumiem i chcę używać FTP", "I understand and want to use FTP"), isOn: $draft.profile.allowsPlainFTP)
    }

    private var passwordField: some View {
        Field(tr("Hasło", "Password")) {
            SecureField(tr("Hasło", "Password"), text: $draft.password, prompt: Text(library.hasSecret(.password, for: draft.profile) ? tr("Zapisane", "Saved") : tr("Wymagane", "Required")))
                .textContentType(.password)
        }
    }

    @ViewBuilder private var privateKeyFields: some View {
        if let key = draft.keyInfo {
            LabeledContent(key.algorithm) {
                Text(key.fingerprint).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            }
        } else if library.hasSecret(.privateKey, for: draft.profile) {
            LabeledContent(tr("Klucz", "Key"), value: tr("Zapisany", "Saved"))
        }
        Field(tr("Hasło do klucza", "Key passphrase")) {
            SecureField(tr("Hasło do klucza", "Key passphrase"), text: $draft.passphrase, prompt: Text(tr("Jeśli klucz je ma", "If the key has one")))
        }
        Button(tr("Wybierz plik klucza…", "Choose a Key File…")) { isImportingKey = true }
    }

    private var secretNote: String {
        switch draft.method {
        case .password where draft.password.isEmpty && library.hasSecretForAnotherPlace(.password, for: draft.profile):
            tr("Zapisane hasło jest dla poprzedniego protokołu, adresu lub użytkownika. Wpisz je jeszcze raz, żeby użyć go tutaj.", "The saved password is for the previous protocol, address or username. Enter it again to use it here.")
        case .password, .privateKey:
            tr("Fiuuu trzyma hasła i klucze tylko w pęku kluczy Apple.", "Fiuuu keeps passwords and keys only in the Apple keychain.")
        case .deviceKey:
            tr("Klucz powstaje w układzie Secure Enclave i nie da się go skopiować, także z Fiuuu. Dodaj część publiczną do pliku ~/.ssh/authorized_keys na serwerze.", "The key is made in the Secure Enclave and cannot be copied, not even by Fiuuu. Add its public half to ~/.ssh/authorized_keys on the server.")
        }
    }

    private func importKey(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            guard try FileFacts(url).size < 100_000 else { throw FiuuuError.KeyUnreadable }
            let text = try String(contentsOf: url, encoding: .utf8)
            do {
                draft.keyInfo = try describePrivateKey(text: text, passphrase: draft.passphrase)
            } catch FiuuuError.KeyPassphraseNeeded where draft.passphrase.isEmpty {
                // The passphrase can be typed after choosing the file. Saving checks both together.
                draft.keyInfo = nil
            }
            draft.privateKey = text
        } catch {
            problem = explain(error)
        }
    }
}

struct ServerDraft: Identifiable {
    var profile: ServerProfile
    var password = ""
    var privateKey: String?
    var passphrase = ""
    var keyInfo: PublicKeyInfo?
    let isNew: Bool

    var id: UUID { profile.id }

    init(_ profile: ServerProfile? = nil) {
        self.profile = profile ?? ServerProfile()
        isNew = profile == nil
    }

    var method: SignInMethod { profile.protocolType == .sftp ? profile.signInMethod : .password }

    @MainActor
    func hasChanges(in library: ServerLibrary) -> Bool {
        if !password.isEmpty || !passphrase.isEmpty || privateKey != nil { return true }
        if let saved = library.profile(id) { return profile != saved }
        return !profile.name.isEmpty || !profile.host.isEmpty || !profile.username.isEmpty
    }

    /// The first thing that still has to be filled in.
    @MainActor
    func missing(in library: ServerLibrary) -> String? {
        if profile.host.trimmingCharacters(in: .whitespaces).isEmpty { return tr("Wpisz adres serwera.", "Enter the server address.") }
        if !(1...65_535).contains(profile.port) { return tr("Port to liczba od 1 do 65535.", "The port is a number from 1 to 65535.") }
        if profile.username.isEmpty { return tr("Wpisz nazwę użytkownika.", "Enter the username.") }
        if profile.protocolType == .ftp, !profile.allowsPlainFTP { return tr("Potwierdź, że chcesz używać FTP bez szyfrowania.", "Confirm that you want to use FTP without encryption.") }
        switch method {
        case .password where password.isEmpty && !library.hasSecret(.password, for: profile): return tr("Wpisz hasło.", "Enter the password.")
        case .privateKey where privateKey == nil && !library.hasSecret(.privateKey, for: profile): return tr("Wybierz plik klucza SSH.", "Choose an SSH key file.")
        default: return nil
        }
    }

    @MainActor
    func save(in library: ServerLibrary) throws {
        var profile = profile
        profile.signInMethod = method
        var secrets = NewSecrets()
        switch method {
        case .password:
            if !password.isEmpty { secrets.password = password }
        case .privateKey:
            if let privateKey {
                _ = try describePrivateKey(text: privateKey, passphrase: passphrase)
                secrets.privateKey = privateKey
                secrets.passphrase = passphrase
            } else if !passphrase.isEmpty {
                secrets.passphrase = passphrase
            }
        case .deviceKey:
            guard try DeviceKey.load() != nil else { throw AppError.deviceKeyMissing }
        }
        try library.save(profile, secrets: secrets)
    }
}

/// Creates and shows the public half of the device's own key.
struct DeviceKeyRows: View {
    @State private var publicKey: PublicKeyInfo?
    @State private var problem: String?
    @State private var isCopied = false

    var body: some View {
        Group {
            if let publicKey {
                ExactText(publicKey.authorizedKey).font(.caption.monospaced())
                Button(isCopied ? tr("Skopiowano", "Copied") : tr("Kopiuj klucz publiczny", "Copy Public Key"), systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    copyText(publicKey.authorizedKey)
                    isCopied = true
                }
            } else {
                Button(tr("Utwórz klucz tego urządzenia", "Create This Device’s Key"), systemImage: "key") { show { try DeviceKey.loadOrCreate() } }
            }
            if let problem { Text(problem).foregroundStyle(Color.alarm) }
        }
        .onAppear { show { try DeviceKey.load() } }
    }

    private func show(_ load: () throws -> DeviceKey?) {
        do {
            publicKey = try load()?.publicKey(comment: "Fiuuu \(deviceName)")
            problem = nil
        } catch {
            problem = explain(error)
        }
    }

    private var deviceName: String {
        #if os(iOS)
        UIDevice.current.model
        #else
        "Mac"
        #endif
    }
}

@MainActor
func copyText(_ text: String) {
    #if os(iOS)
    UIPasteboard.general.string = text
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

enum PlainEntry { case address, number, path }

extension View {
    /// Turns off everything that would "correct" technical text.
    @ViewBuilder
    func plainTextEntry(_ kind: PlainEntry) -> some View {
        #if os(iOS)
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(kind == .address ? .URL : kind == .number ? .numberPad : .default)
        #else
        autocorrectionDisabled()
        #endif
    }
}

extension Binding where Value == Bool {
    /// True while there is a value to show; clears it when dismissed.
    static func present<Wrapped: Sendable>(_ value: Binding<Wrapped?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
