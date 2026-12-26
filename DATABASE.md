# Base de données

SwiftData, `SchemaV1` (`Packages/Database/SchemaV1.swift`), sans CloudKit. Les 16 modèles demandés existent sous ces noms dans `SchemaV1` ; des alias (`DeviceRecord`…) évitent les collisions avec les frameworks Apple.

| Modèle | Clé unique | Relations |
|---|---|---|
| Network | périmètre + CIDR | → Device, ScanSession (cascade) |
| Device | réseau + IP | → Network |
| ScanSession | UUID | → ScanResult (cascade) |
| ScanResult | UUID | → ScanSession |
| BluetoothDevice | identifiant CoreBluetooth | – |
| Domain | nom | → IPAddress (cascade) |
| Vulnerability | identifiant CVE | – |
| PentestProject | UUID | → PentestFinding (cascade), Scope |
| PentestFinding | UUID | → PentestEvidence (cascade) |
| Server | UUID | → ServerMetric (cascade) |
| CommandHistory | UUID d'opération | chaîné par empreinte |
| SecurityAlert | UUID | dédoublonné par `key` tant que non acquitté |
| ApplicationSettings | « default » | – |
| Scope, Software, LatencySample | UUID | ajouts nécessaires : liste blanche, logiciels déclarés, latence |

- **Détails** : les rapports complets sont stockés en JSON (`Codable`) à côté de colonnes interrogeables.
- **Champs optionnels ajoutés après la première version** : `Server.lastFailure` et `lastFailureAt` (dernier contrôle raté), `Software.lastFullCheckAt` (dernière relecture complète de NVD), `ApplicationSettings.auditPurgedThrough` (dernière ligne du journal purgée volontairement).
- **Journal** : chaque entrée est chaînée à la précédente. Le compteur `auditSequence` révèle aussi l'effacement des dernières lignes.
- **Suppressions liées** : supprimer une cible efface ses réseaux, appareils, analyses et audits ; supprimer un logiciel efface les CVE qui ne tenaient qu'à lui.
- **Écritures** : via `Repository`, sur le MainActor.
- **Rétention** : 90 jours par défaut (7 à 365), appliquée au lancement. Projets, favoris et appareils sont conservés.
- **Migration** : seuls des ajouts optionnels ou avec valeur par défaut sont permis dans `SchemaV1` ; SwiftData les migre automatiquement. Tout autre changement exige un `SchemaV2` et un plan contenant toutes les versions déjà installées. `Scripts/upgrade-test.sh` installe une ancienne version, puis la nouvelle par-dessus, et vérifie que les données restent. Une base illisible affiche une erreur ; elle n'est jamais effacée.
- **Limite** : sans adresse MAC, un appareil qui change d'IP apparaît comme nouveau.
