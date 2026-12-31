import Foundation

/// Algo que la app propone y que la persona confirma con un toque o diciendo que sí.
/// El modelo puede sugerirlo; nunca lo ejecuta. Se guarda en el mensaje, sin fechas ambiguas.
struct ActionProposal: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case search, image, alarm, reminder, event, shift, memory }
    enum State: String, Codable, Sendable { case pending, accepted, rejected }
    var kind: Kind
    var state: State = .pending
    /// Lo que se va a ejecutar: consulta, descripción de la imagen, pedido de agenda ya validado o dato a anotar.
    var payload: String
    /// Grupo de memoria, si corresponde.
    var group: String? = nil
    /// La pregunta que se muestra. La arma la app con datos ya validados.
    var question: String
    /// Segundos desde 1970 de cuando se pidió: «en 10 minutos» se cuenta desde ahí.
    var askedAt: Double

    /// Sale del iPhone si se acepta (depende también del motor de imágenes elegido).
    var usesInternet: Bool { kind == .search }

    /// El mensaje es la pregunta misma (herramientas) y no una respuesta con una propuesta colgada (memoria).
    /// Solo en ese caso un «sí» escrito o dicho la contesta.
    func isQuestion(in message: ChatMessage) -> Bool { message.text == question }
}

/// Lo que devuelve el modelo auxiliar: un JSON con forma fija. Es una sugerencia, no una orden.
struct ToolDecision: Codable, Equatable, Sendable {
    enum Action: String, Codable, CaseIterable, Sendable {
        case none = "ninguna", search = "buscar", image = "imagen", alarm = "alarma"
        case reminder = "recordatorio", event = "evento", shift = "mover", memory = "memorizar"
    }
    var action: Action
    var what: String
    var when: String
    var sure: Bool

    private enum CodingKeys: String, CodingKey { case action = "accion", what = "que", when = "cuando", sure = "seguro" }

    init(action: Action, what: String, when: String, sure: Bool) { self.action = action; self.what = what; self.when = when; self.sure = sure }

    /// «ninguna» viene sola: no hay nada más que escribir ni que esperar.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        action = try box.decode(Action.self, forKey: .action)
        what = try box.decodeIfPresent(String.self, forKey: .what) ?? ""
        when = try box.decodeIfPresent(String.self, forKey: .when) ?? ""
        sure = try box.decodeIfPresent(Bool.self, forKey: .sure) ?? false
    }

    /// Acepta el JSON aunque venga con texto alrededor; si no cierra, `nil`.
    static func parse(_ raw: String) -> ToolDecision? {
        guard let open = raw.firstIndex(of: "{"), let close = raw.lastIndex(of: "}"), open < close else { return nil }
        return try? JSONDecoder().decode(ToolDecision.self, from: Data(raw[open...close].utf8))
    }
}

enum ToolRouter {
    /// Fuerza la forma del JSON en llama.cpp: el modelo no puede escribir otra cosa.
    static let grammar = #"""
    root ::= "{\"accion\":\"ninguna\"}" | "{\"accion\":" accion ",\"que\":" texto ",\"cuando\":" texto ",\"seguro\":" logico "}"
    accion ::= "\"buscar\"" | "\"imagen\"" | "\"alarma\"" | "\"recordatorio\"" | "\"evento\"" | "\"mover\"" | "\"memorizar\""
    texto ::= "\"" letra{0,240} "\""
    letra ::= [^"\\\x00-\x1F]
    logico ::= "true" | "false"
    """#

    static let instructions = """
    Clasificás un mensaje para la app VESPER. No lo contestás. Devolvés solo un JSON con accion, que, cuando y seguro.
    accion:
    - buscar: pide datos actuales o que haya que mirar en internet (precios, noticias, clima, resultados, horarios de lugares).
    - imagen: pide crear un dibujo, una foto o una ilustración nueva.
    - alarma: pide que lo despierten o que suene a una hora.
    - recordatorio: pide que le recuerden hacer algo.
    - evento: pide anotar algo en el calendario con día u hora.
    - mover: pide cambiar de hora algo que ya está en el calendario.
    - memorizar: pide que VESPER recuerde un dato para siempre.
    - ninguna: cualquier otra cosa. Contar algo, opinar, preguntar o charlar es ninguna. En ese caso el JSON lleva solo accion.
    que: copiá del mensaje el asunto, sin inventar. cuando: copiá del mensaje el día y la hora, o dejalo vacío.
    seguro: true solo si el pedido es claro. Si dudás, accion ninguna.
    """

    /// Pocos ejemplos, para modelos chicos.
    static let examples: [(String, String)] = [
        ("no me dejes olvidar de llamar al plomero mañana a las 10", #"{"accion":"recordatorio","que":"llamar al plomero","cuando":"mañana a las 10","seguro":true}"#),
        ("ayer fui al dentista y me dolió", #"{"accion":"ninguna"}"#),
        ("¿a cuánto está el dólar hoy?", #"{"accion":"buscar","que":"a cuánto está el dólar hoy","cuando":"","seguro":true}"#)
    ]

    static func prompt(for text: String) -> String {
        examples.map { "Mensaje: \($0.0)\nJSON: \($0.1)" }.joined(separator: "\n") + "\nMensaje: \(text.replacingOccurrences(of: "\n", with: " "))\nJSON: "
    }

    // MARK: Cuándo vale la pena preguntarle al modelo

    private static let cues: [String] = [
        "avisame", "avisarme", "avises", "acord", "recorda", "recuerd", "olvid", "alarma", "despert", "despiert", "agend", "calendario", "turno",
        "reunion", "cita", "busc", "averigu", "googl", "internet", "noticia", "clima", "pronostico", "llueve", "lluvia", "cotiza", "dolar", "precio",
        "cuanto sale", "cuanto esta", "quien gano", "resultado", "a que hora abre", "a que hora cierra", "a que hora juega", "cuando juega",
        "imagen", "dibuj", "ilustra", "foto", "logo", "memoriz", "anota", "tene en cuenta", "guarda", "programa", "mueve", "movel", "movem", "reprogram"
    ]

    private static let imageCues: Set<String> = ["imagen", "dibuj", "ilustra", "foto", "logo"]

    /// Barato y sin modelo: la mayoría de los mensajes no pasa de acá y no pierde tiempo.
    static func worthAsking(_ text: String) -> Bool {
        let folded = SecretGuard.fold(text)
        var words = RequestShape.words(text)
        // «Me acordé de que mañana juega Boca» cuenta algo. «Haceme que me acorde de comprar pan» es un pedido.
        if let at = words.firstIndex(where: ["acorde", "acordaba", "acordamos"].contains), at > 0, ["me", "nos"].contains(words[at - 1]), at < 2 || words[at - 2] != "que" { words.remove(at: at) }
        guard (2...60).contains(words.count) else { return false }
        let found = cues.filter { cue in cue.contains(" ") ? folded.contains(cue) : words.contains { $0.hasPrefix(cue) } }
        // «Ayer saqué una foto hermosa»: nombra una imagen sin pedir ninguna. Preguntarle al modelo sería esperar para nada.
        if !found.isEmpty, found.allSatisfy(imageCues.contains) { return asksForAnImage(text) }
        return !found.isEmpty
    }

    // MARK: Validación

    /// Convierte la sugerencia en una propuesta ejecutable, o en nada. Todo lo que muestre tiene que estar en el mensaje.
    static func validate(_ decision: ToolDecision, message: String, now: Date, timeZone: TimeZone) -> ActionProposal? {
        guard decision.sure, decision.action != .none, !SecretGuard.isSecret(message) else { return nil }
        var what = clean(decision.what)
        let when = clean(decision.when)
        // «Despertarme» no está en «necesito que me despiertes», y una alarma no necesita nombre.
        if decision.action == .alarm, !grounded(what, in: message, share: 0.75) || SecretGuard.fold(what).hasPrefix("desp") { what = "" }
        guard grounded(what, in: message, share: 0.75), grounded(when, in: message, share: 1) else { return nil }
        let asked = now.timeIntervalSince1970
        switch decision.action {
        case .none: return nil
        case .search:
            guard RequestShape.words(what).count >= 1, what.count >= 3 else { return nil }
            return ActionProposal(kind: .search, payload: what, question: "¿Busco en internet «\(short(what))»?", askedAt: asked)
        case .image:
            // «Ayer saqué una foto hermosa» cuenta algo; no pide ninguna imagen.
            guard what.count >= 3, asksForAnImage(message) else { return nil }
            return ActionProposal(kind: .image, payload: what, question: "¿Creo una imagen de «\(short(what))»?", askedAt: asked)
        case .memory:
            guard what.count >= 5 else { return nil }
            let group = MemoryTitle.guess(what)
            return ActionProposal(kind: .memory, payload: what, group: group, question: "¿Lo anoto en \(group)? «\(short(what))»", askedAt: asked)
        case .alarm, .reminder, .event, .shift:
            return agenda(decision.action, what: what, when: when, now: now, timeZone: timeZone)
        }
    }

    private static let wishes = ["cre", "hace", "hag", "dibuj", "gener", "quier", "quisier", "mostra", "imagin", "ilustr", "arma", "disen", "pinta", "necesit", "pode", "podri", "gustaria", "dame"]

    private static func asksForAnImage(_ message: String) -> Bool {
        RequestShape.words(message).contains { word in wishes.contains(where: word.hasPrefix) }
    }

    /// La hora no la decide el modelo: el pedido se vuelve a leer con el mismo lector de siempre.
    private static func agenda(_ action: ToolDecision.Action, what: String, when: String, now: Date, timeZone: TimeZone) -> ActionProposal? {
        let kind: ActionProposal.Kind
        let request: String
        let name = what.replacingOccurrences(of: "\"", with: "")
        switch action {
        case .alarm:
            kind = .alarm
            request = "poneme una alarma \(when)" + (name.isEmpty ? "" : " con el nombre \"\(name)\"")
        case .reminder:
            guard !name.isEmpty else { return nil }
            kind = .reminder
            request = "recordame \"\(name)\" \(when)"
        case .event:
            guard !name.isEmpty else { return nil }
            kind = .event
            request = "agendame \"\(name)\" \(when)"
        case .shift:
            guard !name.isEmpty else { return nil }
            kind = .shift
            request = "cambia el horario de \"\(name)\" para \(when)"
        default: return nil
        }
        guard case .ready(let draft) = Agenda.parse(request, now: now, timeZone: timeZone) else { return nil }
        if let date = draft.when, date <= now { return nil }
        let moment = draft.when.map { Agenda.whenLine($0, timeZone: timeZone) }
        let question: String
        switch kind {
        case .alarm: question = "¿Pongo una alarma para el \(moment ?? "")?"
        case .reminder: question = "¿Te guardo el recordatorio «\(short(draft.title))»" + (moment.map { " para el \($0)" } ?? "") + "?"
        case .shift: question = "¿Muevo «\(short(draft.title))» al \(moment ?? "")?"
        default: question = "¿Agendo «\(short(draft.title))» para el \(moment ?? "")?"
        }
        return ActionProposal(kind: kind, payload: request, question: question, askedAt: now.timeIntervalSince1970)
    }

    // MARK: Formas de pedir que no necesitan modelo

    private static let reminderOpenings = [
        "no me dejes olvidar de ", "no me dejes olvidar ", "no dejes que me olvide de ", "que no me olvide de ", "que no se me olvide ",
        "que no se me pase ", "no me quiero olvidar de ", "no quiero olvidarme de "
    ]

    /// «No me dejes olvidar de pagar la luz mañana a las 10» es un pedido claro aunque un modelo chico no lo entienda.
    /// Igual se pregunta antes. Sin asunto o sin algo que el lector de agenda acepte, no propone nada.
    static func direct(_ message: String, now: Date, timeZone: TimeZone) -> ActionProposal? {
        let line = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count <= 240, !line.contains("?"), !SecretGuard.isSecret(line) else { return nil }
        let folded = SecretGuard.fold(line)
        guard folded.count == line.count, let opening = reminderOpenings.first(where: folded.hasPrefix) else { return nil }
        let rest = clean(String(line.dropFirst(opening.count)))
        guard RequestShape.words(rest).count >= 2 else { return nil }
        let request = "recordame " + rest
        guard case .ready(let draft) = Agenda.parse(request, now: now, timeZone: timeZone), draft.kind == .reminder, !draft.title.isEmpty else { return nil }
        if let date = draft.when, date <= now { return nil }
        // «No quiero olvidarme de mi abuela» no es un pedido.
        if draft.when == nil, opening.contains("quiero") { return nil }
        let moment = draft.when.map { " para el \(Agenda.whenLine($0, timeZone: timeZone))" } ?? ""
        return ActionProposal(kind: .reminder, payload: request, question: "¿Te guardo el recordatorio «\(short(draft.title))»\(moment)?", askedAt: now.timeIntervalSince1970)
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:¿?¡!«»\"")))
    }

    private static func short(_ text: String) -> String { text.count > 90 ? String(text.prefix(89)) + "…" : text }

    /// Qué parte de las palabras de `piece` está en el mensaje. Si el modelo agregó algo suyo, no pasa.
    static func grounded(_ piece: String, in message: String, share: Double) -> Bool {
        let needed = RequestShape.words(piece)
        guard !needed.isEmpty else { return true }
        let said = Set(RequestShape.words(message))
        let hits = needed.filter { word in said.contains(word) || (word.count >= 5 && said.contains { $0.count >= 5 && $0.prefix(5) == word.prefix(5) }) }.count
        return Double(hits) >= Double(needed.count) * share - 0.0001
    }

    // MARK: La respuesta a una propuesta

    enum Answer: Equatable { case yes, no, other }

    /// «sí», «dale», «no, dejá»: contesta la propuesta pendiente, también por voz. Una frase con otra cosa es otra cosa.
    static func answer(_ text: String) -> Answer {
        let words = RequestShape.words(text).filter { !["vesper", "por", "favor", "che", "gracias"].contains($0) }
        guard (1...4).contains(words.count) else { return .other }
        let yes: Set<String> = ["si", "dale", "ok", "okey", "obvio", "claro", "bueno", "hacelo", "ponela", "ponelo", "anotalo", "buscalo", "guardalo", "agendalo", "confirmo", "perfecto", "sip"]
        let no: Set<String> = ["no", "deja", "dejalo", "nada", "cancela", "cancelalo", "nop", "tampoco", "mejor"]
        if words.allSatisfy(yes.contains) { return .yes }
        if words[0] == "no" || words[0] == "deja" || words[0] == "cancela", words.allSatisfy({ no.contains($0) || yes.contains($0) || $0 == "hace" || $0 == "falta" }) { return .no }
        return .other
    }
}

/// Un modelo, sobre todo uno chico, puede decir «Listo, te lo anoté» sin que haya pasado nada.
/// La app sabe si hizo algo; si no lo hizo, lo aclara.
enum ActionClaim {
    static let instruction = "La app no ejecutó ninguna acción con este mensaje. No digas que guardaste, anotaste, agendaste, programaste, buscaste ni creaste nada."
    static let correction = "La app no guardó, programó ni buscó nada con este mensaje. Para que lo haga, pedilo directo: «Recordame…», «Poneme una alarma…», «Agendame…», «Memorizá…», «Buscá…»."

    private static let first: Set<String> = [
        "guardé", "anoté", "agendé", "programé", "agregué", "registré", "memoricé", "activé", "configuré", "busqué", "creé", "agendo", "anoto"
    ]
    private static let phrases = ["puse una alarma", "puse la alarma", "puse un recordatorio", "te lo recuerdo", "te lo voy a recordar", "te voy a recordar", "te recordare",
                                  "queda guardad", "quedo guardad", "queda agendad", "quedo agendad", "queda anotad", "quedo anotad", "recordatorio guardado", "recordatorio creado", "alarma programada"]

    /// Solo se mira cuando el mensaje sonaba a pedido y la app no hizo nada.
    static func isFalse(_ reply: String, to message: String) -> Bool {
        guard ToolRouter.worthAsking(message) else { return false }
        for sentence in reply.lowercased().split(whereSeparator: { ".!\n".contains($0) }) {
            if sentence.contains("?") { continue }
            let text = SecretGuard.fold(String(sentence))
            // Con sus tildes: «guardé» es lo que hizo, «guarde» es un pedido.
            let words = sentence.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            if words.contains("no") || words.contains("nunca") { continue }
            if phrases.contains(where: text.contains) { return true }
            // «Guardé», «Te lo anoté», «Listo, ya agendé»: el verbo va al comienzo de lo que dice.
            if words.prefix(5).contains(where: first.contains) { return true }
        }
        return false
    }
}
