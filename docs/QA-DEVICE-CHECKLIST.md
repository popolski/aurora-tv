# Qualification sur l'Apple TV « Chambre »

Les tests automatisés (unitaires sur macOS, interface sur simulateur) ne prouvent pas qu'une
vidéo s'affiche sur une vraie Apple TV. Cette procédure doit être exécutée sur l'appareil pour
chaque version candidate. Noter pour chaque ligne : ✅ / ❌ / remarque, la version (Réglages ›
À propos) et le modèle de téléviseur/ampli.

Avant de commencer : Réglages › Diagnostics › renseigner l'adresse du récepteur de journaux
(`scripts/log-receiver.py`) pour pouvoir envoyer les journaux après chaque série.

## A. Installation

| # | Vérification | Résultat |
|---|---|---|
| A1 | Installation via atvloadly sans erreur ; version tvOS de l'appareil notée | |
| A2 | L'icône (parallaxe) et le nom « Lanterne » apparaissent | |
| A3 | Mise à jour par-dessus la version précédente : réglages, connexion et progression conservés | |

## B. Lecteur — clips embarqués (Réglages › Diagnostics › Tester le lecteur)

Pour chaque clip : l'horodatage en haut à gauche défile, la mire bouge, le carré blanc en haut à
droite clignote **en même temps** que le bip.

| # | Clip | Image visible et qui progresse | Son | Synchro A/V | Jalon « Lecture stable » (▼ › Informations) |
|---|---|---|---|---|---|
| B1 | MP4 · H.264 · AAC | | | | |
| B2 | MKV · HEVC 10 bits · E-AC-3 + AAC | | | | |
| B3 | MKV · H.264 · DTS | | | | |

| # | Fonction (sur B2) | Résultat |
|---|---|---|
| B4 | ▼ › Audio : passer de « Français (440 Hz) » à « English (660 Hz) » — la tonalité change, la coche suit | |
| B5 | Sous-titres SRT français : texte visible, accents corrects ; italique en 6–10 s | |
| B6 | Sous-titres ASS anglais : ligne jaune en haut (3–9 s) + ligne en bas | |
| B7 | « Désactivés » masque les sous-titres | |
| B8 | Décalage +0,25 s / −0,25 s appliqué | |
| B9 | B1 : sous-titre externe « Français (externe) » disponible et affiché | |
| B10 | Clic gauche/droite : −10 s / +10 s, l'horodatage le confirme | |
| B11 | Balayage horizontal : prévisualisation de position, clic = déplacement, Menu = annulation | |
| B12 | Lecture/Pause (clic central et touche ⏯) | |
| B13 | Menu ×2 : retour à l'écran précédent, focus intact, navigation possible immédiatement | |
| B14 | Enchaîner B1 → B2 → B3 → B1 (×3) sans relancer l'app : aucune lecture ne reste noire, pas de son résiduel | |

## C. Sources réelles (addons de l'utilisateur, médias autorisés)

| # | Type de source | Moteur/chemin (Informations) | Image | Son | HDR/DV basculé | Remarque |
|---|---|---|---|---|---|---|
| C1 | HLS (HTTPS) | | | | | |
| C2 | MP4 H.264/AAC | | | | | |
| C3 | MKV HEVC SDR + E-AC-3 | | | | | |
| C4 | MKV HEVC HDR10 | | | | | |
| C5 | MKV Dolby Vision (P8 ou P5) | | | | | |
| C6 | MKV avec DTS-HD ou TrueHD | | | | | |
| C7 | Sous-titres PGS intégrés | | | | | |
| C8 | Source nécessitant des en-têtes (`proxyHeaders`) | | | | | |
| C9 | Torrent via serveur de streaming du NAS (si configuré) | | | | | |
| C10 | Source invalide/expirée : écran d'erreur explicite, « Autre source… » fonctionne | | | | | |

Pour chaque ligne, comparer « Annoncé » et « Détecté » dans Informations.

## D. Reprise et bibliothèque

| # | Vérification | Résultat |
|---|---|---|
| D1 | Regarder 3 min d'un film, fermer : il apparaît dans « Continuer à regarder » avec la bonne progression | |
| D2 | Fiche : « Reprendre · mm:ss » reprend à la bonne position ; « Depuis le début » repart à 0 | |
| D3 | Couper le réseau pendant la lecture puis fermer : la progression est conservée après redémarrage | |
| D4 | Série : finir un épisode → écran « Épisode suivant » + compte à rebours → lecture du suivant avec une source du même groupe | |
| D5 | Marquer un épisode vu (appui long) : coche affichée ; reprise proposée sur le suivant | |
| D6 | Connecté : la progression apparaît dans l'application Stremio officielle (autre appareil) | |
| D7 | Connecté : un épisode marqué vu dans Stremio officiel apparaît coché dans Lanterne | |
| D8 | Film lancé depuis le début, dix minutes regardées, retour à la liste, autre source : même position | |
| D9 | Pendant un film : panneau › Sources › autre source : même position | |
| D10 | Wi-Fi coupé en plein film, puis « Réessayer » : même position | |
| D11 | Épisode laissé à la moitié, un autre commencé, retour au premier : même position | |

## E. Navigation

| # | Vérification | Résultat |
|---|---|---|
| E1 | Accueil : passage fluide entre rangées, aucun élément inatteignable | |
| E2 | Retour depuis une fiche : focus sur l'affiche d'origine | |
| E3 | Retour après lecture : focus sur la source puis sur l'épisode | |
| E4 | Recherche (clavier tvOS) : résultats par catalogue | |
| E5 | Réglages : toutes les options atteignables et modifiables | |
| E6 | Connexion par code QR depuis un téléphone | |
| E7 | « Continuer à regarder » : un clic reprend au bon endroit, avec la même source ; Menu pendant l'attente revient à l'affiche | |
| E8 | Appui long sur une affiche : menu complet ; « Lire » et « Bande-annonce » s'ouvrent bien une fois le menu refermé | |
| E9 | Fiche : flèche bas vers les acteurs, la saga, les titres similaires ; retour aux boutons : le haut de la fiche réapparaît | |
| E10 | Ma liste : tri par note puis par durée, le focus ne saute pas pendant la lecture des fiches | |
| E11 | Fin d'un film : proposition affichée, « Lire » et « Voir la fiche » fonctionnent | |

## E bis. Nouvel habillage

| # | Vérification | Résultat |
|---|---|---|
| H1 | Accueil : descendre et remonter toutes les rangées, défilement fluide, halo de l'affiche choisie | |
| H2 | Texte lisible sur une image très claire (bandeau et fiche) | |
| H3 | « Primetime » : résumé et logo présents | |
| H4 | Réglages : toutes les lignes atteignables, l'explication change à gauche, chaque liste de choix s'ouvre | |
| H5 | Réglages › Addons et › Accueil : flèches monter/descendre et retrait accessibles à droite de chaque ligne | |
| H6 | Réglages : saisie d'une adresse au clavier (Bandes-annonces, Addons) | |
| H7 | Lecteur : panneau des pistes, piste active cochée, retour par Menu | |
| H8 | Films, dix rangées plus bas : Retour remonte à la première affiche, un second appui montre les onglets | |
| H9 | Accueil, cinq rangées plus bas : remonter très vite avec la flèche du haut, plusieurs fois ; une carte reste toujours sélectionnée | |

## F. Stabilité

| # | Vérification | Résultat |
|---|---|---|
| F1 | 10 lectures successives de sources différentes sans redémarrer l'app | |
| F2 | Lecture d'un film complet (> 90 min) sans blocage | |
| F3 | Mise en arrière-plan (bouton TV) pendant la lecture puis retour | |
| F4 | Journaux envoyés au récepteur après la série et joints au compte rendu | |

## G. Après une montée de version du moteur (build 112 : AetherEngine 7.85.0)

| # | Vérification | Résultat |
|---|---|---|
| G1 | Clips de test (Réglages › Diagnostics › Tester le lecteur) : H.264, HEVC deux pistes, DTS | |
| G2 | Film déjà commencé : reprise au bon endroit, son et image synchronisés | |
| G3 | Avance et recul, courts puis longs : l'image et le son reviennent ensemble | |
| G4 | Film Dolby Vision ou HDR : la télévision affiche le bon mode, couleurs normales | |
| G5 | Film en DTS ou TrueHD : du son dès le départ, et après un saut | |
| G6 | Sous-titres SRT et PGS (image) : présents, bien placés, encore là après un retour en arrière | |
| G7 | Changement de piste audio en cours de film | |
| G8 | Pause de 2 minutes, puis reprise | |
| G9 | Enchaînement de deux épisodes | |
