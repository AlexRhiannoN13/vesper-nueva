import AppIntents
import Foundation

/// Lo que llega de Siri, Atajos o el Botón de acción, hasta que la pantalla lo toma. La app siempre se abre: el modelo necesita la GPU en primer plano.
@MainActor
final class IntentInbox: ObservableObject {
    static let shared = IntentInbox()
    enum Order: Equatable { case ask(String), talk }
    @Published var order: Order?
}

struct AskVesperIntent: AppIntent {
    static let title: LocalizedStringResource = "Preguntarle a VESPER"
    static let description = IntentDescription("Abre VESPER y manda la pregunta. Contesta el modelo del iPhone.")
    static let openAppWhenRun = true

    @Parameter(title: "Pregunta", requestValueDialog: "¿Qué le pregunto?")
    var question: String

    static var parameterSummary: some ParameterSummary { Summary("Preguntarle a VESPER \(\.$question)") }

    @MainActor func perform() async throws -> some IntentResult {
        IntentInbox.shared.order = .ask(question)
        return .result()
    }
}

struct TalkToVesperIntent: AppIntent {
    static let title: LocalizedStringResource = "Conversar con VESPER"
    static let description = IntentDescription("Abre VESPER en la pantalla de conversación.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        IntentInbox.shared.order = .talk
        return .result()
    }
}

struct VesperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkToVesperIntent(), phrases: ["Conversar con \(.applicationName)", "Hablar con \(.applicationName)"], shortTitle: "Conversar", systemImageName: "waveform")
        AppShortcut(intent: AskVesperIntent(), phrases: ["Preguntale a \(.applicationName)", "Preguntarle a \(.applicationName)"], shortTitle: "Preguntar", systemImageName: "text.bubble")
    }
}
