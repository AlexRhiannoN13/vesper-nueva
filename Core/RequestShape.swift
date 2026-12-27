import Foundation

/// La forma de un pedido en rioplatense: dónde empieza de verdad y si es una orden, una pregunta o un relato.
/// La usan los lectores de imagen, búsqueda y agenda, para que una charla común no dispare nada.
enum RequestShape {
    /// Lo que se dice antes del pedido y no cambia qué se pide.
    static let fillers: Set<String> = ["hola", "buenas", "che", "vesper", "por", "favor", "bueno", "dale", "ahora", "ok", "listo",
                                       "entonces", "ey", "a", "ver", "y", "gracias"]
    static let questions: Set<String> = ["que", "como", "cuando", "cuanto", "cuanta", "cuantos", "cuantas", "quien", "quienes", "donde", "cual", "cuales", "porque"]
    static let past: Set<String> = ["ayer", "anoche", "anteayer", "tuve", "tuvo", "tuvimos", "tuvieron", "fue", "fui", "fuimos", "estuvo", "estuve", "hubo",
                                    "habia", "era", "tenia", "pasada", "pasado"]
    /// Pedir con vueltas: «podés…», «quiero que…».
    static let softeners: Set<String> = ["podes", "podrias", "puedes", "podras", "quiero", "quisiera", "necesito", "querria"]

    static func words(_ text: String) -> [String] {
        SecretGuard.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Índice de la primera palabra del pedido.
    static func leadIndex(_ words: [String]) -> Int {
        var index = 0
        while index < words.count - 1, fillers.contains(words[index]) { index += 1 }
        return index
    }

    static func lead(_ words: [String]) -> [String] { Array(words.dropFirst(leadIndex(words))) }

    static func asksSomething(_ lead: [String]) -> Bool {
        guard let first = lead.first else { return false }
        if questions.contains(first) { return true }
        // «por qué», «para qué», «a qué hora», «con quién»
        return lead.count > 1 && ["por", "para", "a", "con", "de", "en", "hasta", "desde"].contains(first) && questions.contains(lead[1])
    }

    static func tellsThePast(_ words: [String]) -> Bool {
        for (index, word) in words.enumerated() where past.contains(word) {
            // «pasado mañana» es futuro.
            if word == "pasado", index + 1 < words.count, words[index + 1] == "manana" { continue }
            return true
        }
        return false
    }

    /// Las palabras del texto original con su versión sin tildes, para poder cortar sin perder mayúsculas ni acentos.
    static func pieces(_ raw: String) -> [(range: Range<String.Index>, folded: String)] {
        var out: [(Range<String.Index>, String)] = []
        var index = raw.startIndex
        while index < raw.endIndex {
            guard raw[index].isLetter || raw[index].isNumber else { index = raw.index(after: index); continue }
            let start = index
            while index < raw.endIndex, raw[index].isLetter || raw[index].isNumber { index = raw.index(after: index) }
            out.append((start..<index, SecretGuard.fold(String(raw[start..<index]))))
        }
        return out
    }
}
