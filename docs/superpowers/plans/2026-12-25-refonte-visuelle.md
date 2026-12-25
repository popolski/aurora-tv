# Refonte visuelle et fiches complètes : plan de réalisation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** appliquer l'habillage validé sur maquettes à tous les écrans, et ne plus afficher de fiche sans résumé ni logo quand ils existent quelque part.

**Architecture:** la logique (couleurs vives, rognage des logos, ligne d'informations, fiches à compléter) va dans LanterneCore, testée ; l'app ne fait que la dessiner, dans des composants communs. Le NAS gagne une réponse « fiche TMDB ».

**Tech Stack:** Swift 6 / SwiftUI (tvOS 18, iOS 18), swift-testing, Python 3.12 (bibliothèque standard).

**Spec:** `docs/superpowers/specs/2026-12-25-refonte-visuelle-design.md`

## Global Constraints

- tvOS 18.0 et iOS 18 au minimum ; aucune API plus récente.
- Navigation, télécommande, fonctions et identifiants d'accessibilité inchangés.
- Une réponse du NAS est une donnée non fiable : identifiants et adresses d'images vérifiés (`https://image.tmdb.org`).
- Ni clé TMDB ni adresse de la liste hors du NAS, jamais dans les journaux.
- Couleur de fond `rgb(9, 6, 15)` ; accent `#FFB27A` ; liseré de focus 3 pt ; agrandissement 1,09 ; voile 0,14 sur les cartes sans focus.
- Sans mise à jour du NAS, l'app fonctionne comme avant.

## Review Focus

- Image de fond grise ou absente → deux couleurs sobres, jamais de noir pur ni de plantage (tâche 4).
- Logo noir sur transparent → affiché en blanc ; logo coloré ou à fond opaque → laissé tel quel (tâche 4).
- NAS ancien (404) ou éteint → fiche affichée sans attendre plus que d'habitude (tâche 3).
- Homonyme : fournisseur sans année, deux « Primetime » sur TMDB → l'année de la fiche détaillée départage (tâche 1).
- Titre sans note, sans année ni durée → pas de séparateur « · » orphelin (tâche 4).

---

### Tâche 1 : NAS, année et identifiant TMDB du fournisseur

**Files:** `trailer-server/playlist.py`, `trailer-server/test_playlist.py`

**Interfaces — Produces:** `RecentAdditions._server_sheet(kind, ref) -> (tmdb_id | None, année | None)` ; clé de mémoire `"4:…"`.

- [ ] Tests : `test_year_of_the_provider_sheet_settles_homonyms` (nom « Primetime » sans année, TMDB renvoie un homonyme de 2010 puis le film de 2026, fiche du fournisseur datée 2026 → identifiant du film de 2026) ; `test_year_of_the_provider_sheet_opens_the_stremio_catalogue` (TMDB inconnu, Cinemeta connu → `tt34206385`).
- [ ] Les voir échouer, puis : quand aucun titre candidat n'a d'année et que le serveur n'a pas donné d'identifiant TMDB, lire la fiche du fournisseur **avant** la recherche par nom ; une seule lecture par titre.
- [ ] Suite Python complète verte, commit.

### Tâche 2 : NAS, fiche TMDB

**Files:** `trailer-server/discovery.py`, `playlist.py`, `playlist_addon.py`, `server.py`, `README` du service, tests associés

**Interfaces — Produces:** `Discovery.sheet(item_id, kind) -> {"description","logo","background"} | None` ; `GET /tmdb/sheet/<tt…>.json?type=movie|series` ; `offered[…]["tmdb"]` ; la fiche `aurora:…` porte `logo`, et le résumé de TMDB si le fournisseur n'en donne pas.

- [ ] Tests : résumé français, à défaut anglais ; logo français, puis anglais, puis sans langue, jamais `.svg` ; chemin d'image douteux refusé ; titre « Playlist » connu de TMDB complété ; TMDB en panne → fiche du fournisseur seule.
- [ ] Une seule requête TMDB par fiche (`append_to_response=images,translations`), commit.

### Tâche 3 : fiches complétées dans l'app

**Files:** `Meta.swift`, `AddonAggregator.swift`, `Discovery.swift`, `AppModel.swift`, `ImmersivePage.swift`, `HomeView.swift`, `ProtocolParsingTests.swift`, `MiscTests.swift` (ou nouveau `CompleteSheetTests.swift`)

**Interfaces — Produces:** `MetaItem.lacksPresentation: Bool` (résumé vide ou logo absent) ; `MetaItem.filled(from:)` (ne comble que les trous) ; `AddonAggregator.supplement: (@Sendable (MetaItem) async -> MetaItem?)?` ; `DiscoveryClient.sheet(server:id:type:) async -> TitleSheet?`.

- [ ] Tests : premier addon pauvre, second complet → fiche du premier, résumé et logo du second ; addon complet → un seul addon interrogé ; résumé `""` traité comme absent ; second addon en panne → première fiche gardée ; supplément muet → fiche rendue en moins de 3 s ; réponse du NAS avec un logo hors `image.tmdb.org` → ignoré.
- [ ] `ImmersivePage` et `HomeModel.resolve` : après 3 s l'aperçu s'affiche, la fiche continue d'être demandée et le remplace.
- [ ] Commit.

### Tâche 4 : logique d'habillage

**Files:** créer `Packages/LanterneCore/Sources/LanterneCore/Design/VividPalette.swift`, `LogoShape.swift`, `FactLine.swift` ; test `DesignTests.swift`

**Interfaces — Produces:** `VividPalette(rgba: [UInt8]) ` avec `primary`, `secondary` (`HSB`) ; `LogoShape.analyse(rgba:width:height:) -> LogoShape?` (`x, y, width, height` du contenu, `isTooDark`) ; `FactLine.facts(meta:genres:) -> [String]`, `FactLine.duration(_:)` (« 2 h 46 », « 52 min »).

- [ ] Tests avec des images fabriquées : moitié bleue/moitié orange → deux teintes à plus de 0,07 l'une de l'autre ; gris → couleurs sobres ; logo entouré de vide → rectangle exact ; logo noir → `isTooDark` ; logo opaque → pas de changement ; faits absents → liste sans vide.
- [ ] Commit.

### Tâche 5 : composants communs

**Files:** `Theme.swift`, `BackdropCard.swift`, `PosterCard.swift`, créer `Design/AuroraBackdrop.swift`, `Design/TitleLogo.swift`, `Design/FactsRow.swift` ; `ImageLoader.swift`

**Interfaces — Produces:** `Ambient.primary/secondary` ; `AuroraVeil()` ; `TitleLogo(url:title:nonLatinOrigin:maxWidth:maxHeight:font:)` ; `FactsRow(meta:reviews:genres:)` ; `GlassCardButtonStyle(cornerRadius:glow:)` ; `PosterCard(captioned:)`.

- [ ] `uicheck.sh` et `uicheck-ios.sh` sans erreur nouvelle, commit.

### Tâche 6 : accueil, Films, Séries, Ma liste, tirage, fiche

**Files:** `HomeView.swift`, `ImmersivePage.swift`, `DiscoverView.swift`, `LibraryView.swift`, `SurpriseView.swift`, `DetailView.swift`, `TitleRows.swift`

- [ ] Formats des rangées, marges, ligne d'informations et boutons de la spec (points 2 à 8). `uicheck` ×2, commit.

### Tâche 7 : Réglages et lecteur

**Files:** créer `Settings/SettingsComponents.swift` ; tous les fichiers de `Settings/` ; `PlayerOverlay.swift`, `SourcesView.swift`, `PersonView.swift`, `SearchView.swift`

**Interfaces — Produces:** `SettingsPage`, `SettingsGroup`, `SettingsLink`, `SettingsToggle`, `SettingsChoice`, `SettingsAction`, `SettingsValue`, `SettingsField`.

- [ ] Mêmes libellés, mêmes réglages, mêmes identifiants (`settings.*`, `account.link`, `test.*`). Réglages ajoutés à `uicheck`. Commit.

### Tâche 8 : vérification et build

- [ ] Suites Swift, Python, `uicheck` tvOS et iPad ; relecture par un agent neuf ; documentation (`GUIDE`, `TECHNICAL`, `STATUS`, `QA-DEVICE-CHECKLIST`) ; push du build 113 une fois le build 112 essayé.
