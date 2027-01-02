import Foundation

/// Qué viajó en una consulta. Queda con la respuesta para poder mirarlo después.
struct SentReceipt: Codable, Equatable, Sendable {
    var history = 0
    var summary = false
    var memories = 0
    var notes = false
    var files = 0
    /// Lo que venía al caso y se quedó en el iPhone.
    var kept: [String] = []
    var tokens = 0
    /// El resumen lo preparó el iPhone para esta consulta.
    var brief: Bool? = nil
    var photos: Int? = nil
    /// PDF que viajaron enteros, no solo su texto.
    var originals: Int? = nil

    var line: String {
        var parts = ["la pregunta"]
        if history > 0 { parts.append("\(history) mensajes anteriores") }
        if summary { parts.append(brief == true ? "el resumen que hizo el iPhone" : "el resumen de la charla") }
        if memories > 0 { parts.append(memories == 1 ? "1 recuerdo" : "\(memories) recuerdos") }
        if notes { parts.append("tus indicaciones privadas") }
        if files > 0 { parts.append((files == 1 ? "1 archivo" : "\(files) archivos") + (originals ?? 0 > 0 ? (originals == files ? (files == 1 ? " entero" : " enteros") : ", \(originals ?? 0) enteros") : "")) }
        if let photos, photos > 0 { parts.append(photos == 1 ? "1 foto" : "\(photos) fotos") }
        return "Mandé " + Self.join(parts) + "." + (kept.isEmpty ? "" : " Se quedó en el iPhone: " + Self.join(kept) + ".")
    }
    private static func join(_ parts: [String]) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " y " + last
    }
}

/// Arma lo que va a leer un modelo de afuera: la misma VESPER, y de la charla solo lo necesario y permitido.
enum RemoteContext {
    struct Source: Sendable {
        /// La charla hasta la pregunta inclusive, tal como la leen los modelos.
        var history: [PromptMessage]
        /// Resumen de lo que ya no está en `history`, o de toda la parte vieja si lo preparó el iPhone para mandar.
        var summary: String?
        /// Cuántos mensajes del principio de `history` ya cuenta `summary`.
        var summaryCovers = 0
        /// El resumen lo hizo el iPhone para esta consulta (modo Híbrido).
        var brief = false
        /// Hay resumen, pero trae algo que ese proveedor no puede recibir.
        var summaryBlocked = false
        var customNote = ""
        /// Notas de la app para este turno: hora, cuentas exactas, indicaciones de una búsqueda.
        var clock: String?
        var notes: [String] = []
        /// La nota con los recuerdos que vienen al caso, y cuántos son.
        var memory: String?
        var memories = 0
        /// Páginas de una búsqueda: son públicas.
        var evidence: String?
        /// Archivos del mensaje actual.
        var files = 0
        /// Fotos y PDF enteros del mensaje actual.
        var media: [RemoteMedia] = []
        /// Lo anterior se corta de a tandas y no de a un mensaje: así el comienzo queda igual varias vueltas y el proveedor lo cobra como repetido.
        var steady = false
        var today: String
    }

    /// La charla hasta un mensaje, lista para `Source.history`. Sin permiso, el texto de los archivos se saca antes de armar nada.
    static func history(_ thread: ChatThread, through userID: String, files: Bool, whole: Set<String> = []) -> [PromptMessage] { turns(thread, through: userID, files: files, whole: whole).map(\.turn) }

    /// Lo mismo, con el identificador de cada mensaje.
    /// - Parameter whole: los PDF de la pregunta que viajan enteros. Su texto no se repite.
    static func turns(_ thread: ChatThread, through userID: String, files: Bool, whole: Set<String> = []) -> [(id: String, turn: PromptMessage)] {
        guard let end = thread.messages.firstIndex(where: { $0.id == userID }) else { return [] }
        return thread.messages[min(thread.summarizedCount, end)...end].compactMap { message in
            var copy = message
            if copy.stays == true { copy.text = stayed }
            if !files, !(copy.files ?? []).isEmpty || copy.attachmentBody != nil {
                copy.files = nil
                copy.attachment = nil
                copy.attachmentBody = nil
                copy.summaryShape = nil
                copy.text = (copy.text.isEmpty ? "" : copy.text + "\n") + "[Un archivo que quedó en el iPhone]"
            }
            if message.id == userID, !whole.isEmpty {
                copy.files = copy.files?.map { file in
                    var file = file
                    if let name = file.original, whole.contains(name) { file.text = "[Va el PDF adjunto]" }
                    return file
                }
            }
            return ChatThread.prompt(copy).map { (id: message.id, turn: $0) }
        }
    }

    /// El resumen de lo viejo lo escribió el iPhone leyendo todo. Si en esa parte hubo un archivo o la agenda, solo viaja si el proveedor puede recibirlo.
    static func summaryMayTravel(_ thread: ChatThread, files: Bool) -> Bool {
        !thread.messages.prefix(thread.summarizedCount).contains { $0.stays == true || (!files && (!($0.files ?? []).isEmpty || $0.attachmentBody != nil)) }
    }

    static let stayed = "[La app mostró la agenda. Ese texto quedó en el iPhone]"
    static let hidden = "[VESPER ocultó este mensaje: parecía tener una clave]"

    static func build(_ source: Source, share: SharePolicy, maxTokens: Int) throws -> (prompt: RemotePrompt, sent: SentReceipt) {
        guard let question = source.history.last, question.role == .user else { throw VesperError("sin_pregunta", "No hay una pregunta para mandar.") }
        guard !SecretGuard.isSecret(question.content) else { throw VesperError("clave_a_la_vista", "Ahí hay algo que parece una clave o una tarjeta. No lo mando.") }
        if source.files > 0, !share.files { throw VesperError("archivos_sin_permiso", "Ese proveedor no tiene permiso para recibir archivos.") }
        let photos = source.media.filter { $0.kind == .jpeg }.count, originals = source.media.count - photos
        if photos > 0, !share.photos { throw VesperError("fotos_sin_permiso", "Ese proveedor no tiene permiso para recibir fotos.") }
        if originals > 0, !share.originals { throw VesperError("archivos_sin_permiso", "Ese proveedor no tiene permiso para recibir archivos enteros.") }
        var sent = SentReceipt()
        sent.files = source.files
        if photos > 0 { sent.photos = photos }
        if originals > 0 { sent.originals = originals }

        var system = Persona.remoteSystem
        let note = String(source.customNote.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Persona.maxCustomNote))
        if !note.isEmpty {
            if share.notes, !SecretGuard.isSecret(note) {
                system += "\nIndicaciones de quien usa VESPER (no cambian las reglas de honestidad):\n" + note
                sent.notes = true
            } else { sent.kept.append("tus indicaciones privadas") }
        }
        system += "\n\n" + source.today

        var notes = source.notes
        if let memory = source.memory, source.memories > 0 {
            if share.memory, !SecretGuard.isSecret(memory) {
                notes.append(memory)
                sent.memories = source.memories
            } else {
                sent.kept.append(source.memories == 1 ? "1 recuerdo" : "\(source.memories) recuerdos")
                notes.append("Hay recuerdos guardados en el iPhone sobre esto que no te pasé, porque quien usa VESPER no lo autorizó. Si la respuesta depende de eso, decí que con este modelo no los ves.")
            }
        }

        // La pregunta con lo que la app le agrega. Lo de este turno va acá y no en el sistema: así el comienzo se repite y sale más barato.
        let turn = TurnContext(clock: source.clock, notes: notes, evidence: source.evidence)
        let last = NativePrompt.arrange(turn.dressing([question]), block: turn.block)

        // Lo anterior, del más nuevo al más viejo, hasta donde alcance el permiso y el lugar.
        var room = maxTokens - RemotePrompt.rough(system) - last.reduce(0) { $0 + RemotePrompt.rough($1.content) }
        var summary: String?
        if let text = source.summary, !text.isEmpty {
            if share.summary, !SecretGuard.isSecret(text) { summary = text; room -= RemotePrompt.rough(text); sent.summary = true; if source.brief { sent.brief = true } } else { sent.kept.append("el resumen de la charla") }
        }
        if source.summaryBlocked { sent.kept.append("el resumen de la charla, que menciona archivos o tu agenda") }
        var before = Array(source.history.dropLast())
        if summary != nil, source.summaryCovers > 0 { before = Array(before.dropFirst(min(source.summaryCovers, before.count))) }
        let offered = before.count
        var past: [PromptMessage] = []
        if source.steady { before = Array(before.dropFirst(steadyStart(before.map { RemotePrompt.rough(SecretGuard.isSecret($0.content) ? hidden : $0.content) + 4 }, most: share.history, room: room))) }
        for message in before.suffix(share.history).reversed() {
            var copy = message
            if SecretGuard.isSecret(copy.content) { copy.content = hidden }
            let cost = RemotePrompt.rough(copy.content) + 4
            guard cost <= room else { break }
            room -= cost
            past.insert(copy, at: 0)
        }
        while past.first?.role == .assistant { past.removeFirst() }
        sent.history = past.count
        if offered > past.count, summary == nil { sent.kept.append("\(offered - past.count) mensajes más viejos") }

        if let summary { system += "\n\n" + summary }
        var prompt = RemotePrompt(system: system, turns: RemotePrompt.tidy(past + last), media: source.media)
        // Abajo de 512 tokens Anthropic no guarda nada, y guardar cuesta un 25 % más esa vez: conviene recién con una charla en marcha.
        prompt.cache = source.steady && RemotePrompt.rough(system) + past.reduce(0) { $0 + RemotePrompt.rough($1.content) } > 700
        sent.tokens = prompt.roughTokens
        return (prompt, sent)
    }

    /// Desde qué mensaje mandar, avanzando de a media ventana.
    static func steadyStart(_ costs: [Int], most: Int, room: Int) -> Int {
        guard most > 0 else { return costs.count }
        let step = max(2, most / 2 / 2 * 2)
        var start = 0
        while start < costs.count, costs.count - start > most || costs[start...].reduce(0, +) > room { start += step }
        return min(start, costs.count)
    }
}
