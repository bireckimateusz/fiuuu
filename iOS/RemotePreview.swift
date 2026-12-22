import QuickLook
import SwiftUI

/// Fetches one file over a connection of its own and shows it. The copy is deleted on closing.
struct RemotePreview: View {
    let library: ServerLibrary
    let profile: ServerProfile
    let entry: RemoteEntry
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var fraction = 0.0
    @State private var problem: String?
    @State private var isAllowed = false
    @State private var connection: Connection?

    /// Larger files are fetched only after a question, to save mobile data.
    private let quietLimit: UInt64 = 50_000_000

    var body: some View {
        NavigationStack {
            Group {
                if let file {
                    QuickLookView(url: file).ignoresSafeArea(edges: .bottom)
                } else if let problem {
                    ContentUnavailableView(tr("Nie można pokazać pliku", "The file cannot be shown"), systemImage: "eye.slash", description: Text(problem))
                } else if !isAllowed, (entry.size ?? 0) > quietLimit {
                    ContentUnavailableView {
                        Label(entry.size?.fileSize ?? "", systemImage: entry.symbol)
                    } description: {
                        Text(tr("Podgląd wymaga pobrania całego pliku.", "The whole file has to be downloaded for a preview."))
                    } actions: {
                        Button(tr("Pobierz podgląd", "Load Preview")) { isAllowed = true }.buttonStyle(.mainAction)
                    }
                } else {
                    ProgressView(value: fraction) { Text(tr("Pobieranie podglądu…", "Loading the preview…")) }
                        .padding(40)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Zamknij", "Close")) { dismiss() } }
                if let file { ToolbarItem(placement: .primaryAction) { ShareLink(item: file) } }
            }
        }
        .task(id: isAllowed) { if isAllowed || (entry.size ?? 0) <= quietLimit { await load() } }
        .onDisappear {
            connection?.close()
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
    }

    private func load() async {
        guard file == nil else { return }
        do {
            let folder = AppFolders.previews.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            let opened = try await library.connect(to: profile)
            connection = opened
            let (target, source) = (folder.appending(path: entry.name), entry.path)
            let reporter = Reporter { done, total in
                Task { @MainActor in if let total, total > 0 { fraction = Double(done) / Double(total) } }
            }
            _ = try await opened.run { try $0.download(remotePath: source, localPath: target.path, resume: false, observer: reporter) }
            opened.close()
            file = target
        } catch {
            problem = explain(error)
        }
    }
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Source { Source(url) }

    final class Source: NSObject, QLPreviewControllerDataSource {
        private let url: URL

        init(_ url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}
