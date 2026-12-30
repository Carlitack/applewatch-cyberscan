# Spécifications

## Modules

| Module | Fonctionnement | Limites |
|---|---|---|
| Réseau | Connexions TCP complètes sur un réseau autorisé (/22 maximum), annonces Bonjour, DNS inverse, historique, comparaison, export JSON/CSV | Un hôte totalement silencieux est invisible. Pas de MAC. Constructeur seulement si l'appareil l'annonce |
| Wi-Fi | SSID, BSSID, sécurité, IP, passerelle, DNS, latence TCP, connectivité, changements | SSID soumis à localisation et entitlement. Pas de réseaux voisins, ni mode moniteur, ni injection |
| Bluetooth | Écoute BLE passive, RSSI lissé, services, constructeur annoncé, nature déduite des annonces (registre du Bluetooth SIG), surnoms, balises et Flipper Zero supposés, guide chaud/froid (iPhone et montre), lecture batterie/modèle après accord, historique | Premier plan uniquement. Pas d'adresse Bluetooth, ni de direction, ni de distance |
| OSINT | A, AAAA, MX, NS, TXT, CNAME, SOA, PTR, RDAP domaine et IP, chaîne TLS, favoris, export JSON/PDF | Certains registres nationaux n'offrent pas RDAP. Contacts personnels volontairement ignorés |
| Vulnérabilités | NVD 2.0, CISA KEV, FIRST EPSS, rapprochement avec les logiciels déclarés | Une correspondance n'est jamais présentée comme une preuve |
| Serveurs | SSH par clé Ed25519, empreinte approuvée, CPU, RAM, disques, services, commandes prédéfinies | Linux avec `/proc`. Ni mot de passe, ni RSA, ni phrase secrète, ni terminal libre |
| Pentest | Projets, périmètre, checklist OWASP WSTG, constats, CVSS 3.1, preuves chiffrées, rapport PDF/Markdown | Aucun test lancé automatiquement |
| Centre | Score, alertes, journal, notifications | Voir ci-dessous |

## Niveaux de preuve

- **Observé** : réponse TCP, enregistrement DNS, champ de certificat.
- **Déclaré** : modèle Bonjour, constructeur BLE. L'appareil peut mentir.
- **Supposé** : service déduit d'un numéro de port.

## Score de sécurité

`score = 100 × points obtenus ÷ poids des indicateurs mesurés`. Bon = poids entier, partiel = moitié, à corriger = 0. Un indicateur non mesuré est exclu. Sous 30 % de couverture, aucun score n'est affiché.

| Indicateur | Poids | Bon | Partiel | À corriger |
|---|---|---|---|---|
| Verrouillage de l'app | 10 | activé | – | désactivé |
| Chiffrement du Wi-Fi | 15 | WPA et suivants | – | ouvert ou WEP |
| Appareils reconnus (analyse < 7 j) | 15 | tous | 1 ou 2 inconnus | 3 et plus |
| Services en clair : ports 21, 23, 5900 (< 7 j) | 15 | aucun, tous les appareils testés | – | au moins un |
| Vulnérabilités à vérifier (< 7 j) | 25 | aucune critique | critique (≥ 9) | exploitée (KEV) |
| Santé des serveurs (< 7 j) | 10 | sans anomalie | certains en anomalie ou injoignables | tous |
| Constats de pentest élevés ou critiques | 10 | aucun ouvert | – | au moins un |

Règles :

- Une analyse sans aucune réponse échoue et n'est pas conservée : elle peut venir d'une permission refusée.
- Seuls comptent les appareils vus depuis moins de 7 jours.
- Une découverte rapide n'efface pas les ports qu'elle n'a pas testés. Un appareil jamais testé sur 21, 23 et 5900 rend l'indicateur « non mesuré ».
- Un serveur qui ne répond plus est en anomalie. L'échec n'est pas retenu si l'iPhone est hors ligne, si l'opération est arrêtée ou si l'empreinte attend d'être approuvée.

## Seuils serveur

Disque ≥ 85 % élevé, ≥ 95 % critique (vrais volumes seulement : ni images `snap`, ni montages virtuels) ; mémoire ≥ 90 % élevé ; CPU ≥ 95 % moyen ; service systemd en échec élevé.

## Rapprochement CVE

| Verdict | Signification |
|---|---|
| Version dans la plage publiée | NVD liste la version. À vérifier : correctif éventuellement rétroporté |
| Version probablement concernée | Seul un suffixe (« 7.7p1 », « 1.18.0-6ubuntu14 ») distingue la version de la borne incluse. Souvent la même, parfois un correctif : à vérifier |
| Plage concernée sous conditions | NVD exige aussi un autre composant |
| Version hors plage | Non retenue |
| Non déterminable | Version non comparable ou plage non précisée. Non retenue dans la liste à vérifier |

Pour chaque logiciel, toutes les pages de NVD sont lues, jusqu'à une limite annoncée à l'écran si elle est atteinte. Les contrôles suivants ne lisent que les modifications, avec une relecture complète tous les 30 jours. Une CVE que NVD ne rattache plus au logiciel est retirée. KEV et EPSS sont conservés quand leur source est indisponible.

## Boîte à outils capteurs (Apple Watch)

Section « Outils » autonome sur la montre, bâtie sur les capteurs accessibles :
- Niveau à bulle / inclinomètre (accéléromètre, gravité) avec retour haptique « au niveau ». La bulle monte, comme une vraie.
- Magnétomètre / détecteur de métal (µT, référence glissante, écart signé, intensité, maximum, vibration de plus en plus rapide quand un métal/aimant approche). Un champ affaibli compte autant qu'un champ renforcé.
- Baromètre / altimètre relatif + tendance (alerte chute de pression / orage), affichée seulement si le dernier relevé a moins de 10 minutes.
- Fréquence cardiaque en direct (HealthKit). Une séance est ouverte pour activer le capteur, puis supprimée : rien n'est ajouté à Santé. Elle s'arrête en quittant l'écran ou l'app, et au bout de 30 minutes. Exige l'IPA « cœur » avec AltStore.
- Sonomètre (micro, dB approximatif non calibré, échelle calme→nocif).
- Boussole (nord magnétique) et retour au point : la flèche n'apparaît qu'avec un nord géographique fiable ; sinon, le cap est écrit.
- Chronomètre conservé, écran quitté ou app fermée.
- Podomètre (CMPedometer : pas, distance, cadence ; indépendant de HealthKit).
Maths pures isolées dans le paquet SensorKit, testées sous Linux.

## Audit de risques réseau

Après une analyse réseau, transforme le résultat en constats de sécurité : services dangereux exposés (Telnet, FTP, RDP, VNC, SMB, API Docker, bases de données Redis/MySQL/MongoDB/Elasticsearch…), imprimantes exposées, hôtes cumulant plusieurs services sensibles. Le service est déduit du numéro de port : le constat le dit et renvoie à l'audit de services pour confirmation. Gravité par constat, synthèse IA, export vers un projet pentest.

## Analyse de captures (Wi-Fi / Sub-GHz / NFC / RFID)

Importe les fichiers écrits par le Flipper / Marauder et les analyse hors ligne, sans rien émettre :
- Wi-Fi .pcap/.pcapng : inventaire des points d'accès (SSID, canal, chiffrement ouvert/WEP/WPA/WPA2/WPA3), SSID cachés, détection de deauth, présence de handshakes EAPOL.
  - Mode mixte acceptant TKIP signalé. Balise coupée : protection « Indéterminée », jamais devinée.
  - Même nom sur plusieurs points d'accès : information. Alerte seulement si leurs protections diffèrent.
  - Un handshake compte s'il contient les messages des deux côtés. Une capture qui n'est pas du Wi-Fi le dit.
- Sub-GHz .sub : fréquence, modulation, protocole, et classement code fixe (rejouable) vs code tournant (anti-rejeu).
- NFC .nfc : type de carte, UID, détection de clés Mifare par défaut (carte clonable), indices de carte « magic ». Les clés sont lues dans les blocs de fin de secteur, comme les écrit le Flipper.
- RFID .rfid : EM4100 / HID Prox statiques et clonables.
Constats rattachés à une catégorie pentest, synthèse par Apple Intelligence (nourrie uniquement de nos constats), export JSON et vers un projet. L'émission/écriture/clonage reste sur le Flipper : l'app lit et juge seulement.

## Flipper Zero (Bluetooth)

Lecture seule. **Navigateur de fichiers SD** par RPC StorageList/StorageRead : parcourt /ext, télécharge un dump (.sub/.nfc/.rfid/.pcap) par Bluetooth et le passe à l'analyseur de captures. Le Flipper fait les lectures matérielles ; l'iPhone récupère et analyse, n'émet jamais. Un transfert interrompu est refusé : un fichier incomplet n'est jamais analysé comme complet.

Se connecte à VOTRE Flipper Zero en BLE et lit ses informations, sans rien modifier : version du micrologiciel (détecte Momentum, Unleashed, RogueMaster, Xtreme), modèle matériel, batterie, espace de la carte SD. Deux niveaux : GATT standard (fiable) puis RPC protobuf sur le service série (après appairage avec le code à 6 chiffres du Flipper). Numéros de champs et UUID conformes au firmware officiel (flipperzero-protobuf, serial_service). Lecture seule.

## Analyse statique d'application (.ipa)

Analyse un .ipa choisi dans Fichiers, sans l'exécuter : architectures, protections de compilation (PIE/ASLR, protection de pile, ARC, chiffrement FairPlay, signature), App Transport Security, schémas d'URL, partage de fichiers, permissions déclarées, bibliothèques liées, instrumentation embarquée (Frida/Substrate), et le profil de provisionnement (débogage autorisé, appareils). Les droits (entitlements) sont lus dans la signature. Les exceptions ATS qu'iOS ignore ne sont pas comptées. Constats rattachés à OWASP MASVS / MASTG, export JSON et vers un projet. Équivaut au volet statique de MobSF, en natif.

L'instrumentation dynamique (Frida, Objection) ne peut pas s'exécuter dans une app iOS (bac à sable) : à mener depuis un Mac et à documenter.

## Audit de services

Identifie chaque service par sa réponse, puis relève : TLS obsolète ou faible, certificats, algorithmes SSH, SMB 1 et signature, RDP sans NLA, VNC ouvert, Telnet, FTP, SMTP, IMAP et POP3 en clair, accès anonymes (FTP, MQTT, Redis, Elasticsearch), HTTP (connexion en clair, cookies, en-têtes, index).

Relève aussi : dépôt Git et page d'état Apache exposés, API Docker, Memcached et CouchDB ouverts, flux RTSP sans mot de passe, version DNS, Terrapin. Compare avec l'audit précédent.

Une machine qui ne répond sur aucun port fait échouer l'audit. Une réponse manquante marque le service « Contrôle incomplet » : ni défaut inventé, ni correction annoncée. TLS 1.3 n'est affiché qu'après négociation. HTTPS est reconnu sur n'importe quel port.

Synthèse et explications par Apple Intelligence (iOS 26, modèle local). Les réponses des machines ne lui sont jamais transmises.

Limité au périmètre autorisé et journalisé. Aucun exploit, aucun essai de mot de passe. Rien n'est envoyé aux ports d'impression (515, 9100 à 9107). Les CVE sont rapprochées par version et restent à vérifier.

Contrôle : `Scripts/audit-integration.sh` lance de vrais services mal configurés sur 127.0.0.1.

## Carte

Carte d'Apple en plan, satellite ou satellite et rues, avec relief, circulation et lieux au choix.

- **Points** : posés d'un toucher, nommés, avec icône, couleur et note ; déplaçables. Export GPX.
- **Recherche** : adresse, ville, ou douze familles de lieux autour de la zone affichée.
- **À découvrir** : lieux remarquables tirés de Wikipédia, les plus cités d'abord. Demande un accord, puis envoie le centre de la carte arrondi à une centaine de mètres.
- **Itinéraires** : à pied, à vélo, en voiture, jusqu'à trois choix, guidage vocal, recalcul après trois relevés hors du trajet.
- **Trajet enregistré** : continue écran éteint ; iOS affiche alors son indicateur de localisation.
- **Montre** : carte, points de l'iPhone, flèche et distance à vol d'oiseau. La flèche exige un nord géographique fiable.
- **Sortie (montre)** : marche, course ou vélo. Tracé en direct sur la carte, distance, temps hors pauses, allure ou vitesse, dénivelé, temps par kilomètre avec vibration, fréquence cardiaque en option. Itinéraire vers un point ou retour au départ, avec vibration avant chaque manœuvre et recalcul. Continue écran éteint grâce au mode localisation, sans HealthKit. Enregistrée chaque minute, elle survit à un arrêt de l'app ; terminée, elle rejoint les trajets de l'iPhone dès qu'il est joignable.

Limites : connexion nécessaire pour le fond de carte et les itinéraires, transports en commun ouverts dans Plans. Points et trajets restent dans un fichier de l'iPhone ; un fichier illisible n'est jamais remplacé.

## Montre seule

Radar et guide chaud/froid, contrôle de connexion, suivi de 12 sites (état, certificat, délai, en-têtes), DNS et RDAP, recherche CVE et catalogue CISA. Raccourcis Siri et bouton Action : radar, connexion, sites, sortie.

HTTPS uniquement : watchOS bloque Network.framework et les sockets pour les apps ordinaires, mais le simulateur les autorise (Apple TN3135). Scan de ports et SSH passent donc par l'iPhone.

## Labo

Facultatif : un serveur CYBER WATCH X et ses agents Linux, dont le code est dans un dépôt privé. Rien n'est contacté tant que vous n'avez relié aucun serveur.

| | iPhone | Montre |
|---|---|---|
| Voir | Machines, constats, menaces, périmètres, agents, preuves, rapports, réseau, historique | Constats graves, agents hors ligne, opérations à décider |
| Décider | Demander, approuver, refuser ou annuler une opération ; traiter un constat | Refuser, annuler, mettre une règle en pause |
| Garder | Relevé Bluetooth, captures analysées | Relevé Bluetooth, par l'iPhone |
| Arrêt d'urgence | Avec un motif | Deux gestes, ou bouton Action puis confirmation |

- Un ordre du poignet est exécuté une fois, dans la minute, sinon jamais.
- Hors ligne, les 400 dernières réponses restent lisibles avec leur date ; les fichiers attendent le retour du serveur.
- Les réponses de l'analyste IA sont des avis : il ne peut rien lancer, approuver ni modifier.
- iOS arrête l'app en arrière-plan : une alerte du labo n'arrive que lorsque l'app est ouverte.

## Impossible sous iOS / watchOS

| Demande | Raison | Alternative retenue |
|---|---|---|
| Adresses MAC du réseau | Masquées depuis iOS 7 | Nom DNS et annonces Bonjour |
| Scan Wi-Fi des réseaux voisins, mode moniteur, injection | Aucune API publique | Informations du réseau connecté |
| Scan SYN, UDP brut, ARP | Pas de paquets bruts | Connexion TCP complète |
| Analyses permanentes en arrière-plan | Suspension par le système | Actualisation opportuniste (CVE, serveurs), à l'heure choisie par iOS |
| Radar BLE en arrière-plan sans filtre | Interdit par CoreBluetooth | Premier plan, iPhone ou montre |
| Alertes en temps réel garanties | Exigerait un serveur de push | Alerte dès qu'une analyse la détecte |
| Énumérer tous les services Bonjour | Entitlement multicast sur demande à Apple | Liste déclarée dans Info.plist |
