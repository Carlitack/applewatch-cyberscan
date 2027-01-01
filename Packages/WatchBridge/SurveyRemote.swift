import Foundation

/// Gestes du poignet pendant un scan ou une mesure.
public enum SurveyCommand: String, Codable, Sendable, CaseIterable {
    case status, startRoom, finishRoom, finishBuilding, point, undo, reset, scan, pause, finish
    /// Retient l'endroit que l'iPhone vise, pour la note dictée ensuite.
    case mark
    case openPlan, openScan, openMeter
    public var title: String {
        switch self {
        case .status: "Actualiser"; case .startRoom: "Scanner la pièce"; case .finishRoom: "Pièce finie"
        case .finishBuilding: "Terminer le plan"; case .point: "Prendre le point"; case .undo: "Annuler le point"; case .reset: "Nouvelle mesure"
        case .scan: "Scanner"; case .pause: "Pause"; case .finish: "Terminer"
        case .mark: "Noter ici"; case .openPlan: "Plan d'un bâtiment"; case .openScan: "Scan 3D libre"; case .openMeter: "Mesurer"
        }
    }
    public var symbol: String {
        switch self {
        case .status: "arrow.clockwise"; case .startRoom: "viewfinder"; case .finishRoom: "checkmark"
        case .finishBuilding: "flag.checkered"; case .point: "plus"; case .undo: "arrow.uturn.backward"; case .reset: "arrow.counterclockwise"
        case .scan: "viewfinder"; case .pause: "pause.fill"; case .finish: "flag.checkered"
        case .mark: "mappin.and.ellipse"; case .openPlan: "house.lodge"; case .openScan: "cube.transparent"; case .openMeter: "ruler"
        }
    }
    /// Ouvre un écran sur l'iPhone.
    public var isOpening: Bool { [.openPlan, .openScan, .openMeter].contains(self) }
    /// Le double toucher des doigts se déclenche parfois seul : il ne fait que ce qui se défait. Il ne termine jamais un scan.
    public var isReversible: Bool { [.point, .reset, .scan, .startRoom, .pause].contains(self) }
}

/// Ce que le poignet fait comprendre sans regarder l'écran. Chaque consigne a son rythme.
public enum SurveyCue: String, Codable, Sendable, CaseIterable {
    case slow, lost, close, far, blind, gap, complete, limit
    public enum Beat: Sendable, Equatable { case knock, strong, up, down, success }
    public var beats: [Beat] {
        switch self {
        case .slow: [.knock, .knock, .knock]
        case .lost: [.strong, .strong]
        // Vers soi, vers l'avant.
        case .close: [.down]
        case .far: [.up]
        case .blind: [.down, .up]
        case .gap: [.knock, .up]
        case .complete: [.success]
        case .limit: [.strong]
        }
    }
    /// Ce que ce rythme veut dire, pour la page d'aide.
    public var title: String {
        switch self {
        case .slow: "Trop vite"; case .lost: "Repérage perdu"; case .close: "Trop près"; case .far: "Trop loin"
        case .blind: "Vitre, miroir ou noir"; case .gap: "Il manque une zone"; case .complete: "Tout est vu"; case .limit: "Il faut terminer"
        }
    }
    /// La même consigne ne se répète pas avant, en secondes : le poignet ne doit pas fourmiller.
    public var rest: TimeInterval { switch self { case .slow, .lost, .limit: 3; case .close, .far, .blind: 6; case .gap, .complete: 12 } }
}

/// Phrase dite à la montre. Le geste dépend de l'écran ouvert sur l'iPhone.
public enum SurveyVoice: String, Sendable, CaseIterable {
    case start, pause, finish
    func matches(_ c: SurveyCommand) -> Bool {
        switch self {
        case .start: [.scan, .startRoom, .point].contains(c)
        case .pause: c == .pause
        case .finish: [.finish, .finishRoom].contains(c)
        }
    }
}

/// Ce que l'iPhone montre à la montre. Les gestes possibles sont décidés par l'iPhone : le premier est le principal.
public struct SurveyStatus: Codable, Sendable, Equatable {
    public enum Stage: String, Codable, Sendable { case closed, ready, scanning, working, measuring }
    public var stage: Stage, title: String, detail: String
    /// Consigne en cours, et faut-il la faire sentir au poignet.
    public var advice: String?, isUrgent: Bool
    public var commands: [SurveyCommand]
    public var cue: SurveyCue?
    /// Vers où se tourner pour la zone qui manque, en degrés : 90 à droite, -90 à gauche.
    public var heading: Double?
    /// Un endroit est retenu pour la note qui va être dictée.
    public var isMarked: Bool
    /// Notes déjà prises pendant ce scan.
    public var notes: Int
    /// Plan du scan en cours, à dessiner au poignet.
    public var chart: SurveyChart?
    public init(stage: Stage, title: String, detail: String, advice: String? = nil, isUrgent: Bool = false, commands: [SurveyCommand] = [], cue: SurveyCue? = nil, heading: Double? = nil, isMarked: Bool = false, notes: Int = 0, chart: SurveyChart? = nil) {
        self.stage = stage; self.title = title; self.detail = detail; self.advice = advice; self.isUrgent = isUrgent; self.commands = commands
        self.cue = cue; self.heading = heading; self.isMarked = isMarked; self.notes = notes; self.chart = chart
    }
    public static let closed = SurveyStatus(stage: .closed, title: "Scanner", detail: "Sur l'iPhone, ouvrez CYBER WATCH.")
    /// L'app est à l'écran sur l'iPhone : la montre peut y ouvrir un scan. En arrière-plan, iOS refuse la caméra.
    public static let doors = SurveyStatus(stage: .closed, title: "Scanner", detail: "S'ouvre sur l'iPhone.", commands: [.openScan, .openPlan, .openMeter])
    /// Au-delà, le geste ne correspond plus à ce que l'utilisateur voyait.
    public static let timeToLive: TimeInterval = 8

    public enum Feel: Sendable, Equatable { case warning, done, cue(SurveyCue) }
    /// Ce que le poignet doit sentir en passant d'un état au suivant.
    public func feel(after old: SurveyStatus?) -> Feel? {
        if let cue, old?.cue != cue { return .cue(cue) }
        if cue == nil, isUrgent, old?.isUrgent != true || old?.advice != advice { return .warning }
        guard let old else { return nil }
        if old.stage == .working, stage != .working { return .done }
        if stage == .measuring, old.stage == .measuring, !old.commands.contains(.undo), commands.contains(.undo) { return .done }
        if stage != .closed, old.stage != .closed, notes > old.notes { return .done }
        return nil
    }
    /// Geste que cette phrase demande ici. Vide s'il n'a pas de sens maintenant.
    public func command(for v: SurveyVoice) -> SurveyCommand? { commands.first(where: v.matches) }
}

/// Note dictée au poignet. Une phrase, pas un livre.
public struct SurveyNote: Codable, Sendable, Equatable {
    public static let most = 500
    /// Demandes qui reviennent sur un chantier, à toucher au lieu de dicter.
    public static let usual = ["À mesurer", "À refaire", "Fissure", "Humidité", "Fuite", "Prise", "Interrupteur", "Tuyau"]
    public let text: String
    /// Vide si rien n'a été dit.
    public init?(_ t: String) {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        text = String(s.prefix(Self.most))
    }
}
