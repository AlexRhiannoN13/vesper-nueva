import XCTest
@testable import VesperNuevaCore

final class AgendaTests: XCTestCase {
    private var zone: TimeZone { TimeZone(identifier: "America/Argentina/Buenos_Aires")! }
    /// Domingo 6 de diciembre de 2026, 15:00 en Buenos Aires.
    private var now: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 0))!
    }

    func testAlarmTomorrowMorningWhenSevenAlreadyPassed() {
        let reading = Agenda.parse("Poneme una alarma a las 7", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .alarm)
        XCTAssertEqual(draft.title, "Alarma")
        XCTAssertEqual(Agenda.whenLine(draft.when!, timeZone: zone), "lunes 7 de diciembre, 07:00")
    }

    func testWakeTomorrowAtSixThirty() {
        let reading = Agenda.parse("despertame mañana a las 6:30", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .alarm)
        XCTAssertEqual(Agenda.whenLine(draft.when!, timeZone: zone), "lunes 7 de diciembre, 06:30")
    }

    func testAlarmInTenMinutes() {
        let reading = Agenda.parse("alarma en 10 minutos", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.when!.timeIntervalSince(now), 600, accuracy: 1)
    }

    func testReminderWithoutTime() {
        let reading = Agenda.parse("recordame comprar leche", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .reminder)
        XCTAssertEqual(draft.title, "comprar leche")
        XCTAssertNil(draft.when)
    }

    func testCalendarEvent() {
        let reading = Agenda.parse("agendame una reunión mañana a las 15", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .event)
        XCTAssertEqual(draft.title, "Reunión")
        XCTAssertEqual(Agenda.whenLine(draft.when!, timeZone: zone), "lunes 7 de diciembre, 15:00")
        XCTAssertEqual(draft.ends!.timeIntervalSince(draft.when!), 3600, accuracy: 1)
    }

    func testStoryIsNotAnAlarm() {
        XCTAssertEqual(Agenda.parse("le dije chau a mi vieja", now: now, timeZone: zone), .none)
        XCTAssertEqual(Agenda.parse("qué hora es", now: now, timeZone: zone), .none)
    }

    func testAlarmWithoutTimeAsks() {
        guard case .incomplete(.alarm, "falta la hora") = Agenda.parse("poneme una alarma", now: now, timeZone: zone) else {
            return XCTFail("tenía que pedir la hora")
        }
    }

    func testReceiptDoesNotClaimTheClockApp() {
        let draft = AgendaDraft(kind: .alarm, title: "Alarma", when: now, ends: nil)
        let note = Agenda.receipt(done: draft, timeZone: zone)
        XCTAssertTrue(note.hasPrefix("Pedido de agenda"))
        XCTAssertTrue(note.contains("no es la del Reloj"))
        XCTAssertTrue(note.contains("silencio"))
        let ringing = Agenda.receipt(done: draft, timeZone: zone, rings: true)
        XCTAssertTrue(ringing.contains("suena aunque el iPhone esté en silencio"))
        XCTAssertFalse(ringing.contains("app Reloj:"))
    }
}
