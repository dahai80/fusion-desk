import XCTest

final class SimulatorSmokeUITests: XCTestCase {
    private func captureKeyboardGeometry(_ label: String, app: XCUIApplication, keyboard: XCUIElement, key: XCUIElement) {
        let geometry = """
            label=\(label)
            app=\(app.frame) hittable=\(app.isHittable)
            keyboard=\(keyboard.frame) hittable=\(keyboard.isHittable)
            key=\(key.frame) hittable=\(key.isHittable)
            windows=\(app.windows.count)
            focused=\(app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).count)
            """
        let attachment = XCTAttachment(string: geometry)
        attachment.name = "\(label)-geometry"
        attachment.lifetime = .keepAlways
        add(attachment)
        let windowAttachment = XCTAttachment(string: app.windows.debugDescription)
        windowAttachment.name = "\(label)-windows"
        windowAttachment.lifetime = .keepAlways
        add(windowAttachment)
    }

    private func captureScreen(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func captureHierarchy(_ name: String, app: XCUIApplication) {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    func testSystemKeyboardOnPasswordField() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        XCTAssertTrue(app.waitForExistence(timeout: 15))
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "connection"
        attachment.lifetime = .keepAlways
        add(attachment)
        let fields = app.descendants(matching: .any).matching(
            NSPredicate(format: "elementType == %d OR elementType == %d",
                XCUIElement.ElementType.textField.rawValue,
                XCUIElement.ElementType.secureTextField.rawValue
            )
        )
        let password = fields.element(boundBy: 0)
        XCTAssertTrue(password.waitForExistence(timeout: 15))
        password.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let keyA = keyboard.keys["a"]
        XCTAssertTrue(keyA.waitForExistence(timeout: 5))
        captureKeyboardGeometry("password-before", app: app, keyboard: keyboard, key: keyA)
        Thread.sleep(forTimeInterval: 2)
        captureKeyboardGeometry("password-after", app: app, keyboard: keyboard, key: keyA)
        let focused = XCUIScreen.main.screenshot()
        let focusedAttachment = XCTAttachment(screenshot: focused)
        focusedAttachment.name = "system-keyboard"
        focusedAttachment.lifetime = .keepAlways
        add(focusedAttachment)
        app.typeText("a")
        XCTAssertTrue(keyboard.exists)
    }

    func testSessionHarnessComparisonField() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        let field = app.textFields["Keyboard comparison"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let keyA = keyboard.keys["a"]
        XCTAssertTrue(keyA.waitForExistence(timeout: 5))
        captureKeyboardGeometry("comparison", app: app, keyboard: keyboard, key: keyA)
        keyA.tap()
        XCTAssertTrue((field.value as? String) == "a")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "comparison-system-keyboard"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testSessionHarnessPinch() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        XCTAssertTrue(app.waitForExistence(timeout: 15))
        captureHierarchy("session-pinch-before", app: app)
        captureScreen("session-pinch-before")
        let video = app.descendants(matching: .any)["Remote desktop video"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 20))
        video.pinch(withScale: 1.8, velocity: 1)
        let scale = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Local viewport scale:' AND label != 'Local viewport scale: 1.0000'")
        ).firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Local input events: 0"].exists)
        let attachment = XCTAttachment(string: scale.label)
        attachment.name = "session-pinch-scale"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testChineseKeyboardComparison() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        XCTAssertTrue(app.waitForExistence(timeout: 15))
        let field = app.textFields["Chinese comparison"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let nextKeyboard = app.buttons["Next keyboard"].firstMatch
        XCTAssertTrue(nextKeyboard.waitForExistence(timeout: 10))
        captureHierarchy("chinese-before-switch", app: app)
        nextKeyboard.tap()
        let candidateBar = app.otherElements["CenterPageView"].firstMatch
        let candidates = candidateBar.cells
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 15))
        captureScreen("chinese-keyboard-selected")
        captureHierarchy("chinese-keyboard-selected", app: app)
        for character in ["n", "i", "h", "a", "o"] {
            let key = keyboard.keys[character].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 5))
            key.tap()
        }
        XCTAssertTrue((field.value as? String)?.isEmpty == false)
        captureScreen("chinese-keyboard-composing")
        captureHierarchy("chinese-keyboard-composing", app: app)
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 10))
        candidates.firstMatch.tap()
        let committed = NSPredicate { _, _ in
            (field.value as? String)?.isEmpty == false
        }
        expectation(for: committed, evaluatedWith: field)
        waitForExpectations(timeout: 10)
        captureScreen("chinese-keyboard-committed")
    }

    func testSessionHarnessChineseCompositionCommitsOnce() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        XCTAssertTrue(app.waitForExistence(timeout: 15))
        let keyboardButton = app.buttons["Keyboard"]
        XCTAssertTrue(keyboardButton.waitForExistence(timeout: 20))
        keyboardButton.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let candidateBar = app.otherElements["CenterPageView"].firstMatch
        let candidates = candidateBar.cells
        let nextKeyboard = app.buttons["Next keyboard"].firstMatch
        captureHierarchy("session-chinese-before-switch", app: app)
        let keyboardAttachment = XCTAttachment(string: keyboard.debugDescription)
        keyboardAttachment.name = "session-chinese-keyboard-hierarchy"
        keyboardAttachment.lifetime = .keepAlways
        add(keyboardAttachment)
        let switchButtons = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'keyboard' OR label CONTAINS[c] 'globe' OR label CONTAINS[c] 'input mode'")
        )
        let switchAttachment = XCTAttachment(string: switchButtons.debugDescription)
        switchAttachment.name = "session-chinese-switch-candidates"
        switchAttachment.lifetime = .keepAlways
        add(switchAttachment)
        if !candidates.firstMatch.exists {
            if nextKeyboard.waitForExistence(timeout: 2) {
                nextKeyboard.tap()
            } else {
                let switchCoordinate = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(
                    CGVector(dx: 42.5, dy: app.frame.maxY - 34)
                )
                switchCoordinate.tap()
            }
        }
        captureHierarchy("session-chinese-after-switch", app: app)
        let chineseKeyboard = app.descendants(matching: .any)["数字"].firstMatch
        if !chineseKeyboard.waitForExistence(timeout: 10) {
            captureScreen("session-chinese-language-not-selected")
            captureHierarchy("session-chinese-language-not-selected", app: app)
        }
        XCTAssertTrue(chineseKeyboard.exists)
        for character in ["n", "i", "h", "a", "o"] {
            let key = keyboard.keys[character].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 5))
            key.tap()
        }
        XCTAssertTrue(app.staticTexts["Local input events: 0"].exists)
        captureScreen("session-chinese-composing")
        captureHierarchy("session-chinese-composing", app: app)
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 10))
        candidates.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Local input events: 1"].waitForExistence(timeout: 10))
        captureScreen("session-chinese-committed")
    }

    func testSessionHarnessKeyboardAndResponder() {
        let app = XCUIApplication(bundleIdentifier: "com.fusion.desk")
        app.launch()
        XCTAssertTrue(app.waitForExistence(timeout: 15))
        let keyboardButton = app.buttons["Keyboard"]
        XCTAssertTrue(keyboardButton.waitForExistence(timeout: 20))
        let hierarchy = app.debugDescription
        let hierarchyAttachment = XCTAttachment(string: hierarchy)
        hierarchyAttachment.name = "session-hierarchy"
        hierarchyAttachment.lifetime = .keepAlways
        add(hierarchyAttachment)
        keyboardButton.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let keyA = keyboard.keys["a"]
        XCTAssertTrue(keyA.waitForExistence(timeout: 5))
        captureKeyboardGeometry("session", app: app, keyboard: keyboard, key: keyA)
        keyA.tap()
        let inputEvent = app.staticTexts["Local input events: 1"]
        XCTAssertTrue(inputEvent.waitForExistence(timeout: 10))
        let typedAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        typedAttachment.name = "session-keyboard-committed"
        typedAttachment.lifetime = .keepAlways
        add(typedAttachment)
        keyboardButton.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: keyboard)
        waitForExpectations(timeout: 10)
        let closedAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        closedAttachment.name = "session-keyboard-closed"
        closedAttachment.lifetime = .keepAlways
        add(closedAttachment)
    }
}
