import XCTest

/// Captures d'écran de la documentation, en mode démonstration (`-demo` : films et séries
/// inventés, images générées). Lancé par le workflow « Captures d'écran », pas par la CI
/// habituelle. Les images sont jointes au résultat et écrites dans `SCREENSHOTS_DIR`.
@MainActor
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var remote: XCUIRemote { XCUIRemote.shared }
    /// Défauts de focus relevés pendant un parcours : signalés à la fin, une fois tout photographié.
    private var problems: [String] = []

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
        shot("echec-\(what)", wait: 0, focus: false)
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

    /// Relevé lu avec les captures (`releve.txt`).
    private func note(_ line: String) {
        print("relevé : \(line)")
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("releve.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Un élément doit avoir le focus, et être entièrement à l'écran.
    private func checkFocus(_ name: String) {
        let element = app.descendants(matching: .any).element(matching: NSPredicate(format: "hasFocus == true"))
        guard element.exists else {
            note("\(name) : AUCUN FOCUS")
            problems.append("\(name) : aucun élément n'a le focus")
            return
        }
        let frame = element.frame, screen = app.frame
        // Le cadre mesuré comprend le halo, qui dépasse d'une vingtaine de points sous la carte.
        let visible = frame.minY >= screen.minY && frame.maxY <= screen.maxY + 20
        note("\(name) : focus sur « \(element.label) », de y=\(Int(frame.minY)) à \(Int(frame.maxY)) sur \(Int(screen.height))\(visible ? "" : " : HORS ÉCRAN")")
        if !visible { problems.append("\(name) : le focus est hors de l'écran (« \(element.label) », \(frame))") }
    }

    private func shot(_ name: String, wait: TimeInterval = 3, focus: Bool = true) {
        Thread.sleep(forTimeInterval: wait)
        if focus { checkFocus(name) }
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

    private func finish() {
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: " ; "))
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
        press(.down)
        shot("17-accueil-rangee-suivante")
        press(.up, times: 2)
        shot("18-accueil-remontee")
        finish()
    }

    func test2FicheFilm() {
        launch(["-openURL", "aurora://meta/movie/tt9900001"])
        require(app.buttons["detail.play"], "fiche-film")
        shot("05-fiche-film", wait: 5)
        press(.right)
        shot("14-fiche-film-boutons", wait: 2)
        finish()
    }

    func test3FicheSerieEtSources() {
        launch(["-openURL", "aurora://meta/series/tt9910001"])
        require(app.buttons["detail.play"], "fiche-serie")
        shot("03-fiche-serie", wait: 5)
        press(.select)
        require(app.descendants(matching: .any)["source.0"], "sources")
        shot("04-sources")
        finish()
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
        finish()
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
        finish()
    }

    /// Clip de test embarqué, puis panneau des pistes.
    func test6Lecteur() {
        playClip("H.264 · AAC", id: "test.h264", as: "10-lecteur")
        press(.down)
        shot("11-pistes", wait: 2, focus: false)
    }

    /// Même simulateur, autre chemin de lecture : dit si un blocage vient du moteur ou d'ailleurs.
    func test7LecteurDTS() {
        playClip("DTS", id: "test.dts", as: "19-lecteur-dts")
    }

    func test8LecteurSysteme() {
        playClip("H.264 · AAC", id: "test.h264", as: "20-lecteur-systeme", launchedWith: ["-lecteur-systeme"])
    }

    private func playClip(_ label: String, id: String, as name: String, launchedWith arguments: [String] = []) {
        launch(arguments)
        goToTab("Réglages")
        focusContent()
        XCTAssertTrue(focusRow("Tester le lecteur", going: .up), "focus : \(focusedLabel())")
        press(.select)
        require(app.descendants(matching: .any)[id], "clips-de-test")
        var n = 0
        while !focusedLabel().contains(label) && n < 6 { press(.down); n += 1 }
        press(.select)
        let milestone = app.staticTexts["player.milestone"]
        require(milestone, "lecteur")
        let playing = NSPredicate(format: "label CONTAINS[c] 'Lecture'")
        let result = XCTWaiter.wait(for: [expectation(for: playing, evaluatedWith: milestone)], timeout: 30)
        note("\(name) : \(result == .completed ? "lecture atteinte" : "LECTURE NON ATTEINTE en 30 s") (\(milestone.exists ? milestone.label : "jalon masqué"))")
        press(.up)
        shot(name, wait: 1, focus: false)
    }
}
