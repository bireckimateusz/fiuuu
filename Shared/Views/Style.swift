import SwiftUI

extension Color {
    /// The brand colour. Put ink on it, never white, and never use it for text on a light background.
    static let amber = Color(red: 0.961, green: 0.722, blue: 0.239)
    static let ink = Color(red: 0.122, green: 0.122, blue: 0.122)

    /// Red that stays readable as small text.
    static var alarm: Color { Color.red.readable }

    /// Small text that steps back. The system's secondary grey is too light for it.
    static var quiet: Color { .primary.opacity(0.7) }

    /// Closer to the text colour. `mix` needs iOS 18 and macOS 15.
    var readable: Color {
        if #available(iOS 18, macOS 15, *) { mix(with: .primary, by: 0.35) } else { .primary }
    }
}

/// A form field whose name stays visible while it is filled in. iOS drops the name otherwise.
struct Field<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        LabeledContent {
            content.multilineTextAlignment(.trailing).accessibilityLabel(title)
        } label: {
            Text(title)
        }
        #else
        content
        #endif
    }
}

/// The one main action on a screen.
struct MainActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    #if os(macOS)
    private let height = 28.0, padding = 14.0, radius = 7.0
    #else
    private let height = 44.0, padding = 20.0, radius = 12.0
    #endif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, padding)
            .frame(minHeight: height)
            .background(Color.amber.opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.4), in: .rect(cornerRadius: radius))
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == MainActionStyle {
    static var mainAction: MainActionStyle { MainActionStyle() }
}

extension View {
    /// Grouped forms on the Mac push footers to the right edge.
    func footer() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).foregroundStyle(Color.quiet)
    }
}

extension RemoteEntry {
    var symbol: String { isDirectory ? "folder.fill" : fileSymbol(name) }
}

/// Editing these as text could only end in an error.
func canBeText(_ name: String) -> Bool {
    let ending = (name as NSString).pathExtension.lowercased()
    return ending == "svg" || !(["photo", "film", "waveform", "doc.zipper"].contains(fileSymbol(name)) || ["pdf", "doc", "docx"].contains(ending))
}

func fileSymbol(_ name: String) -> String {
    switch (name as NSString).pathExtension.lowercased() {
    case "jpg", "jpeg", "png", "heic", "gif", "webp", "tif", "tiff", "raw", "cr3", "nef", "arw", "dng", "svg": "photo"
    case "mp4", "mov", "mkv", "avi", "m4v": "film"
    case "mp3", "wav", "aac", "m4a", "flac": "waveform"
    case "zip", "gz", "tar", "tgz", "7z", "rar", "bz2", "xz": "doc.zipper"
    case "html", "htm", "css", "js", "ts", "php", "json", "xml", "yml", "yaml", "sh", "py", "rb", "sql", "conf", "ini", "env": "chevron.left.forwardslash.chevron.right"
    case "txt", "md", "log", "csv", "pdf", "rtf", "doc", "docx": "doc.text"
    default: "doc"
    }
}

/// A small symbol beside text. A `Label` in a list keeps a wide column for its symbol.
struct IconText: View {
    let text: String
    let symbol: String

    init(_ text: String, _ symbol: String) {
        self.text = text
        self.symbol = symbol
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
            Text(text)
        }
    }
}

/// Text that is compared or typed letter by letter: fingerprints, addresses, paths, file names.
/// Wrapped as plain text it gets a hyphen that is not part of it. Invisible break points prevent that.
struct ExactText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.map(String.init).joined(separator: "\u{200B}")).accessibilityLabel(text)
    }
}

/// How the connection is protected, always written out and never shown by colour alone.
struct TrustLabel: View {
    let profile: ServerProfile

    var body: some View {
        if profile.protocolType.isEncrypted {
            let name = profile.protocolType == .sftp ? "SFTP" : "FTPS"
            IconText(tr("\(name), połączenie szyfrowane", "\(name), encrypted connection"), "lock.fill")
                .foregroundStyle(Color.quiet)
        } else {
            IconText(tr("FTP bez szyfrowania", "FTP, not encrypted"), "exclamationmark.triangle.fill")
                .foregroundStyle(Color.alarm)
        }
    }
}
