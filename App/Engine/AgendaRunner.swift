import EventKit
import Foundation
import UserNotifications

/// Ejecuta lo que Agenda leyó. El modelo no toca el Calendario ni los avisos: solo recibe el recibo.
enum AgendaRunner {
    static func perform(_ reading: AgendaReading, timeZone: TimeZone) async -> String {
        switch reading {
        case .none:
            return ""
        case .incomplete(let kind, let missing):
            return Agenda.receipt(incomplete: kind, missing: missing)
        case .ready(let draft):
            do {
                try await execute(draft, timeZone: timeZone)
                return Agenda.receipt(done: draft, timeZone: timeZone)
            } catch let error as AgendaFailure {
                return Agenda.receipt(failed: error.message)
            } catch {
                return Agenda.receipt(failed: "no se pudo guardar")
            }
        }
    }

    static func permits() async -> (notifications: AgendaPermit, calendar: AgendaPermit, reminders: AgendaPermit) {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let notes: AgendaPermit
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notes = .allowed
        case .denied: notes = .blocked
        case .notDetermined: notes = .notAsked
        @unknown default: notes = .notAsked
        }
        return (notes, eventPermit(), reminderPermit())
    }

    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        let store = EKEventStore()
        _ = try? await store.requestFullAccessToEvents()
        _ = try? await store.requestFullAccessToReminders()
    }

    private static func execute(_ draft: AgendaDraft, timeZone: TimeZone) async throws {
        switch draft.kind {
        case .alarm: try await scheduleAlarm(draft)
        case .reminder: try await saveReminder(draft, timeZone: timeZone)
        case .event: try await saveEvent(draft)
        }
    }

    private static func scheduleAlarm(_ draft: AgendaDraft) async throws {
        let center = UNUserNotificationCenter.current()
        let granted = try await center.requestAuthorization(options: [.alert, .sound])
        guard granted else { throw AgendaFailure("el iPhone no dejó poner avisos. Se cambia en Ajustes › VESPER") }
        guard let when = draft.when, when > Date() else { throw AgendaFailure("esa hora ya pasó") }
        let content = UNMutableNotificationContent()
        content.title = "Alarma"
        content.body = draft.title
        content.sound = .default
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
        parts.second = 0
        let request = UNNotificationRequest(identifier: "vesper-alarma-\(UUID().uuidString)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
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

    private static func saveReminder(_ draft: AgendaDraft, timeZone: TimeZone) async throws {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToReminders()
        guard granted else { throw AgendaFailure("el iPhone no dejó usar Recordatorios. Se cambia en Ajustes › VESPER") }
        guard let calendar = store.defaultCalendarForNewReminders() else { throw AgendaFailure("no hay una lista de recordatorios") }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = draft.title
        if let when = draft.when {
            var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            parts.timeZone = timeZone
            reminder.dueDateComponents = parts
            reminder.addAlarm(EKAlarm(absoluteDate: when))
        }
        try store.save(reminder, commit: true)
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
