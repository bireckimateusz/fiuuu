import SwiftUI

@main
struct FiuuuApp: App {
    @State private var library = ServerLibrary()
    @State private var localFiles = LocalFileLibrary()

    var body: some Scene {
        WindowGroup {
            FiuuuRootView(library: library, localFiles: localFiles)
                .tint(FiuuuStyle.control)
        }
    }
}
