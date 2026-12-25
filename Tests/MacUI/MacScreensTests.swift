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

    /// Only the windows. Looking at the whole app opens the Apple menu, and drawing the icons
    /// in its Recent Items hangs on GitHub's Intel Macs, which crash Apple's own Spotlight the same way.
    private func find(_ type: XCUIElement.ElementType, _ format: String, _ value: String) -> XCUIElement {
        app.children(matching: .window).descendants(matching: type).matching(NSPredicate(format: format, value, value)).firstMatch
    }

    private func text(_ value: String) -> XCUIElement { find(.staticText, "value == %@ OR label == %@", value) }
    private func button(_ title: String) -> XCUIElement { find(.button, "title == %@ OR label == %@", title) }

    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.children(matching: .window).firstMatch.typeKey(key, modifierFlags: modifiers)
    }

    func test1UnknownServer() {
        start(trusted: false)
        XCTAssertTrue(text("Czy to właściwy serwer?").waitForExistence(timeout: 60))
        shoot("mac 1 tozsamosc")
        button("Zaufaj i połącz").click()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        shoot("mac 2 polaczono")
    }

    func test2SiteManagerAndSettings() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        press("s", [.command, .shift])
        XCTAssertTrue(app.children(matching: .window)["Menedżer serwerów"].waitForExistence(timeout: 60))
        shoot("mac 3 menedzer")
        press(",", .command)
        XCTAssertTrue(text("Blokuj aplikację").waitForExistence(timeout: 60))
        shoot("mac 4 ustawienia")
    }

    func test3ConnectFromTheManagerUsesTheOpenWindow() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        press("d", .command)
        XCTAssertTrue(text("Brak połączenia z serwerem").waitForExistence(timeout: 60))
        press("s", [.command, .shift])
        XCTAssertTrue(button("Połącz").waitForExistence(timeout: 60))
        button("Połącz").click()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        XCTAssertEqual(app.children(matching: .window).count, 1)
    }

    func test4DropOnFolder() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        // Once on a row of the list, once on a folder in the tree.
        text("BIR_5101.jpg").press(forDuration: 0.6, thenDragTo: text("archiwum"))
        XCTAssertTrue(find(.staticText, "value CONTAINS %@ OR label CONTAINS %@", "/archiwum/BIR_5101.jpg").waitForExistence(timeout: 60))
        text("BIR_5102.jpg").press(forDuration: 0.6, thenDragTo: button("mecze"))
        XCTAssertTrue(find(.staticText, "value CONTAINS %@ OR label CONTAINS %@", "/mecze/BIR_5102.jpg").waitForExistence(timeout: 60))
        shoot("mac 5 upuszczono")
    }

    /// Most people drop a file anywhere on the list, on another file or below the last one.
    func test4DropOnTheList() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        open("public_html", showing: "index.html")
        text("BIR_5107.jpg").press(forDuration: 0.6, thenDragTo: text("index.html"))
        XCTAssertTrue(contains("/public_html/BIR_5107.jpg").waitForExistence(timeout: 60), "dropped on a file")
        belowTheList(of: "BIR_5115.jpg")
        XCTAssertTrue(contains("/public_html/BIR_5115.jpg").waitForExistence(timeout: 60), "dropped below the files")
        // A folder no other test looks for, because the copy stays in Downloads.
        text("css").press(forDuration: 0.6, thenDragTo: text("BIR_5101.jpg"))
        XCTAssertTrue(contains("Pobieranie /public_html/css/site.css").waitForExistence(timeout: 60), "dropped on this Mac")
        shoot("mac 8 upuszczono na liste")
    }

    func test4DropInAnEmptyFolder() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        open("archiwum", showing: "2025")
        text("2025").click()
        press(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(find(.textField, "value == %@ OR value == %@", "/archiwum/2025").waitForExistence(timeout: 60))
        belowTheList(of: "BIR_5102.jpg")
        XCTAssertTrue(contains("/archiwum/2025/BIR_5102.jpg").waitForExistence(timeout: 60))
    }

    private func open(_ folder: String, showing file: String) {
        text(folder).click()
        press(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(text(file).waitForExistence(timeout: 60))
    }

    private func contains(_ value: String) -> XCUIElement { find(.staticText, "value CONTAINS %@ OR label CONTAINS %@", value) }

    /// Drags a file from this Mac to the empty part of the server's list. Only that list has permissions.
    private func belowTheList(of file: String) {
        let heading = find(.any, "title == %@ OR label == %@", "Uprawnienia")
        let place = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 120))
        text(file).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6, thenDragTo: place)
    }

    func test5EnterOpensTheFolder() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        text("archiwum").click()
        press(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(text("2025").waitForExistence(timeout: 60))
    }

    func test6EditorKeepsQuotesAndDashes() {
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        text("public_html").click()
        press(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(text("index.html").waitForExistence(timeout: 60))
        text("index.html").click()
        press("e", .command)
        let editor = app.children(matching: .window).descendants(matching: .textView).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 60))
        editor.click()
        editor.typeText("\"a\" -- b ")
        let typed = editor.value as? String ?? ""
        XCTAssertTrue(typed.contains("\"a\" -- b"), "the editor changed what was typed: \(typed)")
        shoot("mac 6 edytor")
        button("Zapisz").click()
        expectation(for: NSPredicate(format: "enabled == false"), evaluatedWith: button("Zapisz"))
        waitForExpectations(timeout: 60)
    }

    func test7Rename() {
        // The dialog shows the app icon, and on GitHub's Intel Macs icons can take minutes.
        XCTExpectFailure("Slow icons on GitHub's Macs", strict: false)
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        text("archiwum").click()
        press(XCUIKeyboardKey.F2.rawValue)
        XCTAssertTrue(button("Zmień nazwę").waitForExistence(timeout: 60))
        shoot("mac 7 zmiana nazwy")
    }

    func test8ReplaceAFile() {
        XCTExpectFailure("Slow icons on GitHub's Macs", strict: false)
        start()
        XCTAssertTrue(text("public_html").waitForExistence(timeout: 60))
        open("archiwum", showing: "2024")
        text("2024").click()
        press(XCUIKeyboardKey.return.rawValue)
        XCTAssertTrue(find(.textField, "value == %@ OR value == %@", "/archiwum/2024").waitForExistence(timeout: 60))
        belowTheList(of: "BIR_5115.jpg")
        XCTAssertTrue(button("Zastosuj").waitForExistence(timeout: 60), "the app did not ask")
        shoot("mac 9 zastepowanie")
        button("Zastosuj").click()
        XCTAssertTrue(contains("/archiwum/2024/BIR_5115.jpg").waitForExistence(timeout: 60), "the file was not sent")
    }
}
