# Moteur de lecture : comparaison et décision

> Statut : décision d'architecture prise le 1er novembre 2026 sur la base des documentations et
> du code source des projets, puis confrontée à l'Apple TV « Chambre » (Apple TV 4K 3e
> génération, tvOS 27.2). Ce qui a été réellement constaté sur l'appareil est indiqué comme tel
> dans le tableau des formats ; le reste est « attendu ». Procédure : `docs/QA-DEVICE-CHECKLIST.md`.

## Le vrai problème

Les sources Stremio courantes (services de débridage, serveur de streaming) sont en majorité des
fichiers **MKV** contenant du **HEVC** (souvent 10 bits, HDR10 ou Dolby Vision), de l'audio
**E-AC-3/Atmos, DTS, DTS-HD MA ou TrueHD**, et des sous-titres **SRT, ASS ou PGS**.

- AVPlayer (AVFoundation) ne lit **ni MKV, ni DTS, ni TrueHD**, ni sous-titres hors WebVTT/HLS.
- Un moteur FFmpeg « classique » (VLC, mpv) décode tout, mais doit **présenter** lui-même les
  images : sur tvOS, cela signifie OpenGL ES (déprécié) ou Vulkan via MoltenVK, sans le chemin
  natif de bascule HDR/Dolby Vision de l'Apple TV. C'est la cause typique de « le décodeur
  produit des images mais rien ne s'affiche » ou d'un HDR délavé.

Il faut donc séparer **décoder** et **présenter**, et ne considérer une lecture comme réussie que
si la couche de présentation d'Apple signale une image prête et que l'horloge progresse.

## Options étudiées

| Critère | AVPlayer seul | VLCKit 3.x (TVVLCKit) | libmpv (MPVKit et forks) | KSPlayer | **AetherEngine** |
|---|---|---|---|---|---|
| MKV / AVI / TS | ❌ / ❌ / ✅ (HLS) | ✅ | ✅ | ✅ | ✅ (démux FFmpeg) |
| HEVC matériel | ✅ | ✅ | ✅ | ✅ | ✅ (VideoToolbox) |
| Présentation HDR10 / Dolby Vision | ✅ natif (bascule d'écran) | ❌ rendu SDR historiquement (non revérifié : hôtes VideoLAN inaccessibles depuis l'environnement de travail) | MoltenVK : complexe ; fork streamyfin : sortie `AVSampleBufferDisplayLayer` annoncée HDR/DV | annoncé ; métadonnées DV dynamiques réservées à la version payante | ✅ annoncé : remux local vers AVPlayer (chemin natif Apple), DV P5/P7→8.1/P8 |
| DTS / DTS-HD / TrueHD | ❌ | ✅ décodage | ✅ décodage | ✅ décodage | ✅ décodage en PCM multicanal ; objets Atmos TrueHD/DTS:X via options de compilation désactivées par défaut |
| E-AC-3 Atmos (bitstream) | ✅ | ? | ❌ (PCM) | version payante | ✅ copie du flux (annoncé) |
| Sous-titres ASS / PGS | ❌ | ✅ libass, PGS | ✅ libass, PGS | ✅ | texte stylé simplifié (pas libass complet) + images PGS/DVB |
| Signal « image prête à l'affichage » | ✅ `isReadyForDisplay` | ❌ pas de signal fiable de présentation | ❌ | ? | ✅ `hasFirstFrameReadyForDisplay` (issu d'AVPlayerLayer / AVSampleBufferDisplayLayer) |
| Licence | Apple | LGPL 2.1 | LGPL ou GPL selon la variante | GPL ou licence payante | LGPL 3 + exception App Store |
| Distribution | système | xcframework VideoLAN | SPM (binaires) | SPM (branche `main`) | SPM, version exacte |
| Maintenance | Apple | VideoLAN, stable (v4 longtemps en bêta) | amont « pour apprendre », forks actifs | un développeur, modèle payant | un développeur, cadence très élevée |

## Décision

**Architecture hybride derrière une abstraction `PlaybackEngine` :**

1. **AetherEngine (moteur par défaut)** — FFmpeg ne sert qu'au démultiplexage et au décodage
   logiciel de secours ; la présentation reste celle d'Apple (AVPlayer via un serveur HLS local, ou
   `AVSampleBufferDisplayLayer`). On récupère ainsi la bascule HDR/Dolby Vision, l'adaptation de la
   fréquence d'images et le passage Atmos gérés par tvOS, et surtout un **signal fiable de première
   image prête**, indispensable au critère « la vidéo est réellement visible ».
2. **AVPlayer seul (moteur « système »)** — implémenté en interne (≈ 200 lignes), sert de repli,
   de référence de diagnostic, et de bouton « Réessayer avec AVPlayer » dans l'écran d'erreur.

Je n'ai **pas** compilé moi-même FFmpeg/mpv/VLC : AetherEngine fournit des binaires XCFramework
FFmpeg (LGPL, dynamiques) via SwiftPM et l'abstraction permet d'ajouter un autre moteur (VLCKit,
mpv) plus tard si la qualification sur l'appareil le justifie.

### Risques identifiés et parades

| Risque | Parade |
|---|---|
| Projet à mainteneur unique, publications quasi quotidiennes : régressions possibles | Version **exacte** dans `project.yml` (`7.85.0`) ; montée de version = décision explicite + re-qualification |
| Exige Xcode 27 / Swift 6.4 (Xcode 26.3 « au mieux ») | CI sur l'image GitHub `xcode-27` (Xcode 27.1, SDK tvOS 27.0) |
| ASS : rendu simplifié (pas de karaoké, pas de positionnement libre complet) | Documenté ; texte, gras/italique et haut/bas pris en charge |
| Dolby Vision profil 8.1 sur téléviseur HDR10 seul : blocage signalé par le projet (issue #4) | Option « Mon téléviseur affiche le Dolby Vision » désactivée par défaut ; à qualifier |
| Le moteur expose beaucoup d'options avancées | Lanterne n'en utilise qu'un sous-ensemble documenté (en-têtes, critères d'affichage, langues) |

## Jalons de démarrage (critère fondamental)

Implémentés dans `PlaybackMilestoneTracker` (LanterneCore, testé) et affichés dans le lecteur :

| # | Jalon | Signal utilisé |
|---|---|---|
| 1 | Source ouverte | appel de chargement accepté |
| 2 | Données reçues | durée, pistes ou conteneur connus |
| 3 | Décodage démarré | le moteur annonce un état de lecture **et** des données reçues |
| 4 | Première image prête à l'affichage | `hasFirstFrameReadyForDisplay` / `AVPlayerLayer.isReadyForDisplay` |
| 5 | Lecture effective | jalon 4 atteint **et** horloge qui progresse en lecture |
| 6 | Lecture stable | progression continue pendant 10 s |

- Une lecture n'est déclarée réussie qu'au jalon 5 ; la source n'est mémorisée comme « déjà
  utilisée » qu'à ce moment.
- **Chien de garde** : si l'horloge avance depuis plus de 3 s, 20 s après l'ouverture, sans
  image signalée, l'écran « Aucune image affichée » apparaît (au lieu d'un faux succès).
- Le jalon 4 est le signal le plus fort exposé par la plateforme ; seule une observation sur le
  téléviseur prouve que l'image est réellement visible (procédure de qualification).

## Formats : attendu vs. vérifié

« Attendu » = d'après la documentation du moteur et d'Apple ; rien n'est « validé » tant que la
procédure n'a pas été exécutée sur l'Apple TV « Chambre ».

| Format | Attendu | Validé sur Apple TV |
|---|---|---|
| H.264, HEVC 8/10 bits (MP4, MKV) | ✅ décodage matériel | ✅ clips de test H.264/MP4 et HEVC 10 bits/MKV (build 6) ; films réels (build 8) |
| HDR10 / HLG | ✅ bascule d'écran | ⏳ |
| Dolby Vision P5 / P8 | ✅ selon téléviseur | ⏳ |
| AV1 | Logiciel (dav1d) sauf puce avec décodeur AV1 matériel ; l'Apple TV 4K 3e génération (A15) n'en a pas → 4K AV1 probablement trop lourd | ⏳ |
| HLS | ✅ (AVPlayer direct) | ⏳ |
| MP4 progressif HTTP (bandes-annonces du NAS) | ✅ AVPlayer | ✅ fond muet, plein écran avec le son, extraits du Top Shelf (builds 19 à 30) |
| MPEG-DASH | Partiel : manifestes statiques seulement (moteur ≥ 7.48) | ⏳ |
| AAC, AC-3, E-AC-3 (+Atmos) | ✅ copie du flux | ✅ AAC et E-AC-3 sur le clip MKV, changement de piste audio (build 8) ; Atmos ⏳ |
| DTS, DTS-HD MA, TrueHD | ✅ décodés en PCM (tvOS n'accepte pas le DTS en bitstream) | ✅ DTS sur le clip de test (build 6) ; DTS-HD MA et TrueHD ⏳ |
| SRT, WebVTT, ASS (simplifié), PGS | ✅ surcouche Lanterne | ✅ SRT et ASS intégrés, SRT externe (build 8) ; PGS invisibles avant le build 115 (position lue en pixels au lieu de fractions), à confirmer |
| Torrent / magnet | ❌ en natif — uniquement via un serveur de streaming Stremio externe | ⏳ |
| YouTube, liens externes, archives | ❌ affichés comme non lisibles | — |

Les trois clips embarqués (Réglages › Diagnostics › Tester le lecteur) couvrent H.264/AAC en MP4,
HEVC 10 bits + E-AC-3/AAC + SRT/ASS en MKV, et H.264 + DTS en MKV.

## Mise en œuvre dans Aurora

### Organisation

| Élément | Fichier | Rôle |
|---|---|---|
| `PlaybackEngine` | `App/Sources/Player/PlaybackEngine.swift` | abstraction commune : charger, lire, pause, déplacement, pistes, instantané d'état |
| `AetherPlaybackEngine` | `…/AetherPlaybackEngine.swift` | moteur par défaut : options (en-têtes HTTP, adaptation de l'écran, Dolby Vision, langues), sous-titres externes |
| `SystemPlaybackEngine` | `…/SystemPlaybackEngine.swift` | AVPlayer seul : repli et diagnostic |
| `PlayerSession` | `…/PlayerSession.swift` | cerveau de la lecture : jalons, chien de garde, pistes par défaut, progression, épisode suivant, passer l'intro, défilement rapide, changement de source |
| `PlayerViewController` | `…/PlayerViewController.swift` | UIKit : rendu, surcouches, télécommande (appuis, balayages, appui maintenu) |
| `PlayerOverlay` | `…/PlayerOverlay.swift` | SwiftUI : barre de progression, heure de fin, panneau Audio/Sous-titres/Sources/Infos, encarts |
| `RemoteCommands` | `…/RemoteCommands.swift` | `MPRemoteCommandCenter` : touches ⏪/⏩, suivant/précédent, lecture/pause, position ; infos « À l'écran » |
| `PlaybackMilestoneTracker`, `TrackSelector`, `SkipTimesClient` | `Packages/LanterneCore/…/Playback/` | logique testée : jalons, choix des pistes, minutages d'intro |

### Déroulé d'une lecture

1. La fiche ouvre l'écran des sources (tri, filtres) ou lance la meilleure source si l'option est
   active. `AppModel.play` présente le lecteur (UIKit, plein écran).
2. `PlayerSession.start()` charge la source dans le moteur choisi (automatique = AetherEngine)
   avec les préférences : langues audio, adaptation de l'écran, Dolby Vision déclaré ou non.
3. Une boucle à 4 Hz lit l'état du moteur : jalons, chien de garde « pas d'image », pistes par
   défaut (audio français, sous-titres français si l'audio ne l'est pas), passages à sauter,
   encart d'épisode suivant, progression (enregistrée toutes les 15 s et à chaque pause).
4. Les minutages d'intro (TheIntroDB, ou AniSkip pour les animés Kitsu) sont demandés une fois la
   lecture établie, sans retarder le démarrage.
5. Fin, erreur ou Menu : `close()` idempotent → progression finale, arrêt du moteur, mise en
   veille réautorisée, envoi des changements au compte Stremio.

### Décisions d'ergonomie (et ce qui les a motivées)

| Décision | Motif |
|---|---|
| Lecteur présenté par UIKit, pas par SwiftUI | build 6 : avec `fullScreenCover`, la télécommande n'atteignait pas le lecteur |
| Vue de capture de la télécommande **sœur** des surcouches | sinon le panneau des pistes ne peut pas prendre le focus |
| Menu : panneau → interface → sortie | build 8 : Menu dans le panneau quittait le film ; cause trouvée après le build 113 : sans élément sélectionné, le geste retour de tvOS passait avant l'app |
| Saut au relâchement, défilement accéléré à l'appui maintenu (×8 → ×128) | demande après le build 17 ; la vidéo n'est pas accélérée : la cible avance et la lecture reprend au relâchement, ce qui marche avec les deux moteurs |
| Position tenue par `PlaybackPosition`, pas par l'horloge du moteur | après le build 115 : le film repartait de zéro en changeant de source ou après une coupure. L'horloge revient à zéro pendant une ouverture et après une panne ; la liste des sources gardait la position lue à son ouverture. La position ne recule plus que sur demande, rien n'est enregistré tant qu'elle n'est pas rejointe, et elle est relue dans la bibliothèque au lancement de chaque source |
| Touches ⏪/⏩ via `MPRemoteCommandCenter` | ces touches (télécommande de TV en HDMI-CEC, iPhone) n'arrivent pas comme des appuis |
| Encart « Épisode suivant » au début du générique | demande au build 8 ; si TheIntroDB connaît le début du générique, l'encart apparaît à ce moment-là |
| « Passer l'intro » : bouton plutôt que saut automatique par défaut | les minutages communautaires dépendent de la version du fichier |
| Sous-titres dessinés par Aurora | rendu et réglages identiques quel que soit le moteur |
