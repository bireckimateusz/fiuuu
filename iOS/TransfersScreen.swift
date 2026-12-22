import SwiftUI

struct TransfersScreen: View {
    let queue: TransferQueue

    var body: some View {
        NavigationStack {
            List {
                section(tr("W kolejce", "Queue"), queue.transfers.filter { !$0.isFinished })
                section(tr("Nieudane", "Failed"), queue.transfers.filter { $0.isFinished && $0.state != .done })
                section(tr("Zakończone", "Finished"), queue.transfers.filter { $0.state == .done }.reversed())
            }
            .overlay {
                if queue.transfers.isEmpty {
                    ContentUnavailableView(tr("Brak transferów", "No transfers"), systemImage: "arrow.up.arrow.down", description: Text(tr("Otwórz folder na serwerze i wybierz „Wyślij” albo pobierz plik.", "Open a folder on a server and choose Upload, or download a file.")))
                }
            }
            .navigationTitle(tr("Transfery", "Transfers"))
            .toolbar {
                if !queue.transfers.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu(tr("Więcej", "More"), systemImage: "ellipsis.circle") {
                            Button(tr("Wstrzymaj wszystko", "Pause All"), systemImage: "pause") { queue.pauseAll() }.disabled(queue.activeCount == 0)
                            Button(tr("Wznów wszystko", "Resume All"), systemImage: "play") { queue.resumeAll() }
                                .disabled(!queue.transfers.contains { !$0.isActive && $0.state != .done })
                            Button(tr("Wyczyść zakończone", "Clear Finished"), systemImage: "checkmark") {
                                for transfer in queue.transfers where transfer.state == .done { queue.remove(transfer.id) }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ transfers: [Transfer]) -> some View {
        if !transfers.isEmpty {
            Section(title) {
                ForEach(transfers) { transfer in
                    TransferRow(transfer: transfer, speed: queue.speeds[transfer.id], queue: queue)
                        .swipeActions { Button(transfer.state == .done ? tr("Usuń z listy", "Remove") : tr("Anuluj", "Cancel"), role: .destructive) { queue.remove(transfer.id) } }
                }
            }
        }
    }
}
