import SwiftUI

/// Asks what to do with files that already exist, once for the whole selection.
struct ConflictDialog: ViewModifier {
    @Binding var plan: TransferPlan?
    let queue: TransferQueue

    func body(content: Content) -> some View {
        content.alert(title, isPresented: .present($plan), presenting: plan) { plan in
            Button(tr("Zastąp", "Replace"), role: .destructive) { queue.add(plan.transfers(.replace)) }
            Button(tr("Zachowaj oba", "Keep Both")) { queue.add(plan.transfers(.keepBoth)) }
            Button(tr("Pomiń istniejące", "Skip Existing")) { queue.add(plan.transfers(.skip)) }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        } message: { plan in
            Text(plan.conflicts.prefix(3).map { ($0.remotePath as NSString).lastPathComponent.shown }.joined(separator: ", ") + (plan.conflicts.count > 3 ? "…" : ""))
        }
    }

    private var title: String {
        let number = plan?.conflicts.count ?? 0
        return tr("Już istnieje: \(fileCount(number))", "\(fileCount(number)) already \(number == 1 ? "exists" : "exist")")
    }
}

/// Asks about uploads that found their name taken only when their turn came.
struct ReplaceQuestion: ViewModifier {
    @Bindable var queue: TransferQueue

    func body(content: Content) -> some View {
        let blocked = queue.blocked
        content.alert(tr("Już istnieje: \(fileCount(blocked.count))", "\(fileCount(blocked.count)) already \(blocked.count == 1 ? "exists" : "exist")"), isPresented: $queue.asksToReplace) {
            Button(tr("Zastąp", "Replace"), role: .destructive) { queue.replaceExisting() }
            Button(tr("Pomiń istniejące", "Skip Existing")) { queue.skipExisting() }
            Button(tr("Zdecyduję później", "Decide Later"), role: .cancel) {}
        } message: {
            Text(blocked.prefix(3).map(\.name.shown).joined(separator: ", ") + (blocked.count > 3 ? "…" : ""))
        }
    }
}

extension View {
    func conflictDialog(_ plan: Binding<TransferPlan?>, queue: TransferQueue) -> some View {
        modifier(ConflictDialog(plan: plan, queue: queue))
    }

    /// Asks for one name, for a new folder or a renamed item.
    func nameDialog(_ title: String, isPresented: Binding<Bool>, name: Binding<String>, action: String, perform: @escaping () -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField(tr("Nazwa", "Name"), text: name).plainTextEntry(.path)
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
            Button(action, action: perform)
        }
    }
}

extension TransferQueue {
    /// Starts at once when nothing is in the way; otherwise hands the plan back for a question.
    func addOrAsk(_ plan: TransferPlan) -> TransferPlan? {
        guard plan.conflicts.isEmpty else { return plan }
        add(plan.transfers(.skip))
        return nil
    }
}

/// Read, write and run for owner, group and everyone.
struct PermissionsEditor: View {
    let entry: RemoteEntry
    let save: (UInt32) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: UInt32

    init(entry: RemoteEntry, save: @escaping (UInt32) -> Void) {
        self.entry = entry
        self.save = save
        _mode = State(initialValue: entry.permissions ?? (entry.isDirectory ? 0o755 : 0o644))
    }

    var body: some View {
        NavigationStack {
            Form {
                group(tr("Właściciel", "Owner"), shift: 6)
                group(tr("Grupa", "Group"), shift: 3)
                group(tr("Wszyscy", "Everyone"), shift: 0)
                Section {
                    LabeledContent(tr("Zapis liczbowy", "Numeric value")) {
                        Text(String(format: "%03o", mode)).monospacedDigit()
                    }
                } footer: {
                    if entry.permissions == nil {
                        Text(tr("Serwer nie podał obecnych uprawnień. Przełączniki pokazują typowe wartości.", "The server did not report the current permissions. The switches show common defaults.")).footer()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(entry.name.shown)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .frame(width: 360, height: 470)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Anuluj", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Zapisz", "Save")) {
                        save(mode)
                        dismiss()
                    }
                }
            }
        }
    }

    private func group(_ title: String, shift: UInt32) -> some View {
        Section(title) {
            bit(tr("Odczyt", "Read"), 4 << shift)
            bit(tr("Zapis", "Write"), 2 << shift)
            bit(entry.isDirectory ? tr("Otwieranie folderu", "Open folder") : tr("Uruchamianie", "Run"), 1 << shift)
        }
    }

    private func bit(_ title: String, _ value: UInt32) -> some View {
        Toggle(title, isOn: Binding(get: { mode & value != 0 }, set: { mode = $0 ? mode | value : mode & ~value }))
    }
}

/// Edits a small text file in place on the server.
struct RemoteTextEditor: View {
    let browser: RemoteBrowser
    let entry: RemoteEntry
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original: String?
    @State private var version: RemoteEntry?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var asksToOverwrite = false
    @State private var asksToDiscard = false

    var body: some View {
        NavigationStack {
            Group {
                if original != nil {
                    CodeEditor(text: $text)
                } else if let problem {
                    ContentUnavailableView(tr("Nie można edytować pliku", "The file cannot be edited"), systemImage: "doc.badge.ellipsis", description: Text(problem))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(entry.name.shown)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Zamknij", "Close")) { if hasChanges { asksToDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView().controlSize(.small) } else {
                        Button(tr("Zapisz", "Save")) { Task { await save(overwriting: false) } }.disabled(!hasChanges)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 480)
        #endif
        .interactiveDismissDisabled(hasChanges)
        .task { await load() }
        .alert(tr("Nie zapisano", "Not saved"), isPresented: Binding(get: { problem != nil && original != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        .alert(AppError.changedOnServer.text, isPresented: $asksToOverwrite) {
            Button(tr("Zastąp moją wersją", "Replace With My Version"), role: .destructive) { Task { await save(overwriting: true) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .alert(tr("Odrzucić zmiany?", "Discard your changes?"), isPresented: $asksToDiscard) {
            Button(tr("Odrzuć zmiany", "Discard Changes"), role: .destructive) { dismiss() }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
    }

    private var hasChanges: Bool { original != nil && original != text }

    private func load() async {
        guard original == nil else { return }
        let path = entry.path
        do {
            let (found, content) = try await browser.perform(tr("Odczyt pliku \(entry.name)", "Reading file \(entry.name)"), repeatable: true) { session in
                let found = try session.stat(path: path)
                guard let size = found.size, size <= 1_000_000 else { throw AppError.tooLargeToEdit }
                let content = try Self.withTemporaryFile { file in
                    _ = try session.download(remotePath: path, localPath: file.path, resume: false, observer: Reporter { _, _ in })
                    return try Data(contentsOf: file)
                }
                guard let text = String(data: content, encoding: .utf8), !text.contains("\0") else { throw AppError.notText }
                return (found, text)
            }
            version = found
            text = content
            original = content
        } catch {
            problem = explain(error)
        }
    }

    private func save(overwriting: Bool) async {
        isSaving = true
        defer { isSaving = false }
        let (path, content, known) = (entry.path, text, version)
        do {
            version = try await browser.perform(tr("Zapis pliku \(entry.name)", "Saving file \(entry.name)")) { session in
                if !overwriting {
                    let now = try session.stat(path: path)
                    guard now.size == known?.size, now.modifiedAt == known?.modifiedAt else { throw AppError.changedOnServer }
                }
                try Self.withTemporaryFile { file in
                    try Data(content.utf8).write(to: file, options: .completeFileProtection)
                    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                    let options = UploadOptions(transferId: id, replaceExisting: true, writeDirectly: false, modifiedAt: nil)
                    _ = try session.upload(localPath: file.path, remotePath: path, options: options, observer: Reporter { _, _ in })
                }
                return try session.stat(path: path)
            }
            original = content
            await browser.load(remoteParent(path: path), refresh: true)
        } catch AppError.changedOnServer {
            asksToOverwrite = true
        } catch {
            problem = explain(error)
        }
    }

    nonisolated private static func withTemporaryFile<Value>(_ work: (URL) throws -> Value) throws -> Value {
        let folder = try AppFolders.makePreviewFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        return try work(folder.appending(path: "text"))
    }
}
