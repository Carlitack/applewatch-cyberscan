# Détail des fonctions

Plan 3D et mètre : [docs/PLAN3D.md](docs/PLAN3D.md).

## Carte (iPhone)

Carte d'Apple en plan, satellite ou satellite et rues, avec relief, circulation et lieux au choix.

- **Points** : posés d'un toucher, nommés, avec icône, couleur et note ; déplaçables. Export GPX.
- **Recherche** : adresse, ville, ou douze familles de lieux autour de la zone affichée.
- **À découvrir** : lieux remarquables tirés de Wikipédia, les plus cités d'abord.
- **Itinéraires** : à pied, à vélo, en voiture, jusqu'à trois choix, guidage vocal, recalcul après trois relevés hors du trajet.
- **Trajet enregistré** : continue écran éteint ; iOS affiche alors son indicateur de localisation.

Le fond de carte et les itinéraires demandent Internet. Un fichier de points illisible n'est jamais remplacé.

## Carte et sorties (montre)

- Points de l'iPhone, flèche et distance à vol d'oiseau. La flèche exige un nord géographique fiable.
- Marche, course ou vélo : tracé en direct, distance, temps hors pauses, allure ou vitesse, dénivelé, temps par kilomètre avec vibration, fréquence cardiaque en option.
- Itinéraire vers un point ou retour au départ, avec vibration avant chaque manœuvre et recalcul.
- Continue écran éteint grâce au mode localisation. Enregistrée chaque minute, une sortie survit à un arrêt de l'app, puis rejoint les trajets de l'iPhone.

## Radar Bluetooth (iPhone et montre)

- Appareils BLE proches, type et marque probables, balises supposées, guide « chaud / froid ». « Supposé » est toujours écrit quand rien ne le prouve.
- Lecture détaillée (nom, batterie, modèle) après accord, sans rien écrire.
- **Balayage** : écoute guidée d'une pièce, puis liste de ce qui mérite un regard. Il ne voit pas un appareil éteint, filaire ou GSM.

## Capteurs (montre)

- **Niveau** : la bulle monte, comme une vraie ; vibration « au niveau ».
- **Magnétomètre** : µT, écart à une référence glissante, vibration qui s'accélère près d'un métal. Un champ affaibli compte autant qu'un champ renforcé.
- **Baromètre** : altitude relative et tendance, si le dernier relevé a moins de 10 minutes.
- **Cœur** : une séance active le capteur, puis elle est supprimée. S'arrête en quittant l'écran, et au bout de 30 minutes. Demande l'IPA « cœur » avec AltStore.
- **Sonomètre** : approximatif, non calibré.
- **Boussole, retour au point, podomètre, chronomètre, lampe**.

## Cymatique (montre)

Figures calculées à partir des équations de l'eau vibrée, d'une plaque et d'une membrane. Pour six roses de cathédrales, l'app cherche l'accord dont la figure ressemble le plus à la photo et donne le degré de ressemblance. C'est une correspondance calculée, pas une intention des bâtisseurs.

## Impossible sous iOS / watchOS

| Demande | Raison |
|---|---|
| Radar Bluetooth en arrière-plan sans filtre | Interdit par CoreBluetooth |
| Direction d'un appareil Bluetooth | Non mesurable en BLE |
| Scan LiDAR en arrière-plan ou écran éteint | iOS coupe la caméra |
