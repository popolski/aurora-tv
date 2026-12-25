import SwiftUI
import LanterneCore

struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Réglages") {
            SettingsGroup {
                SettingsLink(icon: "play.tv", title: "Tester le lecteur", value: "Clips de test, journaux",
                             help: "À faire en premier sur une nouvelle installation : vérifie l'image, le son, la synchronisation et les sous-titres sans dépendre d'aucun addon.") { DiagnosticsView() }
                    .accessibilityIdentifier("settings.diagnostics")
            }
            SettingsGroup(title: "Compte et contenus") {
                SettingsLink(icon: "person.crop.circle", title: "Compte Stremio",
                             value: app.session.map { $0.user.email.isEmpty ? "Connecté" : $0.user.email } ?? "Non connecté",
                             help: "Synchronise vos addons, votre bibliothèque et votre progression.") { AccountView() }
                    .accessibilityIdentifier("settings.account")
                SettingsLink(icon: "puzzlepiece.extension", title: "Addons", value: "\(app.installedAddons.count) actif(s)",
                             help: "Activez, réordonnez ou ajoutez vos addons. Ils fournissent les catalogues, les fiches et les sources.") { AddonsView() }
                SettingsLink(icon: "house", title: "Accueil", value: "Catalogues affichés",
                             help: "Catalogues de l'accueil et leur ordre, bandeau, films déjà vus.") { HomeSettingsView() }
            }
            SettingsGroup(title: "Lecture") {
                SettingsLink(icon: "play.rectangle", title: "Lecteur", value: app.settings.playback.engine.label,
                             help: "Moteur de lecture, adaptation de l'écran, sauts, épisode suivant, passage de l'intro.") { PlaybackSettingsView() }
                SettingsLink(icon: "captions.bubble", title: "Langues et sous-titres",
                             value: "\(LanguageCode.displayName(app.settings.languages.preferredAudio)) · \(app.settings.languages.subtitleMode.label)",
                             help: "Langue du son et des sous-titres, activation automatique, apparence.") { LanguageSettingsView() }
                SettingsLink(icon: "list.bullet.rectangle", title: "Sources", value: app.settings.sources.sortMode.label,
                             help: "Ordre des sources, filtres et lancement automatique.") { SourceSettingsView() }
                SettingsLink(icon: "film.stack", title: "Bandes-annonces",
                             value: app.settings.trailers.server == nil ? "Désactivées" : "Service du NAS",
                             help: "Service du NAS qui prépare les bandes-annonces, et où les afficher.") { TrailerSettingsView() }
                    .accessibilityIdentifier("settings.trailers")
            }
            if Platform.isTV {
                SettingsGroup(title: "Apple TV") {
                    SettingsChoice(title: "Carrousel de l'écran d'accueil", selection: $app.settings.topShelfSource,
                                   options: TopShelfSource.allCases.map { ($0, $0.label) },
                                   help: "Ce qu'affiche le haut de l'écran d'accueil de l'Apple TV quand Aurora est dans la première rangée. Les bandes-annonces du NAS y sont lues dans tous les cas.")
                }
            }
            SettingsGroup(title: "Assistance") {
                SettingsLink(icon: "externaldrive.badge.icloud", title: "Sauvegarde", value: "Réglages sur le NAS",
                             help: "Copie vos réglages sur le NAS, pour les retrouver après une réinstallation ou sur un autre appareil.") { BackupSettingsView() }
                SettingsLink(icon: "stethoscope", title: "Diagnostics", value: "Journaux, stockage, version",
                             help: "Clips de test, journaux, stockage et état du carrousel.") { DiagnosticsView() }
                SettingsLink(icon: "info.circle", title: "À propos", value: AppInfo.versionString,
                             help: "Version, moteur de lecture et licences.") { AboutView() }
            }
        }
    }
}

// MARK: - Lecteur

struct PlaybackSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var serverDraft = ""

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Lecteur") {
            SettingsGroup(help: "Automatique : AetherEngine lit MKV, HEVC, HDR10/Dolby Vision, DTS/TrueHD et les sous-titres texte et image. Le lecteur système (AVPlayer) ne lit que HLS et MP4 ; il sert au diagnostic.") {
                SettingsChoice(title: "Moteur", selection: $app.settings.playback.engine,
                               options: PlayerEngineChoice.allCases.map { ($0, $0.label) })
            }
            SettingsGroup(title: "Écran", help: "Fréquence d'images et plage dynamique : activez aussi Réglages tvOS › Vidéo et audio › Adapter le contenu. N'activez l'option Dolby Vision que si votre téléviseur le prend réellement en charge.") {
                SettingsToggle(title: "Adapter l'écran au contenu", isOn: $app.settings.playback.matchContent)
                SettingsToggle(title: "Mon téléviseur affiche le Dolby Vision", isOn: $app.settings.playback.panelSupportsDolbyVision)
            }
            SettingsGroup(title: "Pendant la lecture") {
                SettingsChoice(title: "Saut gauche/droite", selection: $app.settings.playback.skipInterval,
                               options: [5.0, 10, 15, 30, 60].map { ($0, "\(Int($0)) s") },
                               help: "Durée d'un saut avec les flèches gauche et droite de la télécommande.")
                SettingsToggle(title: "Épisode suivant automatique", isOn: $app.settings.playback.autoPlayNextEpisode,
                               help: "Enchaîne avec l'épisode suivant à la fin de l'épisode.")
                SettingsChoice(title: "« Êtes-vous toujours là ? »", selection: $app.settings.playback.stillWatchingAfter,
                               options: [(0, "Jamais")] + [2, 3, 4, 5].map { ($0, "Après \($0) épisodes") },
                               help: "Demande une confirmation après plusieurs épisodes enchaînés sans toucher à la télécommande.")
                SettingsChoice(title: "Encart « Épisode suivant »", selection: $app.settings.playback.nextEpisodeLeadTime,
                               options: [30.0, 45, 60, 90, 120, 180].map { ($0, "\(Int($0)) s avant la fin") },
                               help: "Moment où l'encart apparaît quand le début du générique n'est pas connu.")
            }
            SettingsGroup(title: "Son : mode nuit et dialogues", help: "Ces deux réglages sont ceux de l'Apple TV, appliqués à toutes les apps : Réglages de l'Apple TV › Vidéo et audio. « Réduire les sons forts » atténue les explosions et garde les voix audibles à faible volume ; « Améliorer les dialogues » fait ressortir les voix (selon la sortie audio). Le moteur de lecture d'Aurora ne permet pas de les reproduire lui-même.") {
                SettingsInfo(title: "Mode nuit", value: "Réduire les sons forts", selectable: true)
                SettingsInfo(title: "Dialogues plus clairs", value: "Améliorer les dialogues", selectable: true)
            }
            SettingsGroup(title: "Introductions", help: "Minutages communautaires de TheIntroDB (theintrodb.org) et, pour les animés de Kitsu, d'AniSkip, quand ils existent pour le film ou l'épisode. Ils peuvent être décalés selon la version du fichier : le bouton laisse le choix (OK pour passer, Menu pour regarder). Pour une série, l'encart « Épisode suivant » apparaît dès le début du générique s'il est connu.") {
                SettingsToggle(title: "Bouton « Passer l'intro »", isOn: $app.settings.playback.skipButtons)
                SettingsToggle(title: "Passer l'intro et le résumé automatiquement", isOn: $app.settings.playback.autoSkipIntro)
            }
            SettingsGroup(title: "Serveur de streaming (torrents) : \(app.settings.playback.streamingServerURL.isEmpty ? "aucun" : app.settings.playback.streamingServerURL)",
                          help: "Saisissez l'adresse puis validez. Aurora ne lit pas les torrents elle-même. Les sources torrent ne sont lisibles que via un serveur de streaming Stremio que vous hébergez (par exemple un conteneur Docker sur votre NAS). Aurora ne fournit ni ne recommande aucun contenu.") {
                SettingsField(title: "Adresse du serveur") {
                    TextField("http://192.168.1.20:11470", text: $serverDraft)
                        .textContentType(.URL)
                        .onSubmit { app.settings.playback.streamingServerURL = serverDraft.trimmingCharacters(in: .whitespaces) }
                }
                if !app.settings.playback.streamingServerURL.isEmpty {
                    SettingsAction(title: "Retirer le serveur", destructive: true) {
                        app.settings.playback.streamingServerURL = ""
                        serverDraft = ""
                    }
                }
            }
        }
        .onAppear { serverDraft = app.settings.playback.streamingServerURL }
    }
}

// MARK: - Bandes-annonces

struct TrailerSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var serverDraft = ""
    @State private var checkResult: String?
    @State private var checking = false

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Bandes-annonces") {
            SettingsGroup(title: "Service aurora-trailers : \(app.settings.trailers.serverURL.isEmpty ? "aucun" : app.settings.trailers.serverURL)",
                          help: "Les addons ne donnent que des liens YouTube, que l'Apple TV ne lit pas. Le service aurora-trailers, installé sur votre NAS (dossier trailer-server du projet), prépare les bandes-annonces et les sert sur le réseau local. Saisissez son adresse puis validez.") {
                SettingsField(title: "Adresse du service") {
                    TextField("http://192.168.1.20:8787", text: $serverDraft)
                        .textContentType(.URL)
                        .onSubmit { save() }
                }
                if app.settings.trailers.server != nil {
                    SettingsAction(title: checking ? "Test en cours…" : "Tester la connexion") { check() }
                        .disabled(checking)
                    SettingsAction(title: "Retirer le service", destructive: true) {
                        app.settings.trailers.serverURL = ""
                        serverDraft = ""
                        checkResult = nil
                    }
                }
                if let checkResult { SettingsNote(text: checkResult) }
            }
            SettingsGroup(title: "Affichage", help: "Toujours sans le son. L'image s'affiche d'abord ; la bande-annonce apparaît en fondu quand elle est prête. La première fois, le NAS met quelques secondes à la préparer.") {
                SettingsToggle(title: "Sur les fiches", isOn: $app.settings.trailers.onDetail)
                SettingsToggle(title: "Dans le bandeau de l'accueil", isOn: $app.settings.trailers.onHome)
                SettingsChoice(title: "Lancement après", selection: $app.settings.trailers.delay,
                               options: [2.0, 3, 5, 8].map { ($0, "\(Int($0)) s") })
            }
        }
        .onAppear { serverDraft = app.settings.trailers.serverURL }
    }

    private func save() {
        app.settings.trailers.serverURL = serverDraft.trimmingCharacters(in: .whitespaces)
        checkResult = nil
        if app.settings.trailers.server != nil { check() }
        else if !serverDraft.isEmpty { checkResult = "Adresse invalide : elle doit commencer par http:// suivi de l'adresse du NAS et du port." }
    }

    private func check() {
        guard let server = app.settings.trailers.server else { return }
        checking = true
        Task {
            let result = await TrailerService.check(server: server)
            checkResult = result
            checking = false
        }
    }
}

// MARK: - Langues

struct LanguageSettingsView: View {
    @Environment(AppModel.self) private var app
    private let languages: [(value: String, label: String)] = ["fr", "en", "es", "de", "it", "pt", "ja", "ko", "zh", "ru", "nl", "ar"]
        .map { (value: $0, label: LanguageCode.displayName($0)) }

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Langues et sous-titres") {
            SettingsGroup(title: "Audio", help: "Piste choisie au lancement ; vous pouvez en changer pendant la lecture.") {
                SettingsChoice(title: "Langue préférée", selection: $app.settings.languages.preferredAudio, options: languages)
                SettingsChoice(title: "Langue secondaire", selection: $app.settings.languages.secondaryAudio, options: languages)
            }
            SettingsGroup(title: "Sous-titres", help: "« Si l'audio est en VO » : les sous-titres s'activent quand la piste audio retenue n'est pas dans la langue des sous-titres ; sinon seuls les sous-titres « forcés » sont affichés.") {
                SettingsChoice(title: "Langue des sous-titres", selection: $app.settings.languages.preferredSubtitle, options: languages)
                SettingsChoice(title: "Activation automatique", selection: $app.settings.languages.subtitleMode,
                               options: SubtitleMode.allCases.map { ($0, $0.label) })
            }
            SettingsGroup(title: "Apparence", help: "Pour les sous-titres en texte. Ceux en image (Blu-ray) gardent leur aspect d'origine.") {
                SettingsChoice(title: "Taille", selection: $app.settings.languages.subtitleSize,
                               options: SubtitleSize.allCases.map { ($0, $0.label) })
                SettingsChoice(title: "Position", selection: $app.settings.languages.subtitleVerticalOffset,
                               options: [(0.04, "Bas"), (0.06, "Légèrement relevée"), (0.12, "Relevée"), (0.2, "Haute")])
                SettingsToggle(title: "Fond sombre", isOn: $app.settings.languages.subtitleBackground)
            }
        }
    }
}

// MARK: - Sources

struct SourceSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Sources") {
            SettingsGroup(title: "Tri", help: "Ordre de la liste des sources, et choix de la source lancée automatiquement.") {
                SettingsChoice(title: "Ordre", selection: $app.settings.sources.sortMode,
                               options: SourceSortMode.allCases.map { ($0, $0.label) })
                SettingsChoice(title: "Langue", selection: $app.settings.sources.language,
                               options: SourceLanguagePreference.allCases.map { ($0, $0.label) })
                SettingsToggle(title: "Privilégier les sources compatibles", isOn: $app.settings.sources.preferCompatible)
                SettingsToggle(title: "Privilégier la source déjà utilisée", isOn: $app.settings.sources.preferPreviouslyUsed)
            }
            SettingsGroup(title: "Filtres et automatisme", help: "Résolution, codecs, HDR, langue et taille sont lus dans les noms fournis par les addons : ce sont des informations annoncées, non vérifiées. Les caractéristiques réelles sont affichées pendant la lecture (Informations).") {
                SettingsToggle(title: "Masquer les CAM/TS", isOn: $app.settings.sources.hideCam)
                SettingsToggle(title: "Masquer les sources non lisibles", isOn: $app.settings.sources.hideUnplayable)
                SettingsToggle(title: "Lancer automatiquement la meilleure source", isOn: $app.settings.sources.autoPlay)
            }
        }
    }
}

// MARK: - Accueil

struct HomeSettingsView: View {
    @Environment(AppModel.self) private var app

    private var refs: [CatalogRef] {
        let all = app.aggregator.browsableCatalogs(app.addons)
        let order = app.settings.homeCatalogOrder
        guard !order.isEmpty else { return all }
        return all.enumerated().sorted { a, b in
            (order.firstIndex(of: a.element.id) ?? 10_000 + a.offset) < (order.firstIndex(of: b.element.id) ?? 10_000 + b.offset)
        }.map(\.element)
    }

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Accueil") {
            SettingsGroup {
                SettingsChoice(title: "Films déjà vus", selection: $app.settings.watchedTitles,
                               options: WatchedTitlesDisplay.allCases.map { ($0, $0.label) },
                               help: "Dans les catalogues de l'accueil, de Films, de Séries et dans la recherche. « Continuer à regarder » et « Ma liste » ne changent pas.")
                SettingsToggle(title: "Le bandeau défile tout seul", isOn: $app.settings.homeBillboardRotation,
                               help: "Quand vous ne touchez à rien, le bandeau du haut passe au titre suivant à la fin de l'extrait de bande-annonce (ou après 15 s sans bande-annonce). Il revient au titre sélectionné dès que vous bougez.")
            }
            SettingsGroup(title: "Catalogues", help: "Choisissez les catalogues de l'accueil et leur ordre.") {
                ForEach(refs) { ref in
                    let hidden = app.settings.hiddenHomeCatalogs.contains(ref.id)
                    let name = "\(ref.title) · \(ref.typeLabel)"
                    HStack(spacing: 6) {
                        Button { toggle(ref) } label: {
                            SettingsRowLabel(icon: hidden ? "eye.slash" : "eye", title: name, detail: ref.addon.manifest.name) {
                                SettingsValueText(text: hidden ? "Masqué" : "Affiché")
                            }
                        }
                        .buttonStyle(ListRowButtonStyle())
                        .settingsHelp(name)
                        Button { move(ref, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(ListRowButtonStyle(isIcon: true))
                            .settingsHelp(name, "Monter ce catalogue sur l'accueil.")
                            .accessibilityLabel(Text("Monter \(name)"))
                        Button { move(ref, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(ListRowButtonStyle(isIcon: true))
                            .settingsHelp(name, "Descendre ce catalogue sur l'accueil.")
                            .accessibilityLabel(Text("Descendre \(name)"))
                    }
                    .focusGroup()
                }
            }
        }
    }

    private func toggle(_ ref: CatalogRef) {
        if let i = app.settings.hiddenHomeCatalogs.firstIndex(of: ref.id) {
            app.settings.hiddenHomeCatalogs.remove(at: i)
        } else {
            app.settings.hiddenHomeCatalogs.append(ref.id)
        }
    }

    private func move(_ ref: CatalogRef, by offset: Int) {
        var ids = refs.map(\.id)
        guard let i = ids.firstIndex(of: ref.id) else { return }
        let j = max(0, min(ids.count - 1, i + offset))
        ids.swapAt(i, j)
        app.settings.homeCatalogOrder = ids
    }
}

// MARK: - À propos

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(AppInfo.versionString).font(.screenTitle)
                Text("Client Stremio natif pour Apple TV. Aurora n'héberge, ne fournit ni ne recommande aucun contenu : elle affiche ce que renvoient les addons que vous installez.")
                Text("Compte Stremio : Aurora utilise l'API de compte non officielle de Stremio (celle des applications officielles). Elle peut changer sans préavis.")
                Text("Lecture : AetherEngine (LGPL-3.0 avec exception App Store) et FFmpeg (LGPL), liés dynamiquement.")
                Text("Médias de test : mires générées avec FFmpeg, libres de droits.")
            }
            .font(.meta)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: 1300, alignment: .leading)
            .padding(.horizontal, Theme.horizontalMargin)
            .padding(.vertical, 46)
            .focusable()
        }
        .screenBackground()
    }
}
