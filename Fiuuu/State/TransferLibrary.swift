import Foundation
import Observation
import SwiftUI

enum TransferDirection: String, Codable, Hashable {
    case upload
    case download

    var title: String {
        switch self {
        case .upload: Copy.upload
        case .download: Copy.download
        }
    }

    var symbol: String {
        switch self {
        case .upload: "arrow.up.doc"
        case .download: "arrow.down.doc"
        }
    }
}

enum TransferStatus: String, Codable, Hashable {
    case running
    case complete
    case failed

    var title: String {
        switch self {
        case .running: Copy.text("W toku", "In progress")
        case .complete: Copy.text("Zakończono", "Completed")
        case .failed: Copy.text("Niepowodzenie", "Failed")
        }
    }

    var tint: Color {
        switch self {
        case .running: FiuuuStyle.control
        case .complete: .secondary
        case .failed: .red
        }
    }
}

struct TransferRecord: Identifiable, Hashable {
    let id: UUID
    let fileName: String
    let direction: TransferDirection
    var status: TransferStatus
    var detail: String?
}

@MainActor
@Observable
final class TransferLibrary {
    private(set) var records: [TransferRecord] = []

    @discardableResult
    func begin(fileName: String, direction: TransferDirection) -> UUID {
        let id = UUID()
        records.insert(
            TransferRecord(id: id, fileName: fileName, direction: direction, status: .running, detail: nil),
            at: 0
        )
        return id
    }

    func complete(_ id: UUID) {
        update(id, status: .complete, detail: nil)
    }

    func fail(_ id: UUID, message: String) {
        update(id, status: .failed, detail: message)
    }

    func clearFinished() {
        records.removeAll { $0.status != .running }
    }

    private func update(_ id: UUID, status: TransferStatus, detail: String?) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].status = status
        records[index].detail = detail
    }
}