import SwiftUI

enum TransferFilter: CaseIterable, Identifiable {
    case queued, failed, done

    var id: Self { self }

    func includes(_ state: Transfer.State) -> Bool {
        switch (self, state) {
        case (.queued, .waiting), (.queued, .running), (.queued, .paused), (.failed, .failed), (.done, .done): true
        default: false
        }
    }

    var title: String {
        switch self {
        case .queued: tr("W kolejce", "Queued files")
        case .failed: tr("Nieudane", "Failed transfers")
        case .done: tr("Zakończone", "Successful transfers")
        }
    }
}

struct QueuePane: View {
    let queue: TransferQueue
    @Binding var filter: TransferFilter
    @State private var selection: Set<UUID> = []

    private var shown: [Transfer] { queue.transfers.filter { filter.includes($0.state) } }

    var body: some View {
        VStack(spacing: 0) {
            table
            Divider()
            HStack {
                Picker(tr("Pokaż", "Show"), selection: $filter) {
                    ForEach(TransferFilter.allCases) { filter in
                        let number = queue.transfers.filter { filter.includes($0.state) }.count
                        Text(number == 0 ? filter.title : "\(filter.title) (\(number))").tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                switch filter {
                case .queued:
                    Button(tr("Wstrzymaj wszystko", "Pause All")) { queue.pauseAll() }.disabled(queue.activeCount == 0)
                    Button(tr("Wznów wszystko", "Resume All")) { queue.resumeAll() }.disabled(!shown.contains { $0.state == .paused })
                case .failed:
                    if !queue.blocked.isEmpty { Button(tr("Istniejące pliki…", "Existing Files…")) { queue.asksAboutExisting = true } }
                    Button(tr("Ponów wszystkie", "Retry All")) { for transfer in shown { queue.resume(transfer.id) } }.disabled(shown.isEmpty)
                case .done:
                    Button(tr("Wyczyść", "Clear")) { for transfer in shown { queue.remove(transfer.id) } }.disabled(shown.isEmpty)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
    }

    private var table: some View {
        Table(shown, selection: $selection) {
            TableColumn(tr("Plik", "File")) { transfer in
                Label(transfer.name.shown, systemImage: transfer.direction == .upload ? "arrow.up" : "arrow.down")
                    .accessibilityLabel((transfer.direction == .upload ? tr("Wysyłanie", "Upload") : tr("Pobieranie", "Download")) + " " + transfer.name.shown)
            }
            .width(min: 140, ideal: 240)
            TableColumn(tr("Serwer i folder", "Server and folder")) { Text("\($0.serverName) \($0.folder)").foregroundStyle(Color.quiet) }
                .width(min: 120, ideal: 240)
            TableColumn(tr("Rozmiar", "Size")) { Text($0.total?.fileSize ?? "").monospacedDigit() }
                .width(min: 60, ideal: 80)
            TableColumn(tr("Stan", "Status")) { TransferStatusCell(transfer: $0, speed: queue.speeds[$0.id], retry: queue.retries[$0.id]) }
                .width(min: 200, ideal: 340)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let chosen = queue.transfers.filter { ids.contains($0.id) }
            if chosen.contains(where: \.isActive) { Button(tr("Wstrzymaj", "Pause")) { ids.forEach(queue.pause) } }
            if chosen.contains(where: { !$0.isActive && $0.state != .done }) { Button(tr("Wznów", "Resume")) { ids.forEach(queue.resume) } }
            if !chosen.isEmpty { Button(tr("Usuń z kolejki", "Remove From Queue")) { ids.forEach(queue.remove) } }
        }
        .onDeleteCommand { selection.forEach(queue.remove) }
    }
}

private struct TransferStatusCell: View {
    let transfer: Transfer
    let speed: Double?
    let retry: Int?

    var body: some View {
        switch transfer.state {
        case .running where retry != nil:
            Text(tr("Brak połączenia. Następna próba w ciągu \(retry ?? 0) s.", "Connection lost. Trying again within \(retry ?? 0) s."))
        case .running:
            HStack(spacing: 8) {
                ProgressView(value: transfer.fraction ?? 0).frame(minWidth: 60, maxWidth: 160)
                Text([transfer.fraction?.formatted(.percent.precision(.fractionLength(0))), speed.map { "\(UInt64($0).fileSize)/s" }].compactMap { $0 }.joined(separator: ", "))
                    .monospacedDigit()
            }
        case .waiting: Text(tr("Czeka", "Waiting")).foregroundStyle(Color.quiet)
        case .paused: Text(tr("Wstrzymane", "Paused") + (transfer.fraction.map { ", " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")).foregroundStyle(Color.quiet)
        case .done: Text(tr("Gotowe", "Done"))
        case .failed(let reason): Text(reason).foregroundStyle(Color.alarm).help(reason)
        }
    }
}
