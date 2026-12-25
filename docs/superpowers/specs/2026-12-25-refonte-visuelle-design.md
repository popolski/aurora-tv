# Refonte visuelle et fiches complètes (build 113)

Validé le 25 décembre 2026 sur maquettes (« vas-y, pars sur cette direction »).

## Intention

Rendre Aurora plus belle sans changer son identité « Aurore » (l'image d'abord), sa navigation, la
télécommande ni ses fonctions. Aujourd'hui : trop de capsules, images ternies par une teinte moyenne,
rangées toutes au même format, Réglages et lecteur dans un autre style.

**Échec si** : le texte devient moins lisible sur une image claire, le focus se voit moins, l'accueil
défile moins bien, ou un réglage change de place.

## Ce qui change

1. **Images** : couleurs d'origine à droite ; fondu sombre progressif à gauche et en bas ; lueur
   d'aurore en bas, tirée de deux couleurs vives de l'image (et non plus de sa moyenne).
2. **Informations** : une ligne « ★ 8,5 · 2024 · Science-fiction · 2 h 46 » à la place des capsules
   (accueil, Films, Séries, Ma liste, tirage, fiche). « Au cinéma » reste signalé en couleur.
3. **Vignettes** : plus de note IMDb dessus. « Nouvel épisode », « Au cinéma », « Playlist » restent.
4. **Focus** : liseré fin (3 pt), agrandissement, halo de la couleur de l'image.
5. **Rangées** : affiches verticales pour les catalogues, les ajouts récents et les recommandations ;
   format large pour « Continuer à regarder », « Cette semaine » et « Ma liste ».
6. **Marges** : 190 → 100 px à gauche ; cartes larges 380 → 400.
7. **Logos** : marges transparentes rognées, plus grands, passés en blanc s'ils sont trop sombres.
8. **Fiche** : texte plus bas pour dégager les visages ; boutons sans contour ; « Bande-annonce »
   en icône, nommée en légende quand elle a le focus. Panneau des épisodes inchangé.
9. **Réglages et lecteur** : police Manrope, panneaux et focus comme le reste.
10. **Fiches complètes** (« Primetime ») : voir ci-dessous.

## Résumé et logo absents : cause

- Un titre de la playlist sans identifiant IMDb trouvé est présenté par le NAS avec les seules
  informations du fournisseur : jamais de logo, et un résumé souvent vide. C'est le cas quand le
  fournisseur ne donne pas l'année (« Primetime » tout court) : la recherche dans le catalogue de
  Stremio est alors sautée, alors que ce catalogue a bien la fiche (tt34206385), son résumé et son logo.
- Quelques fiches de Cinemeta n'ont pas de résumé, et environ 1 % des logos annoncés n'existent pas
  (3 sur 321 mesurés) : le bandeau gardait alors le logo du titre précédent.

**Correction** : le NAS lit l'année dans la fiche détaillée du fournisseur et refait la recherche ;
à défaut, il complète la fiche avec TMDB (résumé, logo, image). Aurora demande au NAS ce qui manque à
une fiche, et affiche le titre en texte quand le logo ne se charge pas.

## Approches envisagées

| Approche | Pour | Contre |
|---|---|---|
| **A. Faire évoluer les composants communs** (choisie) | tous les écrans suivent, peu de code neuf, retour facile | rendu à valider sur la télé |
| B. Nouvel habillage choisi dans les Réglages | comparaison sur place | deux styles à entretenir |
| C. Composants natifs tvOS (`.card`, Liquid Glass) | cohérent avec le système | perd l'identité Aurore, exige tvOS 26 |

## Laissé au choix de la réalisation

Rayons, durées d'animation, opacités ; iPad : suit les mêmes composants, sans travail dédié.

## Livraison

Un seul build (113), après les essais du moteur du build 112. Le service du NAS est à mettre à jour ;
sans cette mise à jour, l'app fonctionne comme avant, sans les compléments TMDB.
