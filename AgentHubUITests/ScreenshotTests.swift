import XCTest

/// Captures App Store screenshots against a demo server.
/// Inputs (environment of the test runner; pass as TEST_RUNNER_<NAME> to xcodebuild):
///   AH_SERVER, AH_USER, AH_PASSWORD  demo server and account
///   AH_LANG                          "zh-Hans" or "en"
///   SCREENSHOT_DIR                   host directory for the PNGs (also attached to the result bundle)
///   SCREENSHOT_PREFIX                file name prefix, e.g. "iphone-en"
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    func testScreenshots() throws {
        let lang = env["AH_LANG"] ?? "en"
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang == "en" ? "en_US" : "zh_CN"]
        app.launch()

        signInIfNeeded()

        // 1. Projects / workspace sessions
        XCTAssertTrue(app.staticTexts["weather-cli"].firstMatch.waitForExistence(timeout: 30), "workspace list")
        sleep(3)
        if app.staticTexts["Sample Projects"].firstMatch.exists, isPhone {
            shot("01-projects")
            app.staticTexts["weather-cli"].firstMatch.tap()
        }
        let unitsRow = row(containing: "units")
        XCTAssertTrue(unitsRow.waitForExistence(timeout: 30), "history row")
        sleep(2)
        shot(isPhone ? "02-sessions" : "01-projects")

        // 2. Chat: resume the recorded session (markdown, tool calls, diff, test output)
        unitsRow.tap()
        sleep(10)
        shot("03-chat")

        // 3. Terminal: resume another history session in the terminal and send a line
        if isPhone { goBack() }
        let osloRow = row(containing: "Oslo")
        let other: XCUIElement? = osloRow.waitForExistence(timeout: 15) ? osloRow : nil
        if let other {
            other.press(forDuration: 1.2)
            let resume = app.buttons[lang == "en" ? "Resume in Terminal" : "在终端中恢复"].firstMatch
            if resume.waitForExistence(timeout: 5) {
                resume.tap()
                sleep(10)
                let web = app.webViews.firstMatch
                if web.waitForExistence(timeout: 10) {
                    web.tap()
                    sleep(1)
                    app.typeText("What changed in the last commit?\n")
                    sleep(4)
                    if app.keyboards.firstMatch.exists { app.swipeDown(velocity: .fast) }
                    sleep(2)
                }
                shot("04-terminal")
            }
        }

        // 4. Activity tab
        let activity = app.buttons[lang == "en" ? "Activity" : "活动"].firstMatch
        if activity.waitForExistence(timeout: 5) {
            activity.tap()
            sleep(3)
            shot("05-activity")
        }
    }

    /// A list row whose label contains `text` (SwiftUI buttons combine their children's labels).
    @MainActor
    private func row(containing text: String) -> XCUIElement {
        let p = NSPredicate(format: "label CONTAINS[c] %@", text)
        let b = app.buttons.matching(p).firstMatch
        if b.waitForExistence(timeout: 20) { return b }
        let c = app.cells.containing(p).firstMatch
        if c.exists { return c }
        return app.staticTexts.matching(p).firstMatch
    }

    @MainActor private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @MainActor
    private func signInIfNeeded() {
        let server = app.textFields["login.server"]
        guard server.waitForExistence(timeout: 15) else { return }
        server.tap()
        server.typeText(env["AH_SERVER"] ?? "")
        let user = app.textFields["login.username"]
        user.tap()
        user.typeText(env["AH_USER"] ?? "")
        let pw = app.secureTextFields["login.password"]
        pw.tap()
        pw.typeText(env["AH_PASSWORD"] ?? "")
        app.buttons["login.submit"].tap()
    }

    @MainActor
    private func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap(); sleep(2) }
    }

    @MainActor
    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SCREENSHOT_DIR"], !dir.isEmpty {
            let prefix = env["SCREENSHOT_PREFIX"] ?? "shot"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(prefix)-\(name).png"))
        }
    }
}
