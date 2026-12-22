import SwiftUI

struct FileRow: View {
    let name: String
    let symbol: String
    let isFolder: Bool
    let detail: String?
    @ScaledMetric(relativeTo: .title3) private var symbolWidth = 30

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(isFolder ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ExactText(name).lineLimit(2).truncationMode(.middle)
                if let detail, !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct TransferRow: View {
    let transfer: Transfer
    let speed: Double?
    let queue: TransferQueue

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(transfer.name.shown, systemImage: transfer.direction == .upload ? "arrow.up" : "arrow.down").lineLimit(1).truncationMode(.middle)
                Text(transfer.serverName).font(.footnote).foregroundStyle(.secondary)
                if transfer.state == .running || transfer.state == .paused { ProgressView(value: transfer.fraction ?? 0) }
                Text(status).font(.footnote).monospacedDigit().foregroundStyle(isFailed ? AnyShapeStyle(Color.alarm) : AnyShapeStyle(.secondary))
            }
            .accessibilityElement(children: .combine)
            switch transfer.state {
            case .running, .waiting: control(tr("Wstrzymaj", "Pause"), "pause.circle") { queue.pause(transfer.id) }
            case .paused, .failed: control(transfer.state == .paused ? tr("Wznów", "Resume") : tr("Ponów", "Retry"), transfer.state == .paused ? "play.circle" : "arrow.clockwise.circle") { queue.resume(transfer.id) }
            case .done: EmptyView()
            }
        }
        .padding(.vertical, 4)
    }

    private func control(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.title2)
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.borderless)
    }

    private var isFailed: Bool { if case .failed = transfer.state { true } else { false } }

    private var status: String {
        let amount = transfer.total.map { tr("\(transfer.transferred.fileSize) z \($0.fileSize)", "\(transfer.transferred.fileSize) of \($0.fileSize)") } ?? transfer.transferred.fileSize
        return switch transfer.state {
        case .waiting: tr("Czeka", "Waiting")
        case .running: [amount, speed.map { "\(UInt64($0).fileSize)/s" }].compactMap { $0 }.joined(separator: ", ")
        case .paused: tr("Wstrzymane, \(amount)", "Paused, \(amount)")
        case .done: transfer.total?.fileSize ?? tr("Gotowe", "Done")
        case .failed(let reason): reason
        }
    }
}
