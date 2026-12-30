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

    // MARK: Lecteur (moteur factice : ce simulateur ne sait pas lire de vidéo)

    private var player: XCUIElement { app.staticTexts["player.milestone"] }
    private var panel: XCUIElement { app.buttons["Minuteur"] }

    /// « Reprendre », puis la première source si la liste s'affiche.
    private func openPlayer(_ extra: [String] = []) {
        launch(["-lecteur-factice", "-openURL", "aurora://meta/movie/tt9900001"] + extra)
        require(app.buttons["detail.play"], "fiche-film")
        Thread.sleep(forTimeInterval: 2)
        var n = 0
        while !player.waitForExistence(timeout: 2) && n < 6 { press(.select, pause: 1); n += 1 }
        require(player, "lecteur", timeout: 5)
        Thread.sleep(forTimeInterval: 1)
    }

    private func openPanel() {
        press(.down, pause: 1.5)
        require(panel, "panneau", timeout: 5)
    }

    /// Menu ne doit fermer que le panneau, jamais le film.
    private func menuClosesOnlyThePanel(_ situation: String) {
        let focus = focusedLabel()
        press(.menu, pause: 1.5)
        let kept = player.exists, closed = !panel.exists
        note("Menu, \(situation) (focus « \(focus) ») : film \(kept ? "conservé" : "FERMÉ"), panneau \(closed ? "fermé" : "OUVERT")")
        if !kept || !closed { problems.append("Menu, \(situation) : film conservé=\(kept), panneau fermé=\(closed)") }
        if !kept { openPlayer() }
    }

    func test6Lecteur() {
        openPlayer()
        press(.up)
        shot("10-lecteur", wait: 1, focus: false)

        openPanel()
        shot("11-pistes", wait: 0.5)
        menuClosesOnlyThePanel("sans rien toucher")

        openPanel()
        press(.down)
        menuClosesOnlyThePanel("déplacement sans choisir")

        openPanel()
        Thread.sleep(forTimeInterval: 7)
        menuClosesOnlyThePanel("après 7 s d'attente")

        openPanel()
        press(.right, times: 2)
        press(.select)
        menuClosesOnlyThePanel("autre onglet")

        // Sous-titre en image, choisi dans la deuxième colonne.
        openPanel()
        press(.down)
        press(.right)
        var n = 0
        while !focusedLabel().contains("PGS") && n < 4 { press(.down); n += 1 }
        if !focusedLabel().contains("PGS") { problems.append("piste PGS introuvable (focus : \(focusedLabel()))") }
        press(.select)
        menuClosesOnlyThePanel("sous-titre choisi")

        press(.menu, pause: 1.5)
        shot("20-sous-titre-image", wait: 0.5, focus: false)
        note("Menu, bandeau affiché : film \(player.exists ? "conservé" : "FERMÉ")")
        if !player.exists { problems.append("Menu ferme le film au lieu du bandeau") }

        press(.menu, pause: 2.5)
        let left = !player.exists && app.state == .runningForeground
        note("Menu, plus rien à fermer : \(left ? "film fermé, retour à Aurora" : "ÉCHEC")")
        if !left { problems.append("Menu ne revient pas à Aurora (app au premier plan : \(app.state == .runningForeground))") }
        finish()
    }

    // MARK: Reprise

    /// Position affichée par le lecteur, en secondes.
    private func position() -> Int? {
        press(.up, pause: 0.6)
        let clock = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+(:[0-9]{2})+'")).firstMatch
        guard clock.waitForExistence(timeout: 5) else { return nil }
        return clock.label.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// Une minute et demie plus loin, comme si l'on avait regardé.
    private func watchFurther() -> Int {
        press(.right, times: 9, pause: 0.35)
        Thread.sleep(forTimeInterval: 1)
        return position() ?? 0
    }

    private func closePlayer() {
        var n = 0
        while player.exists && n < 5 { press(.menu, pause: 1.5); n += 1 }
    }

    private func check(_ situation: String, left: Int, now: Int?) {
        let ok = now.map { $0 >= left - 10 && $0 <= left + 40 } ?? false
        note("Reprise, \(situation) : quitté à \(left) s, repris à \(now.map(String.init) ?? "?") s : \(ok ? "OK" : "ÉCHEC")")
        if !ok { problems.append("reprise, \(situation) : \(left) s puis \(now.map(String.init) ?? "?") s") }
    }

    /// Film lancé depuis le début, quitté, puis repris avec une autre source de la même liste.
    func test7RepriseAutreSource() {
        launch(["-lecteur-factice", "-openURL", "aurora://meta/movie/tt9900001"])
        require(app.buttons["detail.play"], "fiche-film")
        Thread.sleep(forTimeInterval: 2)
        press(.right)
        if focusedLabel() != "Reprendre depuis le début" { problems.append("bouton du début introuvable (focus : \(focusedLabel()))") }
        press(.select, pause: 4)
        press(.select, pause: 2)
        require(player, "lecteur", timeout: 10)
        var left = watchFurther()
        closePlayer()
        shot("21-sources-au-retour", wait: 1)
        press(.down)
        press(.select, pause: 2)
        require(player, "lecteur-autre-source", timeout: 10)
        check("autre source choisie dans la liste", left: left, now: position())

        // Même chose sans quitter le film, par le panneau.
        left = watchFurther()
        openPanel()
        press(.right)
        press(.select, pause: 1)
        press(.down)
        press(.select, pause: 2)
        check("autre source choisie pendant le film", left: left, now: position())
        finish()
    }

    /// Coupure en plein film, puis « Réessayer ».
    func test8RepriseApresPanne() {
        openPlayer(["-panne"])
        let left = watchFurther()
        let retry = app.buttons["Réessayer"]
        require(retry, "ecran-de-panne", timeout: 25)
        shot("22-panne", wait: 0.5)
        press(.select, pause: 2)
        check("après une coupure", left: left, now: position())
        finish()
    }

    /// Source qui commence au début alors qu'une position était demandée.
    func test9RepriseDepartIgnore() {
        openPlayer(["-depart-ignore"])
        Thread.sleep(forTimeInterval: 8)
        check("départ ignoré par la source", left: 3100, now: position())
        finish()
    }

    // MARK: Bouton Retour dans une longue liste

    /// Films : Retour remonte à la première affiche, puis montre les onglets.
    func test10RetourEnHautDeLaListe() {
        launch(["-longues-listes"])
        goToTab("Films")
        focusContent()
        let first = "La Dernière Aurore"
        // Du sélecteur à la première rangée (troisième colonne), puis jusqu'à la première affiche.
        press(.down)
        XCTAssertTrue(focusRow(first, going: .left), "première affiche introuvable (focus : \(focusedLabel()))")

        press(.down, pause: 1)
        returnToTop(from: "deuxième rangée", first: first)

        press(.right, times: 2)
        press(.down, times: 14, pause: 0.35)
        shot("23-liste-en-bas", wait: 1)
        returnToTop(from: "quinzième rangée", first: first)
        shot("24-liste-remontee", wait: 1)

        remote.press(.down, forDuration: 3)
        returnToTop(from: "défilement rapide", first: first)

        press(.menu, pause: 1.5)
        note("Retour, première rangée : \(tabBarHasFocus ? "onglets affichés" : "ÉCHEC (focus « \(focusedLabel()) »)")")
        if !tabBarHasFocus { problems.append("Retour, première rangée : les onglets n'ont pas le focus") }
        finish()
    }

    /// Accueil : même règle, de rangée en rangée.
    func test11RetourEnHautDeLAccueil() {
        launch(["-longues-listes"])
        Thread.sleep(forTimeInterval: 5)
        focusContent()
        press(.left, times: 3)
        let first = focusedLabel()
        press(.down, times: 4, pause: 0.8)
        shot("25-accueil-en-bas", wait: 1)
        returnToTop(from: "accueil, cinquième rangée", first: first)
        shot("26-accueil-remonte", wait: 1)

        // Première rangée défilée vers la droite : y revenir suffit.
        var row = [first]
        for _ in 0..<8 { press(.right); row.append(focusedLabel()) }
        press(.down, times: 3, pause: 0.8)
        let left = focusedLabel()
        press(.menu, pause: 1.8)
        let label = focusedLabel()
        let ok = !tabBarHasFocus && label != left && row.contains(label)
        note("Retour, accueil, rangée défilée : de « \(left) » à « \(label) » : \(ok ? "OK" : "ÉCHEC")")
        if !ok { problems.append("Retour, accueil, rangée défilée : focus sur « \(label) »") }

        press(.menu, pause: 1.5)
        note("Retour, accueil, première rangée : \(tabBarHasFocus ? "onglets affichés" : "ÉCHEC (focus « \(focusedLabel()) »)")")
        if !tabBarHasFocus { problems.append("Retour, accueil, première rangée : les onglets n'ont pas le focus") }
        finish()
    }

    /// Accueil : remonter vite ne doit jamais faire perdre la sélection.
    func test12RemonteeRapideDeLAccueil() {
        launch()
        Thread.sleep(forTimeInterval: 4)
        for (n, pause) in [0.5, 0.25, 0.1, 0.25, 0.1].enumerated() {
            focusContent()
            press(.down, times: 4, pause: 0.7)
            checkFocus("Accueil, passage \(n + 1), en bas")
            press(.up, times: 2, pause: pause)
            checkFocus("Accueil, passage \(n + 1), deux rangées remontées")
            press(.up, times: 6, pause: pause)
            checkFocus("Accueil, passage \(n + 1), tout en haut")
        }
        finish()
    }

    /// Même vérification dans la grille des films.
    func test13RemonteeRapideDesFilms() {
        launch(["-longues-listes"])
        goToTab("Films")
        for (n, pause) in [0.5, 0.25, 0.1].enumerated() {
            focusContent()
            press(.down, times: 9, pause: 0.4)
            checkFocus("Films, passage \(n + 1), en bas")
            press(.up, times: 4, pause: pause)
            checkFocus("Films, passage \(n + 1), quatre rangées remontées")
            press(.up, times: 9, pause: pause)
            checkFocus("Films, passage \(n + 1), tout en haut")
        }
        finish()
    }

    private func checkFocus(_ place: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let label = focusedLabel()
        note("\(place) : \(label.isEmpty ? "AUCUN FOCUS" : "« \(label) »")")
        if label.isEmpty { problems.append("\(place) : aucun focus") }
    }

    private func returnToTop(from place: String, first: String) {
        let left = focusedLabel()
        press(.menu, pause: 1.8)
        let label = focusedLabel()
        let ok = !left.hasPrefix(first) && label.hasPrefix(first) && !tabBarHasFocus
        note("Retour, \(place) : de « \(left) » à « \(label) » : \(ok ? "OK" : "ÉCHEC")")
        if !ok { problems.append("Retour, \(place) : focus sur « \(label) »") }
    }
}
