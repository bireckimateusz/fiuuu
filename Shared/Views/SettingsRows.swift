import SwiftUI

/// Settings shared by both platforms.
struct SettingsRows: View {
    let app: AppModel
    @AppStorage(AppLock.settingKey, store: AppFolders.defaults) private var isLockOn = AppLock.isOnByDefault
    @AppStorage(ServerLibrary.syncSettingKey, store: AppFolders.defaults) private var isSynced = false
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle(tr("Blokuj aplikację", "Lock the app"), isOn: $isLockOn)
                .disabled(!AppLock.isPossible)
        } footer: {
            Text(AppLock.isPossible
                ? tr("Po minucie poza aplikacją Fiuuu poprosi o Face ID, Touch ID albo kod urządzenia.", "After a minute away, Fiuuu asks for Face ID, Touch ID or the device passcode.")
                : tr("Najpierw ustaw kod w ustawieniach urządzenia.", "Set a passcode in the device settings first.")).footer()
        }

        Section {
            Toggle(tr("Te same serwery na moich urządzeniach", "Same servers on all my devices"), isOn: Binding(get: { isSynced }, set: { setSynced($0) }))
        } footer: {
            Text(tr("Lista serwerów przechodzi przez Twój iCloud, a hasła przez pęk kluczy iCloud, który jest szyfrowany od końca do końca. Włącz to na każdym urządzeniu. Klucz urządzenia nigdy go nie opuszcza.", "The server list travels through your iCloud, and passwords through iCloud Keychain, which is end-to-end encrypted. Turn this on on every device. A device key never leaves its device.")).footer()
        }

        Section(tr("Dla fotografów sportowych", "For sports photographers")) {
            Text(tr("Finishot opisuje zdjęcia z meczu i wysyła je do agencji. Zrobiła go ta sama osoba co Fiuuu.", "Finishot captions match photos and sends them to agencies. It is made by the same person as Fiuuu."))
            Link(tr("Zobacz finishot.win", "See finishot.win"), destination: FinishotOffer.link)
        }

        Section {
            LabeledContent(tr("Wersja", "Version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            Link(tr("Prywatność", "Privacy"), destination: URL(string: "https://github.com/bireckimateusz/fiuuu/blob/main/PRIVACY.md")!)
        } footer: {
            Text(tr("Fiuuu łączy się tylko z Twoimi serwerami i, jeśli chcesz, z Twoim iCloud. Nie zbiera żadnych danych.", "Fiuuu connects only to your servers and, if you want, to your iCloud. It collects no data.")).footer()
        }
        .alert(tr("Nie zmieniono ustawienia", "The setting was not changed"), isPresented: .present($problem)) {} message: { Text(problem ?? "") }
    }

    private func setSynced(_ synced: Bool) {
        do {
            if !synced { app.sync?.removeFromCloud() }
            try app.library.setSynced(synced)
            isSynced = synced
            app.sync?.receive()
        } catch {
            problem = explain(error)
        }
    }
}

enum FinishotOffer {
    /// The $9 discount page exists but is switched off until it passes a test purchase,
    /// so the app must not promise the discount yet.
    static let link = URL(string: "https://finishot.win")!
}
