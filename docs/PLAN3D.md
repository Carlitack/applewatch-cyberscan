# Plan 3D et mètre

**Outils › Plan 3D**, sur un iPhone Pro (LiDAR). Tout reste sur l'iPhone.

## Scanner un bâtiment

1. Allumez les lumières, ouvrez les portes, touchez **Scanner un bâtiment**.
2. Tenez l'iPhone debout. Faites lentement **deux tours** de la pièce en visant les murs, du sol au plafond : revoir les mêmes murs permet de corriger la dérive du premier passage.
3. Touchez **Pièce finie**. Sans quitter l'app, marchez jusqu'à la pièce suivante et recommencez.
4. Touchez **Terminer le plan**.

Apple conseille des pièces de 9 × 9 m au plus et moins de 5 minutes de scan par pièce. Le plan est enregistré après chaque pièce : si l'app s'arrête, les pièces finies sont gardées, mais un nouveau scan ne pourra pas s'y ajouter.

## Mesurer

Visez au centre de l'écran, touchez **+**. Le résultat reste blanc tant que le dernier point n'est pas pris, puis devient vert.

| Mesure | Points à viser |
|---|---|
| Longueur | les deux bouts |
| Hauteur | un point bas, un point haut ; seul l'écart vertical compte |
| Surface | chaque coin, dans l'ordre |
| Volume | les coins de la base, puis un point du dessus |
| Angle | un côté, le sommet, l'autre côté |

## Avec la montre

Ouvrez **Plan 3D** au poignet : état du scan, boutons, et vibration si vous allez trop vite ou si l'iPhone perd ses repères. En mode mètre, le double toucher des doigts prend un point. Un geste arrivé avec plus de 8 secondes de retard est refusé.

## Précision

Pendant le scan, l'app garde les points du LiDAR, sans photo. Elle remesure ensuite chaque mur à partir de milliers de points et corrige en même temps la dérive du trajet. Chaque mur, surface et hauteur a sa propre marge, calculée pour ce scan ; elle tient dans environ 9 cas sur 10.

- **Vraie mesure** : mesurez un grand mur au laser ou au mètre ruban, ouvrez sa pièce, touchez le mur, puis **J'ai mesuré ce mur**. La hauteur d'une pièce se corrige de la même façon. Tout le plan s'ajuste, et les scans suivants de cet iPhone partent déjà corrigés. Une mesure qui contredit le reste est signalée.
- **Peu vu** : le LiDAR a trop peu regardé ce mur, il reste là où Apple l'a mis. **Deux surfaces** : un meuble ou un renfoncement est peut-être pris pour le mur, sa marge est plus large.
- Si l'iPhone ne donne pas ses points pendant le scan, le plan d'Apple est gardé tel quel et l'app le dit.
- Point du mètre : au moins 1 cm et 1 % de la distance, selon la dispersion observée.

Essais sur 30 pièces jamais utilisées pour le réglage, scannées avec un iPad Pro et comparées à un scanner laser ([ARKitScenes](https://github.com/apple/ARKitScenes), 158 distances de mur à mur) :

| | Écart médian | 9 cas sur 10 |
|---|---|---|
| Sans vraie mesure | 2,4 cm | 5,3 cm |
| Avec une vraie mesure dans la pièce (104 distances) | 1,0 cm | 3,6 cm |
| Hauteur sous plafond, sans vraie mesure (56 scans) | 1,6 cm | 3,3 cm |

Dans ces essais, les murs de départ sont les vrais murs déplacés au hasard, pas ceux d'un scan RoomPlan. Aucun essai n'a encore été fait avec un iPhone 17 Pro.

- Vitres, miroirs et surfaces noires brillantes trompent le LiDAR. Il porte à 5 m environ.
- Un mur en tirets est incertain ; une pièce « contour incomplet » a une surface approchée.
- Les longueurs vont d'une face intérieure à l'autre. L'épaisseur des murs n'est pas mesurée.
- Ce plan ne remplace pas un relevé de géomètre.

## Fichiers

| Format | Pour |
|---|---|
| PDF | imprimer : 1 niveau par page A4, à l'échelle exacte si l'on imprime à 100 % |
| DXF | logiciels de dessin, unité : le mètre, un calque par famille |
| OBJ | logiciels 3D |
| CSV | tableur |
| CWSCAN | relevé brut du LiDAR, points et murs sans photo, pour refaire le calcul plus tard |
| USDZ | modèle d'Apple avec le mobilier, visible en réalité augmentée |

La fiche rédigée par Apple Intelligence décrit les pièces ; les chiffres sont ajoutés par l'app. Un texte où le modèle a écrit un nombre est écarté.
