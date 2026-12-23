import SwiftUI

struct ShareScreen: View {
    @State var model: ShareModel
    let close: () -> Void
    @State private var asksToStop = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .collecting: ProgressView(tr("Przygotowywanie plików…", "Preparing files…"))
                case .failed(let message): ContentUnavailableView(message, systemImage: "doc.badge.ellipsis")
                case .choosing: servers
                case .sending: sending
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(tr("Wyślij na serwer", "Send to a Server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSending { Button(tr("Anuluj", "Cancel")) { asksToStop = true } }
                    else if hasFailed { Button(tr("Zamknij", "Close"), action: end) }
                    else if !isDone { Button(tr("Anuluj", "Cancel"), action: end) }
                }
                ToolbarItem(placement: .confirmationAction) { if isDone { Button(tr("Gotowe", "Done"), action: end) } }
            }
        }
        .modifier(LockCover(lock: model.lock))
        .task { await model.collect() }
        .alert(tr("Pliki o tych nazwach już tam są", "Files with these names are already there"), isPresented: .present($model.plan), presenting: model.plan) { plan in
            Button(tr("Zastąp", "Replace"), role: .destructive) { model.start(plan, .replace) }
            Button(tr("Zachowaj oba", "Keep Both")) { model.start(plan, .keepBoth) }
            Button(tr("Pomiń istniejące", "Skip Existing")) { model.start(plan, .skip) }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .alert(tr("Przerwać wysyłanie?", "Stop sending?"), isPresented: $asksToStop) {
            Button(tr("Przerwij wysyłanie", "Stop Sending"), role: .destructive, action: end)
            Button(tr("Wysyłaj dalej", "Keep Sending"), role: .cancel) {}
        } message: {
            Text(tr("Pozostałe pliki nie trafią na serwer.", "The remaining files will not reach the server."))
        }
        .problemAlert($model.problem)
    }

    private var isDone: Bool { model.phase == .sending && model.queue.unfinishedCount == 0 }
    private var hasFailed: Bool { model.queue.failedCount > 0 }
    /// Something is still on its way or paused.
    private var isSending: Bool { model.queue.unfinishedCount > model.queue.failedCount }

    private var summary: String {
        let queue = model.queue, sent = queue.transfers.count - queue.unfinishedCount
        if isSending { return tr("Nie zamykaj tego okna, dopóki pliki się nie wyślą.", "Keep this window open until the files are sent.") }
        if hasFailed { return tr("Nie wysłano: \(fileCount(queue.failedCount)). Ponów albo zamknij to okno.", "Not sent: \(fileCount(queue.failedCount)). Retry, or close this window.") }
        if model.skipped == 0 { return tr("Wszystko wysłane.", "Everything was sent.") }
        if sent == 0 { return tr("Nic nie wysłano, bo te pliki już są na serwerze.", "Nothing was sent, because these files are already on the server.") }
        return tr("Wysłano: \(fileCount(sent)). Pominięto: \(fileCount(model.skipped)).", "Sent: \(fileCount(sent)). Skipped: \(fileCount(model.skipped)).")
    }

    private func end() {
        model.finish()
        close()
    }

    private var servers: some View {
        List {
            Section(fileCount(model.files.count)) {
                ForEach(model.library.profiles) { profile in
                    NavigationLink {
                        ShareFolder(model: model, browser: model.browser(for: profile), folder: nil)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.displayName)
                            ExactText(profile.address).font(.footnote).foregroundStyle(Color.quiet).lineLimit(1)
                        }
                    }
                }
            }
        }
        .overlay {
            if model.library.loadError != nil {
                UnreadableServers(library: model.library)
            } else if model.library.profiles.isEmpty {
                ContentUnavailableView(tr("Brak serwerów", "No servers"), systemImage: "server.rack", description: Text(tr("Otwórz Fiuuu i dodaj serwer, a potem wróć tutaj.", "Open Fiuuu, add a server, then come back here.")))
            }
        }
    }

    private var sending: some View {
        List {
            Section {
                ForEach(model.queue.transfers) { TransferRow(transfer: $0, queue: model.queue) }
            } footer: {
                Text(summary).footer()
            }
        }
    }
}

/// Folders only, because this is where the files will land.
private struct ShareFolder: View {
    let model: ShareModel
    let browser: RemoteBrowser
    /// `nil` stands for the server's starting folder, which is known only after signing in.
    let folder: String?

    private var path: String { folder ?? browser.startFolder }

    var body: some View {
        List {
            Section {
                ForEach((browser.listings[path] ?? []).filter(\.isDirectory)) { entry in
                    NavigationLink { ShareFolder(model: model, browser: browser, folder: entry.path) } label: {
                        FileRow(name: entry.name.shown, symbol: entry.symbol, isFolder: true, detail: nil)
                    }
                }
            } header: {
                if browser.isConnected {
                    VStack(alignment: .leading, spacing: 2) {
                        TrustLabel(profile: browser.profile)
                        ExactText(path).foregroundStyle(Color.quiet)
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        }
        .overlay { status }
        .navigationTitle(folder.map { ($0 as NSString).lastPathComponent } ?? browser.profile.displayName)
        .safeAreaInset(edge: .bottom) {
            Button { Task { await model.send(to: path, on: browser) } } label: {
                Text(tr("Wyślij tutaj", "Send Here")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.mainAction)
            .disabled(!browser.isConnected || model.isPreparing)
            .padding(16)
            .background(.bar)
        }
        .identityQuestion(for: folder == nil ? browser : nil)
        .task(id: browser.isConnected) {
            await browser.connect()
            if browser.isConnected { await browser.load(path) }
        }
    }

    @ViewBuilder private var status: some View {
        if case .failed(let message) = browser.phase {
            ContentUnavailableView {
                Label(tr("Nie połączono", "Not connected"), systemImage: "bolt.horizontal.circle")
            } description: {
                Text(message)
            } actions: {
                Button(tr("Połącz ponownie", "Connect Again")) { Task { await browser.connect() } }
            }
        } else if let problem = browser.folderProblems[path] {
            ContentUnavailableView(tr("Nie można otworzyć folderu", "The folder cannot be opened"), systemImage: "folder.badge.questionmark", description: Text(problem))
        } else if browser.listings[path] == nil || model.isPreparing {
            ProgressView()
        }
    }
}
