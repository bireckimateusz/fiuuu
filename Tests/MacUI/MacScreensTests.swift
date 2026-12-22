import XCTest

@MainActor
final class MacScreensTests: XCTestCase {
    private var app: XCUIApplication!
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func start(trusted: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-connect", "-AppleLanguages", "(pl)", "-AppleLocale", "pl_PL", "-ApplePersistenceIgnoreState", "YES",
                               "-demo-server", environment["DEMO_SERVER"] ?? "127.0.0.1:2222"]
        if trusted { app.launchArguments += ["-demo-fingerprint", environment["DEMO_FINGERPRINT"] ?? ""] }
        app.launch()
        app.activate()
    }

    private func shoot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func text(_ value: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", value, value)).firstMatch
    }

    func test1UnknownServer() {
        start(trusted: false)
        XCTAssertTrue(text("Czy to właściwy serwer?").waitForExistence(timeout: 20))
        shoot("mac 1 tozsamosc")
        app.buttons["Zaufaj i połącz"].click()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        shoot("mac 2 polaczono")
    }

    func test2SiteManagerAndSettings() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        app.typeKey("s", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.windows["Menedżer serwerów"].waitForExistence(timeout: 10))
        shoot("mac 3 menedzer")
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(text("Blokuj aplikację").waitForExistence(timeout: 10))
        shoot("mac 4 ustawienia")
    }

    func test3ConnectFromTheManagerUsesTheOpenWindow() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        app.typeKey("d", modifierFlags: .command)
        XCTAssertTrue(text("Brak połączenia z serwerem").waitForExistence(timeout: 10))
        app.typeKey("s", modifierFlags: [.command, .shift])
        let manager = app.windows["Menedżer serwerów"]
        XCTAssertTrue(manager.waitForExistence(timeout: 10))
        manager.buttons["Połącz"].click()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        XCTAssertEqual(app.windows.count, 1)
    }

    func test4DropOnFolder() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        text("BIR_5101.jpg").press(forDuration: 0.6, thenDragTo: text("archiwum"))
        let sent = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "/archiwum/BIR_5101.jpg", "/archiwum/BIR_5101.jpg")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 20))
        shoot("mac 5 upuszczono")
    }

    func test5Keyboard() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 20))
        app.tables.staticTexts.matching(NSPredicate(format: "value == 'archiwum'")).firstMatch.click()
        app.typeKey(XCUIKeyboardKey.F2.rawValue, modifierFlags: [])
        XCTAssertTrue(app.buttons["Zmień nazwę"].waitForExistence(timeout: 10))
        shoot("mac 6 zmiana nazwy")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        XCTAssertTrue(text("2025").waitForExistence(timeout: 10))
    }
}
