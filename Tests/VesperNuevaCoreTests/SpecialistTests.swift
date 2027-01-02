import XCTest
@testable import VesperNuevaCore

final class SpecialistTests: XCTestCase {
    func testActiveOnlyAfterARealListo() {
        var board = SpecialistBoard()
        XCTAssertEqual(board.agendaBadge, "Sin probar")
        XCTAssertTrue(board.agendaEnabled)
        board.noteAgenda("No quedó. el iPhone no dejó usar el Calendario.")
        XCTAssertEqual(board.agendaBadge, "Sin probar")
        board.noteAgenda("Todavía no. Falta la hora.")
        XCTAssertFalse(board.agendaProven)
        board.noteAgenda("Listo, alarma para el lunes 7 de diciembre, 08:00. Suena aunque esté en silencio.")
        XCTAssertEqual(board.agendaBadge, "Activo")
        board.agendaEnabled = false
        XCTAssertEqual(board.agendaBadge, "Apagado")
        XCTAssertTrue(board.agendaProven, "Apagar no borra la prueba")
        XCTAssertFalse(SpecialistBoard.agendaOff.hasPrefix("Listo"))
    }

    func testAgentsIsARealMenuEntry() {
        XCTAssertEqual(Feature.menuFeatures, [.agents, .models, .providers, .costs, .studio, .tasks, .settings])
        XCTAssertFalse(Feature.agents.onHome == false)
        XCTAssertTrue(Feature.agents.onHome)
        XCTAssertTrue(Feature.settings.onHome)
        XCTAssertEqual(HomeLayout.factoryOrder, ["chat", "images", "agents", "memory", "settings"])
    }

    func testImageAskTakesThePromptAndLeavesAgendaAlone() {
        XCTAssertEqual(ImageAsk.extract("Creame una imagen de una ciudad futurista de noche"), "una ciudad futurista de noche")
        XCTAssertEqual(ImageAsk.extract("Dibujame un faro al atardecer"), "un faro al atardecer")
        XCTAssertNil(ImageAsk.extract("creame un recordatorio de comprar leche"))
        XCTAssertNil(ImageAsk.extract("poneme una alarma a las 8"))
        let long = "Generá una imagen de una estación espacial futurista orbitando un planeta gigantesco, con una ciudad iluminada visible sobre la superficie. Quiero un estilo de ciencia ficción hiperrealista, calidad cinematográfica, iluminación volumétrica, reflejos metálicos, detalles arquitectónicos extremadamente definidos y una atmósfera épica. La estación debe ocupar el primer plano, el planeta debe dominar el fondo y tiene que haber pequeñas naves espaciales alrededor para dar sensación de escala. Paleta de colores azul profundo, violeta y luces cálidas. Calidad visual de película de alto presupuesto, composición profesional, resolución máxima disponible. No agregues texto, letras, logotipos ni marcas de agua."
        let taken = ImageAsk.extract(long)
        XCTAssertTrue(taken?.hasPrefix("una estación espacial") == true)
        XCTAssertTrue((taken?.count ?? 0) > 200)
        let styled = ImageAsk.extract("Crear una imagen cinematográfica hiperrealista de un refugio tecnológico futurista.")
        XCTAssertEqual(styled, "cinematográfica hiperrealista de un refugio tecnológico futurista")
        XCTAssertNil(ImageAsk.extract("Crear una imagen"))
    }

    func testOldBoardKeepsAgendaWhenImagesArrive() {
        let old = #"{"agendaEnabled":false,"agendaProven":true,"agendaLast":"Listo"}"#.data(using: .utf8)!
        let board = try? JSONDecoder().decode(SpecialistBoard.self, from: old)
        XCTAssertEqual(board?.agendaEnabled, false)
        XCTAssertEqual(board?.agendaProven, true)
        XCTAssertEqual(board?.imagesBadge, "Sin probar")
        XCTAssertEqual(board?.searchBadge, "Sin probar")
        XCTAssertEqual(board?.braveOn, false)
    }

    func testSearchAskAndReport() throws {
        XCTAssertEqual(SearchAsk.extract("Busca el precio del dólar"), "el precio del dólar")
        XCTAssertEqual(SearchAsk.extract("Buscá quién ganó"), "quién ganó")
        XCTAssertEqual(SearchAsk.extract("por favor buscar recetas de pizza"), "recetas de pizza")
        XCTAssertNil(SearchAsk.extract("poneme una alarma a las 8"))
        XCTAssertNil(SearchAsk.extract("Crear una imagen cinematográfica de un faro"))
        XCTAssertNil(SearchAsk.extract("Busca"))
        let report = SearchReport.text(query: "dólar", via: "Brave", hits: [SearchHit(title: "Dólar", url: "https://ejemplo.test/dolar", line: "hoy")])
        XCTAssertTrue(report.hasPrefix("Listo"))
        XCTAssertTrue(report.contains("<https://ejemplo.test/dolar>"))
        XCTAssertFalse(SearchReport.text(query: "nada", via: "el modo gratis", hits: []).hasPrefix("Listo"))
        var zone = TimeZone(identifier: "America/Argentina/Buenos_Aires") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12)) ?? Date()
        let hits = [
            SearchHit(title: "Final del Clausura", url: "https://tn.com.ar/deportes/2026/12/07/river-final", line: "El partido se disputará el sábado 12 de diciembre, en horario a confirmar, en La Plata."),
            SearchHit(title: "Nota vieja de TyC", url: "https://www.tycsports.com/river-plate/final-id774381.html", line: "Será el sábado 12 de noviembre en el estadio de La Plata.")
        ]
        let brief = SearchBriefBuilder.make(query: "cuando juega River la final", via: "Brave", hits: hits, now: now, timeZone: zone, name: "Alex")
        XCTAssertNil(brief.sources[0].warning)
        XCTAssertTrue(brief.sources[1].warning?.contains("noviembre") == true)
        XCTAssertTrue(brief.spoken.contains("12 de diciembre"))
        XCTAssertTrue(brief.spoken.hasPrefix("Alex,"))
        XCTAssertFalse(brief.spoken.contains("http"))
        XCTAssertFalse(brief.spoken.contains("1."))
        XCTAssertTrue(brief.instruction.contains("No enumeres"))
        XCTAssertTrue(brief.instruction.contains("No usar"))
        XCTAssertEqual(SearchSpeak.plain("El sábado.\nhttps://tn.com.ar/x"), "El sábado.")
        XCTAssertEqual(SearchSpeak.plain("1. Uno\n2. Dos"), "")
        let old = #"{"id":"a","role":"assistant","text":"hola","at":"2026-12-07T15:00:00Z"}"#.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let message = try decoder.decode(ChatMessage.self, from: old)
        XCTAssertEqual(message.text, "hola")
        XCTAssertNil(message.sources)
    }
}
