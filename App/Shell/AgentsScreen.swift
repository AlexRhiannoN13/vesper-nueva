import SwiftUI

/// Una tarjeta por especialista que ya existe. Sin fábrica de agentes vacíos.
struct AgentsScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var probe = ""
    @State private var probing = false

    var body: some View {
        VKScreen(title: "Agentes", purpose: Feature.agents.subtitle, symbol: Feature.agents.symbol,
                 accent: VK.accent(Feature.agents.accentHex)) {
            VKCard(title: "Agenda", symbol: "calendar", accent: VK.accent(Feature.agents.accentHex),
                   caption: "Alarmas, turnos, recordatorios y mover un turno por el nombre. No consulta ni borra. El modelo no la ejecuta.") {
                HStack {
                    Text(app.board.agendaBadge)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(badgeColor)
                    Spacer()
                }
                Toggle("Recibe pedidos de la charla", isOn: $app.board.agendaEnabled)
                    .font(.subheadline)
                    .tint(VK.venus)
                if !app.board.agendaLast.isEmpty {
                    Text(app.board.agendaLast)
                        .font(.footnote)
                        .foregroundStyle(VK.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    runProbe()
                } label: {
                    Label(probing ? "Probando…" : "Probar el lector", systemImage: "checkmark")
                }
                .buttonStyle(VKButtonStyle(primary: true))
                .disabled(probing)
                if !probe.isEmpty {
                    Text(probe)
                        .font(.footnote)
                        .foregroundStyle(VK.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("«Activo» aparece cuando una alarma, un turno o un recordatorio queda de verdad. Esta prueba no escribe nada.")
                    .font(.caption)
                    .foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var badgeColor: Color {
        switch app.board.agendaBadge {
        case "Activo": return VK.venusText
        case "Apagado": return VK.muted
        default: return VK.warn
        }
    }

    private func runProbe() {
        probing = true
        let zone = TimeZone.current
        let reading = Agenda.parse("poneme una alarma mañana a las 8", now: Date(), timeZone: zone)
        let understood: String
        if case .ready(let draft) = reading, let when = draft.when {
            understood = "El lector entendió una alarma para el \(Agenda.whenLine(when, timeZone: zone)). No la escribí."
        } else {
            understood = "El lector no entendió la prueba."
        }
        Task {
            let permits = await AgendaRunner.permits()
            probe = "\(understood)\nAlarma \(permits.alarms.label). Calendario \(permits.calendar.label). Recordatorios \(permits.reminders.label)."
            probing = false
        }
    }
}
