import XCTest
@testable import Fiuuu

@MainActor
final class LogicTests: XCTestCase {
    private func library(_ secrets: SecretStore = MemoryStore()) -> ServerLibrary { ServerLibrary(file: nil, secrets: secrets) }

    func testChangedAddressNeverGetsTheOldPassword() throws {
        let library = library()
        var profile = ServerProfile(name: "A", host: "good.example.com", username: "anna")
        try library.save(profile, secrets: NewSecrets(password: "secret"))
        XCTAssertNoThrow(try library.credential(for: profile))
        profile.host = "evil.example.com"
        XCTAssertThrowsError(try library.credential(for: profile))
        XCTAssertFalse(library.hasSecret(.password, for: profile))
    }

    func testPasswordIsNotReusedWithoutEncryptionOrForAnotherUser() throws {
        let library = library()
        var profile = ServerProfile(host: "example.com", port: 21, username: "anna", protocolType: .ftpsExplicit)
        try library.save(profile, secrets: NewSecrets(password: "test"))
        XCTAssertNoThrow(try library.credential(for: profile))
        XCTAssertFalse(library.hasSecretForAnotherPlace(.password, for: profile))
        profile.protocolType = .ftp
        XCTAssertThrowsError(try library.credential(for: profile))
        XCTAssertTrue(library.hasSecretForAnotherPlace(.password, for: profile), "the form has to say why it asks again")
        XCTAssertFalse(library.hasSecretForAnotherPlace(.password, for: ServerProfile()))
        profile.protocolType = .ftpsExplicit
        profile.username = "piotr"
        XCTAssertThrowsError(try library.credential(for: profile))
    }

    func testRemovingAServerRemovesItsSecrets() throws {
        let secrets = MemoryStore()
        let library = library(secrets)
        let profile = ServerProfile(host: "a.example.com", username: "anna")
        try library.save(profile, secrets: NewSecrets(password: "secret"))
        try library.remove(profile)
        XCTAssertNil(try secrets.read(.password, for: profile.id, in: .device))
        XCTAssertTrue(library.profiles.isEmpty)
    }

    func testPlainFTPNeedsConsent() async throws {
        let library = library()
        let profile = ServerProfile(host: "127.0.0.1", port: 1, username: "anna", protocolType: .ftp)
        try library.save(profile, secrets: NewSecrets(password: "secret"))
        do {
            _ = try await library.connect(to: profile)
            XCTFail("connected without consent")
        } catch {
            XCTAssertEqual(error as? AppError, .plainFTPNotAllowed)
        }
    }

    func testFileZillaImport() throws {
        let xml = """
        <?xml version="1.0"?><FileZilla3><Servers><Folder>Klienci
        <Server><Host>ftp.example.com</Host><Port>21</Port><Protocol>0</Protocol><User>jan</User><Pass encoding="base64">emHFvMOzxYLEhw==</Pass><Name>Strona</Name><RemoteDir>1 0 3 var 3 www</RemoteDir></Server>
        <Server><Host>ssh.example.com</Host><Port>2200</Port><Protocol>1</Protocol><User>ola</User><Pass encoding="crypt" pubkey="x">abc</Pass><Name>SSH</Name></Server>
        <Server><Host>s3.example.com</Host><Port>443</Port><Protocol>7</Protocol><User>x</User></Server>
        </Folder></Servers></FileZilla3>
        """
        let servers = try FileZillaImport.read(Data(xml.utf8))
        XCTAssertEqual(servers.count, 2)
        XCTAssertEqual(servers[0].profile.protocolType, .ftpsExplicit)
        XCTAssertEqual(servers[0].password, "zażółć")
        XCTAssertEqual(servers[0].profile.startFolder, "/var/www")
        XCTAssertEqual(servers[1].profile.port, 2200)
        XCTAssertNil(servers[1].password)
        XCTAssertThrowsError(try FileZillaImport.read(Data("<html/>".utf8)))
    }

    func testFilesThatCanBeText() {
        XCTAssertTrue([".htaccess", "index.php", "logo.svg", "opisy.txt", "README"].allSatisfy(canBeText))
        XCTAssertFalse(["BIR_4041.jpg", "gol.MOV", "kopia.zip", "umowa.pdf"].contains(where: canBeText))
    }

    func testKeepingBothFilesPicksFreeNames() {
        let server = ServerProfile(host: "a", username: "b")
        let item = { (name: String, taken: Bool) in
            TransferPlan.Item(remotePath: "/x/\(name)", local: URL(filePath: "/tmp/\(name)"), size: 1, modifiedAt: 1, existing: taken ? FileVersion(size: 1, modifiedAt: 1) : nil)
        }
        let plan = TransferPlan(server: server, direction: .upload, items: [item("a.jpg", true), item("a 2.jpg", false)])
        XCTAssertEqual(plan.transfers(.keepBoth).map(\.remotePath), ["/x/a 3.jpg", "/x/a 2.jpg"])
        let known = TransferPlan(server: server, direction: .upload, items: [item("a.jpg", true)], taken: ["/x/a.jpg", "/x/a 2.jpg"])
        XCTAssertEqual(known.transfers(.keepBoth).map(\.remotePath), ["/x/a 3.jpg"], "the second copy is already on the server")
        XCTAssertEqual(plan.transfers(.skip).map(\.remotePath), ["/x/a 2.jpg"])
        XCTAssertEqual(plan.transfers(.replace).map(\.replacesExisting), [true, false])
    }

    func testUploadsThatFoundTheirNameTakenCanReplaceOrBeSkipped() throws {
        let transfer = { (name: String, isNameTaken: Bool?) in
            var transfer = Transfer(serverID: UUID(), serverName: "a", direction: .upload, remotePath: "/x/\(name)", local: LocalFile(URL(filePath: "/tmp/\(name)")))
            transfer.state = .failed("x")
            transfer.isNameTaken = isNameTaken
            return transfer
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        // A queue saved by an older version has no such field, which is what nil leaves behind.
        try JSONEncoder().encode([transfer("a.jpg", true), transfer("b.jpg", nil)]).write(to: file)
        let queue = { TransferQueue(library: self.library(), log: ActivityLog(), file: file) }

        let skipping = queue()
        XCTAssertEqual(skipping.blocked.map(\.name), ["a.jpg"])
        skipping.settleExisting(.skip)
        XCTAssertEqual(skipping.transfers.map(\.whenTaken), [.skip, nil], "other failures stay as they are")
        XCTAssertEqual(skipping.transfers.map(\.isFailed), [false, true])

        try JSONEncoder().encode([transfer("a.jpg", true), transfer("b.jpg", nil)]).write(to: file)
        let replacing = queue()
        replacing.settleExisting(.replace)
        XCTAssertEqual(replacing.transfers.map(\.whenTaken), [.replace, nil])
        XCTAssertTrue(replacing.blocked.isEmpty)
    }

    func testOneAnswerCoversTheWholeQueue() {
        let queue = TransferQueue(library: library(), log: ActivityLog(), file: nil)
        let transfer = { (name: String, state: Transfer.State, direction: Transfer.Direction) in
            var transfer = Transfer(serverID: UUID(), serverName: "a", direction: direction, remotePath: "/x/\(name)", local: LocalFile(URL(filePath: "/tmp/\(name)")))
            transfer.state = state
            transfer.isNameTaken = state == .failed("x")
            return transfer
        }
        queue.add([transfer("a.jpg", .failed("x"), .upload), transfer("b.jpg", .paused, .upload), transfer("c.jpg", .paused, .download)])
        XCTAssertEqual(queue.undecidedCount, 1)
        queue.settleExisting(.replaceIfNewer)
        XCTAssertEqual(queue.transfers.map(\.whenTaken), [.replaceIfNewer, .replaceIfNewer, nil])
        XCTAssertEqual(queue.undecidedCount, 0)
    }

    func testConditionsForReplacing() {
        let old = FileVersion(size: 10, modifiedAt: 100)
        let outcome = { (action: ExistingFileAction, size: UInt64?, time: Int64?) in action.outcome(new: FileVersion(size: size, modifiedAt: time), old: old) }
        XCTAssertEqual(outcome(.replaceIfNewer, 10, 101), .replace)
        XCTAssertEqual(outcome(.replaceIfNewer, 11, 100), .skip)
        XCTAssertEqual(outcome(.replaceIfDifferentSize, 11, 1), .replace)
        XCTAssertEqual(outcome(.replaceIfDifferentSize, 10, 200), .skip)
        XCTAssertEqual(outcome(.replaceIfDifferentSizeOrNewer, 10, 200), .replace)
        XCTAssertEqual(outcome(.replaceIfDifferentSizeOrNewer, 10, 100), .skip)
        XCTAssertEqual(ExistingFileAction.replaceIfNewer.outcome(new: old, old: FileVersion()), .replace, "a server without dates must not hold back a file")
    }

    func testPlansForOneServerShareTheQuestion() {
        defer { ExistingFileAction.setAlways(nil, .upload) }
        let queue = TransferQueue(library: library(), log: ActivityLog(), file: nil)
        queue.suspend()
        let server = ServerProfile(host: "a", username: "b")
        let plan = { (server: ServerProfile, name: String) in
            TransferPlan(server: server, direction: .upload, items: [.init(remotePath: "/x/\(name)", local: URL(filePath: "/tmp/\(name)"), size: 1, modifiedAt: 1, existing: FileVersion())])
        }
        var waiting: [TransferPlan] = []
        for name in ["a.jpg", "b.jpg", "a.jpg"] { queue.addOrAsk(plan(server, name), &waiting) }
        XCTAssertEqual(waiting.map(\.conflicts.count), [2])
        queue.addOrAsk(plan(ServerProfile(host: "c", username: "d"), "a.jpg"), &waiting)
        XCTAssertEqual(waiting.count, 2)
        XCTAssertTrue(queue.transfers.isEmpty)

        ExistingFileAction.setAlways(.replace, .upload)
        queue.addOrAsk(plan(server, "c.jpg"), &waiting)
        XCTAssertEqual(waiting.count, 2, "answered for good, so no question")
        XCTAssertEqual(queue.transfers.map(\.replacesExisting), [true])
    }

    func testUploadsToOneFileTakeTurns() {
        let first = UUID(), second = UUID()
        let transfer = { (server: UUID, path: String, local: String, direction: Transfer.Direction) in
            Transfer(serverID: server, serverName: "a", direction: direction, remotePath: path, local: LocalFile(URL(filePath: local)))
        }
        let upload = transfer(first, "/x/a.jpg", "/tmp/a.jpg", .upload)
        XCTAssertTrue(upload.hasSameTarget(as: transfer(first, "/x/a.jpg", "/other/a.jpg", .upload)))
        XCTAssertFalse(upload.hasSameTarget(as: transfer(second, "/x/a.jpg", "/tmp/a.jpg", .upload)))
        XCTAssertFalse(upload.hasSameTarget(as: transfer(first, "/x/b.jpg", "/tmp/a.jpg", .upload)))
        XCTAssertFalse(upload.hasSameTarget(as: transfer(first, "/x/a.jpg", "/tmp/a.jpg", .download)))
    }

    func testNewerDeviceWinsAndDeletionsStay() {
        var old = SavedServers(), new = SavedServers()
        var profile = ServerProfile(name: "Stara", host: "a", username: "b")
        profile.updatedAt = Date(timeIntervalSince1970: 1)
        old.profiles = [profile]
        profile.name = "Nowa"
        profile.updatedAt = Date(timeIntervalSince1970: 2)
        new.profiles = [profile]
        XCTAssertEqual(old.merged(with: new).profiles.first?.name, "Nowa")
        XCTAssertEqual(new.merged(with: old).profiles.first?.name, "Nowa")
    }

    func testPermissionsAreReadable() {
        let entry = RemoteEntry(name: "a", path: "/a", isDirectory: false, isSymlink: false, size: 0, modifiedAt: nil, permissions: 0o754)
        XCTAssertEqual(entry.permissionText, "rwxr-xr--")
    }

    func testKeychainKeepsSecrets() throws {
        let store = KeychainStore()
        let id = UUID()
        for value in ["x", "y"] {
            try store.write(Data(value.utf8), .password, for: id, in: .device)
            XCTAssertEqual(try store.read(.password, for: id, in: .device), Data(value.utf8))
        }
        XCTAssertNil(try store.read(.password, for: id, in: .cloud))
        try store.write(nil, .password, for: id, in: .device)
        XCTAssertNil(try store.read(.password, for: id, in: .device))
    }

    func testEndingSyncElsewhereLeavesThePasswordHere() throws {
        defer { AppFolders.defaults.removeObject(forKey: ServerLibrary.syncSettingKey) }
        let store = MemoryStore()
        let library = library(store)
        let profile = ServerProfile(host: "example.com", username: "anna")
        try library.save(profile, secrets: NewSecrets(password: "test"))
        XCTAssertNil(store.read(.password, for: profile.id, in: .cloud))

        try library.setSynced(true)
        XCTAssertNotNil(store.read(.password, for: profile.id, in: .cloud))
        store.write(nil, .password, for: profile.id, in: .cloud)
        XCTAssertNoThrow(try library.credential(for: profile))

        try library.setSynced(false)
        XCTAssertNoThrow(try library.credential(for: profile))
    }

    func testHugeSizesDoNotOverflow() {
        XCTAssertEqual([UInt64.max, 5].total, .max)
        XCTAssertEqual([UInt64(2), 5].total, 7)
    }

    func testNamesCannotHideTheirEnding() {
        XCTAssertEqual("zdjęcie 🏴󠁧󠁢󠁥󠁮󠁧󠁿.jpg".shown, "zdjęcie 🏴󠁧󠁢󠁥󠁮󠁧󠁿.jpg")
        XCTAssertEqual("a\u{202E}gpj.command".shown, "a\u{FFFD}gpj.command")
    }
}
