# Publier sur TestFlight

1. Sur [App Store Connect](https://appstoreconnect.apple.com), créez une app iOS avec l'identifiant `com.carlitack.cyberwatch`. L'app Watch y est incluse.
2. Dans Xcode, vérifiez l'équipe des trois cibles et augmentez `CURRENT_PROJECT_VERSION` à chaque envoi.
3. Choisissez *Any iOS Device*, puis *Product › Archive*.
4. Dans l'organiseur : *Distribute App › App Store Connect › Upload*.
5. Conformité à l'exportation : l'app n'utilise que le chiffrement du système (HTTPS). Répondez au questionnaire d'Apple selon votre situation ; aucune réponse n'est préremplie dans Info.plist.
6. Confidentialité : l'app n'envoie aucune donnée à l'éditeur. Les services contactés par la carte sont listés dans SECURITY.md.
7. Ajoutez des testeurs internes ; les testeurs externes demandent une revue bêta.

## Notes pour la revue

Le scan et le mètre demandent un iPhone avec LiDAR. Sans lui, les plans gardés restent lisibles. Fournissez une courte vidéo d'un scan.
