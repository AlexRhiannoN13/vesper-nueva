import Foundation

/// La prueba de velocidad de este iPhone: siempre los mismos textos, con acelerador y sin él, sin tocar las charlas.
/// El orden es con, sin, sin, con: así el calor, que crece todo el tiempo, pesa igual en los dos lados.
enum PhoneTest {
    enum Kind: String, CaseIterable, Sendable {
        case chat, summary, reason
        var title: String {
            switch self {
            case .chat: return "Charla"
            case .summary: return "Resumir"
            case .reason: return "Razonar"
            }
        }
        var prompt: String {
            switch self {
            case .chat: return "Contame en un par de párrafos cómo arrancarías a armar una huerta en un balcón chico: qué conviene plantar primero y qué cuidados pide."
            case .reason: return "Tres amigas salen de paseo. Ana lleva el doble de botellas que Bruna, y Carla lleva tres más que Bruna. Entre las tres llevan 19. ¿Cuántas lleva cada una? Explicá los pasos."
            case .summary: return "Resumí este texto en cinco puntos, con sus datos:\n\n" + PhoneTest.text
            }
        }
    }
    struct Step: Equatable, Sendable { var accelerated: Bool; var kind: Kind }
    static let steps: [Step] = [true, false, false, true].flatMap { on in Kind.allCases.map { Step(accelerated: on, kind: $0) } }
    static let maxTokens = 160

    /// Escrito para esta prueba.
    static let text = """
    La biblioteca del barrio abrió en 1962 en un galpón prestado, con 340 libros que juntaron los vecinos puerta a puerta. El primer año atendía solo los sábados y prestaba unos 25 libros por semana. En 1974 se mudó a la esquina de la plaza, a una casa de dos plantas que donó una maestra jubilada, y sumó una sala para chicos con mesas bajas y una alfombra verde.
    Durante la inundación de 1985 el agua llegó a los 80 centímetros. Se perdieron 1.200 libros y casi todo el mobiliario. Los vecinos secaron con ventiladores los que se podían salvar, y en cuatro meses la biblioteca volvió a abrir con estantes de metal, más altos, que son los que se usan todavía.
    Hoy tiene 18.500 libros, 2.300 socios y siete voluntarios. Presta unos 900 libros por mes, sobre todo novelas y libros de texto. Los martes hay un taller de lectura en voz alta para personas con poca vista, y los jueves apoyo escolar gratuito para unos 45 chicos. La sala de computadoras, con doce máquinas, se usa más en marzo y en noviembre.
    El problema más urgente es el techo. Tiene goteras en la planta alta y arreglarlo cuesta 6 millones de pesos. La comisión ya juntó 3,8 millones con rifas y una cena, y el municipio prometió poner 1,5 millones si la obra empieza antes de julio. Faltan 700.000 pesos. Si no se llega, la sala de chicos va a pasar por un tiempo a la planta baja, donde entra la mitad de las mesas.
    """

    struct Row: Sendable { var step: Step; var metrics: GenerationMetrics }

    struct Facts: Sendable {
        var version: String
        var phone: String
        var model: String
        var bytes: Int64
        var context: Int
        var precision: String
        var draft: DraftKind
        /// Segundos en cargar, con acelerador y sin él.
        var loadOn: Double
        var loadOff: Double
        var charging: Bool
    }

    /// Tokens por segundo de verdad: todos los tokens sobre todo el tiempo, no el promedio de los promedios.
    static func speed(_ rows: [Row]) -> Double? {
        var tokens = 0.0, seconds = 0.0
        for row in rows {
            guard let n = row.metrics.generatedTokens, n > 0, let rate = row.metrics.generationTPS, rate > 0 else { continue }
            tokens += Double(n)
            seconds += Double(n) / rate
        }
        return seconds > 0 ? tokens / seconds : nil
    }

    static func report(_ rows: [Row], facts: Facts) -> String {
        func number(_ x: Double?, _ digits: Int = 1) -> String {
            x.map { String(format: "%.\(digits)f", $0).replacingOccurrences(of: ".", with: ",") } ?? "N/D"
        }
        let on = rows.filter { $0.step.accelerated }, off = rows.filter { !$0.step.accelerated }
        let heat = ["normal", "templado", "caliente", "crítico"]
        func name(_ n: Int?) -> String { n.flatMap { heat.indices.contains($0) ? heat[$0] : nil } ?? "N/D" }
        let helper: String
        switch facts.draft {
        case .assistant: helper = "acelerador de Gemma 4"
        case .builtin: helper = "capas propias del modelo"
        case .echo: helper = "solo repetición: este modelo no tiene acelerador puesto"
        case .off: helper = "ninguno"
        }
        var out = ["VESPER \(facts.version) · prueba de velocidad",
                   "\(facts.phone) · \(facts.charging ? "enchufado" : "a batería")",
                   "\(facts.model) · \(ByteFormat.short(facts.bytes)) · contexto \(facts.context) · \(facts.precision)",
                   "Acelerador: \(helper)", "", "Escribiendo, en tokens por segundo (con / sin acelerador):"]
        for kind in Kind.allCases {
            out.append("\(kind.title): \(number(speed(on.filter { $0.step.kind == kind }))) / \(number(speed(off.filter { $0.step.kind == kind })))")
        }
        let a = speed(on), b = speed(off)
        var total = "Total: \(number(a)) / \(number(b))"
        if let a, let b, b > 0 { total += " (\(a >= b ? "+" : "−")\(number(abs(a / b - 1) * 100, 0)) %)" }
        out.append(total)
        let proposed = on.compactMap(\.metrics.draftProposed).reduce(0, +), accepted = on.compactMap(\.metrics.draftAccepted).reduce(0, +)
        if proposed > 0 { out.append("Acertó \(accepted) de \(proposed) palabras propuestas") }
        out.append("")
        let reads = rows.filter { $0.step.kind == .summary }
        out.append("Leyendo: \(number(middle(reads.compactMap(\.metrics.prefillTPS)), 0)) tokens por segundo")
        out.append("Primera palabra en charla: \(number(middle(rows.filter { $0.step.kind == .chat }.compactMap(\.metrics.firstTokenMs)).map { $0 / 1000 })) s")
        out.append("Cargar el modelo: \(number(facts.loadOn)) s con acelerador, \(number(facts.loadOff)) s sin él")
        func memory(_ part: [Row]) -> String {
            let peak = part.compactMap(\.metrics.footprintSampledPeakBytes).max().flatMap { Int64(exactly: $0) }
            let free = part.compactMap(\.metrics.duringMinBytes).min()
            return "\(peak.map(ByteFormat.short) ?? "N/D") usados, \(free.map(ByteFormat.short) ?? "N/D") libres"
        }
        out.append("Memoria con acelerador: \(memory(on))")
        out.append("Memoria sin acelerador: \(memory(off))")
        out.append("Temperatura: \(name(rows.first?.metrics.thermalStart)) al empezar, \(name(rows.compactMap(\.metrics.thermalMaxObserved).max())) como máximo")
        return out.joined(separator: "\n")
    }

    static func middle(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted(), n = v.count
        return n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2
    }
}
