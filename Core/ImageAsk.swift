import Foundation

/// Pedido de crear una imagen. Lo lee la app, no el modelo.
enum ImageAsk {
    static func extract(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = SecretGuard.fold(trimmed)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count >= 2, words.count <= 80 else { return nil }
        let verbs: Set<String> = ["creame", "crea", "crear", "generame", "genera", "generar", "haceme", "hace", "dibujame", "dibuja", "pintame", "pinta"]
        guard words.contains(where: { verbs.contains($0) }) else { return nil }
        let draws = words.contains { ["dibujame", "dibuja", "pintame", "pinta"].contains($0) }
        let picture = folded.contains("imagen") || folded.contains("foto") || folded.contains("dibujo") || draws
        guard picture else { return nil }
        guard folded.count == trimmed.count else { return nil }
        let markers = ["imagen de ", "foto de ", "dibujo de ", "imagen: ", "foto: "]
        if let marker = markers.first(where: { folded.contains($0) }), let range = folded.range(of: marker) {
            let offset = folded.distance(from: folded.startIndex, to: range.upperBound)
            guard let start = trimmed.index(trimmed.startIndex, offsetBy: offset, limitedBy: trimmed.endIndex) else { return nil }
            let prompt = trimmed[start...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            return prompt.count >= 2 ? String(prompt) : nil
        }
        if draws, let verb = ["dibujame", "dibuja", "pintame", "pinta"].first(where: { folded.contains($0 + " ") }), let range = folded.range(of: verb + " ") {
            let offset = folded.distance(from: folded.startIndex, to: range.upperBound)
            guard let start = trimmed.index(trimmed.startIndex, offsetBy: offset, limitedBy: trimmed.endIndex) else { return nil }
            let prompt = trimmed[start...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            return prompt.count >= 2 ? String(prompt) : nil
        }
        return nil
    }
}
