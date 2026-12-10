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
        XCTAssertTrue(app.navigationBars["Generator"].waitForExistence(timeout: 5))
        // Przycisk leży pod siatkami liczb – Form ładuje wiersze leniwie, więc trzeba przewinąć.
        let button = app.buttons["generator-generate"]
        XCTAssertTrue(scrollTo(button), "generator-generate")
        button.tap()
        let ticket = app.descendants(matching: .any).matching(identifier: "generated-ticket").firstMatch
        XCTAssertTrue(scrollTo(ticket), "generated-ticket")
    }

    /// Przewija w górę, aż element pojawi się w drzewie dostępności (maks. ~10 przewinięć).
    @discardableResult
    private func scrollTo(_ element: XCUIElement, maxSwipes: Int = 10) -> Bool {
        if element.waitForExistence(timeout: 2) && element.isHittable { return true }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            if element.waitForExistence(timeout: 1) && element.isHittable { return true }
        }
        return element.exists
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
