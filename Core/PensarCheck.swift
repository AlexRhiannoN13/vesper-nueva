import Foundation

/// Después de cerrar el pensamiento por su tope, no se lo vuelve a seguir.
/// Si en unos pocos tokens no aparece texto visible, se para: no se gasta el resto del contexto.
enum ThoughtBudget {
    static let visibleGrace = 64

    static func shouldStop(alreadyCapped: Bool, backInThought: Bool, answerTokens: Int, visibleEmpty: Bool) -> Bool {
        guard alreadyCapped else { return false }
        if backInThought { return true }
        return visibleEmpty && answerTokens >= visibleGrace
    }
}

/// Reglas de Pensar+ (build 5). No cambian la persona ni el modo normal: solo se suman al sistema
/// cuando el pensamiento de Gemma 4 está realmente encendido.
enum PensarBrief {
    static let marker = "Pensar+: comprobación antes de responder."

    /// La comprobación son estas líneas, en el pensamiento, antes del texto visible.
    /// Decir «verifiqué» no cuenta.
    static let text = """
    \(marker)
    Si la pregunta no tiene condiciones ni pide una solución, respondé directo y no armes el bloque.
    Si las tiene, la comprobación se escribe en el pensamiento y se termina antes de la respuesta. Decir «verifiqué» no cuenta: cuentan las líneas.
    - Anotá cada restricción como C1, C2, C3… No sueltes ninguna mientras mirás otra.
    - Contra la respuesta que vas a dar, una línea por condición: «C1: cumple» o «C1: no cumple», y por qué, citando esa condición.
    - Si vas a decir que la solución es única, una línea por alternativa rechazada: «ALT: … no sirve porque falla Ck».
    - Si ninguna combinación cierra, no inventes una solución.
    - Si no terminaste todas las líneas, no la presentes como exhaustiva: decí que la verificación está incompleta.
    Cerrá el pensamiento con este bloque y recién después escribí la respuesta, igual al cierre:
    COMPROBACION
    condiciones: N
    revisadas: N
    cierre: unica
    El cierre es una sola de estas palabras: unica, ninguna, no-unica, incompleta.
    """

    static func append(_ system: String) -> String {
        if system.contains(marker) { return system }
        return system + "\n" + text
    }
}

/// Mira el pensamiento, no la promesa. Si la respuesta afirma una solución única, que no hay solución
/// o que revisó todo, y el pensamiento no tiene la comprobación hecha, la app lo dice.
enum PensarAudit {
    static let notice = "Pensar+ no terminó la comprobación antes de responder. Lo anterior no es una demostración exhaustiva."

    /// `nil` si no hace falta un aviso. El texto del aviso es de la app, no del modelo.
    static func notice(thought: String, visible: String, thinkingCapped: Bool) -> String? {
        let claims = claims(in: visible)
        if claims.isEmpty { return nil }
        // Si ya dijo que no terminó, y no afirma una solución única ni que no hay solución, no se le suma otro aviso.
        if admitsGap(visible), !claims.contains(.unique), !claims.contains(.none) { return nil }
        // Pensamiento cortado en el tope y sin el bloque entero: la comprobación no llegó a hacerse.
        if thinkingCapped, !blockIsWhole(thought) { return Self.notice }
        return complete(thought: thought, claims: claims) ? nil : Self.notice
    }

    private static func complete(thought: String, claims: Set<Claim>) -> Bool {
        guard blockIsWhole(thought), let block = parse(thought) else { return false }
        if block.cierre == "incompleta" { return false }
        if claims.contains(.unique), block.cierre != "unica" || !discards(thought) { return false }
        if claims.contains(.none), block.cierre != "ninguna" || !showsFailure(thought) { return false }
        return true
    }

    /// El bloque y una línea juzgada por cada condición, sin huecos.
    private static func blockIsWhole(_ thought: String) -> Bool {
        guard let block = parse(thought), block.condiciones >= 1, block.revisadas == block.condiciones else { return false }
        return judged(thought) == Set(1...block.condiciones)
    }

    private struct Block {
        var condiciones: Int
        var revisadas: Int
        var cierre: String
    }

    private static func parse(_ thought: String) -> Block? {
        let folded = fold(thought)
        guard let range = folded.range(of: "comprobacion") else { return nil }
        let tail = folded[range.lowerBound...]
        guard let condiciones = value(after: "condiciones:", in: tail),
              let revisadas = value(after: "revisadas:", in: tail),
              let cierre = cierre(in: tail) else { return nil }
        return Block(condiciones: condiciones, revisadas: revisadas, cierre: cierre)
    }

    private static func value(after label: String, in text: Substring) -> Int? {
        guard let r = text.range(of: label) else { return nil }
        let rest = text[r.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
        let digits = rest.prefix(while: { $0.isNumber })
        return Int(digits)
    }

    private static func cierre(in text: Substring) -> String? {
        guard let r = text.range(of: "cierre:") else { return nil }
        let rest = text[r.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
        let allowed = ["no-unica", "incompleta", "unica", "ninguna"]
        return allowed.first { rest.hasPrefix($0) }
    }

    private static func judged(_ thought: String) -> Set<Int> {
        var ids = Set<Int>()
        for raw in thought.split(whereSeparator: \.isNewline) {
            let line = fold(String(raw))
            guard let c = line.firstIndex(of: "c"), line[c...].hasPrefix("c") else { continue }
            let after = line[line.index(after: c)...]
            let digits = after.prefix(while: \.isNumber)
            guard !digits.isEmpty, after.dropFirst(digits.count).first == ":" else { continue }
            guard line.contains("cumple") else { continue }
            if let n = Int(digits) { ids.insert(n) }
        }
        return ids
    }

    private static func discards(_ thought: String) -> Bool {
        fold(thought).contains("alt:") && fold(thought).contains("no sirve")
    }

    private static func showsFailure(_ thought: String) -> Bool {
        let t = fold(thought)
        return t.contains("no cumple") || t.contains("no sirve")
    }

    private enum Claim { case unique, none, exhaustive }

    private static func claims(in visible: String) -> Set<Claim> {
        let t = fold(visible)
        var set = Set<Claim>()
        if t.contains("unica solucion") || t.contains("es la unica") || t.contains("solucion unica") || t.contains("solo hay una") {
            set.insert(.unique)
        }
        if t.contains("no hay solucion") || t.contains("no existe solucion") || t.contains("no existe una solucion")
            || t.contains("ninguna combinacion") {
            set.insert(.none)
        }
        if t.contains("todas las combinaciones") || t.contains("analice todas") || t.contains("revise todas")
            || t.contains("descarte todas") || t.contains("demostracion exhaustiva") {
            set.insert(.exhaustive)
        }
        return set
    }

    private static func admitsGap(_ visible: String) -> Bool {
        let t = fold(visible)
        return t.contains("verificacion incompleta") || t.contains("comprobacion incompleta")
            || t.contains("no termine de comprobar") || t.contains("no es exhaustiva") || t.contains("no pude verificar")
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }
}
