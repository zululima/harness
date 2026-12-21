import XCTest

/// Types and taps through the iPhone app in a simulator, against a test copy of the service on
/// this Mac. `scripts/phone-tests.sh` starts that copy, makes the chat titled seed in the folder
/// the tests work in, and names the copy's data folder in HARNESS_TEST_DATA. One test runs a
/// real chat on the Claude plan, on the model haiku at low effort. HARNESS_TEST_SHOTS names a
/// folder for pictures of the screens.
@MainActor
final class PhoneTests: XCTestCase {
    private var app: XCUIApplication!
    private var port = 0
    private var token = ""
    private var shots: URL?

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        let environment = ProcessInfo.processInfo.environment
        guard let data = environment["HARNESS_TEST_DATA"] else {
            throw XCTSkip("HARNESS_TEST_DATA names no data folder of a running service")
        }
        let file = try Data(contentsOf: URL(fileURLWithPath: data).appending(path: "daemon.json"))
        let info = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        port = try XCTUnwrap(info["port"] as? Int)
        token = try XCTUnwrap(info["token"] as? String)
        shots = environment["HARNESS_TEST_SHOTS"].map { URL(fileURLWithPath: $0) }
    }

    private func shot(_ name: String) {
        guard let shots else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: shots.appending(path: "\(name).png"))
    }

    private func element(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func field(_ prompt: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "placeholderValue == %@ OR (label == %@ AND elementType IN {49, 50, 52})", prompt, prompt))
            .firstMatch
    }

    private func open(_ link: String) {
        XCUIDevice.shared.system.open(URL(string: link)!)
    }

    private func wait(_ what: String, seconds: TimeInterval = 120, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return XCTFail("timed out waiting for \(what)\n\(app.debugDescription)") }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    func testAPairingLinkFillsInAComputer() {
        app.launchArguments = ["--reset"]
        app.launch()
        XCTAssert(app.buttons["Add a Computer"].waitForExistence(timeout: 20))
        shot("1-no-computers")

        open("harness://pair?name=Desk&host=127.0.0.1&port=\(port)&token=\(token)")
        XCTAssert(app.buttons["Save"].waitForExistence(timeout: 10))
        XCTAssertEqual(field("Name").value as? String, "Desk")
        XCTAssertEqual(field("Address").value as? String, "127.0.0.1")
        XCTAssertEqual(field("Port").value as? String, String(port))
        shot("2-paired-entry")
        app.buttons["Save"].tap()
        XCTAssert(element("seed").waitForExistence(timeout: 20), "the chat made through the service is not listed")

        // The entry and its token are read again when the app starts.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssert(element("seed").waitForExistence(timeout: 20), "no chats after a restart")
        shot("3-chats-after-restart")
    }

    func testASearchFromTheTextFieldWithAnApprovalAQuestionAndAStop() {
        app.launchArguments = ["--reset", "-ask.model", "haiku", "-ask.effort", "low", "-ask.mode", "manual"]
        app.launch()
        app.buttons["Add a Computer"].tap()
        let name = field("Name")
        XCTAssert(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Mac")
        field("Address").tap()
        field("Address").typeText("localhost")
        // At its right edge, where the port it starts with ends.
        field("Port").coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field("Port").typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + String(port))
        field("Token").tap()
        field("Token").typeText(token)
        app.buttons["Save"].tap()
        XCTAssert(element("seed").waitForExistence(timeout: 20), "the chat made through the service is not listed")
        shot("4-chats")
        XCTAssertFalse(app.buttons["Not Now"].waitForExistence(timeout: 4), "iOS asks to save the token as a password")

        // The Lock Screen widget opens this link, and the field takes typing at once.
        open("harness://search")
        let ask = field("Search or ask")
        XCTAssert(ask.waitForExistence(timeout: 10))
        wait("the keyboard", seconds: 10) { app.keyboards.count > 0 }
        shot("5-text-field")
        app.typeText("Phone test. Use the Write tool to create a file named phone.txt containing ok. Then ask me with the harness ask tool whether I want tea or coffee, with the options Tea and Coffee. Then reply with one short sentence.")
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Folder")).firstMatch
        let choice = app.buttons
            .matching(NSPredicate(format: "label ENDSWITH %@ AND NOT label BEGINSWITH %@", "work-phone", "Folder")).firstMatch
        // A tap while the menu still opens is lost.
        wait("the folder to be picked", seconds: 30) {
            if folder.label.hasSuffix("work-phone") { return true }
            if choice.exists { choice.tap() } else { folder.tap() }
            Thread.sleep(forTimeInterval: 1)
            return false
        }
        shot("6-text-typed")
        // The keyboard has a Send key of its own.
        app.navigationBars.buttons["Send"].tap()

        let allow = app.buttons["Allow"]
        XCTAssert(allow.waitForExistence(timeout: 120), "no approval was asked\n\(app.debugDescription)")
        shot("7-approval")
        allow.tap()
        let coffee = app.buttons["Coffee"]
        XCTAssert(coffee.waitForExistence(timeout: 120), "no question was asked\n\(app.debugDescription)")
        shot("8-question")
        coffee.tap()
        XCTAssert(element("You answered: Coffee").waitForExistence(timeout: 20))
        let stop = app.buttons["Stop Claude"]
        wait("the end of the turn") { !stop.exists }
        shot("9-answered")

        let message = field("Message Claude")
        message.tap()
        message.typeText("Now count from 1 to 2000 in your reply itself, one number per line, with no tool and no file.")
        app.buttons["Send"].firstMatch.tap()
        XCTAssert(stop.waitForExistence(timeout: 30))
        // The numbers show while the turn still runs, before the whole message has come.
        let numbers = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "1\\s+2\\s+3[\\s\\S]*")).firstMatch
        XCTAssert(numbers.waitForExistence(timeout: 90), "no text while the answer was written\n\(app.debugDescription)")
        XCTAssert(stop.exists, "the turn ended before it was stopped")
        shot("10-streaming")
        stop.tap()
        XCTAssert(element("Stopped.").waitForExistence(timeout: 30), "the turn was not stopped\n\(app.debugDescription)")
        shot("11-stopped")

        app.navigationBars.buttons.firstMatch.tap()
        let row = element("Phone test")
        XCTAssert(row.waitForExistence(timeout: 10))
        shot("12-chats-after")
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.sheets.buttons["Delete"].firstMatch
        if confirm.waitForExistence(timeout: 5) { confirm.tap() } else { app.buttons["Delete"].firstMatch.tap() }
        wait("the chat to leave the list", seconds: 15) { !row.exists }
        XCTAssert(element("seed").exists)
    }
}
