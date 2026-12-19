import SwiftUI

@MainActor
struct ServerDetailView: View {
    let profile: ServerProfile
    let library: ServerLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var showingDeleteConfirmation = false
    @State private var showingDeleteError = false

    var body: some View {
        List {
            Section(Copy.connection) {
                LabeledContent(Copy.address, value: "\(profile.host):\(profile.port)")
                LabeledContent(Copy.protocolName, value: profile.protocolType.title)
                LabeledContent(Copy.username, value: profile.username)
                LabeledContent(Copy.path, value: profile.remotePath)
            }

            Section(Copy.security) {
                if profile.protocolType == .ftp {
                    Label(Copy.ftpWarningTitle, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(Copy.ftpWarningMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label(Copy.protocolEncrypted, systemImage: "lock.shield.fill")
                        .foregroundStyle(.primary)
                    Text(Copy.connectPrompt)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Label(Copy.secureStorage, systemImage: "key.horizontal.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Text(Copy.delete)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .navigationTitle(profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(Copy.deleteConfirmation, isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
            Button(Copy.delete, role: .destructive) {
                deleteProfile()
            }
            Button(Copy.cancel, role: .cancel) { }
        } message: {
            Text(Copy.deleteMessage)
        }
        .alert(Copy.text("Nie udało się usunąć konta", "Couldn’t delete the account"), isPresented: $showingDeleteError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(Copy.genericError)
        }
    }

    private func deleteProfile() {
        do {
            try library.remove(profile)
            dismiss()
        } catch {
            showingDeleteError = true
        }
    }
}