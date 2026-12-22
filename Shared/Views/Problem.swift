import SwiftUI

/// Something that did not work. The title says what, the reason says why.
struct Problem: Sendable {
    let title: String
    let reason: String

    init(_ title: String, _ reason: String) {
        self.title = title
        self.reason = reason
    }

    init(_ title: String, _ error: Error) {
        self.init(title, explain(error))
    }
}

/// Shown instead of an empty list, which would look as if the servers were gone.
struct UnreadableServers: View {
    let library: ServerLibrary

    var body: some View {
        ContentUnavailableView {
            Label(tr("Nie udało się odczytać listy serwerów", "The server list could not be read"), systemImage: "server.rack")
        } actions: {
            Button(tr("Spróbuj ponownie", "Try Again")) { library.reload() }
        }
    }
}

extension View {
    func problemAlert(_ problem: Binding<Problem?>) -> some View {
        alert(problem.wrappedValue?.title ?? "", isPresented: .present(problem), presenting: problem.wrappedValue) { _ in } message: { Text($0.reason) }
    }
}
