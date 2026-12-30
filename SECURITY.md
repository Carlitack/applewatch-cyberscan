# Sécurité

## Principes

- **Refus par défaut** : aucune analyse réseau ni connexion SSH hors de la liste blanche (`ScopePolicy`), vérifiée dans le moteur et non dans l'interface. Une autorisation exige une justification et peut expirer.
- **Le bon réseau, pas seulement la bonne adresse** : 192.168.1.0/24 désigne des machines différentes d'un lieu à l'autre. Une cible locale n'est jointe que sur le réseau déclaré pour elle, reconnu à son nom de Wi-Fi ou à son préfixe IPv6 (`NetworkBindings`). Voir le tableau ci-dessous.
- **Non intrusif** : connexions TCP standard et écoute BLE passive. Ni exploitation, ni force brute, ni furtivité.
- **OSINT** : seules des sources publiques sont interrogées. Le certificat est lu par une connexion HTTPS ordinaire au site ; cette lecture ne requiert pas d'entrée dans la liste blanche.

## Où une cible locale peut-elle être jointe ?

| L'iPhone est… | Analyse depuis l'iPhone | Analyse depuis la montre ou automatique | Serveur, à la demande | Serveur, en arrière-plan |
|---|---|---|---|---|
| sur le réseau déclaré | oui | oui | oui | oui |
| sur un réseau identifiable, jamais rattaché | après confirmation | non | oui, clé d'hôte épinglée | non |
| sur un réseau non identifiable (ni nom, ni IPv6) ou derrière un VPN | oui | non | oui, clé d'hôte épinglée | non |
| visiblement sur un autre réseau | non | non | non | non |
| en cellulaire ou hors ligne | non | non | non | non |

L'analyse automatique exige en plus la borne Wi-Fi exacte ou le préfixe IPv6 : un nom de Wi-Fi se copie. Une adresse publique n'est pas concernée par ce tableau, seulement par la liste blanche.

## Mesures

| Risque | Mesure |
|---|---|
| Vol de secrets | Clés SSH, clé NVD et clé des preuves dans le trousseau, `AfterFirstUnlockThisDeviceOnly`, sans iCloud. Jamais dans SwiftData, ni envoyées à la montre |
| Interception SSH | Empreinte à approuver au premier contact ; tout changement bloque la connexion et lève une alerte critique |
| Injection shell | Catalogue fermé de commandes ; seul paramètre, un nom de service validé par expression régulière |
| Action destructrice | Confirmation vérifiée dans le moteur, plus Face ID sur iPhone. Désactivée par défaut depuis la montre ; l'activer demande Face ID |
| Commande Watch rejouée ou tardive | UUID mémorisé sur disque, durée de vie de 120 s. Un arrêt d'urgence annule aussi ce qui a été demandé avant lui |
| Périmètre démesuré | Une plage publique plus large que /16, ou privée plus large que /8, est refusée |
| Fichier ou réponse piégés | Taille limitée pendant la réception, lecture bornée, tests sur des données tronquées et aléatoires |
| Interception HTTPS | ATS et validation système, TLS 1.2 minimum, redirections HTTP refusées |
| Preuves altérées | AES-256-GCM lié au nom du fichier, plus SHA-256 du contenu |
| Journal falsifié | Chaîne SHA-256 et compteur vérifiables depuis l'app : modification, suppression et effacement des dernières lignes sont signalés |
| Faux serveur de labo | L'app n'accepte que l'autorité dont vous avez vérifié l'empreinte, et aucune redirection. Un lien ne relie rien sans votre accord |
| Session du labo volée | Jeton dans le trousseau, jamais envoyé à la montre, révocable depuis le tableau de bord ; se déconnecter efface les données du labo |
| Décision grave prise par un tiers | Approuver, changer un périmètre ou révoquer un agent demande Face ID ou le code. La montre peut seulement refuser, annuler, mettre en pause, arrêter |
| Abus de débit | 96 connexions simultanées au plus ; quotas NVD respectés ; arrêt d'urgence |

Le lien iPhone–Watch est chiffré par le système ; aucun chiffrement maison n'est superposé.

## Limites assumées

- `AfterFirstUnlock` est nécessaire pour que la montre interroge un serveur alors que l'iPhone est verrouillé. En contrepartie, ces clés sont lisibles par l'app verrouillée.
- La chaîne du journal détecte une modification partielle, pas une réécriture complète par quelqu'un qui contrôle l'appareil.
- La mesure de latence et le test de connexion ouvrent quelques connexions TCP ordinaires vers Internet sans entrée dans la liste blanche. Sur le réseau local, seules la passerelle et les cibles déclarées sont acceptées.
- La carte transmet les recherches et la zone affichée à Apple. « À découvrir » envoie une position arrondie à une centaine de mètres à Wikipédia, après accord. La vue satellite de la montre demande la zone affichée à l'IGN (France) ou à EOX (ailleurs), après accord aussi. Un itinéraire demandé sur la montre envoie à Apple la position et l'arrivée. Points, trajets et sorties restent entre l'iPhone et la montre jumelée, sauf export demandé.
- Relevés Bluetooth et captures ne partent au coffre du labo que si vous le demandez, fichier par fichier. Un relevé contient les noms donnés aux appareils et leurs identifiants.
- Les domaines recherchés sont visibles du résolveur DNS choisi et des registres ; les produits déclarés sont visibles du NVD.
- La découverte Bonjour ouvre une brève connexion vers chaque service annoncé sur le réseau local pour en connaître l'adresse ; les réponses hors périmètre sont ensuite ignorées.
- La CI utilise les actions GitHub officielles par version (`@v4`), pas par empreinte de commit.
- Le verrouillage de l'app protège l'affichage, il ne chiffre pas la base au-delà de la protection des fichiers d'iOS.

## Compte de serveur conseillé

Utilisez un compte dédié non privilégié. Si vous activez les actions sensibles, limitez sudo :

```
cyberwatch ALL=(root) NOPASSWD: /usr/bin/systemctl restart -- nginx, /usr/bin/systemctl reboot
```
