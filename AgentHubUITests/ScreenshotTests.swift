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
        executionTimeAllowance = 600
    }

    @MainActor
    func testScreenshots() throws {
        let lang = env["AH_LANG"] ?? "en"
        let en = lang == "en"
        if !isPhone { XCUIDevice.shared.orientation = .landscapeLeft }
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(lang))", "-AppleLocale", en ? "en_US" : "zh_CN"]
        app.launch()

        signInIfNeeded()
        dismissSystemAlerts()

        // 1. Projects and 2. sessions of a workspace
        guard app.staticTexts["weather-cli"].firstMatch.waitForExistence(timeout: 30) else {
            shot("00-debug"); XCTFail("workspace list not shown"); return
        }
        sleep(2)
        dismissSystemAlerts()
        if isPhone {
            if !app.staticTexts["Sample Projects"].firstMatch.exists { goBack() }
            if app.staticTexts["Sample Projects"].firstMatch.exists {
                shot("01-projects")
                app.staticTexts["weather-cli"].firstMatch.tap()
                sleep(2)
            }
        } else {
            showSidebar()
        }
        let unitsRow = row(containing: "units")
        guard unitsRow.exists else { shot("00-debug2"); XCTFail("history row not shown"); return }
        sleep(1)
        shot(isPhone ? "02-sessions" : "01-projects")

        // 3. Chat: resume the recorded session, send a message; the demo agent answers and asks for a permission
        unitsRow.tap()
        sleep(8)
        dismissSystemAlerts()
        let input = app.descendants(matching: .any).matching(identifier: "composer.input").firstMatch
        if input.waitForExistence(timeout: 10) {
            input.tap()
            input.typeText(en ? "Also document --units in the README" : "在 README 里补充 --units 的用法")
            let send = app.buttons["composer.send"].firstMatch
            if send.waitForExistence(timeout: 5) { send.tap() }
            sleep(9)
            if app.keyboards.firstMatch.exists { app.swipeDown(); sleep(1) }
        }
        shot("03-chat")

        // 5. Activity tab (the session now waits for a decision)
        let activity = app.buttons[en ? "Activity" : "活动"].firstMatch
        if activity.exists {
            activity.tap()
            sleep(3)
            shot("05-activity")
        }

        // 4. Terminal: resume another history session in the terminal and send a line
        let sessions = app.buttons[en ? "Sessions" : "会话"].firstMatch
        if sessions.exists { sessions.tap(); sleep(2) }
        if isPhone {
            for _ in 0..<2 where !row(containing: "Stale", timeout: 3).exists { goBack() }
        } else {
            showSidebar()
        }
        let staleRow = row(containing: "Stale")
        if staleRow.exists {
            staleRow.press(forDuration: 1.2)
            let resume = app.buttons[en ? "Resume in Terminal" : "在终端中恢复"].firstMatch
            if resume.waitForExistence(timeout: 5) {
                resume.tap()
                sleep(10)
                let web = app.webViews.firstMatch
                if web.exists {
                    web.tap()
                    sleep(1)
                    app.typeText("What changed in the last commit?\n")
                    sleep(5)
                }
                shot("04-terminal")
            }
        } else {
            shot("00-debug3")
        }
    }

    @MainActor private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// A list row whose label contains `text` (SwiftUI buttons combine their children's labels).
    @MainActor
    private func row(containing text: String, timeout: TimeInterval = 15) -> XCUIElement {
        let p = NSPredicate(format: "label CONTAINS[c] %@", text)
        let b = app.buttons.matching(p).firstMatch
        if b.waitForExistence(timeout: timeout) { return b }
        let c = app.cells.containing(p).firstMatch
        if c.exists { return c }
        return app.staticTexts.matching(p).firstMatch
    }

    @MainActor
    private func showSidebar() {
        if app.staticTexts["Sample Projects"].firstMatch.exists { return }
        let p = NSPredicate(format: "identifier == 'ToggleSidebar' OR label IN {'Show Sidebar', '显示边栏', 'Sidebar', '边栏'}")
        let b = app.buttons.matching(p).firstMatch
        if b.exists { b.tap(); sleep(2) }
    }

    /// The notification permission prompt (and any other SpringBoard alert).
    @MainActor
    private func dismissSystemAlerts() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let alert = sb.alerts.firstMatch
            guard alert.waitForExistence(timeout: 3) else { return }
            let allow = alert.buttons.matching(NSPredicate(format: "label IN {'Allow', '允许'}")).firstMatch
            if allow.exists { allow.tap() } else { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
            sleep(1)
        }
    }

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
        sleep(3)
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
