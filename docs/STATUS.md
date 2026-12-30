# État du projet

Chaque fonction est évaluée sur quatre niveaux, distincts : **implémentée** (le code existe),
**compilée** (la CI produit l'IPA), **testée automatiquement** (tests unitaires ou d'interface),
**validée sur l'Apple TV** (constatée par l'utilisateur sur l'Apple TV « Chambre », Apple TV 4K
3e génération, tvOS 27.2). Rien n'est déclaré validé sans retour réel.

✅ fait · 🟡 partiel · ⏳ pas encore vérifié · — sans objet

Dernière mise à jour : 30 décembre 2026, build 119.

| Fonction | Implémentée | Compilée | Testée automatiquement | Validée sur l'Apple TV |
|---|---|---|---|---|
| Protocole des addons (manifestes, catalogues, fiches, sources, sous-titres) | ✅ | ✅ | ✅ tests unitaires (réponses simulées) | ✅ usage quotidien (catalogues, fiches, sources) ; addon auto-hébergé sur le NAS (HTTPS, lien de lecture redirigé vers le débrideur) lu sur l'appareil (build 50) |
| Compte Stremio (code QR, e-mail), synchronisation des addons et de la bibliothèque | ✅ | ✅ | ✅ simulé | ✅ connexion et synchro (build 6), bibliothèque et reprise |
| Sources : analyse, tri, lisibilité estimée, filtres à compteurs | ✅ | ✅ | ✅ | ✅ filtres (build 42) |
| Bibliothèque, progression, reprise, épisode suivant | ✅ | ✅ | ✅ | ✅ reprise et synchro (build 8) ; 🟡 encart au début du générique (dépend des minutages TheIntroDB) |
| Lecteur (AetherEngine + repli AVPlayer), jalons, chien de garde | ✅ | ✅ | ✅ tests d'interface sur simulateur | ✅ clips de test (build 6), pistes audio et sous-titres (build 8), films réels (build 8) ; ⏳ HDR10 / Dolby Vision / Atmos à qualifier |
| Moteur AetherEngine 7.85.0 (FFmpeg 9.1), auparavant 7.53.1 (FFmpeg 8.1) | ✅ | ✅ build 112 | — (fonctions utilisées par Aurora comparées une à une, identiques) | ✅ un film se lance (build 113) ; ⏳ Dolby Vision, DTS/TrueHD, sauts |
| Télécommande : sauts, défilement accéléré, touches ⏪/⏩ | ✅ | ✅ | — | ✅ (builds 18 et 19) |
| Passer l'intro (TheIntroDB, AniSkip), heure de fin | ✅ | ✅ | ✅ réponses simulées | ✅ (build 31) |
| Interface « Aurore » : accueil, barre d'onglets en haut, nom et icône | ✅ | ✅ | ✅ 4/4 tests d'interface | ✅ (builds 17 à 34) |
| Accueil : bandeau qui défile, « Cette semaine », « Nouvel épisode », pastilles « Au cinéma » et IMDb | ✅ | ✅ | ✅ | ✅ (builds 22 à 34) |
| Films / Séries : trois catalogues, menus déroulants, panneau de détails | ✅ | ✅ | ✅ | ✅ (builds 18 et 42) |
| Fiches : notes critiques (Wikidata), groupes de puces, épisodes en panneau | ✅ | ✅ | ✅ réponses simulées | ✅ (builds 34 à 42) |
| Titres et logos lisibles (Wikidata, Vision) | ✅ | ✅ | ✅ réponses simulées | ✅ (build 42) |
| Bandes-annonces en français (VF > VOSTFR > VO, TMDB, clé sur le NAS) | ✅ | ✅ (build 52) | ✅ service testé avec TMDB simulé | ✅ (build 52) : VF trouvée par le NAS et lue dans Aurora (« Les Évadés ») |
| Bandes-annonces (fond muet, plein écran avec le son) via le service NAS | ✅ | ✅ | ✅ service testé avec yt-dlp simulé | ✅ (builds 19 et 21, NAS DS224+) |
| Carrousel Top Shelf (dernières sorties, titres, extraits) | ✅ | ✅ | ✅ cœur et service NAS | ✅ (build 30) |
| Épisode suivant préparé pendant le générique | ✅ | ⏳ | — (logique du lecteur, sans test automatique) | ⏳ |
| Bouton Menu du lecteur (panneau, puis bandeau, puis film) | ✅ | ✅ build 115 | ✅ règles ; défaut reproduit puis corrigé dans le simulateur (le geste retour de tvOS fermait le film quand rien n'avait le focus) | ⏳ les corrections des builds 103, 104 et 106 ne traitaient pas la cause |
| Sous-titres en image (PGS, DVB, DVD) à leur place | ✅ | ✅ build 115 | ✅ calcul de la position ; rendu contrôlé sur capture | ⏳ invisibles avant le build 115 |
| Reprise exacte : autre source, nouvel essai après une coupure, source qui ignore la position, un épisode laissé pour un autre | ✅ | ✅ build 117 | ✅ règles (26 tests) ; quatre parcours réussis dans le simulateur avec un moteur factice | ⏳ |
| Retour en haut de la page (accueil, Films, Séries, Ma liste) avant les onglets | ✅ | ✅ build 118 | ✅ règle ; ✅ parcours dans le simulateur, défilement rapide compris | ⏳ |
| Accueil : la sélection ne se perd plus en remontant vite | ✅ | ✅ build 119 | ✅ cinq remontées rapides dans le simulateur | ⏳ |
| Source de secours automatique (deux essais au plus) | ✅ | ✅ (build 106) | ✅ choix de la source | ⏳ |
| Liens hors cache classés après les liens prêts | ✅ | ✅ (build 106) | ✅ | ⏳ |
| « Ajoutés dernièrement » (serveur Xtream ou liste M3U, par le NAS) | ✅ | ✅ (build 107) | ✅ serveur, liste, TMDB et pannes simulés | ✅ (build 107, 60 films et 60 séries reconnus) |
| « Ajoutés dernièrement » limité à ce que les addons proposent ; titres approchants reconnus | ✅ | ✅ (build 109) | ✅ addons, serveur et TMDB simulés | ⏳ |
| Titres sans fiche IMDb lus depuis la playlist, relayés par le NAS | ✅ | ⏳ | ✅ serveur Xtream simulé (redirection, coupures, plages) | ⏳ |
| Affiches : second essai sans le cache disque, affiche de secours (metahub), échecs dans les journaux | ✅ | ✅ (build 108) | ✅ essais et choix du secours | ✅ (build 108) ; service d'affiches en panne non identifié |
| Lecture directe : reprise en un clic, touche Lecture/Pause, « Lire » du menu d'appui long | ✅ | ✅ (build 111) | ✅ choix de la source et de l'épisode ; écran d'attente sans test | ✅ (build 111) |
| Appui long sur toutes les affiches (Ma liste, vu, bande-annonce) | ✅ | ✅ (build 111) | — | ✅ (build 111) |
| Écran Sources : l'essentiel en grand, nom de fichier en petit | ✅ | ✅ (build 111) | ✅ libellés | ⏳ |
| Fiche : une ligne d'informations, distribution avec photos (TMDB par le NAS), titres similaires | ✅ | ✅ (build 111) | ✅ réponses simulées (Swift et Python) | ⏳ |
| Ma liste : fond immersif, tri par ajout, note ou durée | ✅ | ✅ (build 111) | ✅ tri | ⏳ |
| Accueil : « Films / Séries ajoutés dernièrement », limités aux addons | ✅ | ✅ (build 111) | ✅ (même logique que la page Films) | ⏳ |
| Fin de film : suite de la saga ou titre proche disponible | ✅ | ✅ (build 111) | ✅ ordre des propositions | ⏳ |
| Nouvel habillage : accueil, Films, Séries, Ma liste, fiche, Réglages, lecteur | ✅ | ✅ build 113 | ✅ couleurs, logos et ligne d'informations ; focus et rendu contrôlés sur captures (sauf le lecteur) | ⏳ |
| Fiches sans résumé ni logo complétées (autres addons, puis TMDB par le NAS) | ✅ | ✅ build 113 | ✅ addons et TMDB simulés (Swift et Python) | ⏳ |
| Filmographie depuis « Avec » / « Réalisation » (Wikidata) | ✅ | ⏳ | ✅ réponses simulées | ⏳ |
| Minuteur de mise en veille, « Êtes-vous toujours là ? » | ✅ | ⏳ | ✅ logique (minuteur, compteur, réglage) | ⏳ |
| Synchronisation des sous-titres par réplique entendue | ✅ | ⏳ | ✅ calcul du décalage et choix des répliques | ⏳ |
| Pistes mémorisées par série | ✅ | ⏳ | ✅ mémoire et sélection | ⏳ |
| Découverte : « Parce que vous avez regardé… », collections TMDB, recherche de personnes | ✅ | ⏳ | ✅ réponses simulées (Swift et Python) | ⏳ |
| Mises à jour suivies par atvloadly (Releases GitHub) | ✅ | ⏳ | — | ⏳ |
| Sagas sur la fiche, « Au hasard » dans Ma liste | ✅ | ⏳ | ✅ réponses Wikidata simulées, tirage | ⏳ |
| Top Shelf au choix (sorties, en cours, Ma liste) | ✅ | ⏳ | ✅ entrées et configuration | ⏳ |
| Sauvegarde des réglages sur le NAS | ✅ | ⏳ | ✅ format (Swift) et service (Python) | ⏳ |
| Films déjà vus estompés ou masqués | ✅ | ✅ | — | ✅ (build 34) |
| Version iPad (interface réduite, lecteur tactile, sans Top Shelf) | ✅ | ✅ (build 60) | 🟡 captures du simulateur en mode démo : accueil, fiche, sources ; lecteur tactile non capturé | ✅ installée avec Sideloadly (build 60), puis avec atvloadly et sa source GitHub (build 62) |
| CI GitHub Actions → IPA non signée vérifiée, installation par atvloadly | ✅ | ✅ | — | ✅ (une quarantaine de builds installés) |
| Captures d'écran automatiques (mode démo) | ✅ | ✅ | ✅ simulateur | — |

## Limites connues

- **HDR10, Dolby Vision, Atmos, DTS-HD MA, TrueHD** : attendus d'après le moteur, pas
  encore qualifiés sur l'appareil ([QA-DEVICE-CHECKLIST.md](QA-DEVICE-CHECKLIST.md)).
- **Mode nuit et dialogues** : le moteur ne permet pas de traiter le son ; Aurora renvoie aux
  réglages natifs de l'Apple TV (« Réduire les sons forts », « Améliorer les dialogues »).
- **Installation** : ouvrir une autre app avant une mise à jour (sinon atvloadly reste bloqué à
  100 %) ; compte Apple gratuit = re-signature tous les 7 jours par atvloadly.
- **Torrents** : uniquement via un serveur de streaming Stremio externe (aucun moteur torrent
  intégré).
- **Logos** : un logo très stylisé d'un film dont l'addon n'indique pas l'origine peut rester
  affiché dans son écriture d'origine.
