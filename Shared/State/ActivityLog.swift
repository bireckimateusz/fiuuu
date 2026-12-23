import Foundation
import Observation

/// The running account of what the app did, shown at the top of the Mac window.
/// It never holds passwords, keys or file contents, and it is not saved.
@MainActor
@Observable
final class ActivityLog {
    enum Kind { case status, command, response, error }

    struct Line: Identifiable {
        let id: Int
        let time = Date.now
        let server: String
        let kind: Kind
        let text: String
    }

    private(set) var lines: [Line] = []
    @ObservationIgnored private var nextID = 0

    func add(_ kind: Kind, _ server: String, _ text: String) {
        lines.append(Line(id: nextID, server: server, kind: kind, text: text))
        nextID += 1
        if lines.count > 1_000 { lines.removeFirst(200) }
    }

    func clear() {
        lines = []
    }
}
