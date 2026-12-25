import XCTest

/// Walks through the app on a real SFTP server and keeps a picture of every screen.
/// The long waits and presses are for GitHub's Intel Macs, which can stand still for half a minute.
@MainActor
final class ScreensTests: XCTestCase {
    private var app: XCUIApplication!
    private var isPolish = true
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func start(polish: Bool = true, trusted: Bool = true, _ arguments: String...) {
        isPolish = polish
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", polish ? "(pl)" : "(en)", "-AppleLocale", polish ? "pl_PL" : "en_US",
                               "-demo-server", environment["DEMO_SERVER"] ?? "127.0.0.1:2222"] + arguments
        if trusted { app.launchArguments += ["-demo-fingerprint", environment["DEMO_FINGERPRINT"] ?? ""] }
        app.launch()
    }

    private func t(_ polish: String, _ english: String) -> String { isPolish ? polish : english }

    private func shoot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func find(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func wait(_ text: String, _ seconds: TimeInterval = 90, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(find(text).waitForExistence(timeout: seconds), "no \(text)", file: file, line: line)
    }

    private func tab(_ name: String) {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
    }

    /// A slow simulator loses a tap that comes while a sheet is still moving.
    private func type(_ text: String, into field: XCUIElement) {
        for _ in 1...3 {
            field.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 20) { break }
        }
        field.typeText(text)
    }

    private func openMatch() {
        find("Agencja Sport").tap()
        wait("public_html")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'mecze'")).firstMatch.tap()
        wait("Legia - Lech")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Legia - Lech'")).firstMatch.tap()
        wait("BIR_4041.jpg")
    }

    func test1EmptyStateAndNewServer() {
        start("-empty")
        wait("Dodaj pierwszy serwer")
        shoot("01 pusto")
        app.buttons["Nowy serwer"].firstMatch.tap()
        wait("Folder startowy")
        shoot("02 nowy serwer")
        app.buttons["Zapisz"].tap()
        wait("Wpisz adres serwera.")
        app.alerts.buttons.firstMatch.tap()
        type("nas.local", into: app.textFields["Host"])
        type("łucja", into: app.textFields["Użytkownik"])
        type("tajne", into: app.secureTextFields["Hasło"])
        app.buttons["Zapisz"].tap()
        wait("nas.local")
    }

    func test2UnknownServerAsksBeforeSendingThePassword() {
        start(trusted: false)
        wait("Agencja Sport")
        shoot("03 serwery")
        find("Agencja Sport").tap()
        wait("Czy to właściwy serwer?")
        shoot("04 tozsamosc")
        app.buttons["Zaufaj i połącz"].tap()
        wait("public_html")
        shoot("05 folder glowny")
    }

    func test3DownloadAndFindTheFile() {
        start()
        openMatch()
        shoot("06 folder meczu")
        find("BIR_4041.jpg").press(forDuration: 3)
        wait("Kopiuj ścieżkę")
        shoot("07 menu pliku")
        app.buttons["Pobierz"].firstMatch.tap()
        tab("Transfery")
        wait("BIR_4041.jpg")
        wait("Zakończone")
        shoot("08 transfery")
        tab("Pobrane")
        wait("BIR_4041.jpg")
        shoot("09 pobrane")
        tab("Serwery")
        let again = row("BIR_4041.jpg", in: app.collectionViews["ServerFiles"])
        XCTAssertTrue(again.waitForExistence(timeout: 90))
        again.press(forDuration: 3)
        wait("Kopiuj ścieżkę")
        app.buttons["Pobierz"].firstMatch.tap()
        wait("Już istnieje: 1 plik")
        wait("zostanie zastąpiony")
        shoot("09b istniejacy plik")
        app.buttons["Zastosuj"].firstMatch.tap()
        XCTAssertTrue(find("Już istnieje: 1 plik").waitForNonExistence(timeout: 90))
        tab("Ustawienia")
        wait("Blokuj aplikację")
        shoot("10 ustawienia")
    }

    func test4EditTextOnTheServer() {
        start()
        openMatch()
        find("opisy.txt").tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 90))
        type("\"a\" -- b\n", into: editor)
        let typed = editor.value as? String ?? ""
        XCTAssertTrue(typed.contains("\"a\" -- b"), "the editor changed what was typed: \(typed)")
        shoot("11 edytor")
        app.buttons["Zapisz"].tap()
        let save = app.buttons["Zapisz"]
        XCTAssertTrue(save.waitForExistence(timeout: 90))
        expectation(for: NSPredicate(format: "enabled == false"), evaluatedWith: save)
        waitForExpectations(timeout: 90)
        app.buttons["Zamknij"].tap()
        wait("BIR_4041.jpg")
    }

    func test5CreateRenameDelete() {
        start()
        find("Agencja Sport").tap()
        wait("public_html")
        app.buttons["Więcej"].firstMatch.tap()
        app.buttons["Nowy folder"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        field.typeText("test-ui")
        app.alerts.buttons["Utwórz"].tap()
        wait("test-ui")
        find("test-ui").press(forDuration: 3)
        app.buttons["Usuń"].firstMatch.tap()
        wait("tego nie da się cofnąć")
        shoot("12 usuwanie")
        app.alerts.buttons["Usuń"].tap()
        XCTAssertTrue(find("test-ui").waitForNonExistence(timeout: 90))
        app.buttons["Więcej"].firstMatch.tap()
        app.buttons["Rozłącz"].tap()
        wait("Rozłączono")
        app.buttons["Połącz"].firstMatch.tap()
        wait("public_html")
    }

    func test6EnglishAndLargeText() {
        start(polish: false, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL")
        wait("Agencja Sport")
        shoot("13 large text servers")
        openMatch()
        shoot("14 large text folder")
        tab("Settings")
        wait("Lock the app")
        shoot("15 large text settings")
    }

    func test7PlainFTPWarning() {
        start(polish: false)
        wait("Old hosting")
        find("Old hosting").press(forDuration: 3)
        app.buttons["Edit"].firstMatch.tap()
        wait("FTP is not encrypted")
        shoot("16 plain ftp")
    }

    func test8FilesOnThisDeviceBesideTheServer() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only a wide iPad has room for it")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        start()
        openMatch()
        let pane = app.descendants(matching: .any)["DevicePane"]
        XCTAssertTrue(pane.waitForExistence(timeout: 90))
        shoot("17 dwa panele")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Pliki na urządzeniu'")).firstMatch.tap()
        XCTAssertTrue(pane.waitForNonExistence(timeout: 90))
        app.buttons["mecze"].firstMatch.tap()
        wait("Legia - Lech")
    }

    func test9DragBetweenTheServerAndThisDevice() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only a wide iPad has room for it")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        start("-showsDevicePane", "YES") // the test before this one hides it, and the app remembers
        openMatch()
        let device = app.collectionViews["DeviceFiles"], server = app.collectionViews["ServerFiles"]
        XCTAssertTrue(device.waitForExistence(timeout: 90))
        drag("BIR_4044.jpg", from: server, to: spot(0.5, in: device), of: device, "an empty folder here")
        drag("BIR_4063.jpg", from: server, to: row("BIR_4044.jpg", in: device).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), of: device, "another file here")
        drag("BIR_4071.jpg", from: server, to: spot(0.8, in: device), of: device, "below the files here")
        shoot("18 przeciagniete z serwera")
        app.buttons["mecze"].firstMatch.tap()
        wait("Raków - Jagiellonia")
        row("Raków - Jagiellonia", in: server).tap()
        wait("Folder jest pusty")
        drag("BIR_4044.jpg", from: device, to: spot(0.5, in: server), of: server, "an empty folder on the server")
        app.buttons["mecze"].firstMatch.tap()
        wait("Legia - Lech")
        drag("BIR_4044.jpg", from: device, to: spot(0.8, in: server), of: server, "below the files on the server")
        shoot("19 przeciagniete na serwer")
    }

    private func spot(_ down: Double, in list: XCUIElement) -> XCUICoordinate {
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: down))
    }

    private func row(_ name: String, in list: XCUIElement) -> XCUIElement {
        list.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func drag(_ name: String, from source: XCUIElement, to place: XCUICoordinate, of list: XCUIElement, _ what: String) {
        // The app follows the finger seconds late here, and a file let go before it is lifted goes nowhere.
        row(name, in: source).coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            .press(forDuration: 3, thenDragTo: place, withVelocity: XCUIGestureVelocity(rawValue: 300), thenHoldForDuration: 6)
        XCTAssertTrue(row(name, in: list).waitForExistence(timeout: 90), "\(name) did not arrive: \(what)")
    }
}
