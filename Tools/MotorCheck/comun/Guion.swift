import Foundation

/// El mismo guion para las dos versiones. `nota` es lo que la app agrega cuando una pregunta toca una ficha.
struct Paso { var texto: String; var nota: String? = nil }

enum Guion {
    static let ficha = "Solo para esta pregunta hay un recuerdo. Usalo si responde justo lo que preguntaron.\nRecuerdo:\nEl faro de Nébula usa luz ámbar y lo cuida Ramiro."
    static let pasos: [Paso] = [
        Paso(texto: "Hola. Respondé siempre en una frase breve."),
        Paso(texto: "El código del barco es LIMA SIETE. Contestá entendido."),
        Paso(texto: "¿Qué luz usa el faro de Nébula?", nota: ficha),
        Paso(texto: "Nombrá un instrumento de navegación."),
        Paso(texto: "¿Quién cuida el faro de Nébula?", nota: ficha),
        Paso(texto: "¿Cuánto es 13 más 24?"),
        Paso(texto: "Nombrá dos colores fríos."),
        Paso(texto: "¿Cuál era el código del barco?")
    ]
    static let maxTokens = 48
    static let contexto = 4096
    static let hoy = "Hoy es sábado 26 de diciembre de 2026."
    static func reloj(_ paso: Int) -> String {
        ClockLine.block(now: Date(timeIntervalSince1970: 1_798_300_000 + Double(paso) * 60), timeZone: TimeZone(identifier: "America/Argentina/Buenos_Aires")!)
    }
}

struct Fila: Codable {
    var version: String, modelo: String, turno: Int, nota: Bool
    var prompt: Int, reutilizados: Int, evaluados: Int, generados: Int
    var prefillMs: Double, primerTokenMs: Double, tokPorSegundo: Double
    var enReposoTokens: Int = 0, enReposoMs: Double = 0
    var respuesta: String
}

struct Salida: Codable {
    var filas: [Fila] = []
    var huellaMB: Double = 0
    var extra: [String: String] = [:]

    func guardar(_ ruta: String) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: URL(fileURLWithPath: ruta))
    }
}

func huellaMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let ok = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
