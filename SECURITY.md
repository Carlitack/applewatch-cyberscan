# Sécurité et vie privée

## Ce qui quitte l'iPhone

| Quand | Vers | Quoi |
|---|---|---|
| Carte, recherche, itinéraire | Apple | Zone affichée, recherche, départ et arrivée |
| « À découvrir », après accord | Wikipédia | Centre de la carte, arrondi à une centaine de mètres |
| Photo aérienne sur la montre, après accord | IGN (France) ou EOX (ailleurs) | Zone affichée |
| Envoi automatique des scans, éteint au départ | GitHub, votre dépôt privé | Surface 3D, image de la maquette, fiche. Ni photo, ni endroit, ni nom. Un dépôt public est refusé, et la clé reste dans le trousseau |
| Partage, à votre demande | Ce que vous choisissez | Le fichier partagé |

Rien d'autre. Plans, mesures, points et trajets restent entre l'iPhone et la montre jumelée, dont le lien est chiffré par le système.

## Mesures

| Risque | Mesure |
|---|---|
| Plan d'un logement vu par un tiers | Verrouillage Face ID ; l'écran verrouillé remplace l'interface, feuilles comprises |
| Photos de l'intérieur | Un plan ne contient que des points et des murs, jamais de photo. Un scan 3D libre garde la surface en couleurs et ses photos, illisibles tant que l'iPhone est verrouillé et absentes d'iCloud ; « Garder les photos » se désactive avant le scan |
| Diagnostic trop bavard | Ni nom, ni adresse, ni position, ni dimension ; contenu affiché avant l'envoi |
| Chiffre inventé par le modèle d'Apple | Un texte contenant un nombre est écarté ; l'app ajoute elle-même les mesures |
| Interception HTTPS | ATS sans exception, TLS 1.2 minimum, redirections HTTP refusées |
| Réponse piégée | Taille limitée pendant la réception |
| Lecture d'un appareil Bluetooth | Question posée avant chaque connexion ; rien n'est écrit sur l'appareil |

## Limites assumées

- Le verrouillage protège l'affichage. Il ne chiffre pas les fichiers au-delà de la protection d'iOS.
- Un plan ou un scan 3D décrit l'intérieur d'un bâtiment : ne le partagez qu'avec des personnes de confiance.
- La CI utilise les actions GitHub officielles par version (`@v4`), pas par empreinte de commit.
- Les données des outils retirés (réseau, serveurs, pentest, labo) restent sur l'iPhone jusqu'à ce que vous les effaciez dans **Réglages**.
