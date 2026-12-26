# Audit technique

Version auditée : `785fae1` (25 décembre 2026). Colonne « État » : situation au 26 décembre 2026.

**Méthode.** Lecture complète du code Swift, des scripts et de la CI ; le registre des fabricants Bluetooth, généré automatiquement, a été échantillonné. Chaque constat a ensuite été repris dans le code.

- **Reproduit** : un test exécuté montre le défaut.
- **Lu** : le chemin a été suivi dans le code, sans exécution.
- **Corrigé** : le code est changé et les tests automatisés passent. Cela ne vaut pas validation sur un appareil réel : aucune n'a encore eu lieu.

## Bilan

| Sujet | Constat |
|---|---|
| Architecture | Saine : modules séparés, moteurs testables sous Linux. À compléter, pas à refaire |
| Principal défaut | Des résultats rassurants sans preuve : « rien trouvé » alors que la vérification n'avait pas pu avoir lieu |
| Deuxième défaut | Quatre plantages possibles sur des données hostiles ou abîmées |
| Défaut critique | Aucun : ni perte de données, ni prise de contrôle de l'app |

## Problèmes élevés

| N° | Problème constaté | Preuve | État |
|---|---|---|---|
| E1 | **Quatre plantages sur données hostiles** : trame d'un faux Flipper, `.ipa` au profil malformé, `.ipa` universel 64 bits piégé, réponse mémoire absurde d'un serveur SSH → L'app se ferme. Pour le serveur, à chaque contrôle | Reproduit (4/4) | Corrigé |
| E2 | **CVE manquées pour les versions à suffixe.** « 7.7p1 » est jugé supérieur à « 7.7 », donc hors d'une plage « jusqu'à 7.7 inclus ». Or SSH annonce justement ce format → « 0 à vérifier » à tort | Reproduit | Corrigé |
| E3 | **Score indu.** Les analyses « Découverte » et « Courant » ne testent pas FTP ni Telnet, mais l'app affirme « 0 port ouvert ». Une analyse sans aucune réponse donne aussi les points → Score de 100 après une analyse vide | Reproduit | Corrigé |
| E4 | **Serveur injoignable affiché en vert.** Un contrôle raté n'enregistre rien ; l'ancien « bon » reste, sans limite d'âge → Coche verte sur un serveur éteint | Lu | Corrigé |
| E5 | **SSH contacté sur n'importe quel réseau**, même en arrière-plan : l'app vérifie l'adresse, pas le réseau où se trouve l'iPhone. La clé épinglée bloque la connexion avant tout envoi d'identifiant → Fausse alerte critique « Clé d'hôte modifiée » hors de la maison | Lu | Corrigé |
| E6 | **Contrôle de présence permissif.** Une cible saisie à la main n'est liée à aucun réseau : « 192.168.1.0/24 » de la maison s'analyse aussi au café, si l'utilisateur lance l'analyse → Analyse d'un réseau jamais déclaré | Lu | Corrigé |
| E7 | **Analyse automatique possible quand la montre réveille l'app en arrière-plan**, alors que le code promet l'inverse. Limitée aux réseaux déjà reconnus → Consommation, promesse non tenue | Lu, déclenchement à confirmer | Corrigé, à confirmer sur appareil |
| E8 | **Fichier Flipper tronqué présenté comme complet** : après 40 s, une coupure ou une erreur, les octets partiels sont analysés → « Rien de notable » sur un fichier incomplet | Lu | Corrigé |
| E9 | **Balayage de la montre interrompu, présenté comme réussi** → « Rien de notable » avec vibration de succès | Lu | Corrigé |
| E10 | **Mesure cardiaque sans fin** en quittant l'app par la couronne → Batterie de la montre qui se vide | Lu, à confirmer | Corrigé, à confirmer sur appareil |
| E11 | **Aggravations muettes.** Un disque passant de 86 % à 97 %, ou une CVE connue qui devient exploitée, ne déclenche rien → Aucune notification | Lu | Corrigé |

## Problèmes moyens

| N° | Problème constaté | Preuve | État |
|---|---|---|---|
| M1 | Trois vérifications de périmètre ne sont pas dans les moteurs : SSH (faite par l'app), latence Wi-Fi (aucune), et OSINT qui accepte « nas.local » et l'envoie à des services publics | Reproduit pour `nas.local`, lu sinon | Corrigé |
| M2 | **Arrêt d'urgence incomplet** : 7,7 s d'attente mesurées pendant la recherche des noms (126 adresses, DNS lent simulé). Depuis la montre, après une coupure, l'arrêt est renvoyé *avant* l'analyse, qui démarre ensuite | Reproduit (les deux) | Corrigé |
| M3 | Audit d'une machine éteinte : 0 constat, comme une machine saine | Reproduit | Corrigé |
| M4 | Faux « Corrigé » et faux « FTP sans chiffrement » quand une seconde connexion échoue | Lu | Corrigé |
| M5 | HTTPS sur un port inhabituel pris pour du HTTP : le certificat n'est jamais audité | Reproduit avec nginx pour la cause | Corrigé |
| M6 | « TLS 1.3 » affiché sur une simple alerte, sans négociation prouvée | Lu | Corrigé |
| M7 | **Wi-Fi** : une box WPA+WPA2 mixte est jugée correcte, une balise tronquée devient « WEP (cassé) », une capture non Wi-Fi donne « Rien de notable » | Reproduit (3/3) | Corrigé |
| M8 | **Badges** : les clés par défaut d'un `.nfc` Mifare Classic réel ne sont jamais vues, car elles sont dans les blocs et non sur une ligne « Key A » | Reproduit avec l'exemple officiel Flipper | Corrigé |
| M9 | **Télécommandes** : « Nice FLO », « CAME TWEE », « Security+ 2.0 » et « Star Line » restent « non classés », à cause des espaces | Reproduit | Corrigé |
| M10 | **Apps** : « ATS désactivé » signalé même quand iOS 10+ ignore la clé ; « PIE : Non » en vert ; 3 références OWASP fausses | Lu, vérifié chez Apple et OWASP | Corrigé |
| M11 | **Journal** : effacer les dernières lignes n'est pas détecté | Lu | Corrigé |
| M12 | Alertes disque douteuses : un montage illisible fait compter les disques deux fois et ajoute les paquets « snap » à 100 % ; ZFS ignoré | Reproduit | Corrigé |
| M13 | CVE : au-delà de 119 jours sans contrôle ou de 200 modifications, une partie n'est pas lue. Une CVE corrigée par NVD reste affichée. Supprimer un logiciel laisse ses CVE | Lu | Corrigé |
| M14 | « Nouvel appareil » jamais signalé si l'historique de référence a été purgé | Lu | Corrigé |
| M15 | Le score mélange les réseaux : un réseau analysé il y a des mois compte encore | Lu | Corrigé |
| M16 | Imports `.ipa` et captures lus sur le fil principal, taille contrôlée après chargement | Lu | Corrigé |
| M17 | Supprimer un logiciel, un serveur ou une cible pendant son contrôle : objet supprimé réutilisé | Lu, plantage à confirmer | Corrigé, à confirmer sur appareil |
| M18 | La limite de taille des réponses Internet est contrôlée après téléchargement complet | Lu | Corrigé |
| M19 | **Montre, liaison** : accusé perdu après renvoi d'un arrêt, résultat tardif jeté après 5 min, alerte acquittée qui réapparaît | Lu | Corrigé |
| M20 | **Montre, réseau** : « Aucun appareil inconnu » calculé sur 15 appareils seulement, sans nom du réseau ni date | Lu | Corrigé |
| M21 | **Détecteur de métal** : un aimant qui *réduit* le champ donne « normal » | Reproduit | Corrigé |
| M22 | **Retour au point** : flèche sans correction de la déclinaison, affichée même sans cap valide | Lu | Corrigé, à confirmer sur appareil |
| M23 | Guide chaud/froid et sonomètre muets ou faux après un passage en arrière-plan | Lu, à confirmer | Corrigé, à confirmer sur appareil |
| M24 | La cible d'un constat issu d'une app est effacée à la modification | Lu | Corrigé |
| M25 | Échecs non affichés sur plusieurs boutons (analyse d'un réseau trop vaste, latence) | Lu | Corrigé |
| M26 | **CI** : le test de liaison iPhone-montre reste vert même s'il échoue ; les apps ne sont compilées qu'à la demande | Lu | Corrigé |

## Problèmes faibles

| Problème | État |
|---|---|
| Bulle du niveau inversée sur un axe | Corrigé |
| Tendance du baromètre de la veille affichée comme actuelle | Corrigé |
| Chronomètre perdu en quittant l'écran | Corrigé |
| Message d'erreur visible sur l'écran verrouillé | Corrigé |
| Actions sensibles depuis la montre activées sans Face ID | Corrigé |
| Périmètre `0.0.0.0/0` accepté | Corrigé |
| Deux compteurs pour un seul quota NVD | Corrigé |
| Audits conservés après suppression de leur cible | Corrigé |
| Wi-Fi double bande signalé comme pirate possible | Corrigé |
| Risques annoncés d'après le seul numéro de port | Corrigé : le constat le dit et renvoie à l'audit de services |
| Actions GitHub non épinglées par empreinte | Accepté : actions officielles GitHub seulement, `contents: read` |
| Code en double (`Once`, lecteurs binaires, connexion Bluetooth) | Ouvert, sans effet visible |

## Impossible sur iOS et watchOS avec un compte Apple gratuit

| Demande | Raison | Alternative |
|---|---|---|
| Nom et sécurité du Wi-Fi | Droit réservé au compte Apple payant | Reconnaissance par préfixe IPv6 |
| Lecture NFC par l'iPhone | Droit réservé au compte payant | Fichiers lus depuis le Flipper |
| Liste des Wi-Fi alentour, adresses MAC | Aucune API iOS | Captures du Flipper |
| Distance Bluetooth exacte | Le signal n'est pas une distance | Zones avec indice de confiance |
| Surveillance permanente | iOS et watchOS suspendent les apps | Session terrain, contrôles périodiques décidés par iOS |
| Notification instantanée garantie | Livraison décidée par iOS | Alerte locale dès la détection |
| Analyse dynamique d'une app | Interdite par le bac à sable | Analyse statique, annoncée comme telle |
