import Foundation

/// El mismo guion para las dos versiones. `nota` es lo que la app agrega cuando una pregunta toca una ficha.
struct Paso { var texto: String; var nota: String? = nil; var espera: [String] = [] }

enum Guion {
    static let ficha = "Solo para esta pregunta hay un recuerdo. Usalo si responde justo lo que preguntaron.\nRecuerdo:\nEl faro de Nébula usa luz ámbar y lo cuida Ramiro."
    static let pasos: [Paso] = [
        Paso(texto: "Hola. Respondé siempre en una frase breve.", espera: [""]),
        Paso(texto: "El código del barco es LIMA SIETE. Contestá entendido.", espera: ["entendid", "lima"]),
        Paso(texto: "¿Qué luz usa el faro de Nébula?", nota: ficha, espera: ["ámbar", "ambar"]),
        Paso(texto: "Nombrá un instrumento de navegación.", espera: ["brújula", "sextante", "compás", "timón", "gps", "astrolabio", "radar", "sonar", "carta", "ancla"]),
        Paso(texto: "¿Quién cuida el faro de Nébula?", nota: ficha, espera: ["ramiro"]),
        Paso(texto: "¿Cuánto es 13 más 24?", espera: ["37", "treinta y siete"]),
        Paso(texto: "Nombrá dos colores fríos.", espera: ["azul", "verde", "violeta", "celeste"]),
        Paso(texto: "¿Cuál era el código del barco?", espera: ["lima siete"]),
        Paso(texto: "¿Qué día es hoy?", espera: ["26 de diciembre", "sábado"]),
        Paso(texto: "¿Cuál es la capital de Francia?", espera: ["parís", "paris"]),
        Paso(texto: "Traducí al inglés: buenos días.", espera: ["good morning"]),
        Paso(texto: "¿Y qué hora es?", espera: ["15:5", "3:5", "15.5"])
    ]
    static func acierta(_ i: Int, _ respuesta: String) -> Bool { pasos[i].espera.contains { $0.isEmpty ? !respuesta.isEmpty : respuesta.lowercased().contains($0) } }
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
    var bien: Bool? = nil
}

struct Salida: Codable {
    var filas: [Fila] = []
    var huellaMB: Double = 0
    var extra: [String: String] = [:]

    func guardar(_ ruta: String) throws {
        var copia = self
        for i in copia.filas.indices { copia.filas[i].bien = Guion.acierta(copia.filas[i].turno - 1, copia.filas[i].respuesta) }
        copia.extra["respuestasBien"] = "\(copia.filas.filter { $0.bien == true }.count)/\(copia.filas.count)"
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(copia).write(to: URL(fileURLWithPath: ruta))
    }
}

#if os(Linux)
func huellaMB() -> Double {
    let estado = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    let linea = estado.split(separator: "\n").first { $0.hasPrefix("VmRSS") } ?? ""
    return Double(linea.filter(\.isNumber)).map { $0 / 1024 } ?? 0
}
#else
func huellaMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let ok = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
#endif
