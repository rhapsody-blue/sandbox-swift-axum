import XCTest

/// Runs Xcode's accessibility audit (contrast, Dynamic Type, labels, hit
/// areas, ...) on every screen, against the in-memory APIs.
@MainActor
final class AccessibilityAuditUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory-api",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-AppleKeyboards", "(en_US@sw=QWERTY;hw=Automatic)",
        ]
        app.launch()
    }

    func testEveryScreenPassesTheAudit() throws {
        XCTAssertTrue(app.staticTexts["Welcome to Task Manager"].waitForExistence(timeout: 5))
        try audit("sign in")

        let email = app.textFields["sign_in_email"]
        email.tap()
        email.typeText("alice@example.com")
        let password = app.secureTextFields["sign_in_password"]
        password.tap()
        password.typeText("password")
        app.buttons["sign_in_submit"].tap()
        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))
        try audit("empty list")

        app.buttons["Create task"].tap()
        XCTAssertTrue(app.navigationBars["Create a task"].waitForExistence(timeout: 5))
        app.textFields["task_title"].tap()
        app.textFields["task_title"].typeText("Audit me")
        try audit("create form")
        app.navigationBars["Create a task"].buttons["Create task"].tap()

        XCTAssertTrue(app.staticTexts["task_detail_title"].waitForExistence(timeout: 5))
        try audit("details")

        app.buttons["Edit task"].tap()
        XCTAssertTrue(app.navigationBars["Edit task"].waitForExistence(timeout: 5))
        try audit("edit form")
        app.navigationBars["Edit task"].buttons["Cancel"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Audit me"].waitForExistence(timeout: 5))
        try audit("list")
    }

    private func audit(_ screen: String) throws {
        try XCTContext.runActivity(named: "Audit \(screen)") { _ in
            try app.performAccessibilityAudit { issue in
                let ignored = self.isKnownSystemIssue(issue)
                if !ignored {
                    print(
                        "AUDIT [\(screen)] \(issue.compactDescription): \(issue.element?.debugDescription ?? "no element")"
                    )
                }
                return ignored
            }
        }
    }

    /// Findings on system UI that the app cannot change. Everything else fails
    /// the test. Keep this list short and explain every entry.
    private func isKnownSystemIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // Contrast between 3:1 and 4.5:1: the system's secondary label color and
        // the default tint (white on blue) used across iOS. Outright failures
        // ("Contrast failed") still fail the test.
        if issue.auditType == .contrast, issue.compactDescription == "Contrast nearly passed" {
            return true
        }
        guard let element = issue.element, element.exists else { return false }
        // Navigation bar titles and toolbar buttons (glass) are drawn by the system.
        if app.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) {
            return true
        }
        // Single-line text fields scroll horizontally; the audit reports the
        // placeholder or value as clipped.
        if issue.auditType == .textClipped,
            [.textField, .secureTextField].contains(element.elementType)
        {
            return true
        }
        // The Form picker's label ("Status") is laid out by the system.
        let picker = app.buttons["task_status"]
        if issue.auditType == .dynamicType, picker.exists, picker.frame.contains(element.frame) {
            return true
        }
        return false
    }
}
