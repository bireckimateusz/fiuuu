import SwiftUI

/// Asks once what to do with all files whose names are taken, as FileZilla does.
struct ExistingFilesSheet: View {
    let direction: Transfer.Direction
    let files: [ExistingFile]
    /// Said when the answer also covers files that are not on the list yet.
    var note: String?
    var cancelTitle = tr("Anuluj", "Cancel")
    let cancel: () -> Void
    let decide: (ExistingFileAction) -> Void
    @AppStorage("lastExistingFileAction") private var action = ExistingFileAction.replace
    @State private var isAlways = false

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                if let note { Text(note).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            Table(files) {
                TableColumn(tr("Plik", "File")) { Text($0.name.shown).truncationMode(.middle).help(($0.folder + "/" + $0.name).shown) }
                    .width(min: 110, ideal: 160)
                TableColumn(newTitle) { Text($0.new.text).monospacedDigit() }.width(min: 150, ideal: 185)
                TableColumn(oldTitle) { Text($0.old.text).monospacedDigit() }.width(min: 150, ideal: 185)
                TableColumn(tr("Co się stanie", "What will happen")) { Text(result($0)).foregroundStyle(Color.quiet) }.width(min: 120, ideal: 150)
            }
            .frame(minHeight: 170)
            Picker(tr("Co zrobić z tymi plikami?", "What should happen to these files?"), selection: $action) { choices }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            Toggle(alwaysTitle, isOn: $isAlways)
            HStack {
                Text(summary).foregroundStyle(Color.quiet).monospacedDigit()
                Spacer()
                Button(cancelTitle, action: cancel).keyboardShortcut(.cancelAction)
                Button(applyTitle, action: apply).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 820, idealWidth: 860, minHeight: 540, idealHeight: 580)
        #else
        NavigationStack {
            List {
                Section {
                    Picker(tr("Co zrobić?", "What to do?"), selection: $action) { choices }
                        .pickerStyle(.inline)
                        .labelsHidden()
                } footer: {
                    Text([note, summary].compactMap { $0 }.joined(separator: " ")).footer()
                }
                Section { Toggle(alwaysTitle, isOn: $isAlways) } footer: {
                    Text(tr("Zmienisz to w Ustawieniach.", "You can change this in Settings.")).footer()
                }
                Section(fileCount(files.count)) {
                    ForEach(files) { file in
                        VStack(alignment: .leading, spacing: 2) {
                            ExactText(file.name.shown)
                            Group {
                                Text("\(newTitle): \(file.new.text)")
                                Text("\(oldTitle): \(file.old.text)")
                                Text(result(file))
                            }
                            .font(.footnote).monospacedDigit().foregroundStyle(Color.quiet)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(cancelTitle, action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Zastosuj", "Apply"), action: apply) }
            }
        }
        .interactiveDismissDisabled()
        #endif
    }

    @ViewBuilder private var choices: some View {
        ForEach(ExistingFileAction.allCases) { Text($0.title).tag($0) }
    }

    private func apply() {
        if isAlways { ExistingFileAction.setAlways(action, direction) }
        decide(action)
    }

    private var title: String {
        tr("Już istnieje: \(fileCount(files.count))", "\(fileCount(files.count)) already \(files.count == 1 ? "exists" : "exist")")
    }

    private var newTitle: String { direction == .upload ? tr("Wysyłany", "Uploading") : tr("Pobierany", "Downloading") }
    private var oldTitle: String { direction == .upload ? tr("Na serwerze", "On the server") : tr("Na urządzeniu", "On this device") }

    private var alwaysTitle: String {
        #if os(macOS)
        direction == .upload
            ? tr("Zawsze tak rób przy wysyłaniu i nie pytaj (zmienisz to w Ustawieniach)", "Always do this for uploads and do not ask (you can change this in Settings)")
            : tr("Zawsze tak rób przy pobieraniu i nie pytaj (zmienisz to w Ustawieniach)", "Always do this for downloads and do not ask (you can change this in Settings)")
        #else
        direction == .upload
            ? tr("Zawsze tak rób przy wysyłaniu", "Always do this for uploads")
            : tr("Zawsze tak rób przy pobieraniu", "Always do this for downloads")
        #endif
    }

    private var applyTitle: String { files.count == 1 ? tr("Zastosuj", "Apply") : tr("Zastosuj do wszystkich", "Apply to All") }

    private func result(_ file: ExistingFile) -> String {
        switch action.outcome(new: file.new, old: file.old) {
        case .replace: tr("zostanie zastąpiony", "will be replaced")
        case .keepBoth: tr("zostaną oba", "both will stay")
        case .skip: tr("zostanie pominięty", "will be skipped")
        }
    }

    private var summary: String {
        let outcomes = files.map { action.outcome(new: $0.new, old: $0.old) }
        let number = { (wanted: ExistingFileAction.Outcome) in outcomes.lazy.filter { $0 == wanted }.count }
        let parts = [
            (number(.replace), tr("do zastąpienia", "to replace")),
            (number(.keepBoth), tr("z numerem w nazwie", "to number")),
            (number(.skip), tr("do pominięcia", "to skip")),
        ]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

/// Asks about files that were found before the transfer began.
struct ConflictDialog: ViewModifier {
    @Binding var plans: [TransferPlan]
    let queue: TransferQueue

    func body(content: Content) -> some View {
        // Only the buttons close it, so that a plan added meanwhile is not lost.
        content.sheet(item: Binding(get: { plans.first }, set: { _ in })) { plan in
            ExistingFilesSheet(direction: plan.direction, files: plan.existingFiles, note: note(plan)) {
                plans.removeAll { $0.id == plan.id }
            } decide: { action in
                plans.removeAll { $0.id == plan.id }
                queue.add(plan, action)
            }
        }
    }

    private func note(_ plan: TransferPlan) -> String? {
        let free = plan.items.count - plan.conflicts.count
        guard free > 0 else { return nil }
        return tr("Pozostałe wybrane pliki przejdą bez zmian: \(free).", "The other files you chose are not affected: \(free).")
    }
}

/// Asks about uploads that found their name taken only when their turn came.
struct ReplaceQuestion: ViewModifier {
    @Bindable var queue: TransferQueue
    /// Keeps the list on the screen while the window closes.
    @State private var files: [ExistingFile] = []

    func body(content: Content) -> some View {
        let blocked = queue.blocked
        content.onChange(of: blocked.map(\.id), initial: true) {
            if !blocked.isEmpty { files = blocked.map(\.existingFile) }
        }
        .sheet(isPresented: $queue.asksAboutExisting) {
            ExistingFilesSheet(direction: .upload, files: files, note: note, cancelTitle: tr("Zdecyduję później", "Decide Later")) {
                queue.decideLater()
            } decide: {
                queue.settleExisting($0)
            }
        }
    }

    private var note: String? {
        let rest = queue.undecidedCount
        guard rest > 0 else { return nil }
        return tr("Decyzja obejmie też resztę kolejki (\(fileCount(rest))), jeśli i tam nazwa okaże się zajęta.", "The answer also covers the rest of the queue (\(fileCount(rest))) if those names turn out to be taken.")
    }
}

extension View {
    func conflictDialog(_ plans: Binding<[TransferPlan]>, queue: TransferQueue) -> some View {
        modifier(ConflictDialog(plans: plans, queue: queue))
    }
}

/// What to do with files that already exist, in Settings.
struct ExistingFilesSettings: View {
    @AppStorage(ExistingFileAction.key(.upload), store: AppFolders.defaults) private var upload = ""
    @AppStorage(ExistingFileAction.key(.download), store: AppFolders.defaults) private var download = ""

    var body: some View {
        Section(tr("Gdy plik o tej nazwie już istnieje", "When a file with this name already exists")) {
            picker(tr("Przy wysyłaniu", "When uploading"), $upload)
            picker(tr("Przy pobieraniu", "When downloading"), $download)
        }
    }

    private func picker(_ title: String, _ value: Binding<String>) -> some View {
        Picker(title, selection: value) {
            Text(tr("Pytaj", "Ask")).tag("")
            ForEach(ExistingFileAction.allCases) { Text($0.title).tag($0.rawValue) }
        }
    }
}
