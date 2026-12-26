# Architecture

## Vue d'ensemble

Monolithe modulaire en Swift 6 (concurrence stricte) : un paquet Swift unique à la racine, une cible par module, et un projet Xcode mince sous `Apps/`.

```
Package.swift                 Moteurs (testables sous macOS et Linux)
Packages/
  CyberCore                   Types communs, périmètre autorisé, opérations, HTTP, limitation de débit
  CyberDesign                 Thème et composants SwiftUI partagés iPhone / Watch
  CryptoSecurity              Trousseau, biométrie, coffre de preuves, journal chaîné
  NetworkScanner  WiFiAnalyzer  BluetoothAnalyzer  OSINT
  VulnerabilityMonitor  SSHManager  PentestManager  SecurityEngine
  ServiceAudit                Audit de la configuration des services (TLS, SSH, SMB, HTTP…)
  AppAudit                    Analyse statique d'une app .ipa
  CaptureAnalyzer             Captures Wi-Fi et fichiers du Flipper, hors ligne
  SensorKit                   Calculs des outils capteurs de la montre
  Atlas                       Points, trajets GPX, guidage et lieux à découvrir de la carte
  WatchBridge                 Protocole typé et enveloppe WatchConnectivity
  Lab/                        Section Labo, facultative : client d'un serveur CYBER WATCH X
    LabCore                   Types du contrat de l'API, textes, messages montre-iPhone
    LabClient                 Serveur reconnu à l'empreinte de son autorité, réponses gardées, fichiers en attente
    LabEngine                 Session, espace de travail, décisions, trousseau
    LabLink                   État du labo au poignet, relevé Bluetooth en preuve
    LabScreens                Écrans iPhone
  Database                    Schéma SwiftData et Repository
  CResolver                   Accès C à la liste des serveurs DNS du système
Apps/
  CyberWatch.xcodeproj
  CyberWatch-iOS  CyberWatch-watchOS  CyberWatch-Widgets  Shared
  CyberWatch-AppTests  CyberWatch-UITests
  Config/                     Info.plist et entitlements
Tests/UnitTests  IntegrationTests  SecurityTests  LabTests
```

## Règles

- Les moteurs ne connaissent ni SwiftUI ni la base. `Database` dépend d'eux pour enregistrer leurs résultats, jamais l'inverse.
- Les effets externes passent par des protocoles (`HTTPClient`, `PortProbing`, `NameResolving`, `ServiceBrowsing`, `TLSInspecting`, `RemoteExecuting`, `SecretStore`) injectés par initialiseur. `AppModel` est la racine de composition.
- MVVM : un modèle `@Observable` par module (`NetworkModel`, `ServersModel`…). Les vues lisent la base par `@Query` ; les écritures passent par `Repository`.
- Toute action longue passe par `OperationCenter`, qui fournit états, annulation, arrêt d'urgence, anti-doublon et journalisation.
- Toute connexion active vers une cible passe par `ScopePolicy` (voir SECURITY.md).

## Flux d'une commande Watch

1. La montre crée un `WatchMessage` (UUID, date, module, action) et l'affiche « En attente ».
2. `sendMessageData` réveille l'app iPhone. `CommandLedger` rejette les doublons et les commandes de plus de 120 s ; il est écrit sur disque avant exécution.
3. L'iPhone répond « en attente », puis envoie `running` et l'état final au fil des changements réels du moteur.
4. Montre injoignable : le résultat final part par `transferUserInfo` ; l'état général par `updateApplicationContext`.
5. Sans confirmation, la montre renvoie la commande avec le même UUID à la reconnexion, puis la déclare en échec après 120 s. Une commande confirmée mais muette pendant 5 minutes devient « résultat inconnu ». Ces deux échecs sont des suppositions : un résultat arrivé plus tard les remplace.
6. Si l'app iPhone a redémarré, elle répond d'après le journal ; sans trace, elle annonce « résultat inconnu » et ne relance rien.

## Labo

- La section est à part : elle a son propre magasin de données, son service de trousseau et son registre d'ordres. Rien d'autre dans l'app ne dépend d'elle, sauf la composition (`AppModel.lab`) et les boutons « Garder dans le labo ».
- `Models.swift`, `French.swift` et `cases.json` sont écrits par le dépôt du serveur (`make app`), depuis son contrat OpenAPI. Une valeur inconnue devient `unknown` : l'iPhone est mis à jour après le serveur.
- Les messages du labo passent par la liaison existante (`MessagePayload.lab`) et sont traités avant `CommandLedger`, car `WristLedger` a ses propres règles : un ordre a un numéro, n'est exécuté qu'une fois et expire après une minute.
- La montre ne parle jamais au serveur et ne peut que ralentir : refuser, annuler, mettre en pause, arrêter.
- `demo-lab.json` contient les réponses d'un vrai serveur sur un labo inventé. `LabTests` vérifie qu'elles sont toutes comprises, et les tests d'interface ouvrent chaque écran avec elles.

## États d'un résultat

Un résultat est **vérifié**, **partiel** ou **non vérifiable**, et l'écran le dit. Un résultat partiel n'est jamais présenté comme bon.

| Cas | Conduite |
|---|---|
| Analyse sans aucune réponse, machine éteinte | Échec, rien n'est enregistré |
| Réponse manquante pendant l'audit d'un service | « Contrôle incomplet » ; un constat précédent n'est pas déclaré corrigé |
| Fichier du Flipper reçu en partie, capture coupée | Refusé, ou analysé avec la mention « partielle » |
| Commande de la montre sans nouvelles | « Résultat inconnu », remplacé par le vrai résultat s'il arrive |

## Correspondance avec les modules de la mission

Les noms d'origine sont gardés : renommer toucherait tout le projet sans rien apporter.

| Module demandé | Module du dépôt | Manque encore |
|---|---|---|
| CyberCore | `CyberCore` | Bus d'événements commun |
| NetworkIntelligence | `NetworkScanner`, `WiFiAnalyzer`, `ServiceAudit` | Référence du réseau habituel |
| BluetoothIntelligence | `BluetoothAnalyzer` | Historique, comparaison |
| VulnerabilityIntelligence | `VulnerabilityMonitor` | SBOM, suivi des correctifs |
| OSINT | `OSINT` | – |
| FlipperAnalyzer | `CaptureAnalyzer`, partie de `BluetoothAnalyzer` | Historique |
| IPAAnalyzer | `AppAudit` | Secrets embarqués, détail des frameworks |
| SensorEngine | `SensorKit` | Session terrain |
| RiskCorrelationEngine | `SecurityEngine` | Corrélation, historique du score |
| NotificationEngine | Dans l'app (`Notifier`) | Module testable à part |
| ReportEngine | `PentestManager` | Rapports réseau et terrain |
| PluginManager | – | À créer, sans chargement de code |
| WatchBridge | `WatchBridge` | Synchronisation des sessions |
| SecurityDashboard | Écran « Centre » | Courbes, corrélation |

## Décisions

| Sujet | Choix | Raison |
|---|---|---|
| Dépôt | Un seul `Package.swift` | Douze paquets séparés n'apporteraient que de la configuration ; les cibles isolent déjà les modules |
| Dépendances | `swift-nio`, `swift-nio-ssh`, `swift-crypto` | Les trois seules dépendances directes, toutes maintenues par Apple. iOS n'a pas d'API SSH |
| Radar Watch | Exécuté sur la montre | CoreBluetooth y est disponible, contrairement aux sockets TCP bas niveau |
| Scan réseau | Exécuté sur l'iPhone | watchOS réserve les connexions bas niveau de Network.framework à quelques usages (audio, VoIP) |
| Cibles | iOS 18 / watchOS 11 minimum | Couvre l'Ultra 2 et l'iPhone 17 Pro Max ; compilé avec le SDK 26 |
| DNS | DNS sur HTTPS, format JSON | Donne accès à tous les types d'enregistrements, absents des API iOS de haut niveau |
| `Resources/` racine | Absent | SwiftPM exige que les ressources soient dans leur cible : la checklist est dans `Packages/PentestManager/Resources` |
