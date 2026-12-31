# Architecture

Un paquet Swift 6 unique (concurrence stricte), une cible par module, et un projet Xcode mince sous `Apps/`. Aucune dépendance externe.

```
Packages/
  Survey             Plans et mesures : géométrie, remesure des murs, marges, archive, exports
  Atlas              Points, trajets GPX, guidage, lieux à découvrir, photos aériennes
  SensorKit          Calculs des capteurs de la montre
  Cymatics           Figures de vibration et accords des roses
  BluetoothAnalyzer  Écoute, identification et suivi des appareils BLE
  WatchBridge        Protocole typé et enveloppe WatchConnectivity
  Database           Réglages et historique Bluetooth (SwiftData)
  CyberCore          Erreurs et HTTP
  CyberDesign        Thème et composants SwiftUI partagés
Apps/                CyberWatch-iOS, CyberWatch-watchOS, CyberWatch-Widgets, Shared, tests
Tests/               UnitTests, IntegrationTests
```

## Règles

- Les moteurs ne connaissent ni SwiftUI ni la base. Ils se testent sous Linux.
- Un modèle `@Observable` par écran, assemblés dans `AppModel`. Un onglet : `AppModel.Page`.
- La caméra et RoomPlan vivent dans l'app iPhone (`ScanModel`, `FreeScanModel`, `MeterModel`) ; tout calcul va dans `Survey`.

## Du scan au plan

1. RoomPlan donne les murs. Pendant ce temps, `Recorder` garde environ 5 images de profondeur par seconde.
2. `Refiner` résout ensemble la position de chaque mur et la dérive du trajet, par moindres carrés robustes.
3. `FloorPlan` garde le relevé d'origine et recalcule tout depuis lui à chaque vraie mesure (`adjust`).
4. `Refiner.reliefs` compare chaque mur et le sol à un plan parfait, par carreaux de 10 cm.
5. `Bias.learned` déduit l'erreur d'échelle de l'iPhone des plans déjà vérifiés.

Sans remesure possible, le plan d'Apple est gardé et ses marges sont plus larges.

## Du scan libre à la surface

1. Toutes les 100 ms au mieux, `FreeScanModel` copie la profondeur et la photo réduite d'une image, si ARKit est sûr de sa position.
2. `Volume` ajoute l'image à des petits cubes de 5 mm, 1 ou 2 cm qui retiennent leur distance à la surface. Seuls les blocs proches d'une surface existent.
3. `Volume.updates` ne redessine que les régions changées. `RoomSpotter` fait tourner RoomPlan sur la même caméra, et `LiveRoom` en tire la maquette en direct et les carreaux jamais vus. `Volume.skin` donne la surface finale, que `Skin.finished` débarrasse de ses miettes et de son grain, `Skin` l'écrit en PLY, GLB, OBJ, STL, XYZ et LAS.
4. `PhotoPicker` garde une photo à chaque nouvel angle, quand l'image est nette. À la fin, `Painter.align` recale les photos entre elles sur la surface, puis `Painter.paint` les pose sur la surface allégée par `Skin.lightened`, en une à quatre grandes images.

Une copie retouchée garde la surface d'avant (`decor.ply`) : elle seule dit quel objet cachait quel mur sur chaque photo.

Après une interruption, ARKit doit retrouver sa position avant que le scan continue. La dérive du trajet n'y est pas encore corrigée après coup, contrairement au plan.

## Montre

- L'iPhone publie un `PhoneSnapshot` (points, plans, destination) à chaque changement ; le système ne garde que le dernier.
- Pendant un scan, l'iPhone envoie son état et la montre le redemande toutes les deux secondes. Un geste n'est jamais mis en file : après 8 secondes, il est refusé.
- Les deux apps vérifient la version du protocole. Une différence s'affiche en clair.
- Les sorties GPS partent en fichier vers l'iPhone, qui ne garde un trajet qu'une fois.

## Données

| Quoi | Où |
|---|---|
| Plans, mesures, relevés bruts, modèles d'Apple | `Application Support/Plans` |
| Scans 3D libres : fiche, surface PLY, aperçu, photos et habillage | `Application Support/Plans/Scans` |
| Points et trajets | `Application Support/Atlas/atlas.json` |
| Réglages, historique Bluetooth | `Application Support/Carnet.store` (SwiftData, `SchemaV2`) |
| Sorties de la montre | `Application Support/Sorties`, sur la montre |

- Un plan est écrit sur le disque avant d'être affiché. Un fichier illisible n'est jamais remplacé.
- `SchemaV2` n'accepte que des ajouts optionnels ou avec valeur par défaut, que SwiftData migre seul. Une base illisible affiche une erreur ; elle n'est jamais effacée.
- Jusqu'à la version 2137, la base s'appelait `CyberWatch.store` et contenait aussi le réseau, les serveurs et le pentest. La mise à jour travaille sur une copie. L'original reste intact jusqu'à ce que l'utilisateur l'efface dans Réglages. `Scripts/upgrade-test.sh` le vérifie.

## Décisions

| Sujet | Choix | Raison |
|---|---|---|
| Radar de la montre | Exécuté sur la montre | CoreBluetooth y est disponible |
| Photos aériennes | IGN et EOX, sur la montre | MapKit y ignore la vue satellite |
| Complications | Absentes de l'IPA | iOS refusait l'IPA qui les contenait avec un compte gratuit |
