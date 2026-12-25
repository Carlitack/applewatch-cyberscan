# CYBER WATCH

Suite de cybersécurité défensive pour iPhone et Apple Watch, en Swift 6 et SwiftUI, destinée aux systèmes que vous possédez ou êtes autorisé à tester.

| Document | Contenu |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Modules, flux, décisions |
| [SPECIFICATIONS.md](SPECIFICATIONS.md) | Fonctions, score, limites d'iOS et watchOS |
| [SECURITY.md](SECURITY.md) | Mesures et limites |
| [DATABASE.md](DATABASE.md) | Schéma et migrations |
| [LICENSE](LICENSE) · [THIRD_PARTY.md](THIRD_PARTY.md) | Consultation seule, tous droits réservés ; composants tiers |
| [ROADMAP.md](ROADMAP.md) | État réel, validation restante |
| [docs/ALTSTORE.md](docs/ALTSTORE.md) | Installation sans Mac, compte gratuit |
| [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md) | Publication |

## Installer sur vos appareils

Sans Mac : [docs/ALTSTORE.md](docs/ALTSTORE.md). Avec Xcode :

Il faut un Mac avec Xcode 26 ou plus récent, et un compte Apple Developer **payant** : la capacité « Access Wi-Fi Information » et TestFlight l'exigent.

1. Clonez le dépôt et ouvrez `Apps/CyberWatch.xcodeproj`.
2. Pour les cibles **CyberWatch**, **CyberWatch Watch App** et **CyberWatchWidgets**, onglet *Signing & Capabilities*, choisissez votre équipe.
3. Si l'identifiant `com.carlitack.cyberwatch` est refusé, remplacez-le partout, y compris dans `Apps/Config/`, `Apps/Shared/ComplicationStore.swift` et `AppModel.refreshTaskID`.
4. Activez le mode développeur sur l'iPhone et la montre (Réglages › Confidentialité et sécurité).
5. Sélectionnez le schéma **CyberWatch**, votre iPhone, puis Exécuter. L'app Watch s'installe par l'app Watch de l'iPhone si elle n'apparaît pas seule.

Avec un compte gratuit, supprimez la capacité Wi-Fi de la cible CyberWatch : seuls le SSID, le BSSID et le type de sécurité disparaissent.

## Premiers pas

1. **Réseau** › *Autoriser un réseau* : votre Wi-Fi est proposé. Lancez l'analyse et acceptez l'accès au réseau local.
2. **Outils › Serveurs** › ajoutez un serveur, copiez la clé publique dans `~/.ssh/authorized_keys`, actualisez, puis comparez l'empreinte.
3. **Outils › Vulnérabilités** › déclarez vos logiciels avec leurs identifiants CPE.
4. **Réglages** › activez le verrouillage et les notifications.

## Compiler et tester en ligne de commande

```bash
swift test                       # moteurs (macOS ou Linux)
CW_LIVE=1 swift test             # ajoute les sources publiques réelles
Scripts/ssh-integration.sh       # client SSH contre un sshd local jetable
xcodebuild test -project Apps/CyberWatch.xcodeproj -scheme CyberWatch \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

À chaque envoi, GitHub teste les moteurs sous Linux. Les tests macOS, simulateurs compris, se lancent en modifiant `.github/macos-request`, car leurs minutes comptent dix fois sur un dépôt privé.
