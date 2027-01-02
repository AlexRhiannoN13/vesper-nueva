import Foundation

/// Qué tan difícil parece un pedido. Mira solo la forma del texto, en el iPhone, sin modelo: es una estimación y se dice el porqué.
struct TaskGauge: Equatable, Sendable {
    enum Level: Int, Comparable, Codable, Sendable {
        case simple, medium, hard
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        var title: String { self == .simple ? "simple" : self == .medium ? "intermedio" : "difícil" }
    }
    var level: Level
    /// En una palabra, lo que más pesó.
    var why: String
    /// Habla de la vida de la persona.
    var personal: Bool
    /// Trae algo que parece una clave o una tarjeta: no sale del iPhone.
    var secret: Bool

    private static let code: Set<String> = ["codigo", "funcion", "script", "python", "swift", "javascript", "typescript", "java", "kotlin", "sql", "html", "css", "regex", "algoritmo", "bug",
                                            "debuggear", "depurar", "compilar", "programa", "programar", "gdscript", "godot", "rust", "bash", "api", "json", "refactorizar"]
    private static let deep: Set<String> = ["analiza", "analizame", "analisis", "compara", "comparame", "demostra", "demostrame", "demostracion", "deducir", "estrategia", "plan", "planifica", "planificame",
                                            "evalua", "evaluame", "argumenta", "critica", "ensayo", "informe", "arquitectura", "optimiza", "optimizar", "investiga", "razona", "contrato", "teorema", "integral",
                                            "derivada", "ecuacion", "probabilidad", "diagnostico", "ventajas", "desventajas", "pros", "contras"]
    private static let write: Set<String> = ["escribi", "escribime", "redacta", "redactame", "traduci", "traducime", "resumi", "resumime", "corregi", "corregime", "reescribi", "explica", "explicame", "ordena",
                                             "inventa", "inventame", "arma", "armame", "lista", "ideas", "cuento", "carta", "guion"]

    /// «Lo que venimos hablando», «¿cómo hacemos un bucle?»: el nosotros habla de la charla o del tema, no de la vida de la persona.
    private static let together: Set<String> = ["venimos", "veniamos", "estamos", "estabamos", "hablamos", "hablabamos", "charlamos", "vimos", "veamos", "veremos", "dijimos", "hacemos", "hagamos", "podemos", "podriamos",
                                                "queremos", "usamos", "debemos", "deberiamos", "necesitamos", "pensemos", "analicemos", "supongamos", "digamos", "sigamos", "seguimos", "empecemos"]
    private static func withoutTalk(_ text: String) -> String {
        text.split { !$0.isLetter && !$0.isNumber }.filter { !together.contains(SecretGuard.fold(String($0))) }.joined(separator: " ")
    }

    static func read(_ text: String, attachedCharacters: Int = 0) -> TaskGauge {
        let words = RequestShape.words(text)
        let set = Set(words)
        var score = 0.0
        var why = "pregunta corta"
        var heaviest = 0.0
        func add(_ weight: Double, _ reason: String) { score += weight; if weight > heaviest { heaviest = weight; why = reason } }

        let length = words.count + attachedCharacters / 6
        if length > 400 { add(3, "texto largo") } else if length > 120 { add(2, "texto largo") } else if length > 45 { add(1, "varios detalles") }
        let codeHits = set.intersection(code).count
        if text.contains("```") || text.range(of: #"[{};]\s*\n|=>|\bdef |\bfunc |\bclass "#, options: .regularExpression) != nil { add(3, "código") }
        else if codeHits > 0 { add(codeHits > 1 ? 3 : 2, "código") }
        let deepHits = set.intersection(deep).count
        if deepHits > 0 { add(deepHits > 1 ? 3 : 2, "pide análisis") }
        if !set.isDisjoint(with: write) { add(1, "pide escribir") }
        let folded = SecretGuard.fold(text)
        if ["paso a paso", "en detalle", "con detalle", "a fondo", "en profundidad", "lo mas completo"].contains(where: folded.contains) { add(1.5, "pide detalle") }
        // Varias preguntas o una lista de condiciones.
        let parts = text.filter { $0 == "?" }.count + text.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).range(of: #"^([-*•]|\d+[.)])\s"#, options: .regularExpression) != nil }.count
        if parts >= 4 { add(2, "varias partes") } else if parts >= 2 { add(0.5, "varias partes") }
        if AskKind.isSmallTalk(text) { score = 0; why = "saludo" }

        return TaskGauge(level: score >= 3 ? .hard : score >= 1 ? .medium : .simple, why: why, personal: AskKind.isPersonal(withoutTalk(text)), secret: SecretGuard.isSecret(text))
    }
}
