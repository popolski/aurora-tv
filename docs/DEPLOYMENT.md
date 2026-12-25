# Compilation, signature et installation via atvloadly

## Chaîne complète

```
push GitHub ──► Actions (runner « xcode-27 », macOS ARM64, Xcode 27.1, SDK tvOS 27.0)
                 ├─ swift test (LanterneCore)
                 ├─ xcodegen → xcodebuild (Release, generic/platform=tvOS, arm64, non signé)
                 ├─ scripts/package-ipa.sh  → Aurora-AppleTV-<version>-<build>-unsigned.ipa
                 ├─ scripts/verify-ipa.sh   → contrôle arm64/tvOS de chaque binaire, plist, ressources
                 ├─ (option) scripts/sign-ipa.sh si secrets de signature présents
                 └─ artefacts : IPA + SHA256SUMS, journaux, dSYM
                 └─ tests d'interface sur simulateur tvOS (indicatifs)
Téléchargement de l'IPA ──► atvloadly (NAS) ──► signature Apple ID ──► Apple TV « Chambre »
```

Aucun Mac n'est nécessaire. Le projet Xcode n'est pas versionné : il est généré par XcodeGen à
partir de `project.yml`.

## Pourquoi une IPA non signée

atvloadly (v0.8.2, moteur PlumeImpactor) **signe lui-même** l'IPA avec l'Apple ID configuré, crée
le profil pour l'Apple TV appairée et **rafraîchit automatiquement** l'application. La CI n'a donc
besoin d'**aucun** certificat ni mot de passe : rien de sensible dans le dépôt ni dans les
secrets GitHub.

Les binaires embarqués (FFmpeg et dépendances d'AetherEngine) sont des frameworks dynamiques ;
atvloadly les re-signe avec l'application.

## Installation (première fois)

1. GitHub › Actions › dernière exécution verte de « Build » › artefact
   `Aurora-<version>-<build>` → télécharger et dézipper : on obtient
   `Aurora-AppleTV-…-unsigned.ipa` (vérifier l'empreinte avec `SHA256SUMS.txt`).
2. Interface web d'atvloadly › Apple TV « Chambre » › sélectionner l'IPA › **Install**.
3. Lancer Lanterne sur l'Apple TV. Premier test conseillé : Réglages › Diagnostics › Tester le
   lecteur.

Plus simple : chaque build réussi de `main` publie une **Release GitHub** `build-<n>` contenant
l'IPA (dépôt public). Dans atvloadly, utiliser l'URL directe de l'IPA
(`https://github.com/popolski/aurora-tv/releases/download/build-<n>/Aurora-AppleTV-<version>-<n>-unsigned.ipa`)
ou suivre les Releases du dépôt. Les pushes de tags `v*` publient aussi une Release.

## Builds par Codemagic (depuis le 14/11/2026)

GitHub Actions ne peut plus lancer de build (compte GitHub bloqué pour facturation). Les builds
passent par **Codemagic** (`codemagic.yaml`) : Mac mini M2, Xcode 27.1, offre gratuite de
**500 minutes macOS par mois** (au-delà : facturation à la minute si elle est activée). Un build
fait les tests Python et Swift, les deux IPA vérifiées, et publie la Release `build-NNN` sur
GitHub (numéro Codemagic + 100), suivie par atvloadly comme avant. Les tests d'interface et
les aperçus iPad (les plus longs) ne tournent plus à chaque build.

Mise en place, une fois :

1. **Jeton GitHub** : github.com › Settings › Developer settings › *Fine-grained personal access
   tokens* › *Generate new token* ; dépôt **popolski/aurora-tv** uniquement ; permission
   **Contents : Read and write** ; durée au choix. Ne le copier nulle part ailleurs.
2. **Codemagic** (codemagic.io, connexion avec GitHub) : *Add application* › GitHub ›
   `popolski/aurora-tv` › type *Other* ; le fichier `codemagic.yaml` est détecté.
3. Dans l'application Codemagic › *Environment variables* : variable `GITHUB_TOKEN`, valeur =
   le jeton, **Secret** coché, groupe **`github`**.
4. *Webhooks* : créer le webhook (bouton dans la barre latérale) pour que chaque envoi sur
   `main` lance un build ; sinon, *Start new build* à la main.

**Captures d'écran.** Un second travail, « captures », compile l'app pour le simulateur Apple TV en
mode démonstration, la photographie écran par écran et remplace les images de la release
`screenshots` ; `journal.txt` y donne les erreurs de compilation et le résultat. Il ne produit pas
d'IPA. `releve.txt` dit, pour chaque écran, quel élément a le focus et s'il est entièrement visible.
Le lecteur n'y est pas testé : ce simulateur n'a pas de décodeur vidéo matériel et l'app s'y fige,
même avec le lecteur d'Apple. Le travail se lance en poussant la branche `captures` (jamais par `main`), avec un message de commit
sans `[skip ci]` :

```bash
git push --force-with-lease origin HEAD:captures
```

**Jeton expiré.** Le build s'arrête dès la première étape (« Jeton GitHub ») au lieu de compiler
pour rien. Créer un nouveau jeton (étape 1), remplacer la valeur de `GITHUB_TOKEN` (étape 3),
puis *Start new build* sur `main`.

## Mises à jour suivies par atvloadly

Chaque build de `main` publie une Release `build-NN` (non « prerelease ») contenant
`Aurora-AppleTV-<version>-<n>-unsigned.ipa` et `Aurora-iPad-…`. atvloadly (≥ 0.6) suit ces
Releases (`GET /repos/popolski/aurora-tv/releases`, sans brouillons ni « prerelease ») :

- il ne garde que les fichiers `.ipa` et écarte ceux d'une autre plateforme d'après leur nom
  (« iPad » = iOS pour une Apple TV) ; « AppleTV » dans le nom marque l'IPA tvOS ;
- le fichier choisi une fois devient un filtre (le mot « appletv » du nom) appliqué aux builds
  suivants ; un nom qui ne correspondrait plus est signalé, jamais deviné ;
- vérification toutes les 6 h par défaut, installation automatique pendant la fenêtre de
  rafraîchissement (3 h – 6 h), sinon simple notification ; 60 requêtes GitHub par heure sans jeton.

Les Releases « screenshots » et « apercus-ipad » (captures, « prerelease » pour la seconde) ne
contiennent pas d'IPA : atvloadly les ignore. **Ne pas changer le nom des IPA** sans prévenir :
le filtre d'atvloadly cesserait de trouver les builds suivants.

## Mises à jour sans perte de données

Une mise à jour remplace l'application **sans effacer** ses données si et seulement si :

- l'identifiant de bundle final est identique : atvloadly en mode Apple ID **modifie**
  l'identifiant (FAQ du projet) — il faut donc toujours installer avec **le même atvloadly et le
  même Apple ID**, sans « identifiant personnalisé » différent ;
- l'équipe de signature (Team ID de l'Apple ID) est la même : sinon le trousseau (jeton Stremio,
  adresses d'addons) n'est plus accessible et l'app se comporte comme une nouvelle installation.

Ce qui est conservé et où :

| Donnée | Stockage | Survit à une mise à jour | Survit à une réinstallation |
|---|---|---|---|
| Jeton Stremio, adresses d'addons | Trousseau | ✅ (même équipe) | généralement ✅ |
| Réglages, progression récente (150 derniers éléments), modifications non envoyées | `UserDefaults` (persistant, ~500 Ko garantis sur tvOS) | ✅ | ❌ |
| Bibliothèque complète, manifestes, images | `Library/Caches` (purgeable par tvOS) | ✅ sauf purge | ❌ |

Si tvOS purge le cache, la bibliothèque est restaurée depuis la copie de secours puis complétée
par la synchronisation Stremio. Connecté à un compte, la bibliothèque est de toute façon
sauvegardée côté Stremio.

Le numéro de build (`CFBundleVersion`) est le numéro d'exécution GitHub : il croît à chaque
compilation, ce qu'exige tvOS pour une mise à jour.

## Limites des comptes Apple

- **Apple ID gratuit** : application valable 7 jours (atvloadly la rafraîchit automatiquement si
  l'Apple TV est joignable), 3 applications actives au maximum, quelques certificats partagés
  entre tous les outils de sideload. Aucune capacité payante (iCloud, etc.) — Lanterne n'en
  demande aucune.
- **Compte développeur payant** : profil d'un an. Option : fournir un certificat `.p12` et un
  profil tvOS listant l'UDID de l'Apple TV comme secrets GitHub (`SIGN_P12_BASE64`,
  `SIGN_P12_PASSWORD`, `SIGN_PROFILE_BASE64`) : la CI produira aussi une IPA signée, à importer
  dans atvloadly en mode « certificat » (non rafraîchie automatiquement). Ne jamais committer ces
  fichiers. Un profil expiré est refusé par le script.

## Installation bloquée après « AFC upload progress: 100% »

**Avant chaque mise à jour : ouvrir une autre app sur l'Apple TV (par exemple Réglages)**
pour que l'écran d'accueil n'affiche pas le carrousel Top Shelf d'Aurora.

Constaté le 02/11/2026 (builds 27, 28 et 31) : signature correcte, envoi à 100 %, puis plus
aucune ligne, sans message d'erreur ; l'ancienne version reste installée. Les blocages se
produisent quand le carrousel d'Aurora est affiché et actif (son extension est alors
utilisée par le système) ; le build 31 s'est installé en ouvrant une autre app avant.
(Pour le build 28, l'installation était passée après avoir libéré de l'espace : sans doute
une coïncidence, l'Apple TV ayant ensuite plus de 30 Go libres.) Autres causes possibles du
même symptôme : espace insuffisant, appairage cassé par une mise à jour de tvOS (refaire l'appairage), version
d'atvloadly trop ancienne (mettre à jour l'image Docker). Ne pas supprimer Aurora pour
« réessayer » : ses réglages et sa bibliothèque locale seraient perdus.

Remarque atvloadly : il renomme les identifiants à la signature (constaté :
`io.github.popolski.lanterne.938QZD3QMV`, extension `….938QZD3QMV.topshelf`, groupe
d'apps `group.io.github.popolski.lanterne.938QZD3QMV…`). L'app ne suppose donc jamais
ces noms : elle les lit dans les profils embarqués (voir `SharedContainer`).

## Captures d'écran de la documentation

Le workflow `.github/workflows/screenshots.yml` lance l'app sur le simulateur Apple TV en mode
démonstration (`-uitest -demo` : films et séries inventés, images de `docs/demo-assets/`
générées par `scripts/generate-demo-assets.py`), parcourt les écrans
(`App/UITests/ScreenshotTests.swift`) et publie les captures (4K, PNG) sur la release
`screenshots` (préversion, jamais « latest »). Il se déclenche à la main ou quand le test, le
client de démonstration ou les images changent. Les copies réduites (JPEG 1920×1080) utilisées
par le README et le guide sont dans `docs/screenshots/`.

## API d'atvloadly

atvloadly expose une API HTTP (`POST /api/install`, `/healthcheck`, serveur MCP `/mcp`) **sans
authentification**. Une installation automatisée depuis la CI supposerait d'exposer le NAS à
Internet : ce n'est **pas** fait ni recommandé. L'installation reste une action manuelle depuis
le réseau local.

## Journaux en cas d'échec

- Compilation : artefact `build-logs-<n>` (`build.log`, `resolve.log`, dSYM) + résumé des erreurs
  dans la page de l'exécution.
- Tests : artefacts `core-tests-log` et `ui-tests-<n>` (`.xcresult`).
- Sur l'Apple TV : Réglages › Diagnostics › journaux à l'écran, ou envoi vers
  `scripts/log-receiver.py` lancé sur le NAS (voir l'en-tête du script pour Docker).
