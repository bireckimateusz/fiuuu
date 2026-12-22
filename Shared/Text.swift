import Foundation

private let isPolish = Bundle.main.preferredLocalizations.first?.hasPrefix("pl") ?? false

/// Every text in the app is written in both languages where it is used.
func tr(_ polish: String, _ english: String) -> String {
    isPolish ? polish : english
}

/// Polish has three plural forms: 1 plik, 2 pliki, 5 plików.
func count(_ number: Int, _ polish: (one: String, few: String, many: String), _ english: (one: String, many: String)) -> String {
    guard isPolish else { return "\(number) \(number == 1 ? english.one : english.many)" }
    let isFew = (2...4).contains(number % 10) && !(12...14).contains(number % 100)
    return "\(number) \(number == 1 ? polish.one : isFew ? polish.few : polish.many)"
}

func fileCount(_ number: Int) -> String {
    count(number, ("plik", "pliki", "plików"), ("file", "files"))
}

func itemCount(_ number: Int) -> String {
    count(number, ("element", "elementy", "elementów"), ("item", "items"))
}

extension UInt64 {
    var fileSize: String { Int64(clamping: self).formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

extension [UInt64] {
    /// Servers report any size they like, so the sum must not overflow.
    var total: UInt64 { reduce(0) { $0.addingReportingOverflow($1).overflow ? .max : $0 + $1 } }
}

extension String {
    /// A name for the screen. Characters that reverse or hide text could show `gpj.exe` as `exe.jpg`.
    var shown: String {
        String(String.UnicodeScalarView(unicodeScalars.map { scalar in
            switch scalar.value {
            case 0..<0x20, 0x7F..<0xA0, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: "\u{FFFD}"
            default: scalar
            }
        }))
    }
}

/// What failed and what to do about it, for any error the app can meet.
func explain(_ error: Error) -> String {
    switch error {
    case let error as FiuuuError: explain(error)
    case let error as AppError: error.text
    default: error.localizedDescription
    }
}

private func explain(_ error: FiuuuError) -> String {
    switch error {
    case .InvalidAddress:
        tr("Adres serwera, port albo nazwa użytkownika są nieprawidłowe. Popraw dane serwera.", "The server address, port or username is not valid. Correct the server details.")
    case .InvalidPath:
        tr("Nazwa nie może być pusta ani zawierać ukośnika.", "The name cannot be empty or contain a slash.")
    case .HostUnreachable:
        tr("Nie można połączyć się z serwerem. Sprawdź internet, adres i port.", "Cannot reach the server. Check your connection, the address and the port.")
    case .TimedOut:
        tr("Serwer nie odpowiedział na czas. Spróbuj ponownie.", "The server did not answer in time. Try again.")
    case .ConnectionLost:
        tr("Połączenie zostało przerwane. Spróbuj ponownie.", "The connection was lost. Try again.")
    case .IdentityUnknown:
        tr("Tożsamość serwera nie jest jeszcze potwierdzona. Otwórz ten serwer i sprawdź odcisk.", "The server identity is not confirmed yet. Open this server and check the fingerprint.")
    case .IdentityChanged:
        tr("Serwer przedstawił inną tożsamość niż zwykle. Otwórz ten serwer i sprawdź odcisk.", "The server presented a different identity than usual. Open this server and check the fingerprint.")
    case .EncryptionUnavailable:
        tr("Serwer nie obsługuje szyfrowania FTPS. Hasło nie zostało wysłane. Zapytaj administratora o SFTP lub FTPS. Zwykłe FTP możesz włączyć w danych serwera.", "The server does not support FTPS encryption. The password was not sent. Ask the administrator about SFTP or FTPS. You can allow plain FTP in the server’s details.")
    case .EncryptionFailed(let detail):
        tr("Nie udało się nawiązać bezpiecznego połączenia (\(detail)).", "A secure connection could not be set up (\(detail)).")
    case .AuthenticationRejected:
        tr("Serwer odrzucił logowanie. Sprawdź użytkownika i hasło lub klucz.", "The server rejected the login. Check the username and the password or key.")
    case .KeyUnreadable:
        tr("Nie udało się odczytać klucza. Sprawdź plik i hasło do klucza.", "The key could not be read. Check the file and its passphrase.")
    case .KeyPassphraseNeeded:
        tr("Ten klucz jest chroniony hasłem. Wpisz hasło do klucza.", "This key is protected. Enter its passphrase.")
    case .KeyUnsupported:
        tr("Ten klucz jest za słaby albo ma nieobsługiwany typ. Użyj Ed25519, ECDSA lub RSA od 2048 bitów.", "This key is too weak or its type is not supported. Use Ed25519, ECDSA or RSA of at least 2048 bits.")
    case .SignerFailed:
        tr("Klucz w Secure Enclave nie podpisał logowania. Odblokuj urządzenie i spróbuj ponownie.", "The Secure Enclave key did not sign the login. Unlock the device and try again.")
    case .NotFound:
        tr("Tego pliku lub folderu już nie ma. Odśwież listę.", "This file or folder no longer exists. Refresh the list.")
    case .PermissionDenied:
        tr("Serwer odmówił dostępu. Konto nie ma uprawnień do tej operacji.", "The server denied access. The account is not allowed to do this.")
    case .AlreadyExists:
        tr("Element o tej nazwie już istnieje.", "An item with this name already exists.")
    case .Unsupported:
        tr("Serwer nie obsługuje tej operacji.", "The server does not support this operation.")
    case .ServerRefused(let detail):
        tr("Serwer odrzucił operację: \(detail)", "The server refused the operation: \(detail)")
    case .LocalFile(let detail):
        tr("Nie można użyć pliku na tym urządzeniu: \(detail)", "A file on this device could not be used: \(detail)")
    case .SizeMismatch:
        tr("Rozmiar pliku po transferze się nie zgadza. Wyślij go ponownie.", "The file size does not match after the transfer. Transfer it again.")
    case .Cancelled:
        tr("Przerwano.", "Cancelled.")
    }
}
