import Foundation
import Survey
import WatchBridge

extension WristPlan {
    /// Le dessin envoyé à la montre, avec la place de l'iPhone. `aim` en radians, depuis -z vers x.
    func chart(eye: V2, aim: Double, share: Double?) -> SurveyChart {
        func cm(_ v: Double) -> Int { v.isFinite ? Int((v * 100).rounded()) : 0 }
        func line(_ l: (V2, V2)) -> SurveyChart.Line { .init(cm(l.0.x), cm(l.0.y), cm(l.1.x), cm(l.1.y)) }
        func list(_ p: [V2]) -> [Int] { p.flatMap { [cm($0.x), cm($0.y)] } }
        // Arrondis : une main qui tremble ne doit pas envoyer un message à chaque image.
        let turn = aim.isFinite ? Int((aim * 180 / .pi / 5).rounded()) * 5 : 0
        return SurveyChart(walls: walls.map(line), openings: openings.map(line), missing: missing.map(line), items: items.map(list), floor: list(floor), gaps: list(gaps),
                           tile: cm(Self.tile), x: cm(eye.x) / 10 * 10, y: cm(eye.y) / 10 * 10, aim: turn, share: share.map { Int(($0 * 100).rounded(.down)) })
    }
}
