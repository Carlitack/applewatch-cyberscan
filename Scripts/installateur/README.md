# CYBER WATCH Installateur

Un seul programme Windows pour mettre CYBER WATCH sur l'iPhone et l'Apple Watch avec un compte Apple gratuit.

Il part de [WatchBridge](https://github.com/AdminZachary/WatchBridge) (licence MIT), lui-même issu
d'[iLoader](https://github.com/nab138/iloader). Ce n'est pas une version officielle de ces projets.
`watchbridge.patch` contient tout ce qui change :

- le serveur de connexion se choisit seul, et le suivant prend le relais en cas de panne ;
- l'app est fournie avec le programme ;
- la clé de signature déjà créée sur ce PC par iLoader ou WatchBridge est reprise, pour ne pas demander
  un certificat Apple de plus (le mot de passe, lui, n'est jamais repris) ;
- écran en français, sans vert.

Fabrication : `gh workflow run macos.yml -f quoi=installateur`, ou sous Windows
`Scripts/installateur/build.ps1 -Ipa CyberWatch.ipa -Out dossier`.
