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

/// Ejecuta lo que Agenda leyó. El modelo no toca el Calendario ni las alarmas: solo recibe el recibo.
enum AgendaRunner {
    static func perform(_ reading: AgendaReading, timeZone: TimeZone) async -> String {
        switch reading {
        case .none:
            return ""
        case .incomplete(let kind, let missing):
            return Agenda.receipt(incomplete: kind, missing: missing)
        case .ready(let draft):
            do {
                let rings = try await execute(draft, timeZone: timeZone)
                return Agenda.receipt(done: draft, timeZone: timeZone, rings: rings)
            } catch let error as AgendaFailure {
                return Agenda.receipt(failed: error.message)
            } catch {
                return Agenda.receipt(failed: "no se pudo guardar")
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

    private static func execute(_ draft: AgendaDraft, timeZone: TimeZone) async throws -> Bool {
        switch draft.kind {
        case .alarm: return try await scheduleAlarm(draft)
        case .reminder: try await saveReminder(draft, timeZone: timeZone)
        case .event: try await saveEvent(draft)
        }
        return false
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
