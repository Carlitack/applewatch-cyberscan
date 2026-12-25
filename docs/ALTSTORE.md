# Installer sans Mac : GitHub et AltStore-Watch

Un compte Apple gratuit suffit. SideStore n'installe pas l'app Watch : utilisez AltStore-Watch.

## Obtenir l'IPA

1. Connecté à GitHub, ouvrez l'onglet *Actions* du dépôt, puis « macOS (à la demande) ».
2. Ouvrez la dernière exécution dont la tâche « IPA pour AltStore-Watch » est verte.
3. En bas de la page, téléchargez l'artefact **CyberWatch-ipa** et décompressez-le. Il est conservé 30 jours.

Le propriétaire du dépôt lance une construction avec *Run workflow*, ou en modifiant `.github/macos-request`. Autre voie : Codemagic, avec `codemagic.yaml`, en modifiant `BUILD_REQUEST`.

## Installer

1. Wi-Fi et LocalDevVPN actifs, montre au poignet, déverrouillée, hors chargeur.
2. AltStore-Watch › *My Apps* › **+** › `CyberWatch.ipa`. L'IPA ne contient pas les complications : la première version, qui les embarquait, était refusée par iOS (« intégrité non vérifiée »), cause exacte non établie.
3. Restez dans AltStore jusqu'à la fin. Le transfert vers la montre vient après l'iPhone et peut demander plusieurs essais.
4. Mode développeur actif sur les deux appareils.

## Fréquence cardiaque

`CyberWatch-coeur.ipa` est la même app, mais demande l'accès à Santé pour la montre. Si AltStore refuse de l'installer, votre compte n'a pas obtenu cette autorisation : installez `CyberWatch.ipa`, seul l'outil « Cœur » sera indisponible.

## Limites du compte gratuit

- 3 apps actives au maximum sur l'iPhone, AltStore et SideStore compris.
- 10 identifiants d'app par semaine ; CYBER WATCH en utilise 2 (iPhone et montre).
- Renouvellement tous les 7 jours, depuis AltStore, montre déverrouillée.
- Nom, point d'accès et sécurité du Wi-Fi indisponibles : l'entitlement exige un compte payant.
