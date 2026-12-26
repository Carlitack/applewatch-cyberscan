# Feuille de route

État au 26 décembre 2026. « Testé » signifie qu'un test automatisé a réellement été exécuté.

## État réel

| Élément | Tests exécutés | Reste à valider |
|---|---|---|
| Moteurs (réseau, OSINT, CVE, pentest, score, protocole Watch) | Unitaires et sécurité, Linux et macOS | – |
| Sources publiques (NVD, KEV, EPSS, RDAP, DNS) | Requêtes réelles | – |
| Client SSH | Contre un vrai sshd : clé refusée, empreinte modifiée, délai, annulation, sonde Linux | Votre serveur |
| App iPhone | Ouverture de chaque écran, autorisation puis analyse de la boucle locale, recherche OSINT réelle (simulateur) | iPhone réel |
| Analyse d'un réseau local, Bonjour | Boucle locale | Wi-Fi réel, autorisation « réseau local » |
| Wi-Fi (SSID, sécurité) | Écran seulement | iPhone réel, entitlement signé |
| Radar BLE, iPhone et montre | Suivi, filtrage, durée de vie du scanner (panne constatée sur appareil réel, corrigée) | Réception réelle, guide chaud/froid, lecture détaillée |
| Lien iPhone–Watch | Données reçues par une Ultra 2 simulée jumelée ; traitement des commandes testé côté iPhone | Commandes touchées sur la montre, déconnexion et reprise réelles |
| Écrans Watch | 19 écrans ouverts sur simulateur, sans plantage ni gel | Mesures des capteurs, sonomètre et cœur compris, sur une vraie montre |
| Mise à jour de l'app | Deux anciennes versions mises à jour sur simulateur, données conservées | Appareil réel |
| Réseau reconnu par IPv6 | Règles testées, réseaux simulés | Wi-Fi réel |
| Section Labo | Client contre un vrai serveur et un vrai agent (Linux) ; écrans de l'iPhone sur simulateur, avec les réponses enregistrées d'un vrai serveur sur un labo inventé | iPhone et montre réels : code QR, Face ID, arrêt d'urgence au poignet, coupure du réseau |
| Complications | Compilation | Affichage sur un cadran |
| Face ID, notifications, actualisation en arrière-plan | Compilation | iPhone réel |
| IPA non signée | Construite sur macOS ; variante sans complications installée par AltStore-Watch | Complications sur appareil réel |
| TestFlight | Non exécuté | Compte développeur payant |

## Ordre de validation sur vos appareils

1. Signer, installer, ouvrir l'app sur l'iPhone puis la montre.
2. Autoriser le Wi-Fi domestique, lancer une analyse, comparer avec la liste de la box.
3. Lancer la même analyse depuis la montre, puis couper le Bluetooth de l'iPhone pendant une commande.
4. Radar sur les deux appareils.
5. Serveur Linux de test : approuver l'empreinte, lire l'état, exécuter une commande en lecture.
6. Activer verrouillage et notifications.

## Évolution par lots

Chaque lot est livré avec ses tests, sa documentation et une app installable. Détail des constats : `docs/AUDIT.md`.

| Lot | Contenu | État |
|---|---|---|
| 1. Fiabilité | Plantages, faux « rien trouvé », périmètre, arrêt d'urgence | Fait, à valider sur appareil |
| 2. Justesse | Audit de services, captures, apps, CVE, journal, montre | Fait, à valider sur appareil |
| 3. Carte | Points, modes d'affichage, lieux d'intérêt, montre | Assemblée, en cours de test |
| 4. Centre de sécurité | Événements communs, historique du score, courbes, référence du réseau, corrélation, notifications | À faire |
| 5. Cyber Field | Session terrain sur la montre, synchronisation, rapport, bouton Action, vibrations réglables | À faire |
| 6. Vulnérabilités | SBOM CycloneDX et SPDX, correctifs, changements | À faire |
| 7. Bluetooth 2.0 | Historique, comparaison, réapparitions, confiance | À faire |
| 8. Apps et Flipper | Secrets, frameworks, historique | À faire |
| 9. Plugins et rapports | Registre fixe, rapport commun | À faire |
| 10. Complications | Nouvel essai dans une app à part | Incertain |

## Ensuite

- Import de clés Ed25519 protégées par phrase secrète.
- Demande à Apple de l'entitlement multicast, si la découverte de tous les services Bonjour est utile.
- Localisation anglaise.
