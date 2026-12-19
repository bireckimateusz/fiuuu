import Foundation

enum Copy {
    private static var isPolish: Bool {
        Locale.preferredLanguages.first?.hasPrefix("pl") == true
    }

    static func text(_ polish: String, _ english: String) -> String {
        isPolish ? polish : english
    }

    static var appName: String { "Fiuuu" }
    static var servers: String { text("Serwery", "Servers") }
    static var files: String { text("Pliki", "Files") }
    static var transfers: String { text("Transfery", "Transfers") }
    static var settings: String { text("Ustawienia", "Settings") }
    static var addFiles: String { text("Dodaj pliki z urządzenia", "Add files from this device") }
    static var copyingFiles: String { text("Kopiowanie plików…", "Copying files…") }
    static var localFiles: String { text("Na tym urządzeniu", "On this device") }
    static var remoteFiles: String { text("Serwer zdalny", "Remote server") }
    static var noServerTitle: String { text("Wybierz miejsce pracy", "Choose a workspace") }
    static var noServerMessage: String { text("Dodaj profil serwera, aby zachować go obok plików z urządzenia. Pliki możesz już teraz dodać z aplikacji Pliki.", "Add a server profile to keep it beside your on-device files. You can already import files from the Files app.") }
    static var noLocalFiles: String { text("Pliki dodane z aplikacji Pliki pojawią się tutaj.", "Files you add from the Files app will appear here.") }
    static var connectPrompt: String { text("Połączenia zdalne nie są jeszcze podłączone.", "Remote connections are not wired up yet.") }
    static var sftpOnlyStatus: String { text("Połączenie SFTP", "SFTP connection") }
    static var protocolNotReady: String { text("Obsługa FTP i FTPS nie jest jeszcze gotowa.", "FTP and FTPS connections are not available yet.") }
    static var connectToServer: String { text("Połącz z serwerem", "Connect to server") }
    static var refresh: String { text("Odśwież", "Refresh") }
    static var parentFolder: String { text("Folder nadrzędny", "Parent folder") }
    static var emptyRemoteFolder: String { text("Ten folder jest pusty.", "This folder is empty.") }
    static var folder: String { text("Folder", "Folder") }
    static var loading: String { text("Łączenie…", "Connecting…") }
    static var trustHostTitle: String { text("Sprawdź klucz serwera", "Check the server key") }
    static var trustHostMessage: String { text("Przed logowaniem Fiuuu pokazuje klucz hosta bez wysyłania hasła. Potwierdź odcisk z administratorem serwera.", "Fiuuu reads the host key before logging in and sends no password. Verify this fingerprint with the server administrator.") }
    static var trustHostAction: String { text("Zaufaj i połącz", "Trust and connect") }
    static var hostKeyChangedTitle: String { text("Klucz serwera się zmienił", "The server key changed") }
    static var hostKeyChangedMessage: String { text("Nie łączymy się automatycznie. Sprawdź nowy odcisk z administratorem przed aktualizacją zaufanego klucza.", "Fiuuu stopped the connection. Verify the new fingerprint with the server administrator before updating the trusted key.") }
    static var updateTrustedKey: String { text("Potwierdzam zmianę klucza", "I verified the change") }
    static var newFolder: String { text("Nowy folder", "New folder") }
    static var folderName: String { text("Nazwa folderu", "Folder name") }
    static var upload: String { text("Wyślij", "Upload") }
    static var download: String { text("Pobierz", "Download") }
    static var rename: String { text("Zmień nazwę", "Rename") }
    static var newName: String { text("Nowa nazwa", "New name") }
    static var deleteRemote: String { text("Usuń z serwera", "Delete from server") }
    static var deleteRemoteConfirmation: String { text("Usunąć ten element z serwera?", "Delete this item from the server?") }
    static var operationFailedTitle: String { text("Nie udało się wykonać operacji", "Operation failed") }
    static var invalidRemoteName: String { text("Nazwa musi być pojedynczym elementem ścieżki.", "Enter a single file or folder name without a slash.") }
    static var authenticationPassword: String { text("Hasło", "Password") }
    static var authenticationPrivateKey: String { text("Klucz prywatny SSH", "SSH private key") }
    static var importPrivateKey: String { text("Wybierz klucz prywatny", "Choose a private key") }
    static var privateKeyPassphrase: String { text("Hasło do klucza (opcjonalne)", "Key passphrase (optional)") }
    static var privateKeyImported: String { text("Klucz jest wybrany. Po zapisaniu konta trafi do pęku kluczy.", "Key selected. It will be stored in Keychain when you save this account.") }
    static var privateKeyWarning: String { text("Zaimportowany klucz jest chroniony przez pęk kluczy, ale nie przez Secure Enclave.", "An imported key is protected by Keychain, not by the Secure Enclave.") }
    static var invalidPrivateKeyFile: String { text("Wybierz plik klucza SSH w formacie tekstowym do 1 MB.", "Choose an SSH private key text file up to 1 MB.") }
    static var operationSucceeded: String { text("Gotowe", "Done") }
    static var noTransfersTitle: String { text("Brak transferów", "No transfers") }
    static var noTransfersMessage: String { text("Rozpoczęte wysyłanie i pobieranie będzie widoczne w tym miejscu.", "Uploads and downloads will appear here when started.") }
    static var photographersTitle: String { text("Dla fotografów sportowych", "For sports photographers") }
    static var finishotOfferTitle: String { text("Finishot Lifetime", "Finishot Lifetime") }
    static var finishotOfferMessage: String { text("Rabat $9 na pakiet Lifetime za $169 będzie dostępny po uruchomieniu osobnego checkoutu.", "The $9 discount on the $169 Lifetime plan will be available when the dedicated checkout is live.") }
    static var finishotOfferPending: String { text("Oferta w przygotowaniu", "Offer in preparation") }
    static var privacyTitle: String { text("Prywatność i bezpieczeństwo", "Privacy and security") }
    static var noAccountService: String { text("Bez konta Fiuuu i serwera pośredniczącego.", "No Fiuuu account or relay server.") }
    static var oneTimeAppPurchase: String { text("$9 · jednorazowy zakup w App Store · bez subskrypcji", "$9 · one-time App Store purchase · no subscription") }
    static var addServer: String { text("Dodaj serwer", "Add server") }
    static var noServersTitle: String { text("Twoje serwery w jednym miejscu", "Your servers, in one place") }
    static var noServersMessage: String { text("Zapisz połączenie, aby szybko wracać do swoich plików.", "Save a connection to get back to your files quickly.") }
    static var addFirstServer: String { text("Dodaj pierwszy serwer", "Add your first server") }
    static var profile: String { text("Konto serwera", "Server account") }
    static var connection: String { text("Połączenie", "Connection") }
    static var name: String { text("Nazwa", "Name") }
    static var host: String { text("Host", "Host") }
    static var port: String { text("Port", "Port") }
    static var username: String { text("Użytkownik", "Username") }
    static var password: String { text("Hasło", "Password") }
    static var protocolName: String { text("Protokół", "Protocol") }
    static var authentication: String { text("Logowanie", "Authentication") }
    static var remoteFolder: String { text("Folder początkowy", "Starting folder") }
    static var save: String { text("Zapisz", "Save") }
    static var cancel: String { text("Anuluj", "Cancel") }
    static var delete: String { text("Usuń konto", "Delete account") }
    static var deleteConfirmation: String { text("Usunąć konto?", "Delete account?") }
    static var deleteMessage: String { text("Zapisane dane logowania również zostaną usunięte z pęku kluczy.", "Saved credentials will also be removed from Keychain.") }
    static var secureStorage: String { text("Hasła, klucze i passphrase są przechowywane w pęku kluczy.", "Passwords, keys, and passphrases are stored in Keychain.") }
    static var serverDetails: String { text("Szczegóły serwera", "Server details") }
    static var secureConnection: String { text("Szyfrowane połączenie", "Encrypted connection") }
    static var protocolEncrypted: String { text("SFTP i FTPS wymagają szyfrowanej transmisji podczas połączenia.", "SFTP and FTPS require encrypted transport when connected.") }
    static var ftpWarningTitle: String { text("FTP przesyła dane bez szyfrowania", "FTP sends data without encryption") }
    static var ftpWarningMessage: String { text("Hasło i pliki będą widoczne dla osób w tej samej sieci. Włącz FTP tylko dla tego serwera, jeśli ufasz sieci i serwer tego wymaga.", "Your password and files will be visible to others on the network. Enable FTP only for this server when you trust the network and the server requires it.") }
    static var ftpEnable: String { text("Rozumiem — włącz FTP", "I understand — enable FTP") }
    static var protocolFTP: String { "FTP" }
    static var protocolSFTP: String { "SFTP" }
    static var protocolFTPS: String { text("FTPS (jawny)", "FTPS (explicit)") }
    static var protocolFTPSImplicit: String { text("FTPS (niejawny)", "FTPS (implicit)") }
    static var hostExample: String { text("np. serwer.example.com", "e.g. server.example.com") }
    static var nameExample: String { text("np. Mój hosting", "e.g. My hosting") }
    static var folderExample: String { text("/public_html", "/public_html") }
    static var validationTitle: String { text("Uzupełnij dane połączenia", "Complete the connection details") }
    static var validationMessage: String { text("Podaj nazwę, host, prawidłowy port, użytkownika i dane logowania.", "Enter a name, host, valid port, username, and a credential.") }
    static var keychainErrorTitle: String { text("Nie udało się bezpiecznie zapisać danych logowania", "Couldn’t securely save the credential") }
    static var genericError: String { text("Spróbuj ponownie.", "Please try again.") }
    static var account: String { text("Konto", "Account") }
    static var address: String { text("Adres", "Address") }
    static var path: String { text("Ścieżka", "Path") }
    static var security: String { text("Bezpieczeństwo", "Security") }
    static var tapToAdd: String { text("Dodaj konto, aby rozpocząć", "Add an account to get started") }
}
