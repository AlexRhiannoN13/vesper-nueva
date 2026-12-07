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

    func testMoveShiftsTheWholeEvent() {
        let reading = Agenda.parse("pasá la reunión de las 15 a las 16", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .event)
        XCTAssertTrue(draft.editing)
        XCTAssertEqual(Agenda.hourMinute(draft.shiftFrom!, timeZone: zone), "15:00")
        XCTAssertEqual(Agenda.hourMinute(draft.when!, timeZone: zone), "16:00")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 0))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 16, minute: 0))!
        let moved = AgendaEdit.shifted(start: start, end: end, to: draft.when!)
        XCTAssertEqual(Agenda.hourMinute(moved.start, timeZone: zone), "16:00")
        XCTAssertEqual(Agenda.hourMinute(moved.end, timeZone: zone), "17:00")
        let note = Agenda.receiptMoved(title: "Reunión", start: moved.start, end: moved.end, timeZone: zone)
        XCTAssertTrue(note.contains("16:00"))
        XCTAssertTrue(note.contains("17:00"))
        XCTAssertTrue(note.contains("duración quedó igual"))
    }

    func testChangeByTitleWithoutSayingEvent() {
        let reading = Agenda.parse("Cambia el horario de el Ir de compras para las 12 del mediodía", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertEqual(draft.kind, .event)
        XCTAssertTrue(draft.editing)
        XCTAssertEqual(draft.title, "Ir de compras")
        XCTAssertNil(draft.shiftFrom)
        XCTAssertFalse(draft.pinDay)
        XCTAssertEqual(Agenda.hourMinute(draft.when!, timeZone: zone), "12:00")
        XCTAssertEqual(Agenda.parse("me pasa que a las 8 salgo", now: now, timeZone: zone), .none)
    }

    func testCreateRangeIsStartAndEnd() {
        let reading = Agenda.parse("agendame una reunión mañana de las 15 a las 16", now: now, timeZone: zone)
        guard case .ready(let draft) = reading else { return XCTFail("\(reading)") }
        XCTAssertFalse(draft.editing)
        XCTAssertEqual(Agenda.whenLine(draft.when!, timeZone: zone), "lunes 7 de diciembre, 15:00")
        XCTAssertEqual(Agenda.whenLine(draft.ends!, timeZone: zone), "lunes 7 de diciembre, 16:00")
    }

    func testReminderKeepsAlertAndUrgencyApart() {
        let plain = Agenda.parse("recordame comprar leche", now: now, timeZone: zone)
        guard case .ready(let milk) = plain else { return XCTFail("\(plain)") }
        XCTAssertFalse(milk.alert)
        XCTAssertFalse(milk.urgent)
        XCTAssertNil(milk.when)

        let timed = Agenda.parse("recordame llamar a mamá a las 18", now: now, timeZone: zone)
        guard case .ready(let call) = timed else { return XCTFail("\(timed)") }
        XCTAssertTrue(call.alert)
        XCTAssertFalse(call.urgent)
        XCTAssertEqual(Agenda.hourMinute(call.when!, timeZone: zone), "18:00")

        let urgent = Agenda.parse("haceme un recordatorio urgente de pagar la luz", now: now, timeZone: zone)
        guard case .ready(let bill) = urgent else { return XCTFail("\(urgent)") }
        XCTAssertTrue(bill.urgent)
        XCTAssertFalse(bill.alert)
        XCTAssertNil(bill.when)
        XCTAssertTrue(Agenda.receipt(done: bill, timeZone: zone).contains("sin alerta"))
        XCTAssertTrue(Agenda.receipt(done: bill, timeZone: zone).contains("no dijiste a qué hora"))

        let both = Agenda.parse("recordatorio urgente a las 9 llamar al médico", now: now, timeZone: zone)
        guard case .ready(let doctor) = both else { return XCTFail("\(both)") }
        XCTAssertTrue(doctor.urgent)
        XCTAssertTrue(doctor.alert)
        XCTAssertEqual(Agenda.hourMinute(doctor.when!, timeZone: zone), "09:00")

        guard case .incomplete(.reminder, "falta a qué hora avisar") = Agenda.parse("recordame con alarma comprar leche", now: now, timeZone: zone) else {
            return XCTFail("la alarma sin hora tiene que preguntar")
        }
    }

    func testQuotedTitleAndNoon() {
        let reminder = Agenda.parse("Crea un recordatorio de carácter urgente, para hoy al mediodía, con el nombre de \"Comprar regalo de Mora\"", now: now, timeZone: zone)
        guard case .ready(let gift) = reminder else { return XCTFail("\(reminder)") }
        XCTAssertEqual(gift.title, "Comprar regalo de Mora")
        XCTAssertTrue(gift.urgent)
        XCTAssertTrue(gift.alert)
        XCTAssertEqual(Agenda.whenLine(gift.when!, timeZone: zone), "domingo 6 de diciembre, 12:00")

        let event = Agenda.parse("Agendame un turno para mañana a las 13 que diga, Ir de compras", now: now, timeZone: zone)
        guard case .ready(let shop) = event else { return XCTFail("\(event)") }
        XCTAssertEqual(shop.title, "Ir de compras")
        XCTAssertEqual(Agenda.whenLine(shop.when!, timeZone: zone), "lunes 7 de diciembre, 13:00")
        XCTAssertEqual(Agenda.whenLine(shop.ends!, timeZone: zone), "lunes 7 de diciembre, 14:00")

        let marked = Agenda.parse("agendame mañana a las 13 «Ir de compras»", now: now, timeZone: zone)
        guard case .ready(let markedShop) = marked else { return XCTFail("\(marked)") }
        XCTAssertEqual(markedShop.title, "Ir de compras")
    }

    func testSpokenTitleKeepsTheSmallWords() {
        let event = Agenda.parse("agendame un turno para mañana a las 13 ir de compras", now: now, timeZone: zone)
        guard case .ready(let shop) = event else { return XCTFail("\(event)") }
        XCTAssertEqual(shop.title, "ir de compras")
        XCTAssertEqual(Agenda.whenLine(shop.when!, timeZone: zone), "lunes 7 de diciembre, 13:00")

        let spoken = Agenda.parse("agendame mañana a las tres de la tarde ir de compras", now: now, timeZone: zone)
        guard case .ready(let afternoon) = spoken else { return XCTFail("\(spoken)") }
        XCTAssertEqual(afternoon.title, "ir de compras")
        XCTAssertEqual(Agenda.hourMinute(afternoon.when!, timeZone: zone), "15:00")

        let gift = Agenda.parse("recordame comprar el regalo de Mora hoy al mediodía", now: now, timeZone: zone)
        guard case .ready(let mora) = gift else { return XCTFail("\(gift)") }
        XCTAssertEqual(mora.title, "comprar el regalo de Mora")
        XCTAssertEqual(Agenda.whenLine(mora.when!, timeZone: zone), "domingo 6 de diciembre, 12:00")
        XCTAssertTrue(mora.alert)

        let named = Agenda.parse("agendame mañana a las siete que se llame gimnasio", now: now, timeZone: zone)
        guard case .ready(let gym) = named else { return XCTFail("\(named)") }
        XCTAssertEqual(gym.title, "gimnasio")
        XCTAssertEqual(Agenda.hourMinute(gym.when!, timeZone: zone), "07:00")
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
        XCTAssertTrue(note.contains("Quedó"))
        XCTAssertTrue(note.contains("no puedo"))
        let ringing = Agenda.receipt(done: draft, timeZone: zone, rings: true)
        XCTAssertTrue(ringing.contains("suena aunque el iPhone esté en silencio"))
        XCTAssertFalse(ringing.contains("app Reloj:"))
    }

    func testSpokenReplyDoesNotAskTheModel() {
        let alarm = AgendaDraft(kind: .alarm, title: "Alarma", when: now, ends: nil)
        let said = Agenda.say(done: alarm, timeZone: zone, rings: true)
        XCTAssertTrue(said.hasPrefix("Listo, alarma"))
        XCTAssertTrue(said.contains("15:00"))
        XCTAssertTrue(said.contains("silencio"))
        XCTAssertFalse(said.contains("no puedo"))
        XCTAssertFalse(said.contains("Confirmá"))
        XCTAssertFalse(said.contains("Pedido de agenda"))

        let gift = AgendaDraft(kind: .reminder, title: "Comprar regalo de Mora", when: now, ends: nil, alert: true, urgent: true)
        let reminder = Agenda.say(done: gift, timeZone: zone)
        XCTAssertTrue(reminder.contains("«Comprar regalo de Mora»"))
        XCTAssertTrue(reminder.contains("urgente"))
        XCTAssertTrue(reminder.contains("alerta"))

        let shop = AgendaDraft(kind: .event, title: "Ir de compras", when: now, ends: now.addingTimeInterval(3600))
        let event = Agenda.say(done: shop, timeZone: zone)
        XCTAssertTrue(event.contains("«Ir de compras»"))
        XCTAssertTrue(event.contains("de 15:00 a 16:00"))

        XCTAssertTrue(Agenda.say(failed: "el iPhone no dejó usar el Calendario").hasPrefix("No quedó."))
        XCTAssertTrue(Agenda.say(incomplete: "falta la hora").hasPrefix("Todavía no."))
        XCTAssertFalse(Agenda.say(failed: "no se pudo guardar").contains("Listo"))
    }
}
