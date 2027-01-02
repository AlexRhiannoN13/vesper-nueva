import Foundation

/// ¿Esto es una clave? Se usa antes de guardar un recuerdo y antes de mandar una búsqueda a internet.
/// Mira formatos reales de claves y las frases con las que la gente las pasa. No guarda ni muestra lo que encontró.
enum SecretGuard {
    /// Prefijos y formas públicas de credenciales conocidas.
    private static let shapes: [String] = [
        #"\bsk-[A-Za-z0-9_-]{16,}"#,                              // OpenAI, Anthropic y compatibles
        #"\b(?:gsk_|csk-|xai-|AQ\.)[A-Za-z0-9_-]{20,}"#,           // Groq, Cerebras, xAI y Google nuevas
        #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{12,}"#,               // Stripe
        #"\bgh[pousr]_[A-Za-z0-9]{20,}"#, #"\bgithub_(?:pat)_[A-Za-z0-9_]{20,}"#,
        #"\bglpat-[A-Za-z0-9_-]{16,}"#, #"\bhf_[A-Za-z0-9]{20,}"#,
        #"\bxox[abeoprs]-[A-Za-z0-9-]{10,}"#,                     // Slack
        #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,                        // AWS
        #"\bAIza[0-9A-Za-z_-]{30,}"#, #"\bya29\.[0-9A-Za-z_-]{20,}"#, // Google
        #"\bBSA[A-Za-z0-9_-]{20,}"#,                              // Brave
        #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}"#, // JWT
        #"-----BEGIN [A-Z ]*PRIVATE KEY"#,
        #"\b[a-z][a-z0-9+.-]*://[^\s/:@]+:[^\s/@]{3,}@"#          // usuario:clave@servidor
    ]
    private static let patterns: [NSRegularExpression] = shapes.compactMap { try? NSRegularExpression(pattern: $0) }

    /// «mi contraseña es …», «el pin del banco: 1234», «api key = …»
    private static let phrase = try? NSRegularExpression(pattern:
        #"\b(?:contrasena|password|passwd|clave|pin|token|api ?key|apikey|secret|codigo de seguridad|cvv|cvc)\b(?: (?:de|del|de la|para|para el|para la|mi|el|la|banco|home ?banking|wifi|wi-fi|tarjeta|correo|mail|gmail|cuenta|[a-z]{2,16})){0,4} ?(?:es|:|=|son) ?["'«]?(\S{3,})"#)

    /// Solo formas de claves de verdad. Para código, donde «token = …» es cosa de todos los días.
    static func holdsKey(_ text: String) -> Bool { patterns.contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil } }

    static func isSecret(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let lower = t.lowercased()
        if lower.contains("bearer ") || lower.contains("api token") || lower.contains("account id") { return true }
        let whole = NSRange(t.startIndex..., in: t)
        if patterns.contains(where: { $0.firstMatch(in: t, range: whole) != nil }) { return true }
        if hasCard(t) || hasSeedPhrase(lower) { return true }
        let folded = fold(t)
        if let phrase, let match = phrase.firstMatch(in: folded, range: NSRange(folded.startIndex..., in: folded)),
           let value = Range(match.range(at: 1), in: folded) {
            // «La clave es dormir bien» no es una clave: el valor tiene que parecer una.
            let candidate = String(folded[value]).trimmingCharacters(in: .punctuationCharacters)
            if candidate.contains(where: \.isNumber) || candidate.contains(where: { "!@#$%&*_-+=".contains($0) }) { return true }
        }
        return t.split(whereSeparator: \.isWhitespace).contains { looksRandom(String($0)) }
    }

    /// 32 caracteres o más mezclando letras y números sin forma de palabra, enlace ni archivo.
    private static func looksRandom(_ word: String) -> Bool {
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        guard core.count >= 32, core.count <= 200, !core.contains("/"), !core.contains("."),
              core.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-+=".contains($0)) }) else { return false }
        let digits = core.filter(\.isNumber).count
        guard digits >= 5, digits < core.count else { return false }
        return Set(core).count >= 12
    }

    /// Un número de tarjeta: 13 a 19 dígitos seguidos (con espacios o guiones) que cumplen Luhn.
    private static func hasCard(_ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\d)\d(?:[ -]?\d){12,18}(?!\d)"#) else { return false }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let digits = text[range].compactMap(\.wholeNumberValue)
            guard Set(digits).count > 1, let first = digits.first, (2...6).contains(first) || first == 3 else { continue }
            let sum = digits.reversed().enumerated().reduce(0) { total, item in
                let doubled = item.offset % 2 == 1 ? item.element * 2 : item.element
                return total + (doubled > 9 ? doubled - 9 : doubled)
            }
            if sum % 10 == 0 { return true }
        }
        return false
    }

    private static func hasSeedPhrase(_ lower: String) -> Bool {
        guard lower.contains("seed phrase") || lower.contains("frase semilla") || lower.contains("frase de recuperaci") else { return false }
        return lower.split(whereSeparator: \.isWhitespace).count >= 12
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }
}
