import Foundation

enum AppError: Error, Equatable {
    case credentialMissing
    case addressChanged
    case plainFTPNotAllowed
    case deviceKeyMissing
    case keychain(OSStatus)
    case storageUnreadable
    case tooLargeToEdit
    case notText
    case changedOnServer
    case nothingToImport
    case unreadableImport

    var text: String {
        switch self {
        case .credentialMissing:
            tr("Brakuje hasła lub klucza do tego serwera. Uzupełnij je w danych serwera.", "The password or key for this server is missing. Add it in the server details.")
        case .addressChanged:
            tr("Adres tego serwera się zmienił, więc zapisane hasło nie zostało wysłane. Wpisz je ponownie w danych serwera.", "The address of this server changed, so the saved password was not sent. Enter it again in the server details.")
        case .plainFTPNotAllowed:
            tr("Ten serwer używa nieszyfrowanego FTP. Potwierdź to w danych serwera, zanim się połączysz.", "This server uses unencrypted FTP. Confirm this in the server details before you connect.")
        case .deviceKeyMissing:
            tr("Na tym urządzeniu nie ma jeszcze klucza Fiuuu. Utwórz go w danych serwera i dodaj na serwerze.", "This device has no Fiuuu key yet. Create it in the server details and add it on the server.")
        case .keychain(let status):
            tr("Pęk kluczy odmówił dostępu (kod \(status)). Odblokuj urządzenie i spróbuj ponownie.", "The keychain refused access (code \(status)). Unlock the device and try again.")
        case .storageUnreadable:
            tr("Nie udało się odczytać listy serwerów. Uruchom aplikację ponownie.", "The server list could not be read. Restart the app.")
        case .tooLargeToEdit:
            tr("Ten plik jest za duży do edycji w Fiuuu (limit 1 MB). Pobierz go.", "This file is too large to edit in Fiuuu (1 MB limit). Download it instead.")
        case .notText:
            tr("To nie jest plik tekstowy UTF-8. Pobierz go, aby otworzyć w innej aplikacji.", "This is not a UTF-8 text file. Download it to open it in another app.")
        case .changedOnServer:
            tr("Ktoś zmienił ten plik na serwerze, odkąd go otwarto.", "Someone changed this file on the server since you opened it.")
        case .nothingToImport:
            tr("W tym pliku nie ma serwerów, które Fiuuu może zaimportować.", "This file has no servers that Fiuuu can import.")
        case .unreadableImport:
            tr("To nie wygląda na plik FileZilli. Wybierz sitemanager.xml albo eksport FileZilla.xml.", "This does not look like a FileZilla file. Choose sitemanager.xml or a FileZilla.xml export.")
        }
    }
}
