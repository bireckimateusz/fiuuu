import Foundation

/// What to do with a file whose name is already taken.
enum ExistingFileAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case replace, replaceIfNewer, replaceIfDifferentSize, replaceIfDifferentSizeOrNewer, keepBoth, skip

    enum Outcome: Sendable { case replace, keepBoth, skip }

    var id: Self { self }

    /// A size or date the server did not give cannot show that the files are the same, so the new one is sent.
    func outcome(new: FileVersion, old: FileVersion) -> Outcome {
        let isNewer = if let new = new.modifiedAt, let old = old.modifiedAt { new > old } else { true }
        let isDifferentSize = if let new = new.size, let old = old.size { new != old } else { true }
        return switch self {
        case .replace: .replace
        case .replaceIfNewer: isNewer ? .replace : .skip
        case .replaceIfDifferentSize: isDifferentSize ? .replace : .skip
        case .replaceIfDifferentSizeOrNewer: isDifferentSize || isNewer ? .replace : .skip
        case .keepBoth: .keepBoth
        case .skip: .skip
        }
    }

    /// The answer the user gave for good, or nil when Fiuuu should ask.
    static func always(_ direction: Transfer.Direction) -> Self? {
        AppFolders.defaults.string(forKey: key(direction)).flatMap(Self.init)
    }

    static func setAlways(_ action: Self?, _ direction: Transfer.Direction) {
        AppFolders.defaults.set(action?.rawValue, forKey: key(direction))
    }

    static func key(_ direction: Transfer.Direction) -> String {
        direction == .upload ? "existingFilesOnUpload" : "existingFilesOnDownload"
    }

    var title: String {
        switch self {
        case .replace: tr("Zastąp", "Replace")
        case .replaceIfNewer: tr("Zastąp, jeśli nowy plik ma późniejszą datę", "Replace if the new file has a later date")
        case .replaceIfDifferentSize: tr("Zastąp, jeśli rozmiar jest inny", "Replace if the size is different")
        case .replaceIfDifferentSizeOrNewer: tr("Zastąp, jeśli rozmiar jest inny lub data późniejsza", "Replace if the size is different or the date is later")
        case .keepBoth: tr("Zachowaj oba, nowy dostanie numer w nazwie", "Keep both and number the new one")
        case .skip: tr("Pomiń", "Skip")
        }
    }
}

struct FileVersion: Codable, Equatable, Sendable {
    var size: UInt64?
    var modifiedAt: Int64?

    var text: String {
        let date = modifiedAt.map { Date(timeIntervalSince1970: Double($0)).formatted(date: .abbreviated, time: .shortened) }
        let known = [size?.fileSize, date].compactMap { $0 }
        return known.isEmpty ? tr("brak danych", "unknown") : known.joined(separator: ", ")
    }
}

/// One line of the question about files that already exist.
struct ExistingFile: Identifiable, Sendable {
    let id: String
    let name: String
    let folder: String
    let new: FileVersion
    let old: FileVersion
}
