import Foundation

/// Pedido de crear una imagen. Lo lee la app, no el modelo.
enum ImageAsk {
    static func extract(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 4000 else { return nil }
        let folded = SecretGuard.fold(trimmed)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count >= 2 else { return nil }
        let verbs: Set<String> = ["creame", "crea", "crear", "generame", "genera", "generar", "haceme", "hace", "hazme", "haz", "dibujame", "dibuja", "pintame", "pinta"]
        guard words.contains(where: { verbs.contains($0) }) else { return nil }
        let draws = words.contains { ["dibujame", "dibuja", "pintame", "pinta"].contains($0) }
        let picture = folded.contains("imagen") || folded.contains("foto") || folded.contains("dibujo") || draws
        guard picture else { return nil }
        let markers = ["imagen de ", "foto de ", "dibujo de ", "imagen: ", "foto: "]
        if let marker = markers.first(where: { folded.contains($0) }), let range = folded.range(of: marker) {
            let prompt = Self.tail(trimmed, folded: folded, after: range.upperBound)
            return prompt.count >= 2 ? prompt : nil
        }
        if draws, let verb = ["dibujame", "dibuja", "pintame", "pinta"].first(where: { folded.contains($0 + " ") }), let range = folded.range(of: verb + " ") {
            let prompt = Self.tail(trimmed, folded: folded, after: range.upperBound)
            return prompt.count >= 2 ? prompt : nil
        }
        return nil
    }

    private static func tail(_ original: String, folded: String, after end: String.Index) -> String {
        let offset = folded.distance(from: folded.startIndex, to: end)
        let source: String
        if folded.count == original.count, let start = original.index(original.startIndex, offsetBy: offset, limitedBy: original.endIndex) {
            source = String(original[start...])
        } else {
            source = String(folded[end...])
        }
        let prompt = source.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return String(prompt.prefix(2000))
    }
}
