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
}
