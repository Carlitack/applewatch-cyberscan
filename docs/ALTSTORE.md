# Installer sans Mac : Codemagic et AltStore-Watch

Un compte Apple gratuit suffit. SideStore n'installe pas l'app Watch : utilisez AltStore-Watch.

## Construire l'IPA

1. Sur [codemagic.io](https://codemagic.io), *Add application* › GitHub › `applewatch-cyberscan`, puis « codemagic.yaml ».
2. *Start new build* › choisissez la branche et « CYBER WATCH IPA ».
3. Téléchargez `CyberWatch.ipa` dans les artefacts.

Ensuite, modifier `BUILD_REQUEST` relance une construction. Autre voie : le workflow GitHub « macOS (à la demande) », dont les minutes comptent dix fois sur un dépôt privé.

## Installer

1. Wi-Fi et LocalDevVPN actifs, montre au poignet, déverrouillée, hors chargeur.
2. AltStore-Watch › *My Apps* › **+** › `CyberWatch.ipa`. L'IPA ne contient pas les complications : la première version, qui les embarquait, était refusée par iOS (« intégrité non vérifiée »), cause exacte non établie.
3. Restez dans AltStore jusqu'à la fin. Le transfert vers la montre vient après l'iPhone et peut demander plusieurs essais.
4. Mode développeur actif sur les deux appareils.

## Limites du compte gratuit

- 3 apps actives au maximum sur l'iPhone, AltStore et SideStore compris.
- 10 identifiants d'app par semaine ; CYBER WATCH en utilise 2 (iPhone et montre).
- Renouvellement tous les 7 jours, depuis AltStore, montre déverrouillée.
- Nom, point d'accès et sécurité du Wi-Fi indisponibles : l'entitlement exige un compte payant.
