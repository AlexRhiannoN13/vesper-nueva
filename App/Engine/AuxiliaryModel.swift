import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Tareas cortas con respuesta de forma fija: clasificar un pedido, proponer un recuerdo.
/// Primero el modelo de Apple del iPhone (no toca la caché de la charla ni suma memoria a la app); si no está, el GGUF con gramática.
/// Todo local. La respuesta es una sugerencia: la valida la app.
enum AuxiliaryModel {
    enum Source: String, Sendable { case apple = "Apple Intelligence", gguf = "GGUF" }

    /// Por qué se puede o no usar el modelo de Apple, en palabras.
    static func appleStatus() -> (ready: Bool, text: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return SystemLanguageModel.default.supportsLocale(Locale(identifier: "es_AR"))
                    ? (true, "Disponible: clasifica pedidos y propone recuerdos sin gastar la memoria de la charla.")
                    : (false, "Está, pero no en español.")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return (false, "Este iPhone no lo admite.")
                case .appleIntelligenceNotEnabled: return (false, "Apple Intelligence está apagado en Ajustes. Mientras tanto se usa tu modelo.")
                case .modelNotReady: return (false, "iOS todavía lo está preparando. Mientras tanto se usa tu modelo.")
                @unknown default: return (false, "iOS no lo ofrece ahora. Mientras tanto se usa tu modelo.")
                }
            }
        }
        #endif
        return (false, "Necesita iOS 26. Se usa tu modelo.")
    }

    static func decide(_ text: String, allowApple: Bool, base: ChatPrompt, thinking: Bool, cancel: CancelFlag) async -> (ToolDecision, Source)? {
        #if canImport(FoundationModels)
        if allowApple, #available(iOS 26.0, macOS 26.0, *), appleStatus().ready, let made = await Apple.decide(text) { return (made, .apple) }
        #endif
        let raw = try? await LlamaEngine.shared.auxiliary(base: base, instructions: ToolRouter.instructions, input: ToolRouter.prompt(for: text),
                                                          grammar: ToolRouter.grammar, maxTokens: 120, thinking: thinking, cancel: cancel)
        return raw.flatMap(ToolDecision.parse).map { ($0, .gguf) }
    }

    static func draftMemory(_ text: String, allowApple: Bool, base: ChatPrompt, thinking: Bool, cancel: CancelFlag) async -> (MemoryDraft, Source)? {
        #if canImport(FoundationModels)
        if allowApple, #available(iOS 26.0, macOS 26.0, *), appleStatus().ready, let made = await Apple.draft(text) { return (made, .apple) }
        #endif
        let raw = try? await LlamaEngine.shared.auxiliary(base: base, instructions: MemoryProposer.instructions, input: MemoryProposer.prompt(for: text),
                                                          grammar: MemoryProposer.grammar, maxTokens: 120, thinking: thinking, cancel: cancel)
        return raw.flatMap(MemoryDraft.parse).map { ($0, .gguf) }
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
private enum Apple {
    @Generable struct Tool {
        @Guide(description: "La acción pedida", .anyOf(["ninguna", "buscar", "imagen", "alarma", "recordatorio", "evento", "mover", "memorizar"]))
        var accion: String
        @Guide(description: "El asunto, copiado del mensaje, o vacío")
        var que: String
        @Guide(description: "El día y la hora, copiados del mensaje, o vacío")
        var cuando: String
        @Guide(description: "true solo si el pedido es claro")
        var seguro: Bool
    }

    @Generable struct Memory {
        @Guide(description: "true solo si es un dato personal que sigue siendo cierto dentro de meses")
        var guardar: Bool
        @Guide(description: "De quién o de qué se trata, una o dos palabras")
        var grupo: String
        @Guide(description: "El dato en tercera persona, con las palabras del mensaje")
        var dato: String
    }

    private static let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 160)

    /// Una sesión por pedido: no arrastra nada de uno a otro. Si Apple se niega o falla, sigue el GGUF.
    static func decide(_ text: String) async -> ToolDecision? {
        let session = LanguageModelSession(instructions: ToolRouter.instructions)
        guard let made = try? await session.respond(to: ToolRouter.prompt(for: text), generating: Tool.self, options: options).content,
              let action = ToolDecision.Action(rawValue: made.accion) else { return nil }
        return ToolDecision(action: action, what: made.que, when: made.cuando, sure: made.seguro)
    }

    static func draft(_ text: String) async -> MemoryDraft? {
        let session = LanguageModelSession(instructions: MemoryProposer.instructions)
        guard let made = try? await session.respond(to: MemoryProposer.prompt(for: text), generating: Memory.self, options: options).content else { return nil }
        return MemoryDraft(save: made.guardar, group: made.grupo, fact: made.dato)
    }
}
#endif
