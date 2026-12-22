import SwiftUI

struct ShareScreen: View {
    @State var model: ShareModel
    let close: () -> Void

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
                ToolbarItem(placement: .cancellationAction) { if !isDone { Button(tr("Anuluj", "Cancel"), action: end) } }
                ToolbarItem(placement: .confirmationAction) { if isDone { Button(tr("Gotowe", "Done"), action: end) } }
            }
        }
        .modifier(LockCover(lock: model.lock))
        .task { await model.collect() }
        .alert(tr("Pliki o tych nazwach już tam są", "Files with these names are already there"), isPresented: .present($model.plan), presenting: model.plan) { plan in
            Button(tr("Zastąp", "Replace"), role: .destructive) { model.start(plan.transfers(.replace)) }
            Button(tr("Zachowaj oba", "Keep both")) { model.start(plan.transfers(.keepBoth)) }
            Button(tr("Pomiń istniejące", "Skip existing")) { model.start(plan.transfers(.skip)) }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .alert(tr("Nie udało się", "That did not work"), isPresented: .present($model.problem)) {} message: { Text(model.problem ?? "") }
    }

    private var isDone: Bool { model.phase == .sending && model.queue.activeCount == 0 && model.queue.failedCount == 0 }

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
                            ExactText(profile.address).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .overlay {
            if model.library.profiles.isEmpty {
                ContentUnavailableView(tr("Brak serwerów", "No servers"), systemImage: "server.rack", description: Text(tr("Otwórz Fiuuu i dodaj serwer, a potem wróć tutaj.", "Open Fiuuu, add a server, then come back here.")))
            }
        }
    }

    private var sending: some View {
        List {
            Section {
                ForEach(model.queue.transfers) { TransferRow(transfer: $0, speed: model.queue.speeds[$0.id], queue: model.queue) }
            } footer: {
                Text(isDone ? tr("Wszystko wysłane.", "Everything was sent.") : tr("Nie zamykaj tego okna, dopóki pliki się nie wyślą.", "Keep this window open until the files are sent.")).footer()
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
                        Text(path)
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
