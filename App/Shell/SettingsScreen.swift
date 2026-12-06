import SwiftUI

/// Configuración: lo que de verdad cambia cómo responde el modelo, y datos reales del iPhone.
struct SettingsScreen: View {
    @EnvironmentObject private var app: AppModel
    var openModels: () -> Void
    @State private var device = DeviceInfo.line

    var body: some View {
        VKScreen(title: "Configuración", purpose: Feature.settings.subtitle, symbol: Feature.settings.symbol,
                 accent: VK.accent(Feature.settings.accentHex)) {
            VKCard(title: "Modelo activo", symbol: "cpu", accent: VK.accent(Feature.models.accentHex),
                   caption: app.activeModel.map { "\($0.name) · \(ByteFormat.short($0.bytes))" } ?? "Ninguno. Importá un GGUF en Modelos.") {
                if let note = app.loadedInfo?.note { Text(note).font(.footnote).foregroundStyle(VK.warn) }
                Button { openModels() } label: { Label("Abrir Modelos", systemImage: "chevron.right") }
                    .buttonStyle(VKButtonStyle())
            }

            VKCard(title: "Contexto: \(app.settings.contextSize) tokens", symbol: "text.alignleft",
                   caption: "Cuánta charla ve el modelo. Más contexto usa más memoria; con el 12B conviene 4096.") {
                Picker("Contexto", selection: $app.settings.contextSize) {
                    ForEach(EngineSettings.contextChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(app.busy)
            }

            VKCard(title: "Máximo de respuesta: \(app.settings.maxOutputTokens) tokens", symbol: "arrow.left.and.right.text.vertical",
                   caption: "Si una respuesta se corta, subilo. Nunca pasa de la mitad del contexto.") {
                Stepper("Máximo de respuesta", value: $app.settings.maxOutputTokens, in: EngineSettings.maxOutputRange, step: 128)
                    .labelsHidden()
            }

            VKCard(title: "Temperatura: \(String(format: "%.2f", app.settings.temperature))", symbol: "thermometer.medium",
                   caption: "Más baja = más predecible. Más alta = más variada.") {
                Slider(value: $app.settings.temperature, in: EngineSettings.temperatureRange, step: 0.05)
            }

            VKCard(title: "GPU (Metal)", symbol: "bolt.fill",
                   caption: "Encendida es lo normal y lo más rápido. Apagada usa solo la CPU (más lento).") {
                Toggle("Usar la GPU", isOn: $app.settings.gpu)
                    .tint(VK.venus)
                    .disabled(app.busy)
            }

            VKCard(title: "Indicaciones privadas", symbol: "lock.fill",
                   caption: "Se suman a la persona de VESPER. Se guardan solo en este iPhone: no van al código ni al registro de diagnóstico.") {
                TextField("Por ejemplo: llamame por mi apodo", text: $app.settings.customNote, axis: .vertical)
                    .lineLimit(2...6)
                    .padding(VK.Space.s)
                    .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(Color.black.opacity(0.35)))
                Text("\(app.settings.customNote.count)/\(Persona.maxCustomNote)").font(.caption2).foregroundStyle(VK.muted)
            }

            VKCard(title: "Este iPhone", symbol: "iphone", accent: VK.send) {
                Text(device).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                Button { device = DeviceInfo.line } label: { Label("Volver a medir", systemImage: "arrow.clockwise") }
                    .buttonStyle(VKButtonStyle())
            }

            VKCard(title: "Diagnóstico", symbol: "stethoscope", accent: VK.muted,
                   caption: "Solo metadatos de esta sesión: tokens, tok/s, códigos de error y nombre del modelo. Nunca el texto de las charlas.") {
                if app.diag.events.isEmpty {
                    Text("Sin eventos en esta sesión.").font(.footnote).foregroundStyle(VK.muted)
                } else {
                    ForEach(Array(app.diag.events.suffix(12).reversed().enumerated()), id: \.offset) { _, e in
                        Text(e.line).font(.caption2.monospaced()).foregroundStyle(VK.muted).lineLimit(2)
                    }
                }
            }

            VKCard(title: "Acerca de", symbol: "info.circle", accent: VK.muted) {
                Text("VESPER Nueva · paso 1 (chat y configuración). Motor: llama.cpp vía swift-llama-cpp. Sin API pagas y sin internet.")
                    .font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
