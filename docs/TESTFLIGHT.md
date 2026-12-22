# Publier sur TestFlight

1. Sur [App Store Connect](https://appstoreconnect.apple.com), créez une app iOS avec l'identifiant `com.carlitack.cyberwatch`. L'app Watch y est incluse.
2. Dans Xcode, vérifiez l'équipe des trois cibles et augmentez `CURRENT_PROJECT_VERSION` à chaque envoi.
3. Choisissez *Any iOS Device*, puis *Product › Archive*.
4. Dans l'organiseur : *Distribute App › App Store Connect › Upload*.
5. Conformité à l'exportation : l'app utilise du chiffrement standard (TLS, SSH, AES-GCM) fourni en partie par swift-crypto et swift-nio-ssh. Répondez au questionnaire d'Apple selon votre situation ; aucune réponse n'est préremplie dans Info.plist.
6. Confidentialité : l'app n'envoie aucune donnée à l'éditeur. Déclarez que les recherches sont transmises aux services tiers listés dans SECURITY.md.
7. Ajoutez des testeurs internes ; les testeurs externes demandent une revue bêta.

## Notes pour la revue

Précisez que les analyses sont limitées aux réseaux déclarés et attestés par l'utilisateur, et qu'aucune exploitation n'est possible. Fournissez une procédure de démonstration sur un réseau local.
