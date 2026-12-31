import Foundation

/// ¿La pregunta es sobre la vida de la persona o es de cultura general? «¿Qué es pilates?» no tiene que traer que hace pilates.
/// Solo mira la forma de la frase, sin el modelo. No decide sola: sube la vara para traer un recuerdo.
enum AskKind {
    private static let mine: Set<String> = [
        "me", "mi", "mis", "mio", "mia", "mios", "mias", "conmigo", "nos", "nuestro", "nuestra", "nuestros", "nuestras", "yo",
        "tengo", "tenia", "tuve", "teniamos", "estoy", "estaba", "voy", "iba", "fui", "vamos", "ibamos", "hago", "hacia", "hice", "puedo", "quiero", "queria",
        "necesito", "debo", "soy", "era", "vivo", "trabajo", "toco", "uso", "gasto", "pago", "guardo", "prefiero", "dejo", "compro", "invito"
    ]
    private static let chat: Set<String> = [
        "hola", "buenas", "buenos", "buen", "dia", "dias", "tardes", "noches", "gracias", "ok", "dale", "perfecto", "genial", "barbaro", "listo", "chau", "hasta", "manana",
        "luego", "bien", "todo", "che", "que", "tal", "como", "estas", "andas", "va", "re", "muy", "sos", "amable", "me", "sirvio", "buenisimo", "joya", "excelente", "vesper", "y", "vos"
    ]
    private static let make: Set<String> = [
        "escribi", "escribime", "redacta", "redactame", "traduci", "traducime", "inventa", "inventame", "resumi", "resumime", "corregi", "corregime",
        "ordena", "ordename", "arma", "armame", "calcula", "calculame", "explica", "explicame"
    ]
    private static let openers: Set<String> = ["che", "bueno", "y", "a", "ver", "hola", "vesper", "porfa"]
    private static let known = [
        "que (es|son|significa|quiere decir|diferencia|hace un|hace una|opinas|pensas)", "como (se|funciona|funcionan|es un|es una)",
        "quien (invento|escribio|pinto|gano|descubrio|fue)", "cual (es|fue) (la|el) (mejor|peor|capital|mas|primer|primera|unico|unica|pais|planeta|rio|idioma)", "cuanto (mide|pesa|vale un|vale una|es)",
        "cuant[oa]s? [a-z0-9]+ (tiene|tienen|lleva|llevan|son|entran|hay)", "por que (los|las|el cielo|el sol|el mar)", "es (malo|bueno|verdad)",
        "(decime|dame|contame) (un|una|dos|tres|sinonimos|ideas|la historia|la capital)"
    ].joined(separator: "|")

    /// Un saludo o un gracias: no hay nada que buscar.
    static func isSmallTalk(_ text: String) -> Bool {
        let words = RequestShape.words(text)
        return !words.isEmpty && words.allSatisfy { chat.contains($0) || ($0.hasPrefix("jaj") && $0.allSatisfy { "ja".contains($0) }) }
    }

    static func isGeneral(_ text: String) -> Bool {
        let words = Array(RequestShape.words(text).drop { openers.contains($0) })
        guard let first = words.first else { return true }
        if make.contains(first) { return true }
        if isPersonal(text) { return false }
        let plain = words.joined(separator: " ")
        // De una persona, casi siempre conocida.
        if plain.hasPrefix("como se llama ") || plain.hasPrefix("cuantos anos tiene ") { return false }
        return plain.range(of: "^(\(known))( |$)", options: .regularExpression) != nil
    }

    static func isPersonal(_ text: String) -> Bool {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { raw in
            let word = SecretGuard.fold(String(raw))
            if mine.contains(word) { return true }
            // «cambié», «dejé»: pasado en primera persona. «pensábamos», «comemos»: nosotros.
            if raw.precomposedStringWithCanonicalMapping.hasSuffix("é"), raw.count >= 4, !["cafe", "porque", "bebe", "comite"].contains(word) { return true }
            return word.count >= 6 && ["amos", "emos", "imos"].contains { word.hasSuffix($0) }
        }
    }
}
