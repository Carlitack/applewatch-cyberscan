<div align="center">

<img src="docs/images/icone.png" width="128" alt="Icône de CYBER WATCH">

# CYBER WATCH

**L'audit de sécurité défensif dans la poche et au poignet.**<br>
Une app native iPhone + Apple Watch pour voir, comprendre et corriger ce qui est exposé sur *vos* réseaux.

[![Moteurs (Linux)](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/ci.yml)
[![macOS et simulateurs](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/macos.yml/badge.svg?branch=main)](https://github.com/Carlitack/applewatch-cyberscan/actions/workflows/macos.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![iOS 18+](https://img.shields.io/badge/iOS-18%2B-000000?logo=apple)
![watchOS 11+](https://img.shields.io/badge/watchOS-11%2B-000000?logo=apple)
[![Licence : consultation](https://img.shields.io/badge/licence-consultation%20seule-orange)](LICENSE)

[Fonctions](#fonctions) · [Compatibilité](#compatibilité) · [Installation](#installation) · [Premiers pas](#premiers-pas) · [Labo](#labo) · [Architecture](#architecture) · [Limites](#limites) · [FAQ](#faq)


<img src="docs/images/iphone-centre.png" width="200" alt="iPhone : centre, score de sécurité et actions"> <img src="docs/images/iphone-reseau.png" width="200" alt="iPhone : radar du réseau et appareils"> <img src="docs/images/iphone-osint.png" width="200" alt="iPhone : enregistrements publics d'example.com"> <img src="docs/images/iphone-outils.png" width="200" alt="iPhone : liste des outils">

<img src="docs/images/montre-radar.png" width="150" alt="Montre : radar Bluetooth"> <img src="docs/images/montre-cve.png" width="150" alt="Montre : CVE exploitées en ce moment"> <img src="docs/images/montre-internet.png" width="150" alt="Montre : état de la connexion"> <img src="docs/images/montre-sweep.png" width="150" alt="Montre : balayage d'une pièce">

<sub>Captures prises sur simulateurs : ni Bluetooth, ni vrai réseau.</sub>

</div>

> [!IMPORTANT]
> CYBER WATCH sert uniquement à examiner des systèmes **que vous possédez ou que vous êtes explicitement autorisé à tester**. Ni exploitation, ni essai de mot de passe, ni émission radio, ni furtivité.

## En bref

- **Le réseau d'un coup d'œil** : quels appareils répondent, ce qu'ils exposent, et ce qu'il faut corriger en premier.
- **Une vraie app de montre** : radar Bluetooth, surveillance de sites, recherche de CVE et capteurs fonctionnent au poignet.
- **Aucun serveur, aucun compte** : résultats, clés et preuves restent sur vos appareils. Seule la section Labo, facultative, parle à un serveur : le vôtre.
- **Pas de poudre aux yeux** : l'app distingue toujours ce qui est *observé*, *déclaré* par l'appareil ou seulement *supposé*.

## Fonctions

### Sur l'iPhone

| | Ce que vous obtenez |
|---|---|
| **Réseau** | Appareils présents, ports TCP ouverts, annonces Bonjour, radar coloré selon les services exposés, comparaison entre deux analyses, export JSON et CSV |
| **Audit de services** | TLS, certificats, SSH, SMB, RDP, VNC, HTTP, accès anonymes… avec gravité, preuve et correction conseillée |
| **Carte** | Plan ou satellite, vos points et trajets, lieux à découvrir, itinéraires et guidage vocal, envoi d'une destination à la montre. Sur la montre : plan, ou photos aériennes de l'IGN (France) et de Sentinel-2 (ailleurs, moins détaillées) |
| **Plan 3D** | Scan LiDAR d'un bâtiment, pièce par pièce : plan coté, vue 3D, PDF à l'échelle, DXF, OBJ, CSV et USDZ. Mètre : longueur, hauteur, surface, volume, angle, avec la marge d'erreur. iPhone Pro nécessaire, [guide](docs/PLAN3D.md) |
| **Wi-Fi** | Connexion, passerelle, DNS, latence, gigue et pertes |
| **Radar Bluetooth** | Appareils BLE proches, type et marque probables, balises de localisation supposées, guide « chaud / froid » |
| **OSINT** | DNS, RDAP, certificat et en-têtes d'un domaine ou d'une IP, à partir de sources publiques |
| **Vulnérabilités** | Vos logiciels comparés à NVD, au catalogue CISA KEV et au score EPSS |
| **Serveurs** | État d'un serveur Linux par SSH (CPU, mémoire, disques, services) et commandes prédéfinies |
| **Pentest** | Projets, périmètre, checklist OWASP WSTG, constats CVSS 3.1, preuves chiffrées, rapport PDF ou Markdown |
| **Apps (.ipa)** | Analyse statique : protections du binaire, permissions, transport, bibliothèques ; constats OWASP MASVS |
| **Flipper Zero** | Lecture de *votre* Flipper en Bluetooth, et analyse hors ligne des captures `.pcap`, `.sub`, `.nfc`, `.rfid` |
| **Labo** | Facultatif : votre serveur CYBER WATCH X et ses agents Linux. Machines, constats, opérations à approuver, coffre de preuves, rapports, arrêt d'urgence |

Un **score de sécurité** résume l'ensemble. Un indicateur non mesuré en est exclu, jamais supposé bon.

### Sur l'Apple Watch

| Sécurité | Terrain | Mesures |
|---|---|---|
| Radar et guide chaud / froid | Carte, guidage vers vos points, retour au point (GPS), sorties enregistrées avec tracé sur plan ou photo aérienne | Niveau à bulle |
| Balayage Bluetooth d'une pièce | Boussole | Magnétomètre |
| Suivi de 12 sites : état, certificat | Podomètre | Baromètre et tendance |
| Recherche de CVE, catalogue CISA | Chronomètre, lampe | Sonomètre (approximatif), secousses |
| | | Fréquence cardiaque en direct |
| | | Cymatique : figures de vibration, accords de six roses de cathédrales, avec le son |

La montre lance aussi les analyses de l'iPhone, affiche ses alertes et peut **tout arrêter** d'un geste. Pendant un scan 3D, elle sert de télécommande et vibre si vous allez trop vite.

Reliée à un labo, elle en montre l'état et sait refuser, annuler, mettre une règle en pause ou déclencher l'**arrêt d'urgence**, aussi depuis le bouton Action. Elle n'approuve et ne lance rien.

## Compatibilité

| | Minimum | Conçu pour |
|---|---|---|
| **iPhone** | iOS 18 | iPhone 17 Pro Max |
| **Apple Watch** | watchOS 11 | Apple Watch Ultra 2 |
| **Labo** | un serveur CYBER WATCH X | facultatif, [voir plus bas](#labo) |
| **Synthèses par Apple Intelligence** | iOS 26 et iPhone compatible | facultatif, exécuté sur l'appareil |
| **Compiler l'app** | macOS avec Xcode 26 | |
| **Tester les moteurs** | macOS ou Linux, Swift 6 | |

L'app iPhone fonctionne sans montre. L'iPad n'est pas pris en charge. L'interface est en français.

**Votre compte Apple change ce qui est disponible :**

| | Gratuit | Payant |
|---|:---:|:---:|
| Analyse réseau, radar, audit, capteurs | ✅ | ✅ |
| Nom, borne et type de sécurité du Wi-Fi | ❌ | ✅ |
| Analyse automatique d'un réseau déclaré | ✅ si le réseau a l'IPv6 | ✅ |
| Durée avant renouvellement | 7 jours | 1 an |
| TestFlight | ❌ | ✅ |

Deux réseaux peuvent avoir la même adresse, par exemple `192.168.1.0/24`. Avant toute analyse automatique, l'app reconnaît donc le vôtre à sa borne Wi-Fi, ou à son préfixe IPv6 avec un compte gratuit. Sans l'un ni l'autre, l'analyse se lance d'un bouton.

## Installation

### Avec un Mac

```bash
git clone https://github.com/Carlitack/applewatch-cyberscan.git
cd applewatch-cyberscan
open Apps/CyberWatch.xcodeproj
```

1. Pour les cibles **CyberWatch**, **CyberWatch Watch App** et **CyberWatchWidgets**, choisissez votre équipe dans *Signing & Capabilities*.
2. Avec un compte gratuit, retirez la capacité *Access Wi-Fi Information* de la cible CyberWatch.
3. Activez le mode développeur sur l'iPhone et la montre : *Réglages › Confidentialité et sécurité*.
4. Choisissez le schéma **CyberWatch**, votre iPhone, puis **Exécuter**.

Si l'identifiant `com.carlitack.cyberwatch` est refusé, remplacez-le dans le projet, `Apps/Config/`, `Apps/Shared/ComplicationStore.swift` et `AppModel.refreshTaskID`.

### Sans Mac

GitHub construit une IPA non signée, qu'[AltStore-Watch](https://github.com/GambleGuy/AltStore-Watch-WireGuard) signe avec votre compte Apple. Guide complet : **[docs/ALTSTORE.md](docs/ALTSTORE.md)**.

> [!TIP]
> Mettez toujours à jour **par-dessus** l'app installée. La supprimer efface vos données.

## Premiers pas

1. **Réseau** › déclarez que le Wi-Fi actuel est à vous, puis lancez l'analyse. Acceptez l'accès au réseau local.
2. Touchez un appareil orange ou rouge : la fiche explique le risque, la correction et comment s'y connecter normalement.
3. **Outils › Vulnérabilités** › ajoutez vos logiciels pour être averti des failles connues.
4. **Outils › Serveurs** › ajoutez un serveur, copiez la clé publique dans `~/.ssh/authorized_keys`, puis comparez l'empreinte.
5. **Centre** › engrenage › activez Face ID et les notifications.

## Labo

La section **Outils › Labo** relie l'app à un serveur CYBER WATCH X installé chez vous. Son code (serveur, agents Linux et tableau de bord) est dans un dépôt privé séparé : **sans lui, tout le reste de l'app fonctionne normalement**.

1. Dans le tableau de bord, *Réglages* affiche un code QR. Visez-le avec l'appareil photo de l'iPhone.
2. Comparez l'empreinte affichée, puis connectez-vous. L'app refusera tout autre serveur.
3. Le radar Bluetooth et les captures analysées peuvent alors être gardés dans le coffre de preuves du serveur.

Approuver, modifier un périmètre ou révoquer un agent demande Face ID ou votre code. Sans réseau, l'app montre les dernières réponses avec leur date et garde vos fichiers à envoyer ; elle ne garde jamais un ordre pour plus tard.

## Sécurité et vie privée

- **Refus par défaut** : aucune analyse réseau hors des cibles que vous avez déclarées. Le contrôle est dans le moteur, pas seulement dans l'interface.
- **Secrets dans le trousseau** : clés SSH et clés d'API ne sont ni dans la base, ni envoyées à la montre.
- **Actions sensibles confirmées**, avec Face ID sur l'iPhone, et désactivées par défaut depuis la montre.
- **Journal vérifiable** : chaque opération est enregistrée dans une chaîne SHA-256.
- **Services contactés** : résolveur DNS choisi (Cloudflare ou Google), RDAP, NVD, CISA et FIRST pour les recherches ; Plans d'Apple, et Wikipédia après votre accord, pour la carte ; Apple et Cloudflare pour le test de connexion ; et les sites que vous choisissez de vérifier.

Mesures et limites assumées : [SECURITY.md](SECURITY.md).

## Architecture

```mermaid
flowchart LR
    W["Apple Watch<br/>radar, sites, CVE, capteurs"] <-- WatchConnectivity --> A["App iPhone<br/>SwiftUI"]
    A --> O["OperationCenter<br/>états, annulation, journal"]
    O --> P{"ScopePolicy<br/>cible autorisée ?"}
    P -- oui --> M["Moteurs Swift<br/>réseau, audit, SSH"]
    P -- non --> X["Refus journalisé"]
    M --> D[("SwiftData<br/>sur l'appareil")]
```

Les moteurs sont des modules Swift indépendants de l'interface, testables sous Linux. Trois dépendances directes, toutes d'Apple : [swift-nio](https://github.com/apple/swift-nio), [swift-nio-ssh](https://github.com/apple/swift-nio-ssh) et [swift-crypto](https://github.com/apple/swift-crypto).

| Document | Contenu |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Modules, flux, décisions |
| [SPECIFICATIONS.md](SPECIFICATIONS.md) | Détail des fonctions, calcul du score |
| [DATABASE.md](DATABASE.md) | Schéma et migrations |
| [docs/PLAN3D.md](docs/PLAN3D.md) | Scanner, mesurer, précision et limites |
| [ROADMAP.md](ROADMAP.md) | Ce qui est testé, ce qui reste à valider |
| [docs/AUDIT.md](docs/AUDIT.md) | Défauts trouvés, preuve et état de correction |

## Tests

```bash
swift test                       # moteurs, macOS ou Linux
CW_LIVE=1 swift test             # ajoute les vraies sources publiques
Scripts/ssh-integration.sh       # client SSH contre un sshd local jetable
Scripts/audit-integration.sh     # audit de vrais services mal configurés, en local
Scripts/watch-smoke.sh radar     # ouvre un écran de la montre, détecte plantage et gel (Mac)
Scripts/upgrade-test.sh <commit> # installe une ancienne version, puis met à jour (Mac)
Scripts/lab-tls-test.sh          # connexion chiffrée au serveur du labo, avec les vraies règles réseau de l'app (Mac)
```

## Limites

iOS et watchOS interdisent, et CYBER WATCH ne contourne pas :

- la lecture des adresses MAC et la liste des Wi-Fi voisins ;
- le mode moniteur, l'injection et les paquets bruts ;
- les analyses permanentes en arrière-plan.

Un appareil silencieux peut rester invisible, et **une liste vide ne prouve pas l'absence de risque**. Les simulateurs n'ont ni Bluetooth, ni micro, ni LiDAR, ni vrai Wi-Fi : ces fonctions se valident sur de vrais appareils.

## FAQ

<details><summary><b>Un appareil en rouge est-il vulnérable ?</b></summary><br>
Pas forcément. La couleur signale un service sensible joignable, donc un point à vérifier. L'audit de services va plus loin, et une CVE rapprochée par version reste à confirmer.
</details>

<details><summary><b>Peut-il détecter une caméra ou un micro caché ?</b></summary><br>
Il peut signaler un appareil Bluetooth suspect, ou un appareil présent sur votre réseau. Il ne voit pas un micro éteint, filaire, GSM ou connecté à un autre réseau.
</details>

<details><summary><b>Peut-il copier un badge ou rejouer un signal ?</b></summary><br>
Non. L'app lit et évalue des fichiers de capture. Elle n'émet, n'écrit et ne clone rien.
</details>

<details><summary><b>Pourquoi le scan ne tourne-t-il pas sur la montre ?</b></summary><br>
watchOS réserve les connexions réseau bas niveau à quelques usages. La montre commande donc l'iPhone.
</details>

## Licence

Copyright © 2026 Carlitack. **Tous droits réservés** : le code est consultable, sa réutilisation demande un accord écrit. Voir [LICENSE](LICENSE) et [THIRD_PARTY.md](THIRD_PARTY.md).

Projet indépendant, affilié ni à Apple, ni à Flipper Devices.
