import SwiftUI

/// Settings shared by both platforms.
struct SettingsRows: View {
    let app: AppModel
    @AppStorage(ServerLibrary.syncSettingKey, store: AppFolders.defaults) private var isSynced = false
    @State private var problem: String?
    @State private var asksToStop = false

    var body: some View {
        Section {
            Toggle(tr("Blokuj aplikację", "Lock the app"), isOn: Binding(get: { app.lock.isOn && AppLock.isPossible }, set: { setLocked($0) }))
                .disabled(!AppLock.isPossible)
        } footer: {
            Text(AppLock.isPossible
                ? unlockNote
                : tr("Najpierw ustaw kod w ustawieniach urządzenia.", "Set a passcode in the device settings first.")).footer()
        }

        Section {
            Toggle(tr("Synchronizuj serwery przez iCloud", "Sync servers with iCloud"), isOn: Binding(get: { isSynced }, set: { if $0 { change { try app.sync?.start() } } else { asksToStop = true } }))
                .alert(tr("Wyłączyć synchronizację?", "Turn off syncing?"), isPresented: $asksToStop) {
                    Button(tr("Tylko tutaj", "Only Here")) { change { try app.sync?.stopHere() } }
                    Button(tr("Wszędzie i usuń z iCloud", "Everywhere, and Delete From iCloud"), role: .destructive) { change { try app.sync?.stopEverywhere() } }
                    Button(tr("Anuluj", "Cancel"), role: .cancel) {}
                } message: {
                    Text(tr("Serwery i hasła zostaną na każdym urządzeniu.", "Servers and passwords stay on every device."))
                }
        } footer: {
            Text(tr("Lista serwerów przechodzi przez Twój iCloud, a hasła przez pęk kluczy iCloud, który jest szyfrowany od końca do końca. Włącz to na każdym urządzeniu. Klucz urządzenia nigdy go nie opuszcza.", "The server list travels through your iCloud, and passwords through iCloud Keychain, which is end-to-end encrypted. Turn this on on every device. A device key never leaves its device.")).footer()
        }

        ExistingFilesSettings()

        Section(tr("Dla fotografów sportowych", "For sports photographers")) {
            Text(tr("Finishot opisuje zdjęcia z meczu i wysyła je do agencji. Zrobiła go ta sama osoba co Fiuuu.", "Finishot captions match photos and sends them to agencies. It is made by the same person as Fiuuu."))
            Link(tr("Zobacz finishot.win", "See finishot.win"), destination: FinishotOffer.link)
        }

        Section {
            LabeledContent(tr("Wersja", "Version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            Link(tr("Prywatność", "Privacy"), destination: URL(string: tr("https://finishot.win/pl/fiuuu/prywatnosc/", "https://finishot.win/fiuuu/privacy/"))!)
        } footer: {
            Text(tr("Fiuuu łączy się tylko z Twoimi serwerami i, jeśli chcesz, z Twoim iCloud. Nie zbiera żadnych danych.", "Fiuuu connects only to your servers and, if you want, to your iCloud. It collects no data.")).footer()
        }
        .alert(tr("Nie zmieniono ustawienia", "The setting was not changed"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
    }

    private func setLocked(_ on: Bool) {
        Task {
            do { try await app.lock.setOn(on) } catch { problem = explain(error) }
        }
    }

    private func change(_ work: () throws -> Void) {
        do { try work() } catch { problem = explain(error) }
    }
}

#if os(macOS)
private let unlockNote = tr("Po minucie poza aplikacją Fiuuu poprosi o Touch ID albo hasło do Maca.", "After a minute away, Fiuuu asks for Touch ID or your Mac password.")
#else
private let unlockNote = tr("Po minucie poza aplikacją Fiuuu poprosi o Face ID, Touch ID albo kod urządzenia.", "After a minute away, Fiuuu asks for Face ID, Touch ID or the device passcode.")
#endif

enum FinishotOffer {
    /// The $9 discount page exists but is switched off until it passes a test purchase,
    /// so the app must not promise the discount yet.
    static let link = URL(string: "https://finishot.win")!
}
