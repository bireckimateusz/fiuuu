import Foundation

/// Reads servers from FileZilla's `sitemanager.xml` or from its export file.
final class FileZillaImport: NSObject, XMLParserDelegate {
    struct Server {
        var profile: ServerProfile
        var password: String?
    }

    struct Result: Sendable {
        var added = 0
        var known = 0
        var withoutPassword = 0

        var title: String { tr("Zaimportowano serwery: \(added)", "Imported servers: \(added)") }

        /// `advice` is about the passwords left in FileZilla's file.
        func message(_ advice: String) -> String {
            var parts: [String] = []
            if known > 0 { parts.append(tr("Pominięto, bo już są na liście: \(known).", "Skipped, because they are already on the list: \(known).")) }
            if withoutPassword > 0 { parts.append(tr("Bez hasła: \(withoutPassword). Wpisz je w danych tych serwerów.", "Without a password: \(withoutPassword). Enter it in the details of those servers.")) }
            if added > withoutPassword { parts.append(advice) }
            return parts.joined(separator: "\n\n")
        }
    }

    private var servers: [Server] = []
    private var fields: [String: String]?
    private var passwordEncoding = ""
    private var text = ""
    private var sawRoot = false

    static func read(_ data: Data) throws -> [Server] {
        let reader = FileZillaImport()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.sawRoot else { throw AppError.unreadableImport }
        guard !reader.servers.isEmpty else { throw AppError.nothingToImport }
        return reader.servers
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "FileZilla3", "FileZilla": sawRoot = true
        case "Server": fields = [:]
        case "Pass": passwordEncoding = attributes["encoding"] ?? ""
        default: break
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "Server" {
            if let fields, let server = server(from: fields) { servers.append(server) }
            fields = nil
        } else {
            fields?[name] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        text = ""
    }

    private func server(from fields: [String: String]) -> Server? {
        guard let host = fields["Host"], !host.isEmpty else { return nil }
        let type: ServerProtocol
        switch fields["Protocol"] {
        case "1": type = .sftp
        case "3": type = .ftpsImplicit
        // "FTP" in FileZilla means "FTPS if the server has it". Fiuuu asks before it goes without.
        case "0", "4", nil: type = .ftpsExplicit
        case "6": type = .ftp
        default: return nil
        }
        var profile = ServerProfile()
        profile.name = fields["Name"] ?? ""
        profile.host = host
        profile.port = fields["Port"].flatMap(Int.init) ?? type.defaultPort
        profile.username = fields["User"] ?? ""
        profile.protocolType = type
        profile.startFolder = Self.folder(fields["RemoteDir"] ?? "")
        // With a master password the value is encrypted and cannot be used.
        let password = passwordEncoding == "base64" ? fields["Pass"].flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) } : nil
        return Server(profile: profile, password: password)
    }

    /// FileZilla writes `/var/www` as `1 0 3 var 3 www`: a type, a prefix length and counted names.
    static func folder(_ encoded: String) -> String {
        guard let first = encoded.first, first.isNumber else { return "" }
        var rest = Substring(encoded).drop { $0 != " " }.dropFirst()
        rest = rest.drop { $0 != " " }.dropFirst()
        var path = ""
        while !rest.isEmpty {
            let number = rest.prefix { $0.isNumber }
            guard let length = Int(number), length > 0 else { return "" }
            let name = rest.dropFirst(number.count + 1).prefix(length)
            guard name.count == length else { return "" }
            path += "/\(name)"
            rest = rest.dropFirst(number.count + 1 + length).dropFirst()
        }
        return path
    }
}
