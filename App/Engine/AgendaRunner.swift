import AlarmKit
import EventKit
import Foundation
import UserNotifications

/// Muestra el aviso aunque VESPER esté abierta. Sin esto, iOS se lo traga y no suena.
final class AlarmNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmNotifier()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

/// Ejecuta lo que Agenda leyó. La frase corta la escribe la app; el modelo no la reescribe.
enum AgendaRunner {
    static func perform(_ reading: AgendaReading, timeZone: TimeZone) async -> String {
        switch reading {
        case .none:
            return ""
        case .incomplete(_, let missing):
            return Agenda.say(incomplete: missing)
        case .ready(let draft):
            do {
                switch draft.kind {
                case .alarm:
                    let rings = try await scheduleAlarm(draft)
                    return Agenda.say(done: draft, timeZone: timeZone, rings: rings)
                case .reminder:
                    _ = try await saveReminder(draft, timeZone: timeZone)
                    return Agenda.say(done: draft, timeZone: timeZone)
                case .event:
                    if draft.editing {
                        let moved = try await moveEvent(draft, timeZone: timeZone)
                        return Agenda.sayMoved(title: moved.title, start: moved.start, end: moved.end, timeZone: timeZone)
                    }
                    try await saveEvent(draft)
                    return Agenda.say(done: draft, timeZone: timeZone)
                }
            } catch let error as AgendaFailure {
                return Agenda.say(failed: error.message)
            } catch {
                return Agenda.say(failed: "no se pudo guardar")
            }
        }
    }

    static func permits() async -> (alarms: AgendaPermit, notifications: AgendaPermit, calendar: AgendaPermit, reminders: AgendaPermit) {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let notes: AgendaPermit
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notes = .allowed
        case .denied: notes = .blocked
        case .notDetermined: notes = .notAsked
        @unknown default: notes = .notAsked
        }
        return (alarmPermit(fallback: notes), notes, eventPermit(), reminderPermit())
    }

    static func ask() async {
        UNUserNotificationCenter.current().delegate = AlarmNotifier.shared
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        if #available(iOS 26, *) {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
        let store = EKEventStore()
        _ = try? await store.requestFullAccessToEvents()
        _ = try? await store.requestFullAccessToReminders()
    }

    /// Verdadero si quedó una alarma que suena. Falso si solo quedó un aviso.
    private static func scheduleAlarm(_ draft: AgendaDraft) async throws -> Bool {
        UNUserNotificationCenter.current().delegate = AlarmNotifier.shared
        guard let when = draft.when else { throw AgendaFailure("falta la hora") }
        let wait = when.timeIntervalSinceNow
        guard wait > 1 else { throw AgendaFailure("esa hora ya pasó") }
        if #available(iOS 26, *) {
            let state: AlarmManager.AuthorizationState
            do { state = try await AlarmManager.shared.requestAuthorization() } catch { state = .denied }
            if state == .authorized {
                do {
                    try await ring(draft, when: when)
                    return true
                } catch {
                    try await scheduleNotice(draft, after: wait)
                    throw AgendaFailure("no pude poner la alarma que suena. Dejé un aviso, que no suena si el iPhone está en silencio")
                }
            }
        }
        try await scheduleNotice(draft, after: wait)
        return false
    }

    @available(iOS 26, *)
    private static func ring(_ draft: AgendaDraft, when: Date) async throws {
        let stop = AlarmButton(text: "Parar", textColor: .white, systemImageName: "stop.fill")
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: draft.title),
            stopButton: stop
        )
        let attributes = AlarmAttributes<VesperAlarmMeta>(
            presentation: AlarmPresentation(alert: alert),
            metadata: VesperAlarmMeta(title: draft.title),
            tintColor: .cyan
        )
        let configuration = AlarmManager.AlarmConfiguration<VesperAlarmMeta>.alarm(
            schedule: .fixed(when),
            attributes: attributes,
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: configuration)
    }

    private static func scheduleNotice(_ draft: AgendaDraft, after wait: TimeInterval) async throws {
        let center = UNUserNotificationCenter.current()
        let granted = try await center.requestAuthorization(options: [.alert, .sound])
        guard granted else { throw AgendaFailure("el iPhone no dejó poner avisos. Se cambia en Ajustes › VESPER") }
        let content = UNMutableNotificationContent()
        content.title = "Alarma"
        content.body = draft.title
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(identifier: "vesper-alarma-\(UUID().uuidString)", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false))
        try await center.add(request)
    }

    private static func saveEvent(_ draft: AgendaDraft) async throws {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw AgendaFailure("el iPhone no dejó usar el Calendario. Se cambia en Ajustes › VESPER") }
        guard let start = draft.when else { throw AgendaFailure("falta la hora") }
        guard let calendar = store.defaultCalendarForNewEvents else { throw AgendaFailure("no hay un calendario donde guardarlo") }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = draft.title
        event.startDate = start
        event.endDate = draft.ends ?? start.addingTimeInterval(3600)
        try store.save(event, span: .thisEvent)
    }

    private static func saveReminder(_ draft: AgendaDraft, timeZone: TimeZone) async throws -> Bool {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToReminders()
        guard granted else { throw AgendaFailure("el iPhone no dejó usar Recordatorios. Se cambia en Ajustes › VESPER") }
        guard let calendar = store.defaultCalendarForNewReminders() else { throw AgendaFailure("no hay una lista de recordatorios") }
        let existing = draft.editing ? try await findReminder(draft.title, store: store) : nil
        let reminder = existing ?? EKReminder(eventStore: store)
        if existing == nil { reminder.calendar = calendar }
        reminder.title = draft.title
        var zone = Calendar(identifier: .gregorian)
        zone.timeZone = timeZone
        if let when = draft.when {
            var parts = zone.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            parts.timeZone = timeZone
            reminder.dueDateComponents = parts
        }
        if draft.alert {
            guard draft.when != nil || reminder.dueDateComponents?.date != nil else {
                throw AgendaFailure("ese recordatorio no tiene hora. Decime a qué hora avisar")
            }
            reminder.alarms = [EKAlarm(relativeOffset: 0)]
        } else if existing == nil {
            reminder.alarms = []
        }
        reminder.priority = draft.urgent ? 1 : (existing == nil ? 0 : reminder.priority)
        try store.save(reminder, commit: true)
        return existing != nil
    }

    private static func moveEvent(_ draft: AgendaDraft, timeZone: TimeZone) async throws -> (title: String, start: Date, end: Date) {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw AgendaFailure("el iPhone no dejó usar el Calendario. Se cambia en Ajustes › VESPER") }
        guard let to = draft.when else { throw AgendaFailure("falta la hora") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let windowStart = calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        let windowEnd = calendar.date(byAdding: .day, value: 120, to: Date()) ?? Date()
        let events = store.events(matching: store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil))
        let needle = fold(draft.title)
        let matches = events.filter { event in
            guard let start = event.startDate else { return false }
            if let from = draft.shiftFrom {
                let sameClock = calendar.component(.hour, from: start) == calendar.component(.hour, from: from)
                    && calendar.component(.minute, from: start) == calendar.component(.minute, from: from)
                if !sameClock { return false }
                if draft.pinDay { return calendar.isDate(start, inSameDayAs: from) }
                return true
            }
            return fold(event.title).contains(needle)
        }
        guard let event = matches.sorted(by: { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }).first(where: { ($0.endDate ?? .distantPast) > Date().addingTimeInterval(-3600) }) ?? matches.first,
              let oldStart = event.startDate, let oldEnd = event.endDate else {
            throw AgendaFailure("no encontré esa reunión para moverla")
        }
        let daySource = draft.pinDay ? to : oldStart
        var parts = calendar.dateComponents([.year, .month, .day], from: daySource)
        parts.hour = calendar.component(.hour, from: to)
        parts.minute = calendar.component(.minute, from: to)
        guard let newStart = calendar.date(from: parts) else { throw AgendaFailure("no pude calcular la hora") }
        let pair = AgendaEdit.shifted(start: oldStart, end: oldEnd, to: newStart)
        event.startDate = pair.start
        event.endDate = pair.end
        try store.save(event, span: .thisEvent)
        return (event.title.isEmpty ? draft.title : event.title, pair.start, pair.end)
    }

    /// Lo mismo, para una tarea que la persona autorizó a mirar la agenda.
    static func list(from: Date, to: Date, timeZone: TimeZone) async -> ToolOutput {
        do {
            let items = try await items(AgendaQuery(want: .all, range: DateInterval(start: from, end: to), label: "", name: []), timeZone: timeZone).sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            let lines = items.prefix(120).map { item in
                (item.start.map { DateWords.long($0, timeZone: timeZone) + (item.allDay ? ", todo el día" : " " + Agenda.hourMinute($0, timeZone: timeZone)) } ?? "sin fecha") + ": " + item.title + (item.reminder ? " (recordatorio)" : "")
            }
            return ToolOutput(text: lines.isEmpty ? "No hay nada anotado en esos días." : lines.joined(separator: "\n"), note: items.count == 1 ? "1 cosa" : "\(items.count) cosas")
        } catch { return ToolOutput(text: "No pude mirar la agenda: \((error as? AgendaFailure)?.message ?? "no se pudo leer").", failed: true) }
    }

    /// Lee solo el período que se preguntó. No guarda nada aparte ni sale del iPhone.
    static func answer(_ query: AgendaQuery, timeZone: TimeZone) async -> String? {
        do {
            let items = try await items(query, timeZone: timeZone)
            return AgendaAsk.say(query, items: items, now: Date(), timeZone: timeZone)
        } catch let error as AgendaFailure {
            return "No pude mirar la agenda: \(error.message)."
        } catch {
            return "No pude mirar la agenda."
        }
    }

    private static func items(_ query: AgendaQuery, timeZone: TimeZone) async throws -> [AgendaItem] {
        let store = EKEventStore()
        var out: [AgendaItem] = []
        if query.want == .all {
            guard try await store.requestFullAccessToEvents() else { throw AgendaFailure("el iPhone no dejó usar el Calendario. Se cambia en Ajustes › VESPER") }
            let found = store.events(matching: store.predicateForEvents(withStart: query.range.start, end: query.range.end, calendars: nil))
            out = found.filter { $0.status != .canceled }.map { AgendaItem(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay) }
        }
        // Junto con los eventos van los recordatorios solo si ya tienen permiso: una pregunta no abre dos carteles.
        if query.want == .reminders {
            guard try await store.requestFullAccessToReminders() else { throw AgendaFailure("el iPhone no dejó usar Recordatorios. Se cambia en Ajustes › VESPER") }
        } else if reminderPermit() != .allowed { return out }
        let undated = query.want == .reminders && query.label.isEmpty
        let range = query.range
        let pending: [AgendaItem] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { found in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                // Los de hoy cuentan aunque su hora ya pasó: siguen pendientes.
                let dayStart = undated ? range.start : calendar.startOfDay(for: range.start)
                continuation.resume(returning: (found ?? []).compactMap { reminder in
                    let parts = reminder.dueDateComponents
                    let due = parts.flatMap { calendar.date(from: $0) }
                    guard undated || due.map({ $0 >= dayStart && $0 < range.end }) == true else { return nil }
                    return AgendaItem(title: reminder.title ?? "", start: due, allDay: parts?.hour == nil, reminder: true)
                })
            }
        }
        return out + pending
    }

    private static func findReminder(_ title: String, store: EKEventStore) async throws -> EKReminder? {
        let needle = fold(title)
        guard !needle.isEmpty else { return nil }
        let list: [EKReminder] = try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { found in
                continuation.resume(returning: found ?? [])
            }
        }
        return list.first { !$0.isCompleted && fold($0.title).contains(needle) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }

    private static func eventPermit() -> AgendaPermit {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: return .allowed
        case .denied, .restricted, .writeOnly: return .blocked
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    private static func reminderPermit() -> AgendaPermit {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized: return .allowed
        case .denied, .restricted, .writeOnly: return .blocked
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    private static func alarmPermit(fallback: AgendaPermit) -> AgendaPermit {
        guard #available(iOS 26, *) else { return fallback }
        switch AlarmManager.shared.authorizationState {
        case .authorized: return .allowed
        case .denied: return .blocked
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }
}

@available(iOS 26, *)
struct VesperAlarmMeta: AlarmMetadata {
    var title: String
}

enum AgendaPermit: Equatable {
    case allowed, blocked, notAsked

    var label: String {
        switch self {
        case .allowed: return "Permitido"
        case .blocked: return "Bloqueado"
        case .notAsked: return "Sin pedir"
        }
    }
}

private struct AgendaFailure: Error {
    var message: String
    init(_ message: String) { self.message = message }
}
