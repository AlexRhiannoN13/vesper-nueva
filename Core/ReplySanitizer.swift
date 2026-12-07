import Foundation

/// Separa lo que el modelo «piensa» de lo que responde, para mostrar solo la respuesta.
///
/// Formatos que entiende:
/// - Gemma 4: `<|channel>thought\n … <channel|>respuesta` (el 12B lo emite aunque el pensamiento esté apagado,
///   a veces vacío: `<|channel>thought\n<channel|>respuesta`).
/// - `<think> … </think>` (Qwen y otros).
///
/// Reglas:
/// 1. El pensamiento nunca se muestra como respuesta, ni durante el streaming ni al final.
/// 2. Ningún marcador crudo (`<|channel>`, `<channel|>`, `<turn|>`, …) aparece en pantalla, tampoco a medio llegar.
/// 3. Una respuesta que no está vacía nunca se descarta (la falla de ASTRA: cortaba todo desde el primer `<|`).
/// 4. Un marcador de fin de turno (`<turn|>`, `<end_of_turn>`, …) termina la respuesta.
enum ReplySanitizer {
    struct Result: Equatable {
        var visible: String
        var thought: String
        /// El texto terminó dentro de un bloque de pensamiento sin cerrar.
        var thoughtOpen: Bool
        /// Apareció un marcador de fin de turno: no hace falta seguir generando.
        var ended: Bool
    }

    static let openers = ["<|channel>", "<think>"]
    static let closers = ["<channel|>", "</think>"]
    static let enders = ["<turn|>", "<|turn>", "<end_of_turn>", "<start_of_turn>", "<eos>", "<|im_end|>", "<|im_start|>",
                         "<|eot_id|>", "<|endoftext|>", "<|end_of_text|>", "<|start_header_id|>"]
    static let strays = ["<|think|>"]
    static let markers: [String] = openers + closers + enders + strays
    static let longestMarker = markers.map(\.count).max() ?? 0
    /// Nombres de canal de Gemma 4 que son pensamiento. Otro nombre se trata como respuesta (nunca se tira texto útil).
    static let hiddenChannels: Set<String> = ["", "thought", "thinking", "think", "analysis", "reasoning"]

    static func parse(_ raw: String, streaming: Bool, startsInThought: Bool = false) -> Result {
        var visible = ""
        var thought = ""
        var inThought = startsInThought
        var awaitingChannelName = false
        var ended = false
        var rest = Substring(raw)

        while !rest.isEmpty {
            if awaitingChannelName {
                let newline = rest.firstIndex(of: "\n")
                let closer = rest.range(of: "<channel|>")
                if let newline, closer.map({ newline < $0.lowerBound }) ?? true {
                    let name = rest[..<newline].trimmingCharacters(in: .whitespaces).lowercased()
                    inThought = hiddenChannels.contains(name)
                    rest = rest[rest.index(after: newline)...]
                    awaitingChannelName = false
                    continue
                }
                if let closer {
                    // `<|channel>thought<channel|>` sin salto de línea: canal vacío.
                    rest = rest[closer.lowerBound...]
                    awaitingChannelName = false
                    inThought = true
                    continue
                }
                // El nombre del canal todavía está llegando: no es respuesta.
                rest = ""
                break
            }
            guard let (marker, range) = earliestMarker(in: rest) else {
                if inThought { thought += rest } else { visible += rest }
                rest = ""
                break
            }
            let before = rest[..<range.lowerBound]
            if inThought { thought += before } else { visible += before }
            rest = rest[range.upperBound...]
            if enders.contains(marker) {
                ended = true
                break
            } else if openers.contains(marker) {
                inThought = true
                if marker == "<|channel>" { awaitingChannelName = true }
            } else if closers.contains(marker) {
                // Cierre sin apertura: se tira solo el marcador, el texto se conserva (regla 3).
                inThought = false
            }
            // strays (`<|think|>`): se tiran.
        }

        if !ended && !inThought && !awaitingChannelName {
            visible = trimPartialMarker(visible, streaming: streaming)
        }
        visible = removeUnknownControlTokens(visible)
        visible = Farewell.visible(visible)
        return Result(visible: visible.trimmingCharacters(in: .whitespacesAndNewlines),
                      thought: thought.trimmingCharacters(in: .whitespacesAndNewlines),
                      thoughtOpen: inThought || awaitingChannelName,
                      ended: ended)
    }

    /// Texto final que se guarda en la charla. Si el análisis final quedara vacío pero en pantalla ya se había
    /// mostrado una respuesta, se conserva esa (nunca se borra una respuesta que se vio).
    static func finalVisible(raw: String, lastStreamed: String, startsInThought: Bool = false) -> String {
        let final = parse(raw, streaming: false, startsInThought: startsInThought).visible
        return final.isEmpty ? lastStreamed.trimmingCharacters(in: .whitespacesAndNewlines) : final
    }

    private static func earliestMarker(in text: Substring) -> (String, Range<Substring.Index>)? {
        var best: (String, Range<Substring.Index>)?
        var searchStart = text.startIndex
        // Solo vale la pena buscar a partir de cada «<».
        while let lt = text[searchStart...].firstIndex(of: "<") {
            let tail = text[lt...]
            for marker in markers where tail.hasPrefix(marker) {
                let range = lt..<text.index(lt, offsetBy: marker.count)
                if best == nil || marker.count > best!.0.count { best = (marker, range) }
            }
            if best != nil { return best }
            searchStart = text.index(after: lt)
        }
        return nil
    }

    /// Mientras llega el streaming, un «<|chan» al final puede ser el comienzo de un marcador: no se muestra.
    /// Al final, solo se quita si tiene al menos dos caracteres y coincide con el comienzo de un marcador.
    static func trimPartialMarker(_ text: String, streaming: Bool) -> String {
        guard let lt = text.lastIndex(of: "<") else { return text }
        let tail = String(text[lt...])
        guard tail.count < longestMarker, markers.contains(where: { $0.hasPrefix(tail) }) else { return text }
        if !streaming && tail.count < 2 { return text }
        return String(text[..<lt])
    }

    /// Tokens de control desconocidos con forma `<|algo>`, `<algo|>` o `<|algo|>`.
    static func removeUnknownControlTokens(_ text: String) -> String {
        guard text.contains("|") else { return text }
        return text.replacingOccurrences(of: #"<\|[a-z_]{1,24}\|?>|<[a-z_]{1,24}\|>"#, with: "", options: .regularExpression)
    }
}
