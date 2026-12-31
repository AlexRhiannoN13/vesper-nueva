import XCTest
@testable import VesperNuevaCore

final class ArithmeticTests: XCTestCase {
    func testSolvesWhatIsSaidOrWritten() {
        let cases: [(String, String)] = [
            ("¿cuánto es 17 por 23?", "17 × 23 = 391"),
            ("cuánto es 1.250,50 + 3.749,50", "1.250,5 + 3.749,5 = 5.000"),
            ("¿cuánto es el 15% de 23.400?", "15% de 23.400 = 3.510"),
            ("¿cuánto es el 21 por ciento de 1000?", "21% de 1.000 = 210"),
            ("¿cuánto queda 1.000 menos el 20%?", "1.000 − 20% = 800"),
            ("calculá (3 + 4) * 2^10", "(3 + 4) × 2^10 = 7.168"),
            ("¿cuánto es 100 dividido 8?", "100 ÷ 8 = 12,5"),
            ("cuánto es 10 dividido por 3", "10 ÷ 3 ≈ 3,3333"),
            ("raíz cuadrada de 144", "√144 = 12"),
            ("¿cuánto es 12 al cuadrado más 5?", "12^2 + 5 = 149"),
            ("¿cuánto es 2 a la 20?", "2^20 = 1.048.576"),
            ("sumame 120, 340 y 55", "120 + 340 + 55 = 515"),
            ("48392 * 7731", "48.392 × 7.731 = 374.118.552"),
            ("¿cuánto es 5 más 10% de 200?", "5 + 10% de 200 = 25"),
            ("¿cuánto es 1000 pesos por 3?", "1.000 × 3 = 3.000"),
            ("¿cuánto es 10/12?", "10 ÷ 12 ≈ 0,8333"),
            ("1/2 + 1/4", "1 ÷ 2 + 1 ÷ 4 = 0,75")
        ]
        for (text, expected) in cases { XCTAssertEqual(Arithmetic.solve(text), expected, text) }
    }

    func testLeavesOrdinaryTalkAlone() {
        for text in ["hola", "tengo 3 hijos y 2 perros", "llamame al 11-5555-1234", "nos vemos a las 15:30", "el 14 de marzo", "resumime las páginas 3-5", "subió un 15%",
                     "vamos al restaurante 2 o 3 personas", "¿cuánto es mucho tiempo?", "¿cuántos años tiene Mora?", "2026-12-30", "dividido en 3 partes", "10/12", "¿cuánto queda para el 24/12?", "nos vemos el 3/4/2027", "son las 5 menos 10, ¿cuánto queda?", "sumame a la lista 2 leches y 3 panes",
                     "el dólar subió 3% entre 2023 y 2024", "+54 22 5555-1234", "llamá al +54 9 22 5555-1234", "la versión 0.12.0 anda bien", "¿cuánto da 5 dividido 0?"] {
            XCTAssertNil(Arithmetic.solve(text), text)
        }
    }

    func testNumbersAsWrittenHere() {
        XCTAssertEqual(Arithmetic.number("1.250"), 1250)
        XCTAssertEqual(Arithmetic.number("1.250.000,75"), Decimal(string: "1250000.75"))
        XCTAssertEqual(Arithmetic.number("3.5"), Decimal(string: "3.5"))
        XCTAssertEqual(Arithmetic.number("0.125"), Decimal(string: "0.125"))
        XCTAssertNil(Arithmetic.number("0.12.0"))
    }
}

final class CalendarFactTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private var now: Date { DateWords.calendar(zone).date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 22))! }
    private func fact(_ text: String) -> String? { ExactFacts.calendarFact(text, now: now, timeZone: zone) }

    func testCountsDays() {
        XCTAssertEqual(fact("¿cuántos días faltan para el 14 de marzo?"), "para el 14 de marzo (domingo 14 de marzo de 2027) faltan 74 días, o sea 10 semanas y 4 días")
        XCTAssertEqual(fact("¿cuánto falta para año nuevo?"), "para Año Nuevo (viernes 1 de enero de 2027) faltan 2 días")
        XCTAssertEqual(fact("¿cuántos días pasaron desde el 30 de octubre?"), "desde el 30 de octubre (viernes 30 de octubre de 2026) pasaron 61 días, o sea 2 meses")
        XCTAssertEqual(fact("¿qué día cae el 25 de mayo?"), "el 25 de mayo es martes 25 de mayo de 2027")
        XCTAssertEqual(fact("¿qué día fue el 9 de julio de 1816?"), "el 9 de julio de 1816 fue martes 9 de julio de 1816")
        XCTAssertNil(fact("el 14 de marzo cumple mamá"))
        XCTAssertNil(fact("¿cuántos días faltan para el 31 de febrero?"))
        XCTAssertNil(fact("¿cuántos días pasaron desde el 10 de enero hasta el 15 de marzo?"))
    }

    func testNotes() {
        XCTAssertEqual(ExactFacts.notes(for: "contame un cuento", now: now, timeZone: zone), [])
        XCTAssertEqual(ExactFacts.notes(for: "¿cuánto es 17 por 23?", now: now, timeZone: zone).count, 1)
    }
}

final class AgendaAskTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private var calendar: Calendar { DateWords.calendar(zone) }
    /// Miércoles 30 de diciembre de 2026, 15:00.
    private var now: Date { day(2026, 12, 30, 15) }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func parse(_ text: String) -> AgendaQuery? { AgendaAsk.parse(text, now: now, timeZone: zone) }

    func testReadsQuestionsAboutTheDay() throws {
        let cases: [(String, Date, Date)] = [
            ("¿qué tengo mañana?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿tengo algo el jueves?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿tengo turno el jueves?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿qué tengo hoy?", now, day(2026, 12, 31)),
            ("¿qué tengo pasado mañana?", day(2027, 1, 1), day(2027, 1, 2)),
            ("¿qué tengo que hacer mañana?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿qué tengo la semana que viene?", day(2027, 1, 4), day(2027, 1, 11)),
            ("¿estoy libre el 14 de enero?", day(2027, 1, 14), day(2027, 1, 15)),
            ("¿qué reuniones tengo?", now, day(2027, 1, 6)),
            ("mostrame mi agenda de mañana", day(2026, 12, 31), day(2027, 1, 1)),
            ("che, ¿qué tengo el finde?", day(2027, 1, 2), day(2027, 1, 4)),
            ("¿a qué hora es la reunión de mañana?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿a qué hora tengo turno el jueves?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿qué tengo mañana a la tarde?", day(2026, 12, 31), day(2027, 1, 1)),
            ("¿me queda algo hoy?", now, day(2026, 12, 31))
        ]
        for (text, start, end) in cases {
            let q = try XCTUnwrap(parse(text), text)
            XCTAssertEqual(q.range.start, start, text)
            XCTAssertEqual(q.range.end, end, text)
            XCTAssertEqual(q.name, [], text)
        }
        XCTAssertEqual(parse("¿qué recordatorios tengo?")?.want, .reminders)
        XCTAssertEqual(parse("¿qué tengo pendiente?")?.want, .reminders)
        XCTAssertEqual(parse("¿a qué hora es el turno del dentista?")?.name, MemoryRecall.contentWords("turno dentista"))
        XCTAssertEqual(parse("¿tengo turno con el dentista?")?.name, MemoryRecall.contentWords("dentista"))
    }

    func testLeavesTheRestToTheModel() {
        for text in ["tengo una reunión mañana, ¿qué me pongo?", "¿qué tengo que comprar mañana?", "¿qué tengo en la heladera hoy?", "¿qué tengo?", "mañana tengo turno con el dentista", "¿qué hago con mi turno del jueves?",
                     "¿qué hay para comer hoy?", "¿qué tuve ayer?", "poneme una alarma mañana a las 8", "agendame una reunión el jueves", "¿tengo que llevar abrigo mañana?", "¿cuándo es el partido de Boca?", "¿qué clima hay mañana?",
                     "¿qué tengo que hacer para sacar un turno en el PAMI?", "¿qué tengo que hacer en una entrevista de trabajo?", "¿qué tengo que hacer para cancelar un vuelo?", "¿me ayudás a preparar mi entrevista de mañana?",
                     "¿me ayudás a organizar mi agenda?", "¿me das ideas para mi clase de inglés?", "¿tengo derecho a cambiar el vuelo?", "¿qué eventos hay este finde en Buenos Aires?", "¿cuántos eventos hay en los Juegos Olímpicos?",
                     "¿estoy a tiempo de sacar turno para la vacuna?", "¿me explicás qué es un recordatorio?", "¿qué día es mejor para pedir turno en el médico?", "¿cuándo es mejor comprar un vuelo a Brasil?",
                     "¿qué hora es? tengo turno a las 5"] {
            XCTAssertNil(parse(text), text)
        }
    }

    func testAnswersFromWhatIsThere() throws {
        let items = [
            AgendaItem(title: "Cena\ncon Raúl", start: day(2026, 12, 31, 21), end: day(2026, 12, 31, 23)),
            AgendaItem(title: "Control con el dentista", start: day(2026, 12, 31, 10), end: day(2026, 12, 31, 11)),
            AgendaItem(title: "Pagar la luz", start: day(2026, 12, 31, 9), reminder: true)
        ]
        let q = try XCTUnwrap(parse("¿qué tengo mañana?"))
        XCTAssertEqual(AgendaAsk.say(q, items: items, now: now, timeZone: zone), """
        Tenés 3 cosas mañana, jueves 31 de diciembre:
        - 09:00: Pagar la luz (recordatorio)
        - 10:00 a 11:00: Control con el dentista
        - 21:00 a 23:00: Cena con Raúl
        """)
        XCTAssertEqual(AgendaAsk.say(q, items: [], now: now, timeZone: zone), "No tenés nada anotado mañana, jueves 31 de diciembre.")
        let named = try XCTUnwrap(parse("¿a qué hora es el turno del dentista?"))
        XCTAssertEqual(AgendaAsk.say(named, items: items, now: now, timeZone: zone), "«Control con el dentista» es el jueves 31 de diciembre a las 10:00.")
        let missing = try XCTUnwrap(parse("¿cuándo es la reunión con Marta?"))
        XCTAssertNil(AgendaAsk.say(missing, items: items, now: now, timeZone: zone), "Lo puede saber la memoria")
    }
}
