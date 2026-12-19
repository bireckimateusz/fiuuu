import Foundation
import Observation
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum FiuuuStyle {
    static let amber = Color(red: 0.961, green: 0.722, blue: 0.239)
    static let ink = Color(red: 0.122, green: 0.122, blue: 0.122)
    static let control = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.961, green: 0.722, blue: 0.239, alpha: 1)
        }
        return UIColor(red: 0.36, green: 0.24, blue: 0.03, alpha: 1)
    })
}

struct FiuuuPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(FiuuuStyle.ink)
            .padding(.horizontal, 16)
            .frame(minWidth: 44, minHeight: 44)
            .background(
                FiuuuStyle.amber.opacity(configuration.isPressed ? 0.72 : 1),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private enum FiuuuTab: Hashable {
    case servers
    case files
    case transfers
    case settings
}

@MainActor
struct FiuuuRootView: View {
    let library: ServerLibrary
    let localFiles: LocalFileLibrary
    let transfers: TransferLibrary

    @State private var selection: FiuuuTab = .files

    var body: some View {
        TabView(selection: $selection) {
            ServerListView(library: library)
                .tabItem { Label(Copy.servers, systemImage: "externaldrive") }
                .tag(FiuuuTab.servers)

            FileWorkspaceView(library: library, localFiles: localFiles, transfers: transfers)
                .tabItem { Label(Copy.files, systemImage: "folder") }
                .tag(FiuuuTab.files)

            TransferListView(transfers: transfers)
                .tabItem { Label(Copy.transfers, systemImage: "arrow.up.arrow.down") }
                .tag(FiuuuTab.transfers)

            SettingsView()
                .tabItem { Label(Copy.settings, systemImage: "gearshape") }
                .tag(FiuuuTab.settings)
        }
        .toolbarBackground(.visible, for: .tabBar)
    }
}

@MainActor
struct FileWorkspaceView: View {
    let library: ServerLibrary
    let localFiles: LocalFileLibrary
    let transfers: TransferLibrary

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedProfileID: UUID?
    @State private var showingAddServer = false
    @State private var showingFileImporter = false
    @State private var isImportingFiles = false
    @State private var importError: String?
    @State private var errorTitle = Copy.text("Nie udało się dodać pliku", "Couldn’t add the file")
    @State private var previewURL: URL?

    private var selectedProfile: ServerProfile? {
        library.profiles.first { $0.id == selectedProfileID } ?? library.profiles.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize {
                    iPadWorkspace
                } else {
                    iPhoneWorkspace
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(Copy.files)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(Copy.addFiles, systemImage: "folder.badge.plus") {
                            showingFileImporter = true
                        }
                        Button(Copy.addServer, systemImage: "server.rack") {
                            showingAddServer = true
                        }
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel(Copy.text("Dodaj pliki lub serwer", "Add files or server"))
                    .disabled(isImportingFiles)
                }
            }
            .sheet(isPresented: $showingAddServer) {
                AddServerView(library: library)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true,
                onCompletion: handleImport
            )
            .quickLookPreview($previewURL)
            .alert(errorTitle, isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? Copy.genericError)
            }
        }
    }

    private var iPhoneWorkspace: some View {
        List {
            Section {
                remotePanel
            } header: {
                Text(Copy.remoteFiles)
            }

            Section {
                localPanel
            } header: {
                HStack {
                    Text(Copy.localFiles)
                    Spacer()
                    if isImportingFiles {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(Copy.copyingFiles)
                    } else {
                        Text("\(localFiles.files.count)")
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var iPadWorkspace: some View {
        HStack(alignment: .top, spacing: 16) {
            workspaceCard(title: Copy.localFiles, count: localFiles.files.count) {
                localPanel
            }
            workspaceCard(title: Copy.remoteFiles, count: nil) {
                remotePanel
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func workspaceCard<Content: View>(
        title: String,
        count: Int?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let count {
                    Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Divider()
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var remotePanel: some View {
        if library.profiles.isEmpty {
            ContentUnavailableView {
                Label(Copy.noServerTitle, systemImage: "externaldrive.badge.plus")
            } description: {
                Text(Copy.noServerMessage)
            } actions: {
                Button(Copy.addServer) { showingAddServer = true }
                    .buttonStyle(FiuuuPrimaryButtonStyle())
            }
            .padding(.vertical, 16)
        } else if let selectedProfile {
            VStack(alignment: .leading, spacing: 12) {
                Menu {
                    ForEach(library.profiles) { profile in
                        Button {
                            selectedProfileID = profile.id
                        } label: {
                            if selectedProfile.id == profile.id {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                    Button(Copy.addServer, systemImage: "plus") { showingAddServer = true }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selectedProfile.protocolType.symbol)
                            .font(.title3)
                            .foregroundStyle(selectedProfile.protocolType == .ftp ? .red : .primary)
                            .frame(width: 42, height: 42)
                            .background(FiuuuStyle.amber.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(selectedProfile.name).font(.headline).foregroundStyle(.primary)
                            Text("\(selectedProfile.protocolType.title) · \(selectedProfile.host)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                if selectedProfile.protocolType == .ftp {
                    Label(Copy.ftpWarningTitle, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.red)
                }

                RemoteBrowserView(library: library, profile: selectedProfile, localFiles: localFiles, transfers: transfers)
            }
            .padding(.vertical, 8)
        } else {
            ContentUnavailableView(Copy.noServerTitle, systemImage: "externaldrive")
        }
    }

    @ViewBuilder
    private var localPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isImportingFiles {
                Label(Copy.copyingFiles, systemImage: "doc.badge.arrow.up")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            localFilesContent
        }
    }

    @ViewBuilder
    private var localFilesContent: some View {
        if localFiles.loadFailed {
            ContentUnavailableView {
                Label(Copy.text("Nie można odczytać plików", "Couldn’t read files"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(Copy.genericError)
            }
            .padding(.vertical, 14)
        } else if localFiles.files.isEmpty {
            ContentUnavailableView {
                Label(Copy.text("Brak lokalnych plików", "No local files"), systemImage: "doc")
            } description: {
                Text(Copy.noLocalFiles)
            } actions: {
                Button(Copy.addFiles, systemImage: "plus") { showingFileImporter = true }
                    .buttonStyle(.bordered)
                    .disabled(isImportingFiles)
            }
            .padding(.vertical, 14)
        } else {
            VStack(spacing: 0) {
                ForEach(localFiles.files) { file in
                    HStack(spacing: 12) {
                        Button {
                            previewURL = localFiles.fileURL(for: file)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: file.symbol)
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 38, height: 42)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(file.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    Text(file.byteCount.formatted(.byteCount(style: .file)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)

                        ShareLink(item: localFiles.fileURL(for: file)) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .contextMenu {
                        Button(Copy.text("Podgląd", "Preview"), systemImage: "eye") {
                            previewURL = localFiles.fileURL(for: file)
                        }
                        ShareLink(item: localFiles.fileURL(for: file))
                        Button(Copy.delete, systemImage: "trash", role: .destructive) {
                            do {
                                try localFiles.remove(file)
                            } catch {
                                errorTitle = Copy.text("Nie udało się usunąć pliku", "Couldn’t remove the file")
                                importError = error.localizedDescription
                            }
                        }
                    }
                    if file.id != localFiles.files.last?.id { Divider().padding(.leading, 50) }
                }
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            isImportingFiles = true
            Task { @MainActor in
                defer { isImportingFiles = false }
                do {
                    try await localFiles.importFiles(urls)
                } catch {
                    errorTitle = Copy.text("Nie udało się dodać pliku", "Couldn’t add the file")
                    importError = error.localizedDescription
                }
            }
        case .failure(let error):
            errorTitle = Copy.text("Nie udało się dodać pliku", "Couldn’t add the file")
            importError = error.localizedDescription
        }
    }
}

struct LocalFileRecord: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var storedName: String
    var byteCount: Int64

    var symbol: String {
        switch URL(filePath: name).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "tif", "tiff": "photo"
        case "mov", "mp4", "m4v": "film"
        case "pdf": "doc.richtext"
        case "zip", "7z", "gz", "tar": "archivebox"
        default: "doc"
        }
    }
}

enum LocalFileLibraryError: Error {
    case notARegularFile
    case missingFile
}

@MainActor
@Observable
final class LocalFileLibrary {
    private(set) var files: [LocalFileRecord] = []
    private(set) var loadFailed = false
    private let fileManager = FileManager.default

    private var directoryURL: URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Fiuuu/OnDeviceFiles", isDirectory: true)
    }

    private var indexURL: URL {
        directoryURL.deletingLastPathComponent().appendingPathComponent("local-files.json")
    }

    init() {
        do {
            try prepareDirectory()
            guard fileManager.fileExists(atPath: indexURL.path) else { return }
            let data = try Data(contentsOf: indexURL)
            files = try JSONDecoder().decode([LocalFileRecord].self, from: data)
                .filter { fileManager.fileExists(atPath: directoryURL.appendingPathComponent($0.storedName).path) }
        } catch {
            files = []
            loadFailed = true
        }
    }

    func fileURL(for record: LocalFileRecord) -> URL {
        directoryURL.appendingPathComponent(record.storedName)
    }

    @discardableResult
    func importFiles(_ urls: [URL]) async throws -> [LocalFileRecord] {
        let directoryURL = directoryURL
        let (newRecords, copiedURLs) = try await Task.detached(priority: .userInitiated) {
            try Self.copyFiles(urls, into: directoryURL)
        }.value

        let updated = newRecords + files
        do {
            try save(updated)
        } catch {
            let fileManager = FileManager.default
            for url in copiedURLs { try? fileManager.removeItem(at: url) }
            throw error
        }
        files = updated
        return newRecords
    }

    nonisolated private static func copyFiles(_ urls: [URL], into directoryURL: URL) throws -> ([LocalFileRecord], [URL]) {
        let fileManager = FileManager()
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directoryURL.path
        )
        var newRecords: [LocalFileRecord] = []
        var copiedURLs: [URL] = []

        do {
            for sourceURL in urls {
                let hasScope = sourceURL.startAccessingSecurityScopedResource()
                defer { if hasScope { sourceURL.stopAccessingSecurityScopedResource() } }

                let values = try sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true else { throw LocalFileLibraryError.notARegularFile }

                let id = UUID()
                let ext = sourceURL.pathExtension
                let storedName = ext.isEmpty ? id.uuidString : "\(id.uuidString).\(ext)"
                let destinationURL = directoryURL.appendingPathComponent(storedName)
                try fileManager.copyItem(at: sourceURL, to: destinationURL)
                copiedURLs.append(destinationURL)
                try fileManager.setAttributes(
                    [.protectionKey: FileProtectionType.complete],
                    ofItemAtPath: destinationURL.path
                )
                newRecords.append(LocalFileRecord(
                    id: id,
                    name: sourceURL.lastPathComponent,
                    storedName: storedName,
                    byteCount: Int64(values.fileSize ?? 0)
                ))
            }
            return (newRecords, copiedURLs)
        } catch {
            for url in copiedURLs { try? fileManager.removeItem(at: url) }
            throw error
        }
    }

    func newDownloadDestination(named name: String) throws -> URL {
        try prepareDirectory()
        let suffix = URL(filePath: name).pathExtension
        let storedName = suffix.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(suffix)"
        return directoryURL.appendingPathComponent(storedName)
    }

    func registerDownloadedFile(named name: String, at url: URL) throws {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        try fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        let record = LocalFileRecord(
            id: UUID(),
            name: name,
            storedName: url.lastPathComponent,
            byteCount: byteCount
        )
        let updated = [record] + files
        do {
            try save(updated)
            files = updated
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
    }

    func remove(_ record: LocalFileRecord) throws {
        let updated = files.filter { $0.id != record.id }
        let originalURL = fileURL(for: record)
        let recoveryURL = directoryURL.appendingPathComponent(".pending-delete-\(UUID().uuidString)")
        try fileManager.moveItem(at: originalURL, to: recoveryURL)
        do {
            try save(updated)
        } catch {
            try? fileManager.moveItem(at: recoveryURL, to: originalURL)
            throw error
        }
        files = updated
        try? fileManager.removeItem(at: recoveryURL)
    }

    private func save(_ records: [LocalFileRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: indexURL, options: [.atomic, .completeFileProtection])
    }

    private func prepareDirectory() throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directoryURL.path
        )
    }
}

@MainActor
struct TransferListView: View {
    let transfers: TransferLibrary

    var body: some View {
        NavigationStack {
            Group {
                if transfers.records.isEmpty {
                    ContentUnavailableView {
                        Label(Copy.noTransfersTitle, systemImage: "arrow.up.arrow.down")
                    } description: {
                        Text(Copy.noTransfersMessage)
                    }
                } else {
                    List {
                        ForEach(transfers.records) { record in
                            HStack(spacing: 12) {
                                Image(systemName: record.direction.symbol)
                                    .foregroundStyle(FiuuuStyle.control)
                                    .frame(width: 30)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.fileName).lineLimit(1)
                                    Text(record.detail ?? record.direction.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(record.status.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(record.status.tint)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(Copy.text("Wyczyść", "Clear")) { transfers.clearFinished() }
                                .disabled(transfers.records.allSatisfy { $0.status == .running })
                        }
                    }
                }
            }
            .navigationTitle(Copy.transfers)
        }
    }
}

@MainActor
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section(Copy.photographersTitle) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(Copy.finishotOfferTitle, systemImage: "camera.aperture")
                            .font(.headline)
                        Text(Copy.finishotOfferMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Link(destination: URL(string: "https://finishot.win/api/fiuuu-checkout")!) {
                            Label(Copy.text("Otwórz ofertę Finishot", "Open Finishot offer"), systemImage: "arrow.up.right")
                        }
                        .buttonStyle(FiuuuPrimaryButtonStyle())
                        Label(Copy.finishotOfferPending, systemImage: "clock")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

                Section(Copy.privacyTitle) {
                    Label(Copy.secureStorage, systemImage: "key.horizontal")
                    Label(Copy.noAccountService, systemImage: "hand.raised")
                }

                Section {
                    HStack(spacing: 12) {
                        Image("FiuuuMark")
                            .resizable()
                            .frame(width: 38, height: 38)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityHidden(true)
                        LabeledContent(Copy.appName, value: "0.1")
                    }
                    Text(Copy.oneTimeAppPurchase)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(Copy.settings)
            .listStyle(.insetGrouped)
        }
    }
}
