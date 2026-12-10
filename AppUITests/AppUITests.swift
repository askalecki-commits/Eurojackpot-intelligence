import XCTest

/// Testy interfejsu. Aplikacja uruchamiana z argumentem -uiTesting: baza w pamięci + 150 SYNTETYCZNYCH losowań
/// (oznaczonych źródłem „UI-TEST (syntetyczne)”), bez połączeń sieciowych.
final class AppUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-appLanguage", "pl", "-autoSync", "NO", "-faceIDEnabled", "NO"]
        app.launch()
    }

    func testDashboardShowsDataAndNavigatesToGenerator() {
        XCTAssertTrue(app.navigationBars["Dashboard"].waitForExistence(timeout: 10))
        let generate = app.buttons["dashboard-generate"]
        XCTAssertTrue(generate.waitForExistence(timeout: 5))
        generate.tap()
        XCTAssertTrue(app.navigationBars["Generator"].waitForExistence(timeout: 5))
    }

    func testGenerateSets() {
        app.tabBars.buttons["Generator"].tap()
        let button = app.buttons["generator-generate"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["generated-ticket"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAllTabsOpen() {
        for title in ["Dashboard", "Analiza", "Generator", "Backtesting"] {
            app.tabBars.buttons[title].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
        }
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap() // „Więcej” / „More” (język systemu)
        for title in ["Modele AI", "AI Learning Center", "Historia losowań", "Moje zestawy", "Budżet", "Ustawienia"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), title)
        }
    }

    func testLanguageSwitchToEnglish() {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-appLanguage", "en", "-autoSync", "NO"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Analysis"].waitForExistence(timeout: 10))
    }
}
