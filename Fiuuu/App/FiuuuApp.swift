import SwiftUI

@main
@MainActor
struct FiuuuApp: App {
    @State private var library = ServerLibrary()
    @State private var localFiles = LocalFileLibrary()
    @State private var transfers = TransferLibrary()

    var body: some Scene {
        WindowGroup {
            FiuuuRootView(library: library, localFiles: localFiles, transfers: transfers)
                .tint(FiuuuStyle.control)
        }
    }
}