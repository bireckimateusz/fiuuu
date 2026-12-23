import Foundation
import Observation
import UniformTypeIdentifiers

/// Collects the shared files and sends them while the sheet is open. Nothing is kept afterwards.
@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case collecting, choosing, sending
        case failed(String)
    }

    private(set) var phase = Phase.collecting
    private(set) var files: [URL] = []
    var plan: TransferPlan?
    var problem: Problem?
    /// Files the user left out because the server already has them.
    private(set) var skipped = 0
    private(set) var isPreparing = false

    let library = ServerLibrary()
    let lock = AppLock()
    let log = ActivityLog()
    let queue: TransferQueue
    @ObservationIgnored private var browsers: [UUID: RemoteBrowser] = [:]
    @ObservationIgnored private let providers: [NSItemProvider]
    @ObservationIgnored private let folder = shared.appending(path: UUID().uuidString)
    private static let shared = URL.temporaryDirectory.appending(path: "Shared", directoryHint: .isDirectory)

    init(providers: [NSItemProvider]) {
        self.providers = providers
        queue = TransferQueue(library: library, log: log, file: nil)
    }

    func collect() async {
        guard phase == .collecting else { return }
        do {
            deleteForgottenCopies()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            for provider in providers {
                files.append(try await copy(provider))
            }
            guard !files.isEmpty else { throw FiuuuError.Unsupported }
            phase = .choosing
        } catch {
            phase = .failed(tr("Nie udało się odczytać udostępnionych plików.", "The shared files could not be read."))
        }
    }

    /// The system may end the extension without a word. Another copy of it can be at work right now,
    /// so only old folders go.
    private func deleteForgottenCopies() {
        let old = (try? FileManager.default.contentsOfDirectory(at: Self.shared, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in old {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if created < .now.addingTimeInterval(-3_600) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func copy(_ provider: NSItemProvider) async throws -> URL {
        let folder = folder
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) else { throw FiuuuError.Unsupported }
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { source, error in
                continuation.resume(with: Result {
                    guard let source else { throw error ?? FiuuuError.Unsupported }
                    let name = AppFolders.freeName(source.lastPathComponent) { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
                    let target = folder.appending(path: name)
                    try FileManager.default.copyItem(at: source, to: target)
                    return target
                })
            }
        }
    }

    func browser(for profile: ServerProfile) -> RemoteBrowser {
        if let known = browsers[profile.id] { return known }
        let browser = RemoteBrowser(profile: profile, library: library, log: log)
        browsers[profile.id] = browser
        return browser
    }

    func send(to folder: String, on browser: RemoteBrowser) async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let plan = try await browser.planUpload(files, to: folder)
            if plan.conflicts.isEmpty { start(plan, .skip) } else { self.plan = plan }
        } catch {
            problem = Problem(tr("Nie wysłano", "Not uploaded"), error)
        }
    }

    func start(_ plan: TransferPlan, _ choice: ConflictChoice) {
        let transfers = plan.transfers(choice)
        skipped = plan.items.count - transfers.count
        queue.add(transfers)
        phase = .sending
    }

    func finish() {
        queue.suspend()
        for browser in browsers.values { browser.disconnect() }
        try? FileManager.default.removeItem(at: folder)
    }
}
