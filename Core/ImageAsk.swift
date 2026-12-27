import Foundation

/// Pedido de crear una imagen. Lo lee la app, no el modelo.
/// Hace falta una orden al principio y un objeto que sea una imagen. «¿Cómo pinta el finde?» y
/// «hace dos años saqué una foto» no son pedidos.
enum ImageAsk {
    private static let makers: Set<String> = [
        "creame", "crea", "crear", "crearme", "crees", "generame", "genera", "generar", "generarme", "generes",
        "haceme", "hace", "hacer", "hacerme", "hagas", "hazme", "haz", "armame", "arma", "armar", "mostrame", "ilustrame", "ilustra", "disename", "disena"
    ]
    private static let drawers: Set<String> = ["dibujame", "dibuja", "dibujar", "dibujarme", "dibujes", "pintame", "pintar", "pintarme", "pintes"]
    private static let nouns: Set<String> = ["imagen", "foto", "dibujo", "ilustracion", "fotografia", "retrato", "pintura"]
    private static let articles: Set<String> = ["una", "un", "la", "el", "otra", "otro", "esta", "este", "nueva", "nuevo"]
    /// «Imagen de marca» no es una imagen.
    private static let idioms: Set<String> = ["marca", "empresa", "disco", "sistema", "backup"]
    private static let bridges: Set<String> = ["que", "me", "te", "gustaria", "si"]

    static func extract(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 4000 else { return nil }
        let pieces = RequestShape.pieces(trimmed)
        let words = pieces.map(\.folded)
        guard words.count >= 2 else { return nil }

        var at = RequestShape.leadIndex(words)
        // «¿Podés crear…?», «quiero que me hagas…», «me gustaría que generes…»
        var softened = false
        while at < words.count, RequestShape.softeners.contains(words[at]) || bridges.contains(words[at]) {
            if RequestShape.questions.contains(words[at]) && !softened && words[at] != "que" { return nil }
            softened = softened || RequestShape.softeners.contains(words[at]) || words[at] == "gustaria"
            at += 1
        }
        guard at < words.count - 1 else { return nil }
        if at > 0, words[at - 1] == "que", !softened { return nil }

        let verb = words[at]
        let written = String(trimmed[pieces[at].range]).lowercased()
        let draws = drawers.contains(verb) || (verb == "pinta" && written.hasSuffix("á"))
        guard draws || makers.contains(verb) else { return nil }

        var next = at + 1
        while next < words.count, articles.contains(words[next]) { next += 1 }
        guard next < words.count else { return nil }

        if nouns.contains(words[next]) {
            var start = next + 1
            guard start < words.count else { return nil }
            if ["de", "del", "con", "sobre"].contains(words[start]) {
                if start + 1 < words.count, idioms.contains(words[start + 1]) { return nil }
                if words[start] == "de" { start += 1 }
                guard start < words.count else { return nil }
                return prompt(trimmed, from: pieces[start].range.lowerBound, minimum: 2)
            }
            // «Crear una imagen cinematográfica de un refugio»: hay pedido, pero no dice «imagen de».
            return prompt(trimmed, from: pieces[start].range.lowerBound, minimum: 8)
        }
        // «Dibujame un faro»: el verbo ya dice que es un dibujo.
        guard draws else { return nil }
        return prompt(trimmed, from: pieces[at + 1].range.lowerBound, minimum: 2)
    }

    private static func prompt(_ text: String, from index: String.Index, minimum: Int) -> String? {
        let clean = String(text[index...]).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return clean.count >= minimum ? String(clean.prefix(2000)) : nil
    }
}
