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
                   caption: "Alarmas, turnos, recordatorios y mover un turno por el nombre. También contesta «¿qué tengo mañana?» con lo que hay en el Calendario. No borra. El modelo no la ejecuta.") {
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
            imageCard
            SearchAgentCard()
            RemoteAgentCard()
        }
    }

    private var imageCard: some View {
        VKCard(title: "Imágenes", symbol: "photo", accent: VK.accent(Feature.images.accentHex),
               caption: "Creá desde el chat con el motor, el formato y el tamaño que ya guardaste en Imágenes. No los vuelve a elegir.") {
            HStack {
                Text(app.board.imagesBadge)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(imageBadge)
                Spacer()
            }
            Toggle("Recibe pedidos de la charla", isOn: $app.board.imagesEnabled)
                .font(.subheadline)
                .tint(VK.venus)
            if !app.board.imagesLast.isEmpty {
                Text(app.board.imagesLast)
                    .font(.footnote)
                    .foregroundStyle(VK.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { runImageProbe() } label: { Label("Probar el lector", systemImage: "checkmark") }
                .buttonStyle(VKButtonStyle(primary: true))
            if !imageProbe.isEmpty {
                Text(imageProbe)
                    .font(.footnote)
                    .foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("«Activo» aparece cuando una imagen queda de verdad. Esta prueba no la crea.")
                .font(.caption)
                .foregroundStyle(VK.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @State private var imageProbe = ""

    private var imageBadge: Color {
        switch app.board.imagesBadge {
        case "Activo": return VK.venusText
        case "Apagado": return VK.muted
        default: return VK.warn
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

    private func runImageProbe() {
        if let prompt = ImageAsk.extract("Creame una imagen de un faro al atardecer") {
            imageProbe = "El lector entendió: «\(prompt)». No la creé. Usa el motor guardado en Imágenes."
        } else {
            imageProbe = "El lector no entendió la prueba."
        }
    }
}

/// Búsqueda: Brave si el switch está prendido; si no, Wikipedia y DuckDuckGo.
struct SearchAgentCard: View {
    @EnvironmentObject private var app: AppModel
    @State private var token = ""
    @State private var saved = BraveKey.isSet
    @State private var note = ""
    @State private var probe = ""

    var body: some View {
        VKCard(title: "Búsqueda", symbol: "magnifyingglass", accent: VK.accent(Feature.agents.accentHex),
               caption: "En el chat, «Busca…» lo investiga la app. VESPER te lo cuenta en una respuesta, y las fuentes quedan en «Busqué en internet». Brave usa tu clave. Apagado, usa Wikipedia y DuckDuckGo.") {
            HStack {
                Text(app.board.searchBadge)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(badge)
                Spacer()
            }
            Toggle("Recibe pedidos de la charla", isOn: $app.board.searchEnabled)
                .font(.subheadline)
                .tint(VK.venus)
            if !app.board.searchLast.isEmpty {
                Text(app.board.searchLast)
                    .font(.footnote)
                    .foregroundStyle(VK.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SecureField("Clave de Brave Search", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(VK.text)
                .padding(VK.Space.s)
                .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
            HStack {
                Button {
                    if BraveKey.save(token) {
                        saved = true
                        app.board.braveOn = true
                        token = ""
                        note = "Clave guardada en el Llavero. Brave queda prendido."
                    } else {
                        note = "La clave tiene que tener al menos 8 caracteres."
                    }
                } label: { Label("Guardar clave", systemImage: "key") }
                .buttonStyle(VKButtonStyle(primary: true))
                if saved {
                    Button("Quitar", role: .destructive) {
                        BraveKey.clear()
                        saved = false
                        app.board.braveOn = false
                        note = "Clave quitada. Queda el modo gratis."
                    }
                    .buttonStyle(VKButtonStyle())
                }
            }
            Toggle("Usar Brave", isOn: Binding(get: { saved && app.board.braveOn }, set: { app.board.braveOn = $0 }))
                .font(.subheadline)
                .tint(VK.venus)
                .disabled(!saved)
            Text(saved && app.board.braveOn ? "Brave prendido. La búsqueda sale a internet con tu clave." : "Modo gratis: Wikipedia y DuckDuckGo. La clave, si está, no se usa.")
                .font(.caption)
                .foregroundStyle(VK.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
            }
            Button { runProbe() } label: { Label("Probar el lector", systemImage: "checkmark") }
                .buttonStyle(VKButtonStyle(primary: true))
            if !probe.isEmpty {
                Text(probe).font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("«Activo» aparece cuando una búsqueda deja resultados de verdad. Esta prueba no sale a internet.")
                .font(.caption)
                .foregroundStyle(VK.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var badge: Color {
        switch app.board.searchBadge {
        case "Activo": return VK.venusText
        case "Apagado": return VK.muted
        default: return VK.warn
        }
    }

    private func runProbe() {
        if let query = SearchAsk.extract("Busca el precio del dólar") {
            let mode = saved && app.board.braveOn ? "Brave" : "modo gratis"
            probe = "El lector entendió: «\(query)». No busqué. Usaría \(mode)."
        } else {
            probe = "El lector no entendió la prueba."
        }
    }
}
