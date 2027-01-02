<div align="center">

<img src="docs/images/icone.png" width="128" alt="Icône de CYBER WATCH">

# CYBER WATCH

**Scanner un lieu, le mesurer, le retrouver.**<br>
Une app native iPhone + Apple Watch : plans 3D au LiDAR avec leur marge d'erreur, carte et sorties GPS, capteurs au poignet.

[![Moteurs (Linux)](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![iOS 18+](https://img.shields.io/badge/iOS-18%2B-000000?logo=apple)
![watchOS 11+](https://img.shields.io/badge/watchOS-11%2B-000000?logo=apple)
[![Licence : consultation](https://img.shields.io/badge/licence-consultation%20seule-orange)](LICENSE)

[Fonctions](#fonctions) · [Compatibilité](#compatibilité) · [Installation](#installation) · [Vie privée](#vie-privée) · [Limites](#limites) · [Développement](#développement)

<img src="docs/images/iphone-projets.png" width="200" alt="iPhone : liste des projets"> <img src="docs/images/iphone-plan.png" width="200" alt="iPhone : plan coté"> <img src="docs/images/iphone-volume.png" width="200" alt="iPhone : vue 3D"> <img src="docs/images/iphone-scanner.png" width="200" alt="iPhone : choix du scan">

<img src="docs/images/montre-plan3d.png" width="150" alt="Montre : télécommande du scan"> <img src="docs/images/montre-sortie.png" width="150" alt="Montre : sortie GPS"> <img src="docs/images/montre-cymatique.png" width="150" alt="Montre : figure de cymatique"> <img src="docs/images/montre-radar.png" width="150" alt="Montre : radar Bluetooth">

<sub>Captures prises sur simulateurs, avec un bâtiment et des points inventés.</sub>

</div>

## Fonctions

### Sur l'iPhone

| Onglet | Ce que vous obtenez |
|---|---|
| **Accueil** | Vos plans, vos scans 3D, vos objets et vos mesures, chacun dans sa liste. Visite d'un scan en photos à 360°. Plan coté et modifiable, maquette meublée à parcourir et à mesurer, fiche par pièce, vraies mesures, métré, estimation à vos prix, dossier PDF à votre nom, vidéo sans marque, PDF à l'échelle, SVG, DXF, IFC, OBJ, CSV, USDZ, et sur la carte en GeoJSON et KML si vous notez l'endroit |
| **Scanner** | Un bâtiment pièce par pièce et étage par étage ; un scan 3D libre d'une pièce ou d'un objet, habillé de vraies photos ; une mesure seule : longueur, hauteur, surface, volume, angle, diamètre. Un scan se compare à un autre, se dessine à l'échelle, donne le volume d'un tas et se prépare pour l'impression 3D |
| **Carte** | Plan ou satellite, vos points et trajets, lieux à découvrir, itinéraires et guidage vocal, envoi d'une destination à la montre |
| **Outils** | Niveau avec horizon sur l'image, détecteur de métal avec repères sur le mur, sonomètre avec graves et aigus, vibrations et leur fréquence, baromètre entre deux étages, boussole avec visée à la caméra ; mesures gardées, partagées en image ou en tableau. Radar Bluetooth avec guide « chaud / froid », réglages, diagnostic |

**La précision d'abord** : après le scan, l'app remesure chaque mur sur des milliers de points du LiDAR, corrige la dérive du trajet et donne à chaque longueur sa propre marge. Une vraie mesure au mètre ajuste tout le plan, ou tout le scan 3D. Les murs penchés, les bosses et les creux d'au moins 1 cm sont signalés et dessinés. Chiffres et méthode : [docs/PLAN3D.md](docs/PLAN3D.md).

### Sur l'Apple Watch

- **Plan 3D** : ouvre et pilote le scan de l'iPhone, un rythme de vibration par consigne, flèche vers le mur qui manque, note dictée posée au bon endroit.
- **Carte et sorties GPS** : marche, course, vélo ; surface du terrain dont on fait le tour ; tracé sur plan ou photo aérienne, guidage, retour au départ, écran éteint.
- **Cymatique** : figures de vibration et accords de six roses de cathédrales, avec le son.
- **Radar Bluetooth** et balayage d'une pièce, sans l'iPhone.
- **Outils** : niveau, magnétomètre, boussole, baromètre, sonomètre, podomètre, chronomètre, lampe, fréquence cardiaque, retour au point.

## Compatibilité

| | Minimum | Conçu pour |
|---|---|---|
| **iPhone** | iOS 18 | iPhone 17 Pro Max |
| **Scan et mètre** | iPhone avec LiDAR (modèles Pro) | |
| **Apple Watch** | watchOS 11 | Apple Watch Ultra 2 |
| **Fiche rédigée par Apple Intelligence** | iOS 26 et iPhone compatible | facultatif, exécuté sur l'appareil |

L'app iPhone fonctionne sans montre. L'interface est en français. L'iPad n'est pas pris en charge.

## Installation

**Avec un Mac** : clonez le dépôt, ouvrez `Apps/CyberWatch.xcodeproj` (Xcode 26), choisissez votre équipe pour les trois cibles, activez le mode développeur sur l'iPhone et la montre, puis exécutez le schéma **CyberWatch**. Si l'identifiant `com.carlitack.cyberwatch` est refusé, remplacez-le dans le projet, `Apps/Config/` et `Apps/Shared/ComplicationStore.swift`.

**Sans Mac** : GitHub construit une IPA non signée, qu'AltStore-Watch signe avec un compte Apple gratuit. Guide : [docs/ALTSTORE.md](docs/ALTSTORE.md).

> [!TIP]
> Mettez toujours à jour **par-dessus** l'app installée. La supprimer efface vos plans. Réglages › Sauvegarder toute la bibliothèque les garde dans un fichier.

## Vie privée

- Aucun compte, aucun serveur : plans, mesures, points et trajets restent sur l'iPhone et la montre, sauf si vous les partagez.
- Un plan ne garde aucune photo. Un scan 3D libre garde les siennes sur l'iPhone, sauf si vous désactivez « Garder les photos ».
- Seule la carte utilise Internet : Plans d'Apple ; Wikipédia et les photos aériennes (IGN, EOX) après votre accord.
- Envoi automatique des scans 3D vers votre propre dépôt GitHub privé : éteint tant que vous ne le réglez pas.
- Face ID peut verrouiller l'app.

Détails : [SECURITY.md](SECURITY.md).

## Limites

- Ce plan ne remplace ni un relevé de géomètre, ni un mètre laser pour commander une cuisine ou des fenêtres.
- Le détecteur de métal ne sent ni le cuivre ni les câbles électriques ; le sonomètre est indicatif.
- Vitres, miroirs et surfaces noires brillantes trompent le LiDAR, qui porte à 5 m environ.
- iOS ne donne pas l'adresse Bluetooth réelle d'un appareil, et le radar ne mesure pas sa direction.
- Les essais automatiques se font sur simulateurs, sans LiDAR ni Bluetooth. Ce qui reste à vérifier sur de vrais appareils : [ROADMAP.md](ROADMAP.md).

## Développement

```bash
swift test                       # moteurs, macOS ou Linux
CW_LIVE=1 swift test             # ajoute une vraie requête à Wikipédia
Scripts/watch-smoke.sh radar     # ouvre un écran de la montre, détecte plantage et gel (Mac)
Scripts/upgrade-test.sh <commit> # installe une ancienne version, puis met à jour (Mac)
Scripts/async-frames.py <app>    # refuse une app dont une fonction asynchrone écrit hors de sa place
```

Aucune dépendance externe. Modules et décisions : [ARCHITECTURE.md](ARCHITECTURE.md). Détail des fonctions : [SPECIFICATIONS.md](SPECIFICATIONS.md).

> [!NOTE]
> Jusqu'à la version 2137, l'app analysait aussi le réseau, les serveurs, les apps et les captures du Flipper Zero. Ces outils ont été retirés ; la dernière version complète est le commit [`5290dec`](https://github.com/Carlitack/applewatch-cyberscan/tree/5290dec).

## Licence

Copyright © 2026 Carlitack. **Tous droits réservés** : le code est consultable, sa réutilisation demande un accord écrit. Voir [LICENSE](LICENSE) et [THIRD_PARTY.md](THIRD_PARTY.md). Projet indépendant, non affilié à Apple.
