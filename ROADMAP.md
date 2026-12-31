# Feuille de route

« Testé » signifie qu'un test automatisé a réellement été exécuté.

## État réel

| Élément | Tests exécutés | Reste à valider sur de vrais appareils |
|---|---|---|
| Remesure des murs, marges, vraies mesures | Unitaires, et 30 pièces d'ARKitScenes comparées à un scanner laser | iPhone 17 Pro, contre un mètre |
| Scan et mètre | Écrans et logique sur simulateur, points inventés | LiDAR, images de profondeur pendant RoomPlan |
| Murs penchés, bosses, creux, sol | Unitaires, et 60 scans d'ARKitScenes comparés au laser | iPhone 17 Pro, contre une règle et un niveau |
| Scan 3D libre | Unitaires ; pièces d'ARKitScenes comparées au laser ; écrans sur simulateur avec une pièce inventée | LiDAR, couleurs, chaleur, mémoire |
| Plans, exports | PDF, DXF, OBJ, CSV relus par les tests ; vue 3D contrôlée au pixel | Ouverture dans d'autres logiciels |
| Comparaison, relief, impression 3D, vues à l'échelle | Unitaires, sur des surfaces calculées ; écrans sur simulateur | Vrais scans ; impression d'une pièce |
| Maquette, vidéo, dossier, estimation | Unitaires ; image de la maquette, durée et contenu de la vidéo, texte du dossier contrôlés sur simulateur | Fluidité et durée de création sur iPhone |
| Télémètre laser | Lecture des octets | Un vrai télémètre |
| Carte et trajets | Unitaires, parcours sur simulateur | GPS, écran éteint |
| Montre | Chaque écran ouvert sur simulateur ; boutons touchés ; état du scan reçu d'un iPhone simulé | Capteurs, vibrations, liaison réelle |
| Radar Bluetooth | Suivi, filtrage, durée de vie du scanner | Réception |
| Mise à jour | Anciennes versions mises à jour sur simulateur | iPhone réel |

## Étapes

1. **Précision** : cibles imprimées, portes et fenêtres remesurées. Fait : défauts des murs et du sol, fiche de précision, vraie largeur d'une ouverture.
2. **Scan libre et plan modifiable** : étages et escaliers, reprise d'un scan, recadrage, visite, annotations, métrés, plus de formats. Fait : plan modifiable, équipements, scan 3D en couleurs, nuage de points, zones manquantes en direct, alertes, coupe, mesure sur le scan.
3. **Objets et rendu réaliste** : objet à partir de photos, rendu par gaussiennes, petit objet. Fait : fichier pour l'impression 3D.
4. **Dehors** : import de photos de drone. Fait : vues à l'échelle, volumes, pentes, courbes de niveau, surface d'un terrain.
5. **À part** : retrouver les tuyaux derrière un mur refermé, vitres repérées seules, scan à deux iPhone, plan utilisable sans la vue. Fait : comparer deux scans, montre qui guide le scan, consignes à voix haute.
