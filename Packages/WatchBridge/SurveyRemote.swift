import Foundation

/// Gestes du poignet pendant un scan ou une mesure.
public enum SurveyCommand: String, Codable, Sendable, CaseIterable {
    case status, startRoom, finishRoom, finishBuilding, point, undo, reset, scan, pause, finish
    public var title: String {
        switch self {
        case .status: "Actualiser"; case .startRoom: "Scanner la pièce"; case .finishRoom: "Pièce finie"
        case .finishBuilding: "Terminer le plan"; case .point: "Prendre le point"; case .undo: "Annuler le point"; case .reset: "Nouvelle mesure"
        case .scan: "Scanner"; case .pause: "Pause"; case .finish: "Terminer"
        }
    }
    public var symbol: String {
        switch self {
        case .status: "arrow.clockwise"; case .startRoom: "viewfinder"; case .finishRoom: "checkmark"
        case .finishBuilding: "flag.checkered"; case .point: "plus"; case .undo: "arrow.uturn.backward"; case .reset: "arrow.counterclockwise"
        case .scan: "viewfinder"; case .pause: "pause.fill"; case .finish: "flag.checkered"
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
    public init(stage: Stage, title: String, detail: String, advice: String? = nil, isUrgent: Bool = false, commands: [SurveyCommand] = []) {
        self.stage = stage; self.title = title; self.detail = detail; self.advice = advice; self.isUrgent = isUrgent; self.commands = commands
    }
    public static let closed = SurveyStatus(stage: .closed, title: "Plan 3D", detail: "Sur l'iPhone, ouvrez l'onglet Scanner, puis choisissez ce que vous scannez.")
    /// Au-delà, le geste ne correspond plus à ce que l'utilisateur voyait.
    public static let timeToLive: TimeInterval = 8

    public enum Feel: Sendable, Equatable { case warning, done }
    /// Ce que le poignet doit sentir en passant d'un état au suivant.
    public func feel(after old: SurveyStatus?) -> Feel? {
        if isUrgent, old?.isUrgent != true || old?.advice != advice { return .warning }
        if old?.stage == .working, stage != .working { return .done }
        if stage == .measuring, old?.stage == .measuring, old?.commands.contains(.undo) == false, commands.contains(.undo) { return .done }
        return nil
    }
}
