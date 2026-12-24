import Foundation

/// Accès légitimes proposés par un appareil, d'après ses ports ouverts. Purement informatif.
public struct ConnectionWay: Identifiable, Sendable, Equatable {
    public var id: UInt16 { port }
    public let port: UInt16, title: String, how: String
}

public enum ConnectionGuide {
    public static func ways(_ ports: [UInt16], ip: String) -> [ConnectionWay] {
        ports.sorted().compactMap { p in
            let (title, how): (String, String)
            switch p {
            case 22: (title, how) = ("SSH", "Outils › Serveurs › ajoutez \(ip) : l'app crée une clé à installer sur la machine.")
            case 80, 3000, 8080, 8123: (title, how) = ("Page web, non chiffrée", "http://\(ip):\(p) dans Safari. Évitez d'y saisir un mot de passe.")
            case 443, 8006, 8443: (title, how) = ("Page web, chiffrée", "https://\(ip):\(p) dans Safari. Un certificat local provoque un avertissement.")
            case 445: (title, how) = ("Partage de fichiers", "App Fichiers › Parcourir › ••• › Se connecter au serveur › smb://\(ip)")
            case 3389: (title, how) = ("Bureau à distance Windows", "App « Windows App » de Microsoft, adresse \(ip).")
            case 5900: (title, how) = ("Écran partagé (VNC)", "Un client VNC, adresse \(ip):5900. De préférence dans un tunnel SSH.")
            case 631: (title, how) = ("Imprimante", "Partager › Imprimer : elle apparaît si elle gère AirPrint.")
            default: return nil
            }
            return ConnectionWay(port: p, title: title, how: how)
        }
    }
}
