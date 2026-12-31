# Installer sans Mac

Un compte Apple gratuit suffit. Beaucoup d'outils ignorent l'app Watch : iloader, SideStore et AltStore officiel ne l'installent pas. Utilisez **WatchBridge** sous Windows, ou **AltStore-Watch** sur l'iPhone.

## Obtenir l'IPA

1. Connecté à GitHub, ouvrez l'onglet *Actions* du dépôt, puis « macOS (à la demande) ».
2. Ouvrez la dernière exécution dont la tâche « IPA pour AltStore-Watch » est verte.
3. En bas de la page, téléchargez l'artefact **CyberWatch-ipa** et décompressez-le. Il est conservé 30 jours.

Le propriétaire du dépôt lance une construction avec *Run workflow*, ou en modifiant `.github/macos-request`. Autre voie : Codemagic, avec `codemagic.yaml`, en modifiant `BUILD_REQUEST`.

## Installer avec WatchBridge (Windows)

[WatchBridge](https://github.com/AdminZachary/WatchBridge) est un logiciel libre qui signe l'app iPhone et l'app Watch avec votre compte, puis transfère la seconde sur la montre. Son code a été relu dans la version 0.1.9 ; l'installation de CYBER WATCH avec lui n'a pas encore été vérifiée.

1. Téléchargez `watchbridge-windows.zip` depuis ses *Releases*, faites **Extraire tout**, puis ouvrez `WatchBridge.exe`. Le fichier n'est pas signé : Windows peut demander *Informations complémentaires* › *Exécuter quand même*.
2. Branchez l'iPhone en USB, montre au poignet et déverrouillée. Touchez **Jumeler la montre**, puis acceptez sur la montre.
3. Connectez votre compte Apple dans WatchBridge, puis **Choisir l'IPA** › `CyberWatch.ipa` › **Signer et installer**.
4. Si le mode développeur de la montre est coupé : **Afficher l'interrupteur du mode développeur** dans WatchBridge, puis, sur la montre, *Réglages* › *Confidentialité et sécurité* › *Mode développeur*. Elle redémarre ; confirmez, puis **Vérifier à nouveau**. L'iPhone a le même réglage.
5. Si WatchBridge dit que le nombre maximal de certificats est atteint, continuer en révoque un : les autres apps installées avec lui ne s'ouvriront plus.

Gardez la même app installée : une mise à jour garde vos plans et vos scans. Recommencez avant 7 jours.

## Installer avec AltStore-Watch

1. Wi-Fi et LocalDevVPN actifs, montre au poignet, déverrouillée, hors chargeur.
2. AltStore-Watch › *My Apps* › **+** › `CyberWatch.ipa`. L'IPA ne contient pas les complications : la première version, qui les embarquait, était refusée par iOS (« intégrité non vérifiée »), cause exacte non établie.
3. Restez dans AltStore jusqu'à la fin. Le transfert vers la montre vient après l'iPhone et peut demander plusieurs essais.
4. Mode développeur actif sur les deux appareils.

## Erreur « InvalidCompanionAppBundleIdentifier »

L'outil d'installation a changé l'identifiant de l'app iPhone sans changer celui que l'app Watch lui associe. C'est le cas d'iloader, d'AltStore officiel et des outils qui ignorent les apps Watch : l'IPA n'est pas en cause. Quatre solutions :

- **WatchBridge**, sous Windows : voir plus haut.
- **AltStore-Watch**, qui corrige les deux et transfère l'app sur la montre.
- **[Sidelight](https://github.com/second-light/sidelight)**, sur un ordinateur (essayé avec la 1.5.0) : `sidelight-cli account login`, puis `sidelight-cli sign -p CyberWatch.ipa --apple-id --register-and-install`. Il corrige les deux identifiants ; l'arrivée de l'app sur la montre n'a pas été vérifiée.
- **Sans la montre** : `zip -d CyberWatch.ipa "Payload/CyberWatch.app/Watch/*"` retire la partie en cause (pas encore essayé sur un iPhone).

## Fréquence cardiaque

`CyberWatch-coeur.ipa` est la même app, mais demande l'accès à Santé pour la montre. Si AltStore refuse de l'installer, votre compte n'a pas obtenu cette autorisation : installez `CyberWatch.ipa`, seul l'outil « Cœur » sera indisponible.

## Limites du compte gratuit

- 3 apps actives au maximum sur l'iPhone, AltStore et SideStore compris.
- 10 identifiants d'app par semaine ; CYBER WATCH en utilise 2 (iPhone et montre).
- Renouvellement tous les 7 jours, depuis AltStore, montre déverrouillée.

## AltStore ne se connecte plus à Apple (erreurs -20970 et -29004)

Depuis le 25 décembre 2026, Apple refuse la connexion des versions d'AltStore qui ne donnent pas leur nom (-20970, présenté à tort comme une erreur de mot de passe) et la plupart des nouvelles identités d'appareil sans numéro de série (-29004). `Scripts/altstore-watch` construit un AltStore-Watch corrigé : *Actions* › « macOS (à la demande) » › *Run workflow* › `altstore`, artefact **AltStore-Watch-ipa**.

En attendant de l'installer : ne changez pas de mot de passe, ne vous déconnectez pas d'AltStore, ne supprimez aucune app, et n'acceptez pas la mise à jour officielle d'AltStore, qui n'installe pas les apps Watch.

AltStore ne peut pas se mettre à jour sans connexion : il faut un ordinateur et un câble USB.

1. Exportez le certificat depuis les réglages d'AltStore. Rien n'est révoqué, et les apps installées continuent de marcher.
2. Signez l'IPA avec ce certificat et les profils déjà présents sur l'iPhone, par exemple avec `sidelight-cli sign --p12 … --provision … --register-and-install`. Aucune connexion à Apple n'est nécessaire tant que ces profils n'ont pas expiré.
3. Avant de signer, reprenez dans `Info.plist` les valeurs `ALTAppGroups` et `ALTServerID` de la copie installée, et mettez l'UDID de l'iPhone dans `ALTDeviceID` : AltStore y retrouve son identité Apple. Changez aussi `CFBundleVersion`, sinon AltStore garde l'ancienne copie en réserve et peut la réinstaller en se renouvelant.
4. Dans AltStore, renouvelez une seule app pour vérifier la connexion, puis les autres. S'il demande d'importer un certificat, n'annulez pas : annuler révoque le certificat actuel.

Vérifié le 28 décembre 2026 sur un iPhone avec un compte gratuit : liste d'apps conservée, connexion rétablie, puis CYBER WATCH installée sur l'iPhone et la montre.
