import XCTest

/// Captures d'écran de la documentation, en mode démonstration (`-demo` : films et séries
/// inventés, images générées). Lancé par le workflow « Captures d'écran », pas par la CI
/// habituelle. Les images sont jointes au résultat et écrites dans `SCREENSHOTS_DIR`.
@MainActor
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var remote: XCUIRemote { XCUIRemote.shared }

    override nonisolated func setUpWithError() throws {
        // Chaque écran a son test et relance l'app : un échec ne prive pas des autres captures.
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-uitest", "-demo"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["Continuer à regarder"].waitForExistence(timeout: 40), "accueil de démonstration absent")
    }

    /// Attend un élément ; à défaut, photographie l'écran pour comprendre.
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 20) {
        if element.waitForExistence(timeout: timeout) { return }
        shot("echec-\(what)", wait: 0)
        XCTFail("absent : \(what) (focus : \(focusedLabel()))")
    }

    private func press(_ button: XCUIRemote.Button, times: Int = 1, pause: TimeInterval = 0.5) {
        for _ in 0..<times {
            remote.press(button)
            Thread.sleep(forTimeInterval: pause)
        }
    }

    private var tabBarHasFocus: Bool {
        app.tabBars.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
    }

    private func focusContent() {
        var n = 0
        while tabBarHasFocus && n < 4 { press(.down); n += 1 }
    }

    private func goToTab(_ name: String) {
        var n = 0
        while !tabBarHasFocus && n < 8 { press(.up); n += 1 }
        press(.left, times: 7, pause: 0.3)
        let target = app.tabBars.buttons[name]
        require(target, "onglet-\(name)", timeout: 5)
        n = 0
        while !target.hasFocus && n < 8 { press(.right); n += 1 }
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func focusedLabel() -> String {
        let element = app.descendants(matching: .any).element(matching: NSPredicate(format: "hasFocus == true"))
        return element.exists ? element.label : ""
    }

    private func shot(_ name: String, wait: TimeInterval = 3) {
        Thread.sleep(forTimeInterval: wait)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url)
        }
    }

    /// Descend ou monte jusqu'à la ligne dont le libellé commence ainsi.
    @discardableResult private func focusRow(_ prefix: String, going direction: XCUIRemote.Button, limit: Int = 10) -> Bool {
        var n = 0
        while !focusedLabel().hasPrefix(prefix) && n < limit { press(direction, pause: 0.35); n += 1 }
        return focusedLabel().hasPrefix(prefix)
    }

    func test1Accueil() {
        launch()
        Thread.sleep(forTimeInterval: 5)  // images (dépôt GitHub) et bandeau
        focusContent()
        shot("01-accueil", wait: 4)
        press(.down, times: 2)
        shot("02-accueil-rangees")
        press(.down)
        press(.right, times: 2)
        shot("13-accueil-affiches")
    }

    func test2FicheFilm() {
        launch(["-openURL", "aurora://meta/movie/tt9900001"])
        require(app.buttons["detail.play"], "fiche-film")
        shot("05-fiche-film", wait: 5)
        press(.down, times: 2)
        shot("14-fiche-film-distribution", wait: 2)
    }

    func test3FicheSerieEtSources() {
        launch(["-openURL", "aurora://meta/series/tt9910001"])
        require(app.buttons["detail.play"], "fiche-serie")
        shot("03-fiche-serie", wait: 5)
        press(.select)
        require(app.descendants(matching: .any)["source.0"], "sources")
        shot("04-sources")
    }

    func test4Onglets() {
        launch()
        goToTab("Films")
        focusContent()
        press(.down, times: 2)
        shot("06-films")
        goToTab("Séries")
        focusContent()
        press(.down, times: 2)
        shot("07-series")
        goToTab("Ma liste")
        focusContent()
        press(.down)
        shot("08-ma-liste")
    }

    func test5Reglages() {
        launch()
        goToTab("Réglages")
        focusContent()
        shot("09-reglages", wait: 2)
        for (page, name) in [("Addons", "15-reglages-addons"), ("Lecteur", "12-reglages-lecteur"),
                             ("Bandes-annonces", "16-reglages-bandes-annonces")] {
            XCTAssertTrue(focusRow(page, going: .down), "ligne introuvable : \(page) (focus : \(focusedLabel()))")
            press(.select)
            Thread.sleep(forTimeInterval: 1.5)
            press(.down, times: 2)
            shot(name, wait: 1)
            press(.menu)
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// Clip de test embarqué, puis panneau des pistes.
    func test6Lecteur() {
        launch()
        goToTab("Réglages")
        focusContent()
        XCTAssertTrue(focusRow("Tester le lecteur", going: .up), "focus : \(focusedLabel())")
        press(.select)
        require(app.descendants(matching: .any)["test.h264"], "clips-de-test")
        var n = 0
        while !focusedLabel().contains("H.264") && n < 6 { press(.down); n += 1 }
        press(.select)
        let milestone = app.staticTexts["player.milestone"]
        require(milestone, "lecteur")
        let playing = NSPredicate(format: "label CONTAINS[c] 'Lecture'")
        _ = XCTWaiter.wait(for: [expectation(for: playing, evaluatedWith: milestone)], timeout: 40)
        press(.up)
        shot("10-lecteur", wait: 1)
        press(.down)
        shot("11-pistes", wait: 2)
    }
}
