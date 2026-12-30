# Plan 3D et mètre

**Outils › Plan 3D**, sur un iPhone Pro (LiDAR). Tout reste sur l'iPhone.

## Scanner un bâtiment

1. Allumez les lumières, ouvrez les portes, touchez **Scanner un bâtiment**.
2. Tenez l'iPhone debout. Faites lentement le tour de la pièce en visant les murs, du sol au plafond.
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

| | Marge affichée | Après correction d'échelle |
|---|---|---|
| Point du mètre | au moins 1 cm et 1 % de la distance | |
| Mur du plan | au moins 3 cm et 2,5 % | au moins 2 cm et 1 % |
| Surface du plan | 5 % | 2 % |

- Les marges du plan sont **prudentes et fixes** : elles viennent d'essais publiés, pas d'une mesure de votre scan. Celles du mètre tiennent compte de la dispersion observée.
- **Correction d'échelle** : mesurez un mur au laser ou au mètre ruban, ouvrez sa pièce, touchez le mur, puis **J'ai mesuré ce mur**. Tout le plan suit. Cela corrige une erreur d'échelle, pas un mur de travers.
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
| USDZ | modèle d'Apple avec le mobilier, visible en réalité augmentée |

La fiche rédigée par Apple Intelligence décrit les pièces ; les chiffres sont ajoutés par l'app. Un texte où le modèle a écrit un nombre est écarté.
