import CoreGraphics
import CoreText
import Foundation

// ¿Encuentra el recuerdo correcto? ¿Se queda callada cuando no hay ninguno? Mide palabras solas, los motores de iOS y un GGUF.
// Corre con el mismo código que la app (EmbeddingEngine, ChatDatabase, MemoryRecall).
let rutas = Array(CommandLine.arguments.dropFirst())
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

// Segunda batería, escrita después de elegir los umbrales con la primera y sin volver a tocarlos: es la que dice cuánto valen.
let fichas2: [(String, String)] = [
    ("Tía Elsa", "Vive en Córdoba y viene en Pascua."), ("Tía Elsa", "Es diabética, los postres van sin azúcar."), ("Bici", "La rueda de atrás pierde aire, falta cambiar la cámara."),
    ("Banco", "El turno con el oficial de cuentas es el jueves a las once."), ("Gimnasio", "Va martes y jueves a la noche con Tomás."), ("Libros", "Está leyendo Ficciones, de Borges, va por la mitad."),
    ("Impresora", "Usa cartuchos 664 y a veces hay que reiniciarla."), ("Vecina", "Carmen tiene una copia de las llaves de casa."), ("Jardín", "El limonero se riega una vez por semana."),
    ("Escuela", "La maestra de Mora se llama Patricia."), ("Café", "Prefiere el cortado con leche descremada."), ("Remera", "Usa talle L y no le gusta el amarillo."),
    ("Internet", "El técnico dijo que el router va lejos del microondas."), ("Cumple de Nico", "Quiere un juego de mesa cooperativo."), ("Médico", "El oculista pidió repetir el control en agosto."), ("Mudanza", "Las cajas con la vajilla están en el garaje.")
]
let preguntas2: [(String, Int)] = [
    ("¿cuándo nos visita Elsa?", 0), ("¿qué le puedo hornear a la tía?", 1), ("¿por qué se me desinfla la bicicleta?", 2), ("¿a qué hora me atienden en la sucursal?", 3),
    ("¿con quién entreno?", 4), ("¿qué novela tengo empezada?", 5), ("¿qué tinta compro para imprimir?", 6), ("me quedé afuera del departamento, ¿quién me abre?", 7),
    ("¿cada cuánto le pongo agua al árbol?", 8), ("¿cómo se llama la docente de la nena?", 9), ("pedime algo en la cafetería como me gusta", 10), ("¿de qué color no me compro ropa?", 11),
    ("el wifi anda mal, ¿qué me habían dicho?", 12), ("¿qué le compro a Nico?", 13), ("¿cuándo me tengo que revisar la vista?", 14), ("¿dónde guardamos los platos?", 15)
]
let ajenas2 = ["buen día", "¿cómo se hace un nudo de corbata?", "decime la capital de Mongolia", "¿qué es un agujero negro?", "corregí esta frase: me fui a el cine", "¿cuántos litros tiene un galón?",
               "inventá un nombre para un barco pirata", "¿quién ganó el mundial 86?", "explicame qué es la inflación", "gracias, sos muy amable"]

// Tercera batería (0.12): más grande, con fichas parecidas entre sí que compiten y preguntas ajenas que rozan los temas.
let fichas3: [(String, String)] = [
    ("Mora", "Empieza las clases de natación los miércoles a las seis."), ("Mora", "Es alérgica a la penicilina."), ("Mora", "Su mejor amiga del jardín se llama Juana."), ("Mora", "Calza 28 y crece rápido."),
    ("Nico", "Juega al fútbol en el club de San Miguel, de arquero."), ("Nico", "Es celíaco, nada de harina de trigo."), ("Papá", "Se jubiló del ferrocarril y arregla relojes."), ("Papá", "Lo operaron de la rodilla derecha, no puede caminar mucho."),
    ("Auto", "La cubierta delantera izquierda está gastada."), ("Auto", "La verificación técnica vence en septiembre."), ("Auto", "Carga nafta súper, unos cuarenta litros."), ("Moto", "La Honda está guardada en lo de Martín."),
    ("Casa", "El alquiler se ajusta cada seis meses por inflación."), ("Casa", "La térmica del living salta si prenden el horno y el aire juntos."), ("Casa", "El gasista matriculado es Osvaldo."), ("Casa", "La pintura del comedor es blanco tiza."),
    ("Trabajo", "El informe mensual se entrega el último viernes."), ("Trabajo", "Romina es la nueva jefa de compras."), ("Trabajo", "La contraseña del wifi de la oficina está pegada en la heladera."), ("Trabajo", "Le prometieron home office los martes."),
    ("Juego", "El personaje principal salta doble con el botón A."), ("Juego", "Falta componer la música del nivel del bosque."), ("Juego", "Los sprites se exportan a 512 píxeles."), ("Salud", "El dermatólogo le recetó una crema para los codos."),
    ("Salud", "Duerme mal si toma café después de las cinco."), ("Salud", "Hace pilates por una contractura en el cuello."), ("Viaje", "El pasaporte vence en noviembre del año que viene."), ("Viaje", "Quieren alquilar una cabaña con parrilla en Tandil."),
    ("Finanzas", "Está juntando para cambiar la computadora."), ("Finanzas", "La tarjeta cierra el día veinte."), ("Gustos", "No soporta el cilantro."), ("Gustos", "Su película preferida es El secreto de sus ojos."),
    ("Mascotas", "La gata Frida se vacuna en abril."), ("Mascotas", "Toby le tiene terror a los fuegos artificiales."), ("Amigos", "Martín se casa en octubre en una quinta de Pilar."), ("Amigos", "Lucía se mudó a Barcelona por trabajo.")
]
let preguntas3: [(String, Int)] = [
    ("¿qué día va a la pileta la nena?", 0), ("me piden en la guardia si Mora no puede tomar algún antibiótico", 1), ("¿a quién invito para que juegue con Mora?", 2), ("quiero comprarle zapatillas a Mora, ¿qué número?", 3),
    ("¿en qué puesto ataja Nico?", 4), ("¿qué torta le puedo hacer a Nico?", 5), ("se me paró el reloj de pared, ¿quién me lo arregla?", 6), ("¿vamos a pata con mi viejo hasta la plaza?", 7),
    ("¿qué goma tengo que cambiar?", 8), ("¿hasta cuándo tengo la VTV?", 9), ("¿qué le pongo al tanque?", 10), ("¿dónde quedó la Honda?", 11),
    ("¿cada cuánto me aumentan el alquiler?", 12), ("se corta la luz en el living, ¿por qué será?", 13), ("hay olor a gas, ¿a quién llamo?", 14), ("quiero retocar la pared del comedor, ¿qué color era?", 15),
    ("¿cuándo hay que mandar el informe?", 16), ("¿con quién hablo en compras?", 17), ("no me acuerdo la clave de internet de la oficina", 18), ("¿qué día trabajo desde casa?", 19),
    ("¿con qué tecla salta el personaje?", 20), ("¿qué me falta para terminar el bosque?", 21), ("¿a qué resolución saco los dibujos del juego?", 22), ("se me resecó la piel de los brazos, ¿qué me habían dado?", 23),
    ("¿me hace mal un cafecito a esta hora?", 24), ("¿por qué voy a pilates?", 25), ("¿tengo los documentos al día para viajar afuera?", 26), ("¿a dónde queríamos ir a hacer un asado?", 27),
    ("¿para qué estoy ahorrando?", 28), ("¿conviene comprar hoy o después del cierre?", 29), ("¿qué hierba no le pongo a los tacos?", 30), ("recomendame qué volver a ver esta noche", 31),
    ("¿cuándo la llevo a la veterinaria a Frida?", 32), ("¿qué hago con el perro en Año Nuevo?", 33), ("¿qué casamiento tengo este año?", 34), ("¿quién de mis amigos vive en España?", 35)
]
let ajenas3 = ["hola che, todo bien?", "¿cómo se juega al truco?", "escribí un mail pidiendo vacaciones", "¿qué es la inflación núcleo?", "¿cuánto mide el Aconcagua?", "decime sinónimos de rápido", "¿por qué el cielo es azul?",
               "explicame qué es un sprite", "¿cuántos litros de nafta entran en un tanque común?", "¿quién inventó el reloj?", "contame la historia del ferrocarril argentino", "¿qué diferencia hay entre un gato y un tigre?",
               "traducí al inglés: la casa es grande", "¿cómo se hace el pan?", "dame un consejo para hablar en público", "¿qué película ganó el Oscar en 2010?", "¿cómo funciona un pasaporte electrónico?", "ordená estos números: 5, 3, 9",
               "¿qué ejercicios sirven para la espalda?", "inventá un trabalenguas", "¿qué es pilates?", "¿cuál es la capital de España?", "gracias, me re sirvió", "¿qué opinás del home office?"]

// Cuarta batería (0.12): escrita antes de tocar los umbrales y sin mirar los resultados de la tercera caso por caso. Los números se eligieron con las tres primeras y se comprobaron acá.
let fichas4: [(String, String)] = [
    ("Abuela", "Vive en el tercer piso sin ascensor."), ("Abuela", "Toma la pastilla de la presión a las ocho de la mañana."), ("Hermano", "Trabaja de noche, no llamarlo antes del mediodía."), ("Hermano", "Le debe plata desde el verano."),
    ("Paula", "Es vegetariana desde los veinte."), ("Paula", "Le encantan las novelas policiales."), ("Paula", "Cumple el 2 de julio."), ("Casa", "La llave de paso del gas está detrás de la heladera."),
    ("Casa", "El consorcio se paga antes del día diez."), ("Casa", "El filtro del aire acondicionado se limpia cada dos meses."), ("Trabajo", "La clienta de Pilar siempre paga tarde."), ("Trabajo", "La presentación va con fondo oscuro y letra grande."),
    ("Trabajo", "Guarda los presupuestos en una carpeta azul."), ("Teléfono", "La batería dura poco, pensaba cambiarla en marzo."), ("Bici", "La trabó con un candado de combinación, prefiere no usar llave."), ("Salud", "Los ácaros le dan estornudos."),
    ("Salud", "Se marca turno con la dentista Gómez por WhatsApp."), ("Salud", "Tiene los lentes viejos de repuesto en la guantera."), ("Cocina", "El horno calienta de más, hay que poner veinte grados menos."), ("Cocina", "La receta de los ñoquis es la de la nona, sin huevo."),
    ("Guitarra", "Le cambió las cuerdas en noviembre."), ("Curso", "La clase de inglés es por videollamada los jueves."), ("Curso", "Le cuestan los verbos irregulares."), ("Vacaciones", "Reservaron una casa en Mar Azul para la segunda quincena de enero."),
    ("Vecino", "Hugo se queja si hay música después de las once."), ("Perra", "Lola se escapa si queda el portón abierto."), ("Perra", "El alimento de Lola es el de la bolsa verde."), ("Gustos", "Prefiere que le contesten corto y sin vueltas."),
    ("Gustos", "No mira películas de terror."), ("Proyecto", "La maqueta del robot necesita pilas recargables.")
]
let preguntas4: [(String, Int)] = [
    ("¿puede subir sola mi abuela con las bolsas?", 0), ("¿a qué hora le toca el remedio a la abuela?", 1), ("¿es buena hora para llamar a mi hermano? son las diez de la mañana", 2), ("¿quién me tiene que devolver guita?", 3),
    ("viene Paula a cenar, ¿qué cocino?", 4), ("¿qué libro le regalo a Paula?", 5), ("¿falta mucho para el cumple de Paula?", 6), ("se siente olor a gas, ¿dónde corto?", 7),
    ("¿hasta cuándo puedo pagar las expensas?", 8), ("¿cada cuánto hay que lavar el filtro del split?", 9), ("¿a quién le tengo que reclamar un pago?", 10), ("¿cómo armo las diapositivas?", 11),
    ("¿dónde dejé los presupuestos?", 12), ("el celu se me apaga enseguida, ¿qué iba a hacer?", 13), ("¿cómo abro el candado de la bici?", 14), ("¿por qué estornudo tanto en mi pieza?", 15),
    ("me duele una muela, ¿a quién le escribo?", 16), ("se me rompieron los anteojos, ¿tengo otros?", 17), ("voy a hacer una torta, ¿a cuánto pongo el horno?", 18), ("¿los ñoquis de mi familia llevan huevo?", 19),
    ("¿cuándo cambié las cuerdas?", 20), ("¿qué tengo los jueves?", 21), ("¿qué me conviene practicar de inglés?", 22), ("¿a dónde nos vamos en el verano?", 23),
    ("quiero hacer una fiesta el sábado, ¿algún vecino se molesta?", 24), ("¿por qué hay que cerrar siempre el portón?", 25), ("¿qué comida le compro a la perra?", 26), ("¿cómo me gusta que me respondas?", 27),
    ("¿qué género de películas evito?", 28), ("¿qué compro para la maqueta del robot?", 29)
]
let ajenas4 = ["¿qué tal?", "buenas noches, hasta mañana", "¿cómo se limpia un horno?", "¿cuántos huevos lleva una tortilla?", "¿qué es una hipoteca?", "resumime El Principito",
               "¿por qué estornudan los perros?", "escribí un cuento corto de un robot", "¿cuál es el mejor candado?", "¿cuántos grados son 350 Fahrenheit?", "¿qué significa WhatsApp?", "decime los verbos irregulares más comunes en inglés",
               "¿cómo se afina una guitarra?", "¿cuántos habitantes tiene Mar del Plata?", "dame una rutina de estiramiento", "¿qué hace un consorcio?", "¿las pilas recargables contaminan?", "contame una historia de terror",
               "¿quién pintó La noche estrellada?", "ok, perfecto", "armá una tabla con los planetas", "¿cómo funciona un ascensor?", "¿es malo tomar mucho café?", "traducí al portugués: no hay luz",
               "¿qué me recomendás para dormir mejor?", "¿cómo saco una mancha de vino?", "¿qué diferencia hay entre alquiler y leasing?", "escribime un mensaje para felicitar a un compañero", "¿qué hora es en Japón?", "jajaja buenísimo"]

// Quinta batería (0.12): escrita después de fijar los umbrales y la vara para las preguntas generales. Busca romperlos:
// preguntas propias con forma de pregunta general, y generales con palabras de las fichas.
let fichas5: [(String, String)] = [
    ("Gastos", "El contador se llama Ricardo Paz."), ("Gastos", "El monotributo vence el día veinte."), ("Casa", "La clave de la alarma cambia cada enero."), ("Casa", "El lavarropas hace ruido desde que lo movieron."),
    ("Casa", "La planta del balcón es un potus, va a la sombra."), ("Suegra", "Es fanática de Boca y no se le puede hablar en el partido."), ("Suegra", "Le cae mal el ajo."), ("Sofi", "Está en segundo año de medicina."),
    ("Sofi", "Tiene el examen de anatomía el nueve de febrero."), ("Sofi", "Se levanta tarde los fines de semana."), ("Auto", "El mecánico es Beto, atiende hasta las seis."), ("Auto", "La patente se paga en cuotas."),
    ("Trabajo", "El jefe pidió no usar siglas en los informes."), ("Trabajo", "La impresora del segundo piso no anda."), ("Salud", "El médico clínico atiende los lunes."), ("Salud", "El azúcar le dio un poco alta en el último análisis."),
    ("Comida", "La pizza que más pide es la de rúcula."), ("Comida", "El pan lo compra en la panadería de la esquina."), ("Viaje", "El vuelo a Mendoza sale a las siete de la mañana."), ("Viaje", "Los pasajes los sacó con millas."),
    ("Proyecto", "El servidor de pruebas se reinicia todas las noches."), ("Proyecto", "La contraseña del repositorio la tiene Julián."), ("Gato", "Pancho toma agua solo de la canilla."), ("Gato", "Pancho duerme arriba del modem.")
]
let preguntas5: [(String, Int)] = [
    ("¿cómo se llama el contador?", 0), ("¿cuándo vence el monotributo?", 1), ("¿la clave de la alarma es la misma del año pasado?", 2), ("¿por qué el lavarropas hace tanto ruido?", 3),
    ("¿el potus va al sol?", 4), ("¿es buen momento para llamar a la suegra? hoy juega Boca", 5), ("¿la suegra puede comer alioli?", 6), ("¿qué estudia Sofi?", 7),
    ("¿cuándo rinde Sofi?", 8), ("¿es tarde para despertar a Sofi un domingo a las diez?", 9), ("¿hasta qué hora está abierto el taller?", 10), ("¿la patente se paga toda junta?", 11),
    ("¿puedo poner siglas en el informe?", 12), ("¿qué impresora está rota?", 13), ("¿qué día atiende el clínico?", 14), ("¿por qué hay que aflojar con los postres?", 15),
    ("pedí una pizza, la de siempre", 16), ("¿dónde se compra el pan?", 17), ("¿a qué hora sale el vuelo?", 18), ("¿cómo se pagaron los pasajes?", 19),
    ("¿por qué el servidor se cae a la noche?", 20), ("¿quién es el que tiene la clave del repositorio?", 21), ("¿por qué Pancho no toma del plato?", 22), ("¿por qué se corta internet? ¿puede ser el gato?", 23)
]
let ajenas5 = ["¿qué es el monotributo?", "¿cómo se cuida un potus?", "¿cuánto dura la carrera de medicina?", "¿quién inventó la pizza?", "¿cómo funciona una alarma?", "¿qué diferencia hay entre un médico clínico y un cardiólogo?",
               "¿cuándo se fundó Boca?", "¿cuántos gatos hay en el mundo?", "¿cómo se cambia una contraseña en Windows?", "escribí un poema sobre Mendoza", "¿qué es un servidor?", "¿el ajo es bueno para la salud?",
               "decime tres razas de gatos", "¿cómo se hace pan de ajo?", "¿qué hace un contador?", "buenas, ¿cómo andás?", "gracias por todo", "¿cuál es el río más largo del mundo?",
               "¿por qué los gatos ronronean?", "¿qué son las millas de avión?", "dame ideas para un cumpleaños", "traducí al francés: buenas noches", "¿cuánto pesa un auto?", "¿qué tiempo hace en Ushuaia en verano?"]

func evaluar(_ etiqueta: String, gguf: String?, soloPalabras: Bool = false) async throws {
    try await evaluar(etiqueta + ", batería 1", gguf: gguf, soloPalabras: soloPalabras, fichas: fichas, preguntas: preguntas, ajenas: ajenas)
    try await evaluar(etiqueta + ", batería 2 sin ajustar", gguf: gguf, soloPalabras: soloPalabras, fichas: fichas2, preguntas: preguntas2, ajenas: ajenas2)
    try await evaluar(etiqueta + ", batería 3 sin ajustar", gguf: gguf, soloPalabras: soloPalabras, fichas: fichas3, preguntas: preguntas3, ajenas: ajenas3)
    try await evaluar(etiqueta + ", batería 4 sin ajustar", gguf: gguf, soloPalabras: soloPalabras, fichas: fichas4, preguntas: preguntas4, ajenas: ajenas4)
    try await evaluar(etiqueta + ", batería 5, para romperlo", gguf: gguf, soloPalabras: soloPalabras, fichas: fichas5, preguntas: preguntas5, ajenas: ajenas5)
}
func evaluar(_ nombre: String, gguf: String?, soloPalabras: Bool, fichas: [(String, String)], preguntas: [(String, Int)], ajenas: [String]) async throws {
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
        if perfil != nil {
            // Con qué se decide: puesto de la correcta, su parecido, el mejor ajeno, y el promedio y el desvío de todas.
            let orden = todos.sorted { $0.1 > $1.1 }
            let puesto = (orden.firstIndex { $0.0.text == fichas[i].1 } ?? 98) + 1
            let suya = orden.first { $0.0.text == fichas[i].1 }?.1 ?? 0, ajena = orden.first { $0.0.text != fichas[i].1 }?.1 ?? 0
            print("   dato si|\(q)|\(puesto)|\(suya)|\(ajena)|\(orden.map { String($0.1) }.joined(separator: ","))")
        }
        for (c, s) in todos { if c.text == fichas[i].1 { buenos.append(s) } else { malos.append(s) } }
    }
    var falsas: [String] = []
    for q in ajenas {
        let (hits, todos) = try await buscar(q)
        if !hits.isEmpty { ruido += 1; falsas.append("\(q) → \(hits[0].chunk.text.prefix(30)) \(String(format: "%.2f", hits[0].score))") }
        if perfil != nil { print("   dato no|\(q)|0|0|\(todos.map(\.1).max() ?? 0)|\(todos.map(\.1).sorted(by: >).map { String($0) }.joined(separator: ","))") }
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
for ruta in rutas { try await evaluar((ruta as NSString).lastPathComponent, gguf: ruta) }
print("Modelo de Apple para clasificar: \(AuxiliaryModel.appleStatus().text)")

// MARK: Partes de la app que en Linux no se pueden probar

var fallas = 0
func comprobar(_ nombre: String, _ bien: Bool, _ detalle: String = "") {
    print("COMPROBACIÓN \(nombre): \(bien ? "bien" : "FALLA") \(detalle)")
    if !bien { fallas += 1 }
}

// Respaldo: abre con su frase, no abre con otra ni si se cambió un byte.
var charlas = ChatArchive()
charlas.append(ChatMessage(role: .user, text: "hola ñandú", at: Date(timeIntervalSince1970: 1_790_000_000)))
let contenido = BackupContent(app: "0.11.0", createdAt: Date(timeIntervalSince1970: 1_790_000_000), archive: charlas, memory: MemoryLibrary())
let frase = "una frase larga con ñ"
let sellado = try BackupBox.seal(contenido, passphrase: frase)
comprobar("respaldo ida y vuelta", (try? BackupBox.open(sellado, passphrase: frase)) == contenido)
comprobar("respaldo con otra frase", (try? BackupBox.open(sellado, passphrase: "otra frase cualquiera")) == nil)
var tocado = sellado
tocado[tocado.count - 5] ^= 1
comprobar("respaldo alterado", (try? BackupBox.open(tocado, passphrase: frase)) == nil)
comprobar("respaldo sin texto a la vista", sellado.range(of: Data("ñandú".utf8)) == nil)

// Persistencia real en disco: migrar los JSON, cerrar, reabrir, y abrir con la base rota.
let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
try charlas.save(to: raiz.appendingPathComponent("chats.json"))
do {
    let primera = ChatPersistence(root: raiz).open()
    comprobar("migra al abrir", primera.archive.active?.messages.first?.text == "hola ñandú" && primera.notice != nil)
    let guarda = ChatPersistence(root: raiz)
    var abierta = guarda.open().archive
    abierta.append(ChatMessage(role: .assistant, text: "¡hola!"))
    guarda.flush(abierta)
    let otra = ChatPersistence(root: raiz).open()
    comprobar("guarda y reabre", otra.archive.active?.messages.count == 2 && otra.notice == nil)
}
try Data("esto no es una base".utf8).write(to: raiz.appendingPathComponent(ChatDatabase.fileName))
let rota = ChatPersistence(root: raiz).open()
comprobar("base dañada: recupera la copia", rota.archive.active?.messages.first?.text == "hola ñandú")

// Un PDF que es solo imagen: se dibuja texto, se rasteriza y se mete como foto.
func paginaEscaneada(_ texto: String) -> URL? {
    let w = 1240, h = 1754
    guard let lienzo = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    lienzo.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); lienzo.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let letra = CTFontCreateWithName("Helvetica" as CFString, 38, nil)
    for (i, renglon) in texto.components(separatedBy: "\n").enumerated() {
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: renglon, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): letra]))
        lienzo.textPosition = CGPoint(x: 100, y: CGFloat(1600 - i * 70)); CTLineDraw(linea, lienzo)
    }
    let url = raiz.appendingPathComponent("escaneado.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let imagen = lienzo.makeImage(), let pdf = CGContext(url as CFURL, mediaBox: &caja, nil) else { return nil }
    pdf.beginPDFPage(nil); pdf.draw(imagen, in: caja); pdf.endPDFPage(); pdf.closePDF()
    return url
}
if let url = paginaEscaneada("Factura de luz número 7431\nVence el 14 de marzo de 2027\nTotal a pagar: 25.300 pesos") {
    let lectura = try? await DocumentReader.read(url) { _, _ in }
    let cuerpo = lectura?.file.body ?? ""
    comprobar("PDF escaneado", ["7431", "14 de marzo", "25.300"].allSatisfy(cuerpo.contains), cuerpo.replacingOccurrences(of: "\n", with: " / "))
}

// Una página real.
let leidas = await PageReader.read([SearchHit(title: "Buenos Aires", url: "https://es.wikipedia.org/wiki/San_Miguel_(Buenos_Aires)", line: ""), SearchHit(title: "Local", url: "https://192.168.0.1/", line: "")])
comprobar("lee una página real", (leidas[1]?.paragraphs.count ?? 0) > 5 && leidas[2] == nil, "\(leidas[1]?.paragraphs.count ?? 0) párrafos")
if let pagina = leidas[1] {
    let tramos = PassageRanker.pick(query: "¿cuántos habitantes tiene San Miguel?", pages: [(1, pagina)], maxCharacters: 1500)
    comprobar("el tramo contesta y no trae código", tramos.contains { $0.text.contains("habitantes") } && !tramos.contains { $0.text.contains("[[") || $0.text.contains("class=") })
    print("   tramos elegidos: \(tramos.map { String($0.text.prefix(300)) }.joined(separator: " // "))")
}
exit(fallas == 0 ? 0 : 1)
