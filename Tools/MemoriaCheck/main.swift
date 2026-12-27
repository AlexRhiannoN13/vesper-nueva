import Foundation

// ¿Encuentra el recuerdo correcto? ¿Se queda callada cuando no hay ninguno? Mide palabras solas, los motores de iOS y un GGUF.
// Corre con el mismo código que la app (EmbeddingEngine, ChatDatabase, MemoryRecall).
let ruta = CommandLine.arguments.dropFirst().first
let fichas: [(String, String)] = [
    ("Mora", "Es la sobrina y ahijada. Tiene seis años."), ("Mora", "Le gusta el helado de crema Oreo."), ("Mora", "Le da miedo la oscuridad, duerme con una luz prendida."),
    ("Auto", "El Corsa necesita cambio de aceite cada diez mil kilómetros."), ("Auto", "El seguro lo paga el día 5 por débito automático."),
    ("Trabajo", "El cliente más grande es Ferretería Oeste."), ("Trabajo", "Los lunes hay reunión de equipo a las nueve."),
    ("Mamá", "Cumple el 14 de marzo y prefiere las plantas a las flores."), ("Mamá", "Toma mate amargo, sin azúcar."),
    ("Casa", "La clave para que no gotee la canilla es ajustar la rosca de abajo."), ("Casa", "El plomero de confianza se llama Raúl."),
    ("Perro", "Toby es un caniche de ocho años, no puede comer pollo."), ("Viaje", "Quieren ir a Bariloche en invierno para ver nieve."),
    ("Estudio", "Está aprendiendo Godot para hacer un juego en 3D."), ("Música", "Toca la guitarra desde los quince y le encanta Spinetta."), ("Salidas", "La pizzería preferida queda sobre la avenida Presidente Perón.")
]
// (pregunta, ficha esperada). Pocas palabras en común a propósito.
let preguntas: [(String, Int)] = [
    ("¿cuántos años tiene la nena?", 0), ("¿qué postre le compro a Mora?", 1), ("¿por qué no quiere dormir con todo apagado?", 2),
    ("¿cuándo le toca el service al coche?", 3), ("¿qué día me descuentan la póliza?", 4), ("¿a quién le facturo más?", 5),
    ("¿qué tengo al empezar la semana en la oficina?", 6), ("¿qué le regalo a mi vieja?", 7), ("¿cómo le gusta el mate a mamá?", 8),
    ("pierde agua la cocina, ¿qué hago?", 9), ("¿a quién llamo si se rompe un caño?", 10), ("¿qué comida le cae mal a Toby?", 11),
    ("¿dónde pensábamos pasar las vacaciones de julio?", 12), ("¿con qué programa estoy armando el videojuego?", 13), ("¿qué instrumento toco?", 14), ("¿dónde comemos pizza?", 15)
]
let ajenas = ["hola, cómo estás", "contame un chiste", "explicame la fotosíntesis", "¿cuánto es 17 por 23?", "traducí good morning", "escribime un poema sobre el mar",
              "¿quién escribió Rayuela?", "dame tres ideas para la cena", "¿qué opinás de la inteligencia artificial?", "resumime la revolución francesa"]

func evaluar(_ nombre: String, gguf: String?, soloPalabras: Bool = false) async throws {
    let motor = EmbeddingEngine.shared
    await motor.close()
    let perfil = soloPalabras ? nil : await motor.prepare(gguf: gguf)
    if !soloPalabras, perfil == nil { print("\(nombre): no disponible en esta Mac"); return }
    if gguf != nil, perfil?.id.hasPrefix("gguf") != true { print("\(nombre): no se pudo abrir"); return }
    var biblioteca = MemoryLibrary()
    for (grupo, texto) in fichas { _ = biblioteca.admit(group: grupo, title: MemoryTitle.cardTitle(texto), body: texto) }
    let base = try ChatDatabase(path: ":memory:")
    try base.saveMemory(biblioteca)
    let t = Date()
    if let perfil { for c in try base.pendingVectors(model: perfil.id, limit: 100) { try base.setVector(await motor.passage(c.title + ": " + c.text) ?? [], model: perfil.id, chunk: c.id) } }
    let ms = Date().timeIntervalSince(t) * 1000 / Double(fichas.count)
    var primero = 0, entre = 0, ruido = 0, consulta = 0.0
    var buenos: [Float] = [], malos: [Float] = []
    func buscar(_ q: String) async throws -> (hits: [RecallHit], todos: [(MemoryChunk, Float)]) {
        let t = Date()
        let v = perfil == nil ? nil : await motor.query(q)
        let todos = try v.map { try base.semanticCandidates($0, model: perfil!.id).hits } ?? []
        let hits = MemoryRecall.rank(question: q, lexical: try base.lexicalCandidates(MemoryRecall.contentWords(q)), semantic: todos, profile: perfil)
        consulta += Date().timeIntervalSince(t) * 1000
        return (hits, todos)
    }
    var fallos: [String] = []
    for (q, i) in preguntas {
        let (hits, todos) = try await buscar(q)
        if hits.first?.chunk.text == fichas[i].1 { primero += 1 }
        if hits.contains(where: { $0.chunk.text == fichas[i].1 }) { entre += 1 } else { fallos.append(q) }
        for (c, s) in todos { if c.text == fichas[i].1 { buenos.append(s) } else { malos.append(s) } }
    }
    var falsas: [String] = []
    for q in ajenas {
        let (hits, todos) = try await buscar(q)
        if !hits.isEmpty { ruido += 1; falsas.append("\(q) → \(hits[0].chunk.text.prefix(30)) \(String(format: "%.2f", hits[0].score))") }
        malos += todos.map(\.1)
    }
    func p(_ x: [Float], _ q: Double) -> String { x.isEmpty ? "-" : String(format: "%.3f", x.sorted()[min(x.count - 1, Int(Double(x.count) * q))]) }
    print("MEMORIA \(nombre): correcta primera \(primero)/\(preguntas.count), entre las que entran \(entre)/\(preguntas.count), falsas \(ruido)/\(ajenas.count), vector \(Int(ms)) ms, consulta \(String(format: "%.1f", consulta / Double(preguntas.count + ajenas.count))) ms")
    print("   parecido: correctas p10 \(p(buenos, 0.1)) p50 \(p(buenos, 0.5)) p90 \(p(buenos, 0.9)); otras p50 \(p(malos, 0.5)) p90 \(p(malos, 0.9)) p99 \(p(malos, 0.99))")
    if !fallos.isEmpty { print("   no encontró: \(fallos.joined(separator: " | "))") }
    if !falsas.isEmpty { print("   de más: \(falsas.joined(separator: " | "))") }
}
try await evaluar("solo palabras", gguf: nil, soloPalabras: true)
try await evaluar("motor de Apple", gguf: nil)
if let ruta { try await evaluar((ruta as NSString).lastPathComponent, gguf: ruta) }
print("Modelo de Apple para clasificar: \(AuxiliaryModel.appleStatus().text)")
