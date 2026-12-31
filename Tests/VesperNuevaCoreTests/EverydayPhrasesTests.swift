import XCTest
@testable import VesperNuevaCore

/// Frases de todos los días en rioplatense que NO tienen que disparar nada. Si aparece un falso positivo nuevo, va acá.
final class EverydayPhrasesTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private let now = Date(timeIntervalSince1970: 1_796_566_800)

    private let chatter = [
        "¿Cómo pinta el finde?", "Hace dos años saqué una foto de mi perro", "hace frío hoy", "Pinta que va a llover mañana a las 8",
        "¿Qué pasa con la reunión de mañana a las 8?", "Necesito contarte cómo fue la reunión de ayer", "Hace una semana tuve una reunión horrible",
        "Mi jefe pone reuniones a las 7 de la mañana", "La foto de perfil de Juan es de hace mil años", "¿Quién hace la imagen de marca de Coca Cola?",
        "Quiero crear una imagen de marca para mi negocio", "Me acordé del turno de las 10 cuando ya era tarde", "¿Cuándo es el evento de la escuela?",
        "Ayer me pasó algo raro en el turno de la noche", "El dibujo de Mora quedó hermoso", "Estuve buscando trabajo todo el día",
        "¿Me hacés un resumen de esta foto?", "Se me cambia el humor a las 6 de la tarde", "Corre el rumor de una reunión a las 5",
        "¿A qué hora era la reunión?", "me pasa que a las 8 salgo", "Pasa que la reunión de las 8 fue un desastre", "hoy no quiero memorizar nada de eso",
        "Mi mamá pinta cuadros y hace una foto por día", "Hacé de cuenta que sos un pirata", "Haceme acordar por qué era importante esto",
        "¿Podés explicarme qué es una imagen vectorial?", "Creo que la foto de anoche salió movida", "no me crees una imagen de nada",
        "Contame cómo crear una imagen de disco en Linux", "Adelanta un poco la historia", "Anoche puse la alarma y no sonó"
    ]

    func testEverydayTalkDoesNotFireAnything() {
        for phrase in chatter {
            XCTAssertNil(ImageAsk.extract(phrase), "imagen: \(phrase)")
            XCTAssertNil(SearchAsk.extract(phrase), "búsqueda: \(phrase)")
            XCTAssertNil(MemoryAsk.extract(phrase), "memoria: \(phrase)")
            XCTAssertEqual(Agenda.parse(phrase, now: now, timeZone: zone), .none, "agenda: \(phrase)")
        }
    }

    func testRealImageRequestsStillWork() {
        let asks: [(String, String)] = [
            ("Creame una imagen de un faro", "un faro"), ("Hacé una imagen de un gato con sombrero", "un gato con sombrero"),
            ("Che VESPER, haceme un dibujo de Mora en la playa", "Mora en la playa"), ("¿Podés crear una imagen de un bosque?", "un bosque"),
            ("quiero que me hagas una foto de un tren viejo", "un tren viejo"), ("Pintá un atardecer en el campo", "un atardecer en el campo"),
            ("Dibujá un dragón", "un dragón"), ("Generá una ilustración de una nave", "una nave"), ("por favor generame otra imagen de la luna", "la luna")
        ]
        for (phrase, prompt) in asks { XCTAssertEqual(ImageAsk.extract(phrase), prompt, phrase) }
    }

    func testPoliteAgendaRequestsWork() {
        let asks: [(String, AgendaKind, String)] = [
            ("¿Podés ponerme una alarma mañana a las 7?", .alarm, "Alarma"), ("quiero que me recuerdes comprar pan", .reminder, "comprar pan"),
            ("Hola, necesito agendar dentista mañana a las 15", .event, "dentista"), ("quiero una alarma a las 6", .alarm, "Alarma"),
            ("mañana a las 8 poneme una alarma", .alarm, "Alarma"), ("hacé un recordatorio de pagar la luz", .reminder, "pagar la luz")
        ]
        for (phrase, kind, title) in asks {
            guard case .ready(let draft) = Agenda.parse(phrase, now: now, timeZone: zone) else { XCTFail(phrase); continue }
            XCTAssertEqual(draft.kind, kind, phrase)
            XCTAssertEqual(draft.title, title, phrase)
        }
        guard case .ready(let moved) = Agenda.parse("¿podés pasar la reunión para las 16?", now: now, timeZone: zone) else { return XCTFail("mover") }
        XCTAssertTrue(moved.editing)
    }
}

final class ToolRouterTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private let now = Date(timeIntervalSince1970: 1_796_566_800)

    /// Encontrado en el simulador: un modelo de 0.8B no entendía el pedido y decía que lo había guardado.
    func testClearRemindersDoNotNeedTheModel() throws {
        for phrase in ["no me dejes olvidar de pagar la luz mañana a las 10", "Que no se me pase pagar la luz mañana a las 10.", "No me quiero olvidar de pagar la luz mañana a las 10"] {
            let made = try XCTUnwrap(ToolRouter.direct(phrase, now: now, timeZone: zone), phrase)
            XCTAssertEqual(made.kind, .reminder)
            XCTAssertEqual(made.state, .pending)
            XCTAssertTrue(made.question.lowercased().contains("pagar la luz"), made.question)
            XCTAssertTrue(made.question.contains("10"), made.question)
            guard case .ready(let draft) = Agenda.parse(made.payload, now: now, timeZone: zone) else { XCTFail(phrase); continue }
            XCTAssertNotNil(draft.when)
        }
        for phrase in ["no me dejes olvidar", "no me quiero olvidar de vos", "¿cómo hago para que no se me pase el arroz?", "ayer me olvidé de pagar la luz", "no me dejes sola", "no quiero olvidarme de mi abuela Rosa"] {
            XCTAssertNil(ToolRouter.direct(phrase, now: now, timeZone: zone), phrase)
        }
    }

    /// Medido con Gemma 4 E2B y Qwen 3.8 9B: lo que respondieron de verdad en CI.
    func testWhatRealModelsAnswered() {
        func made(_ json: String, _ message: String) -> ActionProposal? { ToolRouter.validate(ToolDecision.parse(json)!, message: message, now: now, timeZone: zone) }
        for what in ["despertarme", "despertar", ""] {
            let alarm = made(#"{"accion":"alarma","que":"\#(what)","cuando":"mañana a las 7","seguro":true}"#, "necesito que me despiertes mañana a las 7")
            XCTAssertEqual(alarm?.kind, .alarm, what)
        }
        XCTAssertNil(made(#"{"accion":"imagen","que":"foto hermosa de mi perro","cuando":"","seguro":true}"#, "ayer saqué una foto hermosa de mi perro"))
        XCTAssertEqual(made(#"{"accion":"imagen","que":"un gato astronauta","cuando":"","seguro":true}"#, "quiero ver un dibujo de un gato astronauta")?.kind, .image)
        XCTAssertFalse(ToolRouter.worthAsking("¿cómo pinta el finde?"))
    }

    func testFalseClaimsAreCorrected() {
        let asked = "no me dejes olvidar de pagar la luz mañana a las 10"
        for reply in ["Listo. Guardé una alerta en Mora.  ¿Qué tal?", "¡Dale! Ya te lo anoté.", "Te lo recuerdo mañana a las 10.", "Perfecto, agendé el pago.", "Puse una alarma para las 10."] {
            XCTAssertTrue(ActionClaim.isFalse(reply, to: asked), reply)
        }
        for reply in ["No guardé nada todavía. ¿Querés que lo haga?", "Decime «Recordame pagar la luz mañana a las 10».", "¿Querés que lo anote?", "Que alguien lo anote ahora.", "Vence el martes."] {
            XCTAssertFalse(ActionClaim.isFalse(reply, to: asked), reply)
        }
        XCTAssertFalse(ActionClaim.isFalse("Guardé silencio y me fui.", to: "contame un cuento de piratas"))
    }

    func testOnlySuspiciousMessagesReachTheModel() {
        XCTAssertTrue(ToolRouter.worthAsking("no me dejes olvidar de llamar al plomero"))
        XCTAssertTrue(ToolRouter.worthAsking("¿a cuánto está el dólar?"))
        XCTAssertFalse(ToolRouter.worthAsking("ayer saqué una foto hermosa de mi perro"))
        XCTAssertFalse(ToolRouter.worthAsking("me encantó el logo de esa marca"))
        XCTAssertFalse(ToolRouter.worthAsking("me acordé de que mañana juega Boca"))
        XCTAssertTrue(ToolRouter.worthAsking("haceme que me acorde de comprar pan"))
        XCTAssertTrue(ToolRouter.worthAsking("me acordé tarde, agendame el turno para el lunes"))
        XCTAssertTrue(ToolRouter.worthAsking("quiero ver un dibujo de un gato"))
        XCTAssertTrue(ToolRouter.worthAsking("mandá la foto al calendario del turno"))
        XCTAssertEqual(ToolDecision.parse(#"{"accion":"ninguna"}"#), ToolDecision(action: .none, what: "", when: "", sure: false))
        XCTAssertFalse(ToolRouter.worthAsking("hola, cómo estás"))
        XCTAssertFalse(ToolRouter.worthAsking("contame un cuento de piratas"))
    }

    func testDecisionIsParsedAndValidated() throws {
        let raw = #"{"accion":"recordatorio","que":"llamar al plomero","cuando":"mañana a las 10","seguro":true}"#
        let decision = try XCTUnwrap(ToolDecision.parse("claro: " + raw))
        let made = try XCTUnwrap(ToolRouter.validate(decision, message: "no me dejes olvidar de llamar al plomero mañana a las 10", now: now, timeZone: zone))
        XCTAssertEqual(made.kind, .reminder)
        XCTAssertEqual(made.state, .pending)
        XCTAssertTrue(made.question.contains("llamar al plomero"))
        XCTAssertTrue(made.question.contains("10:00"))
        guard case .ready(let draft) = Agenda.parse(made.payload, now: now, timeZone: zone) else { return XCTFail("tiene que volver a leerse igual") }
        XCTAssertEqual(draft.title, "llamar al plomero")
    }

    func testInventedDataIsRejected() {
        let invented = ToolDecision(action: .alarm, what: "", when: "mañana a las 5", sure: true)
        XCTAssertNil(ToolRouter.validate(invented, message: "despertame temprano", now: now, timeZone: zone))
        let unsure = ToolDecision(action: .search, what: "dólar", when: "", sure: false)
        XCTAssertNil(ToolRouter.validate(unsure, message: "el dólar me tiene harto", now: now, timeZone: zone))
        let foreign = ToolDecision(action: .search, what: "cómo hackear un banco", when: "", sure: true)
        XCTAssertNil(ToolRouter.validate(foreign, message: "¿a cuánto está el dólar?", now: now, timeZone: zone))
        let secret = ToolDecision(action: .memory, what: "mi clave es hola1234", when: "", sure: true)
        XCTAssertNil(ToolRouter.validate(secret, message: "acordate que mi clave es hola1234", now: now, timeZone: zone))
        XCTAssertNil(ToolDecision.parse("no sé"))
        XCTAssertNil(ToolDecision.parse(#"{"accion":"borrar_todo","que":"","cuando":"","seguro":true}"#))
    }

    func testAnswersToAProposal() {
        for yes in ["sí", "Dale", "sí, dale", "ok", "hacelo por favor"] { XCTAssertEqual(ToolRouter.answer(yes), .yes, yes) }
        for no in ["no", "no, dejá", "no gracias", "cancelá"] { XCTAssertEqual(ToolRouter.answer(no), .no, no) }
        for other in ["sí pero a las 9", "no sé qué hacer con esto hoy", "contame un cuento", "bueno, te cuento lo de ayer"] { XCTAssertEqual(ToolRouter.answer(other), .other, other) }
    }

    func testGrammarNamesEveryAction() {
        for action in ToolDecision.Action.allCases { XCTAssertTrue(ToolRouter.grammar.contains("\\\"\(action.rawValue)\\\""), action.rawValue) }
    }
}

final class SecretGuardTests: XCTestCase {
    func testRealKeyShapesAreCaught() {
        // Armadas en partes para que ningún escáner las confunda con claves de verdad.
        let filler = "aB3dE5fG7hJ9kL2mN4pQ6rS8"
        let shapes = ["sk" + "-" + filler, "ghp" + "_" + filler, "hf" + "_" + filler, "AK" + "IA" + "ABCDEFGH12345678", "BSA" + filler,
                      "mi contraseña es Pepito2024", "el pin del banco: 4821", "clave del wifi es casa-1234", "4111 1111 1111 1111",
                      String(repeating: "a1b2c3d4", count: 1) + "9f8e7d6c5b4a39281706f5e4d3c2b1a0"]
        for text in shapes { XCTAssertTrue(SecretGuard.isSecret(text), text) }
    }

    func testOrdinaryTextIsNotASecret() {
        for text in ["un faro al atardecer", "la clave es dormir bien", "Mora cumple el 14 de marzo de 2019", "mi teléfono viejo era el 3310",
                     "el token del juego se perdió", "https://es.wikipedia.org/wiki/Buenos_Aires", "supercalifragilisticoespialidoso y otras palabras larguísimas"] {
            XCTAssertFalse(SecretGuard.isSecret(text), text)
        }
    }
}
