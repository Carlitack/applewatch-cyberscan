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
  WatchBridge                 Protocole typé et enveloppe WatchConnectivity
  Database                    Schéma SwiftData et Repository
  CResolver                   Accès C à la liste des serveurs DNS du système
Apps/
  CyberWatch.xcodeproj
  CyberWatch-iOS  CyberWatch-watchOS  CyberWatch-Widgets  Shared
  CyberWatch-AppTests  CyberWatch-UITests
  Config/                     Info.plist et entitlements
Tests/UnitTests  IntegrationTests  SecurityTests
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
5. Sans confirmation, la montre renvoie la commande avec le même UUID à la reconnexion, puis la déclare en échec après 120 s. Une commande confirmée mais muette pendant 5 minutes devient « résultat inconnu ».

## Décisions

| Sujet | Choix | Raison |
|---|---|---|
| Dépôt | Un seul `Package.swift` | Douze paquets séparés n'apporteraient que de la configuration ; les cibles isolent déjà les modules |
| SSH | `apple/swift-nio-ssh` | iOS n'a pas d'API SSH ; c'est la seule dépendance externe directe, maintenue par Apple |
| Radar Watch | Exécuté sur la montre | CoreBluetooth y est disponible, contrairement aux sockets TCP bas niveau |
| Scan réseau | Exécuté sur l'iPhone | watchOS réserve les connexions bas niveau de Network.framework à quelques usages (audio, VoIP) |
| Cibles | iOS 18 / watchOS 11 minimum | Couvre l'Ultra 2 et l'iPhone 17 Pro Max ; compilé avec le SDK 26 |
| DNS | DNS sur HTTPS, format JSON | Donne accès à tous les types d'enregistrements, absents des API iOS de haut niveau |
| `Resources/` racine | Absent | SwiftPM exige que les ressources soient dans leur cible : la checklist est dans `Packages/PentestManager/Resources` |
