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
    static var localFiles: String { text("Na tym urządzeniu", "On this device") }
    static var remoteFiles: String { text("Serwer zdalny", "Remote server") }
    static var noServerTitle: String { text("Wybierz miejsce pracy", "Choose a workspace") }
    static var noServerMessage: String { text("Dodaj profil serwera, aby zachować go obok plików z urządzenia. Pliki możesz już teraz dodać z aplikacji Pliki.", "Add a server profile to keep it beside your on-device files. You can already import files from the Files app.") }
    static var noLocalFiles: String { text("Pliki dodane z aplikacji Pliki pojawią się tutaj.", "Files you add from the Files app will appear here.") }
    static var connectPrompt: String { text("Połączenia zdalne nie są jeszcze podłączone.", "Remote connections are not wired up yet.") }
    static var noTransfersTitle: String { text("Brak transferów", "No transfers") }
    static var noTransfersMessage: String { text("Rozpoczęte wysyłanie i pobieranie będzie widoczne w tym miejscu.", "Uploads and downloads will appear here when started.") }
    static var photographersTitle: String { text("Dla fotografów sportowych", "For sports photographers") }
    static var finishotOfferTitle: String { text("Finishot Lifetime", "Finishot Lifetime") }
    static var finishotOfferMessage: String { text("Przygotowujemy osobny checkout z rabatem $9 na pakiet Lifetime.", "A separate checkout is being prepared with $9 off the Lifetime plan.") }
    static var openFinishot: String { text("Odwiedź finishot.win", "Visit finishot.win") }
    static var privacyTitle: String { text("Prywatność i bezpieczeństwo", "Privacy and security") }
    static var noAccountService: String { text("Bez konta Fiuuu i serwera pośredniczącego.", "No Fiuuu account or relay server.") }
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
    static var deleteMessage: String { text("Zapisane hasło również zostanie usunięte z pęku kluczy.", "The saved password will also be removed from Keychain.") }
    static var secureStorage: String { text("Hasła są przechowywane wyłącznie w pęku kluczy.", "Passwords are stored only in Keychain.") }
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
    static var validationMessage: String { text("Podaj nazwę, host, prawidłowy port, użytkownika i hasło.", "Enter a name, host, valid port, username, and password.") }
    static var keychainErrorTitle: String { text("Nie udało się bezpiecznie zapisać hasła", "Couldn’t securely save the password") }
    static var genericError: String { text("Spróbuj ponownie.", "Please try again.") }
    static var account: String { text("Konto", "Account") }
    static var address: String { text("Adres", "Address") }
    static var path: String { text("Ścieżka", "Path") }
    static var security: String { text("Bezpieczeństwo", "Security") }
    static var tapToAdd: String { text("Dodaj konto, aby rozpocząć", "Add an account to get started") }
}
