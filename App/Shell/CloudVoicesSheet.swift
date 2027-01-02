import SwiftUI

/// Las voces de ElevenLabs, xAI y Google: la clave, cuánto cuestan y cuál lee.
struct CloudVoicesSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var speech: SpeechReader
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var open: VoiceService?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.l) {
                    rulesCard
                    ForEach(VoiceService.allCases) { card($0) }
                }
                .padding(VK.Space.m)
            }
            .vkKeyboardDismiss()
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle("Voces de afuera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .onAppear { open = app.chosenCloudVoice?.service ?? .elevenlabs }
        .onDisappear { speech.stop() }
    }

    private var rulesCard: some View {
        VKCard(title: "Cómo funcionan", symbol: "info.circle", accent: VK.venus) {
            Text("El texto que se lee viaja a quien pone la voz y se descuenta de tus topes, frase por frase. Si algo falla, sigue la voz del iPhone.")
                .font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            if !app.hybrid.online {
                Toggle("Usar modelos de afuera", isOn: $app.hybrid.online).tint(VK.venus).foregroundStyle(VK.text)
                Text("Es la llave general. Apagada, no sale nada del iPhone.").font(.caption).foregroundStyle(VK.warn)
            }
            Toggle(isOn: $app.hybrid.voiceInLocal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Usarlas también en modo Local").foregroundStyle(VK.text)
                    Text("Contesta el iPhone, pero el texto que se lee sale a internet.").font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(VK.venus)
            if app.chosenCloudVoice != nil {
                Button { app.voice.readVoiceID = nil } label: { Label("Volver a la voz del iPhone", systemImage: "iphone") }.buttonStyle(VKButtonStyle())
            }
        }
    }

    private func card(_ service: VoiceService) -> some View {
        let ready = app.hasVoiceKey(service)
        return VKCard(title: service.title, symbol: "waveform", accent: VK.venus) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { open = open == service ? nil : service; search = "" } } label: {
                HStack {
                    Circle().fill(ready ? VK.ok : VK.warn).frame(width: 8, height: 8)
                    Text(ready ? app.cloudVoices[service].map { "Clave lista · \($0.count) voces" } ?? "Clave lista" : "Falta la clave").font(.subheadline).foregroundStyle(VK.text)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(VK.muted).rotationEffect(.degrees(open == service ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(service.title), \(ready ? "clave lista" : "falta la clave"). \(open == service ? "Plegar" : "Desplegar")")
            if open == service {
                if service == .elevenlabs { elevenKey(ready) } else if !ready {
                    Text("Usa la misma clave que tu proveedor \(service.title). Cargala en Proveedores.").font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
                if ready { voices(service) }
                if let note = app.voiceNotes[service] { Text(note).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    @ViewBuilder private func elevenKey(_ ready: Bool) -> some View {
        SecureField(ready ? "Hay una clave guardada. Pegá otra para reemplazarla" : "Pegá tu clave de ElevenLabs", text: $key)
            .textInputAutocapitalization(.never).autocorrectionDisabled().foregroundStyle(VK.text)
            .padding(VK.Space.s).background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
            .accessibilityLabel("Clave de ElevenLabs")
        HStack {
            Button {
                if app.saveElevenKey(key) { key = "" } else { app.voiceNotes[.elevenlabs] = "Esa clave no sirve: revisá que no tenga espacios." }
            } label: { Text(ready ? "Reemplazar" : "Guardar y leer voces") }
                .buttonStyle(VKButtonStyle(primary: !key.isEmpty)).disabled(key.isEmpty)
            if ready {
                Button { app.clearElevenKey() } label: { Image(systemName: "trash") }.buttonStyle(VKButtonStyle()).accessibilityLabel("Borrar la clave de ElevenLabs")
            }
        }
        if let account = app.elevenAccount {
            Text("Te quedan \(account.left.formatted(.number.locale(Locale(identifier: "es_AR")))) créditos de \(account.limit.formatted(.number.locale(Locale(identifier: "es_AR"))))" + (account.renews.map { ", y se renuevan el \($0.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "es_AR"))))." } ?? "."))
                .font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
        }
        MoneyField(title: "Tope por mes", value: $app.hybrid.eleven.budget.monthly)
        Text("El costo es una cuenta con su precio publicado. Con el plan gratis, ElevenLabs deja usar por la API tus voces y las básicas, no las de su biblioteca.")
            .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func voices(_ service: VoiceService) -> some View {
        let all = app.cloudVoices[service] ?? [], words = search.trimmingCharacters(in: .whitespaces)
        let shown = words.isEmpty ? all : all.filter { ($0.name + " " + $0.detail).localizedStandardContains(words) }
        if let chosen = app.chosenCloudVoice, chosen.service == service, service.models.count > 1 {
            Picker("Calidad", selection: Binding(get: { chosen.model }, set: { app.voice.readVoiceID = chosen.using($0).id })) {
                ForEach(service.models, id: \.id) { one in Text("\(one.title), \(service.sample(one.id).text) cada 1000 letras").tag(one.id) }
            }
            .pickerStyle(.menu).tint(VK.venusText)
        }
        Button { app.readVoices(service) } label: { Text(app.readingVoices.contains(service) ? "Leyendo…" : all.isEmpty ? "Ver las voces" : "Actualizar las voces") }
            .buttonStyle(VKButtonStyle(primary: all.isEmpty)).disabled(app.readingVoices.contains(service) || !app.hybrid.online)
        if all.count > 8 {
            TextField("Buscar por nombre, acento o idioma", text: $search).foregroundStyle(VK.text).autocorrectionDisabled()
                .padding(VK.Space.s).background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
        }
        if !shown.isEmpty {
            ScrollView { LazyVStack(spacing: 6) { ForEach(shown) { row($0) } } }.frame(maxHeight: 340)
            Text("El altavoz prueba la voz con una frase: cuesta hasta \(service.ceiling(VoiceSettings.sampleText, model: shown[0].model).text).").font(.caption2).foregroundStyle(VK.muted)
        }
    }

    private func row(_ v: CloudVoice) -> some View {
        let now = app.chosenCloudVoice, chosen = now?.service == v.service && now?.voice == v.voice
        // La elegida se prueba con la calidad elegida.
        let real = chosen ? now ?? v : v, playing = speech.playingID == "preview:" + real.id
        return HStack(spacing: VK.Space.s) {
            Button { app.voice.readVoiceID = real.id } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                        if !v.detail.isEmpty { Text(v.detail).font(.caption).foregroundStyle(VK.muted) }
                    }
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark").foregroundStyle(VK.venusText) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Elegir la voz \(v.name)")
            Button { app.previewVoice(real.id) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "speaker.wave.2").foregroundStyle(VK.venusText)
                    .frame(width: 40, height: 40).background(Circle().fill(VK.mine.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Detener la muestra de \(v.name)" : "Probar la voz \(v.name)")
        }
        .padding(.horizontal, VK.Space.s).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? VK.mine : VK.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(chosen ? VK.venus : VK.line, lineWidth: chosen ? 1.5 : 1))
    }
}
