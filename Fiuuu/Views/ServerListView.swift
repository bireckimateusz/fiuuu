import SwiftUI

@MainActor
struct ServerListView: View {
    let library: ServerLibrary

    @State private var showingAddServer = false

    var body: some View {
        NavigationStack {
            List {
                if library.loadFailed {
                    Section {
                        Label(
                            Copy.text("Nie udało się odczytać zapisanych kont.", "Couldn’t read saved accounts."),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.red)
                    }
                }

                if library.profiles.isEmpty {
                    Section {
                        emptyState
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 28, leading: 0, bottom: 20, trailing: 0))
                    }
                } else {
                    Section {
                        ForEach(library.profiles) { profile in
                            NavigationLink(value: profile) {
                                ServerRow(profile: profile)
                            }
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    } header: {
                        HStack {
                            Text(Copy.servers)
                            Spacer()
                        }
                    }
                }

                Section {
                    Label(Copy.secureStorage, systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Copy.appName)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddServer = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel(Copy.addServer)
                    .disabled(library.loadFailed)
                }
            }
            .navigationDestination(for: ServerProfile.self) { profile in
                ServerDetailView(profile: profile, library: library)
            }
            .sheet(isPresented: $showingAddServer) {
                AddServerView(library: library)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 92, height: 92)
                Image(systemName: "externaldrive.connected.to.line.below.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 7) {
                Text(Copy.noServersTitle)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(Copy.noServersMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)

            Button {
                showingAddServer = true
            } label: {
                Label(Copy.addFirstServer, systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(FiuuuPrimaryButtonStyle())
            .padding(.horizontal, 28)
            .disabled(library.loadFailed)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}

private struct ServerRow: View {
    let profile: ServerProfile

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(profile.protocolType.isEncrypted ? Color.accentColor.opacity(0.13) : Color.red.opacity(0.12))
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: profile.protocolType.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(profile.protocolType.isEncrypted ? Color.accentColor : .red)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(profile.protocolType.title) · \(profile.host)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
            if profile.protocolType == .ftp {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel(Copy.ftpWarningTitle)
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}