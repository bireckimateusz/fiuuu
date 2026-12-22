import SwiftUI

/// The FileZilla arrangement: quick connect, log, two file panes with trees, queue.
struct MainWindow: View {
    let app: AppModel
    @State private var window: WindowModel
    @State private var transferFilter = TransferFilter.queued
    @AppStorage("showsLog") private var showsLog = true
    @AppStorage("showsQueue") private var showsQueue = true
    @Environment(\.openWindow) private var openWindow

    init(app: AppModel) {
        self.app = app
        _window = State(initialValue: WindowModel(app: app))
    }

    var body: some View {
        VStack(spacing: 0) {
            QuickConnectBar(window: window)
            Divider()
            VSplitView {
                if showsLog {
                    LogPane(log: app.log)
                        .frame(minHeight: 60, idealHeight: 110, maxHeight: 260)
                }
                HSplitView {
                    LocalPane(window: window)
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    RemotePane(window: window)
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: 260)
                .layoutPriority(1)
                if showsQueue {
                    QueuePane(queue: app.queue, filter: $transferFilter)
                        .frame(minHeight: 100, idealHeight: 170, maxHeight: 420)
                }
            }
            Divider()
            StatusBar(window: window, queue: app.queue, showFailed: showFailed)
        }
        .navigationTitle(app.lock.isLocked ? "Fiuuu" : window.browser?.profile.displayName ?? "Fiuuu")
        .navigationSubtitle(app.lock.isLocked ? "" : window.browser?.profile.address ?? "")
        .toolbar { if !app.lock.isLocked { toolbar } }
        .focusedSceneValue(\.mainWindow, window)
        .identityQuestion(for: window.browser)
        .conflictDialog($window.plan, queue: app.queue)
        .alert(tr("Nie udało się", "That did not work"), isPresented: .present($window.problem)) {} message: { Text(window.problem ?? "") }
        .alert(tr("Nie udało się", "That did not work"), isPresented: Binding(get: { window.browser?.problem != nil }, set: { if !$0 { window.browser?.problem = nil } })) {} message: { Text(window.browser?.problem ?? "") }
        .onChange(of: window.browser?.phase) { window.didConnect() }
        .onChange(of: app.queue.activeCount) { old, new in
            // Finished downloads appear on the left without a manual refresh.
            if new < old { window.reloadLocal() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in window.reloadLocal() }
        .onChange(of: app.queue.failedCount) { old, new in
            if new > old { showFailed() }
        }
        .background(WindowReader { FileWindows.add($0, window) })
        .background { ShortcutKeys(window: window, isLocked: app.lock.isLocked) }
        .onAppear {
            // Set when the server manager had no file window to use and opened this one.
            guard let profile = app.requestedServer else { return }
            app.requestedServer = nil
            window.open(profile)
        }
        #if DEBUG
        .task { if CommandLine.arguments.contains("-connect"), let first = app.library.profiles.first { window.open(first) } }
        #endif
    }

    private func showFailed() {
        showsQueue = true
        transferFilter = .failed
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                ForEach(app.library.profiles) { profile in
                    Button("\(profile.displayName)  \(profile.address)") { window.open(profile) }
                }
                if !app.library.profiles.isEmpty { Divider() }
                Button(tr("Menedżer serwerów…", "Server Manager…")) { openWindow(id: "sites") }
            } label: {
                Label(tr("Serwery", "Servers"), systemImage: "server.rack")
            } primaryAction: {
                openWindow(id: "sites")
            }
            .help(tr("Otwórz menedżera serwerów", "Open the Server Manager"))

            Button(tr("Odśwież", "Refresh"), systemImage: "arrow.clockwise") { window.refresh() }
                .help(tr("Odczytaj oba foldery ponownie", "Read both folders again"))
            Button(tr("Rozłącz", "Disconnect"), systemImage: "xmark.circle") { window.disconnect() }
                .disabled(window.browser == nil)
                .help(tr("Zakończ połączenie z serwerem", "End the connection to the server"))
            Toggle(isOn: $showsLog) { Label(tr("Dziennik", "Log"), systemImage: "text.alignleft") }
                .help(tr("Pokaż lub ukryj dziennik", "Show or hide the log"))
            Toggle(isOn: $showsQueue) { Label(tr("Kolejka", "Queue"), systemImage: "arrow.up.arrow.down") }
                .help(tr("Pokaż lub ukryj kolejkę transferów", "Show or hide the transfer queue"))
        }
    }
}

struct QuickConnectBar: View {
    let window: WindowModel
    @State private var host = ""
    @State private var username = ""
    @State private var password = ""
    @State private var port = ""

    var body: some View {
        HStack(spacing: 12) {
            field(tr("Host:", "Host:")) { TextField("", text: $host, prompt: Text("sftp://example.com")).frame(minWidth: 160) }
            field(tr("Użytkownik:", "Username:")) { TextField("", text: $username).frame(minWidth: 100) }
            field(tr("Hasło:", "Password:")) { SecureField("", text: $password).frame(minWidth: 100) }
            field(tr("Port:", "Port:")) { TextField("", text: $port, prompt: Text("22")).frame(width: 54) }
            Button(tr("Szybkie łączenie", "Quickconnect"), action: connect)
                .disabled(host.isEmpty || username.isEmpty)
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        .onSubmit(connect)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(title).fixedSize().accessibilityHidden(true)
            content().accessibilityLabel(title)
        }
    }

    private func connect() {
        guard !host.isEmpty, !username.isEmpty else { return }
        let profile = Self.profile(host: host, port: port, username: username)
        do {
            try window.app.library.addTemporary(profile, password: password)
            password = ""
            window.open(profile)
        } catch {
            window.problem = explain(error)
        }
    }

    /// Without a scheme the port decides. Plain FTP is never guessed: it has to be written out,
    /// and then still confirmed in the server's details.
    static func profile(host: String, port: String, username: String) -> ServerProfile {
        var address = host.trimmingCharacters(in: .whitespaces)
        var type: ServerProtocol?
        for (scheme, value) in [("sftp://", ServerProtocol.sftp), ("ftpes://", .ftpsExplicit), ("ftps://", .ftpsImplicit), ("ftp://", .ftpsExplicit)]
            where address.lowercased().hasPrefix(scheme) {
            address = String(address.dropFirst(scheme.count))
            type = value
            break
        }
        address = String(address.prefix { $0 != "/" })
        let number = Int(port)
        let chosen = type ?? (number == 21 ? .ftpsExplicit : number == 990 ? .ftpsImplicit : .sftp)
        return ServerProfile(host: address, port: number ?? chosen.defaultPort, username: username, protocolType: chosen)
    }
}

struct LogPane: View {
    let log: ActivityLog

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(log.lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(line.time, format: .dateTime.hour().minute().second()).foregroundStyle(Color.quiet)
                            Text(title(line.kind)).frame(width: 80, alignment: .leading).foregroundStyle(color(line.kind))
                            Text("\(line.server): \(line.text)").foregroundStyle(color(line.kind))
                        }
                        .font(.callout.monospacedDigit())
                        .id(line.id)
                    }
                }
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: log.lines.last?.id) { _, id in reader.scrollTo(id, anchor: .bottom) }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .contextMenu {
            Button(tr("Kopiuj dziennik", "Copy Log")) {
                copyText(log.lines.map { "\($0.time.formatted(date: .omitted, time: .standard)) \(title($0.kind)) \($0.server): \($0.text)" }.joined(separator: "\n"))
            }
            Button(tr("Wyczyść dziennik", "Clear Log")) { log.clear() }
        }
        .accessibilityLabel(tr("Dziennik", "Log"))
    }

    private func title(_ kind: ActivityLog.Kind) -> String {
        switch kind {
        case .status: tr("Status:", "Status:")
        case .command: tr("Polecenie:", "Command:")
        case .response: tr("Odpowiedź:", "Response:")
        case .error: tr("Błąd:", "Error:")
        }
    }

    private func color(_ kind: ActivityLog.Kind) -> Color {
        switch kind {
        case .status: .primary
        case .command: Color.blue.readable
        case .response: Color.green.readable
        case .error: .alarm
        }
    }
}

struct StatusBar: View {
    let window: WindowModel
    let queue: TransferQueue
    let showFailed: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            if let profile = window.browser?.profile, window.browser?.isConnected == true {
                TrustLabel(profile: profile)
            }
            Spacer()
            if window.isPreparing {
                ProgressView().controlSize(.small)
                Text(tr("Przygotowywanie listy plików…", "Preparing the file list…"))
            }
            if queue.failedCount > 0 {
                Button(action: showFailed) {
                    IconText(tr("Nieudane: \(queue.failedCount)", "Failed: \(queue.failedCount)"), "exclamationmark.triangle.fill").fontWeight(.semibold)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.alarm)
                .help(tr("Pokaż, co się nie udało", "Show what failed"))
            }
            if queue.activeCount > 0 {
                let overall = queue.overall
                ProgressView(value: Double(overall.done), total: Double(max(overall.total, 1))).frame(width: 140)
                Text(tr("W kolejce: \(fileCount(queue.activeCount)), \(overall.done.fileSize) z \(overall.total.fileSize)", "Queue: \(fileCount(queue.activeCount)), \(overall.done.fileSize) of \(overall.total.fileSize)"))
            } else {
                Text(tr("Kolejka: pusta", "Queue: empty")).foregroundStyle(Color.quiet)
            }
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}
