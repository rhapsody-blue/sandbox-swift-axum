import XCTest

/// End-to-end flows through the UI against the in-memory APIs
/// (`-ui-testing-in-memory-api`), so no server is needed. The in-memory auth
/// API knows the development users (alice@example.com / password).
@MainActor
final class TaskFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-in-memory-api",
            // Use an English QWERTY keyboard whatever the simulator's settings:
            // other keyboards (e.g. Japanese kana) drop or convert typed text.
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-AppleKeyboards", "(en_US@sw=QWERTY;hw=Automatic)",
        ]
        app.launch()
    }

    func testSignInErrorsAccountMenuAndLogOut() {
        XCTAssertTrue(app.staticTexts["Welcome to Task Manager"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sign in to create and manage your tasks."].exists)

        // Empty fields are reported per field.
        app.buttons["sign_in_submit"].tap()
        XCTAssertTrue(app.staticTexts["Email address is required"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Password is required"].exists)

        // A wrong password gets the API's message.
        enter("alice@example.com", into: app.textFields["sign_in_email"])
        enter("wrong-password", into: app.secureTextFields["sign_in_password"])
        app.buttons["sign_in_submit"].tap()
        XCTAssertTrue(
            app.staticTexts["Try another email address or password."].waitForExistence(timeout: 5))

        enter("password", into: app.secureTextFields["sign_in_password"], replacing: true)
        app.buttons["sign_in_submit"].tap()
        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))

        // The account menu shows who is signed in and logs out.
        app.buttons["account_menu"].tap()
        XCTAssertTrue(app.staticTexts["Signed in as alice@example.com"].waitForExistence(timeout: 5))
        app.buttons["Log out"].tap()
        XCTAssertTrue(app.staticTexts["Welcome to Task Manager"].waitForExistence(timeout: 5))
    }

    func testCreateEditAndDeleteATask() {
        signIn()
        // Empty list.
        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Create and manage your tasks."].exists)

        // Create: the empty title is rejected on the client.
        app.buttons["Create task"].tap()
        let createBar = app.navigationBars["Create a task"]
        XCTAssertTrue(createBar.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["task_status"].exists, "status is only editable after creating")
        createBar.buttons["Create task"].tap()
        XCTAssertTrue(app.staticTexts["Title is required"].waitForExistence(timeout: 5))

        enter("  Prepare project proposal  ", into: app.textFields["task_title"])
        enter("Outline and budget", into: descriptionField)
        createBar.buttons["Create task"].tap()

        // The new task's details are shown (title trimmed).
        let detailTitle = app.staticTexts["task_detail_title"]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(detailTitle.label, "Prepare project proposal")
        XCTAssertEqual(app.staticTexts["task_detail_description"].label, "Outline and budget")
        XCTAssertTrue(app.staticTexts["Status: To do"].exists)

        // Edit title, clear the description, change the status.
        app.buttons["Edit task"].tap()
        let editBar = app.navigationBars["Edit task"]
        XCTAssertTrue(editBar.waitForExistence(timeout: 5))
        enter("Send project proposal", into: app.textFields["task_title"], replacing: true)
        enter("", into: descriptionField, replacing: true)
        app.buttons["task_status"].tap()
        app.buttons["In progress"].firstMatch.tap()
        editBar.buttons["Save changes"].tap()

        XCTAssertTrue(app.staticTexts["Status: In progress"].waitForExistence(timeout: 5))
        XCTAssertEqual(detailTitle.label, "Send project proposal")
        XCTAssertEqual(app.staticTexts["task_detail_description"].label, "No description has been added.")

        // The list shows the edit.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Send project proposal"].waitForExistence(timeout: 5))

        // Delete from the details screen, after confirming.
        app.staticTexts["Send project proposal"].tap()
        app.buttons["Delete Send project proposal"].tap()
        let alert = app.alerts["Delete task?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["Delete “Send project proposal”? This action cannot be undone."].exists)
        alert.buttons["Delete task"].tap()

        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))
    }

    func testSwipeToDeleteAsksForConfirmation() {
        signIn()
        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))
        createTask("Remove me")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let row = app.staticTexts["Remove me"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete Remove me"].tap()

        // Cancel keeps the task.
        app.alerts["Delete task?"].buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)

        row.swipeLeft()
        app.buttons["Delete Remove me"].tap()
        app.alerts["Delete task?"].buttons["Delete task"].tap()
        XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 5))
    }

    fileprivate func createTask(_ title: String) {
        app.navigationBars["Tasks"].buttons["New task"].tap()
        let bar = app.navigationBars["Create a task"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        enter(title, into: app.textFields["task_title"])
        bar.buttons["Create task"].tap()
        XCTAssertTrue(app.staticTexts["task_detail_title"].waitForExistence(timeout: 5))
    }
}

extension TaskFlowUITests {
    /// Signs in as alice@example.com and waits for the task list.
    private func signIn() {
        enter("alice@example.com", into: app.textFields["sign_in_email"])
        enter("password", into: app.secureTextFields["sign_in_password"])
        app.buttons["sign_in_submit"].tap()
        XCTAssertTrue(app.navigationBars["Tasks"].waitForExistence(timeout: 5))
    }

    /// The multi-line description field (a text view or text field depending on the iOS version).
    private var descriptionField: XCUIElement {
        let textView = app.textViews["task_description"]
        return textView.waitForExistence(timeout: 2) ? textView : app.textFields["task_description"]
    }

    /// Focuses `element`, optionally deletes its text, and types `text`.
    private func enter(_ text: String, into element: XCUIElement, replacing: Bool = false) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        // Tap at the end of the first line: a tap in the empty area of a
        // multi-line field does not focus it, and the cursor must land after
        // the existing text for the deletes below to clear it.
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.1)).tap()
        dismissKeyboardTip()
        if replacing, let current = element.value as? String, !current.isEmpty,
            current != element.placeholderValue
        {
            element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        if !text.isEmpty {
            element.typeText(text)
        }
    }

    /// A fresh simulator shows a "slide to type" tip over the keyboard on first
    /// use, which swallows keystrokes until it is dismissed.
    private func dismissKeyboardTip() {
        let continueButton = app.keyboards.buttons["Continue"]
        if continueButton.waitForExistence(timeout: 1) {
            continueButton.tap()
        } else if app.buttons["Continue"].exists {
            app.buttons["Continue"].tap()
        }
    }
}
