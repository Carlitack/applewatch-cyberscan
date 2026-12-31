// Écrit le texte lisible sur une image, une ligne par bloc : une capture dit ce que l'utilisateur voit vraiment.
// Usage : swiftc Scripts/read-text.swift -o lire && ./lire capture.png
import Foundation
import Vision

let request = VNRecognizeTextRequest()
request.recognitionLanguages = ["fr-FR"]
try VNImageRequestHandler(url: URL(fileURLWithPath: CommandLine.arguments[1])).perform([request])
for block in request.results ?? [] {
    if let text = block.topCandidates(1).first?.string { print(text) }
}
