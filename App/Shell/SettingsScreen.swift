import AVFoundation
import Speech
import SwiftUI
import UIKit

/// Configuración: lo que de verdad cambia cómo responde el modelo, y datos reales del iPhone.
struct SettingsScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var speech: SpeechReader
    var openModels: () -> Void
    @State private var device = DeviceInfo.line
    @FocusState private var noteFocused: Bool
    @State private var voicesOpen = false
    @State private var cloudOpen = false
    @State private var memoryStatus: MemoryEngine.Status?
    @State private var oldCopy: Int64 = 0
    @State private var confirmOldCopy = false
    @State private var installed: [VoiceInfo] = []
    @State private var micPermit: AudioPermitState = .notAsked
    @State private var speechPermit: AudioPermitState = .notAsked
    @State private var alarmPermit: AgendaPermit = .notAsked
    @State private var notePermit: AgendaPermit = .notAsked
    @State private var calendarPermit: AgendaPermit = .notAsked
    @State private var reminderPermit: AgendaPermit = .notAsked

    var body: some View {
        VKScreen(title: "Configuración", purpose: Feature.settings.subtitle, symbol: Feature.settings.symbol,
                 accent: VK.accent(Feature.settings.accentHex)) {
            VKCard(title: "Modelo activo", symbol: "cpu", accent: VK.accent(Feature.models.accentHex),
                   caption: app.activeModel.map { "\($0.name) · \(ByteFormat.short($0.bytes))" } ?? "Ninguno. Importá un GGUF en Modelos.") {
                if let note = app.loadedInfo?.note { Text(note).font(.footnote).foregroundStyle(VK.warn) }
                Button { openModels() } label: { Label("Abrir Modelos", systemImage: "chevron.right") }
                    .buttonStyle(VKButtonStyle())
            }

            appearanceCard
            VKCard(title: "Tu nombre en el chat", symbol: "person",
                   caption: "Va adentro de tu globo. Si lo dejás vacío, dice Vos.") {
                TextField("Vos", text: Binding(
                    get: { app.interface.userName },
                    set: { app.interface.userName = String($0.prefix(24)) }
                ))
                .textInputAutocapitalization(.words)
                .foregroundStyle(VK.text)
                .padding(VK.Space.s)
                .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
            }
            voiceCard
            audioPermitCard
            agendaCard

            contextCard

            thinkingCard

            smartCard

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

            VKCard(title: "Escribir de a varias palabras", symbol: "hare",
                   caption: "Adivina las próximas y el modelo las comprueba juntas: lo que se escribe lo sigue eligiendo él. La app mide y lo usa solo cuando en este iPhone es más rápido.") {
                Toggle("Usar cuando rinda", isOn: $app.settings.drafting)
                    .tint(VK.venus)
                    .disabled(app.busy)
            }

            VKCard(title: "Indicaciones privadas", symbol: "lock.fill",
                   caption: "Se suman a la persona de VESPER. Se guardan solo en este iPhone: no van al código ni al registro de diagnóstico.") {
                TextField("Por ejemplo: llamame por mi apodo", text: $app.settings.customNote, axis: .vertical)
                    .focused($noteFocused)
                    .lineLimit(2...6)
                    .foregroundStyle(VK.text)
                    .padding(VK.Space.s)
                    .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
                HStack {
                    Text("\(app.settings.customNote.count)/\(Persona.maxCustomNote)").font(.caption2).foregroundStyle(VK.muted)
                    Spacer()
                    // Dentro de la tarjeta, no flotando sobre el teclado.
                    if noteFocused { VKDismissKeyboardButton() }
                }
            }

            BackupCard().onAppear { oldCopy = app.store.oldCopyBytes() }
            if oldCopy > 0 { oldCopyCard }

            VKCard(title: "Este iPhone", symbol: "iphone", accent: VK.send) {
                Text(device).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                Button { device = DeviceInfo.line } label: { Label("Volver a medir", systemImage: "arrow.clockwise") }
                    .buttonStyle(VKButtonStyle())
            }

            VKCard(title: "Diagnóstico", symbol: "stethoscope", accent: VK.muted,
                   caption: "Solo metadatos de esta sesión: tokens, tok/s, códigos de error y nombre del modelo. Nunca el texto de las charlas ni de los recuerdos.") {
                GenerationMonitor()
                if app.diag.events.isEmpty {
                    Text("Sin eventos en esta sesión.").font(.footnote).foregroundStyle(VK.muted)
                } else {
                    ForEach(Array(app.diag.events.suffix(12).reversed().enumerated()), id: \.offset) { _, e in
                        Text(e.line).font(.caption2.monospaced()).foregroundStyle(VK.muted).lineLimit(2)
                    }
                }
            }

            VKCard(title: "Acerca de", symbol: "info.circle", accent: VK.muted) {
                Text("VESPER Nueva \(AppModel.version). La charla, la memoria y la voz corren en el iPhone. Usan internet solo la búsqueda y las imágenes de FLUX, cuando las pedís, y los modelos de Proveedores, si los prendés.")
                    .font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Contexto y memoria del modelo

    private var contextCard: some View {
        VKCard(title: "Contexto: \(app.settings.contextSize) tokens", symbol: "text.alignleft",
               caption: "Cuánta charla ve el modelo palabra por palabra. Antes de cargar, la app mira la memoria libre: si lo que pediste no entra, usa la versión compacta o un contexto menor y te avisa.") {
            Picker("Contexto", selection: $app.settings.contextSize) {
                ForEach(EngineSettings.contextChoices, id: \.self) { Text($0 >= 8192 ? "\($0 / 1024)k" : "\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(app.busy)
            if let info = app.loadedInfo {
                Text("Cargado: \(info.contextSize) tokens, memoria de la charla \(info.precision == .compact ? "compacta" : "completa"), unos \(ByteFormat.short(info.estimatedKV)) (estimado).")
                    .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                if let best = info.suggestedContext, best > app.settings.contextSize {
                    Button { app.settings.contextSize = best } label: { Label("Usar \(best): entra en este iPhone", systemImage: "arrow.up.right") }
                        .buttonStyle(VKButtonStyle())
                        .disabled(app.busy)
                }
            } else {
                Text("Cuando el modelo esté cargado, acá aparece cuánto más entra en este iPhone.")
                    .font(.caption).foregroundStyle(VK.muted)
            }
            Picker("Memoria de la charla", selection: $app.settings.precision) {
                Text("Automática").tag(KVPrecision?.none)
                Text("Completa").tag(KVPrecision?.some(.full))
                Text("Compacta").tag(KVPrecision?.some(.compact))
            }
            .pickerStyle(.segmented)
            .disabled(app.busy)
            Text("Compacta ocupa casi la mitad. Puede cambiar alguna palabra de la respuesta.")
                .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Ayudas

    private var smartCard: some View {
        VKCard(title: "Ayudas de VESPER", symbol: "sparkles", accent: VK.venus,
               caption: "Todas corren en el iPhone. Ninguna hace algo sin que se lo pidas o digas que sí.") {
            helper("Buscar en charlas anteriores", "Además de las fichas. Abajo de la respuesta se ve qué consultó.", $app.smart.recallChats)
            helper("Proponer recuerdos", "«¿Lo anoto en Mora?». Guarda solo si aceptás.", $app.smart.proposeMemory)
            helper("Entender pedidos dichos de otra forma", "Si parece una alarma, una búsqueda o una imagen, te pregunta antes.", $app.smart.proposeTools)
            helper("Resumir charlas largas", "Lo viejo pasa a un resumen en vez de perderse de vista. Los mensajes originales quedan.", $app.smart.compact)
            helper("Leer las páginas de una búsqueda", "Abre hasta cuatro resultados y contesta con citas. Apagado, usa solo los recortes.", $app.smart.readPages)
            helper("Cancelar el eco en «Interrumpir»", "Si la voz se escucha rara con algún parlante, apagalo.", $app.smart.echoCancel)
            helper("Preparar al entrar al chat", "Carga el modelo apenas abrís el chat. La primera respuesta empieza antes y gasta más batería.", $app.smart.warmUp)
            helper("Preparar mientras escribís", "Apenas empezás a escribir, carga el modelo y lee sus indicaciones, así la respuesta arranca antes. No lo hace si contesta otro modelo o si el iPhone está caliente.", $app.smart.whileTyping)
            helper("Volver rápido a la charla", "Al salir, guarda lo que el modelo ya leyó. Si iOS cierra la app, no lo lee de nuevo. Ocupa hasta unos cientos de MB, solo en este iPhone.", $app.smart.quickReturn)
            helper("Usar el modelo de Apple para clasificar", AuxiliaryModel.appleStatus().text, $app.smart.appleModel)
            Divider()
            if let memoryStatus {
                Text("Memoria: \(memoryStatus.engine). \(memoryStatus.ready) de \(memoryStatus.total) recuerdos con vector.")
                    .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { memoryStatus = await app.recall.status() }
    }

    private func helper(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(VK.text)
                Text(detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(VK.venus)
    }

    // MARK: Copia de la 0.10.17

    private var oldCopyCard: some View {
        VKCard(title: "Copia de la versión anterior", symbol: "archivebox", accent: VK.muted,
               caption: "Tus charlas y fichas ya están en el guardado nuevo. Los archivos de la 0.10.17 (\(ByteFormat.short(oldCopy))) quedaron por si querés volver a esa versión.") {
            Button { confirmOldCopy = true } label: { Label("Borrar la copia", systemImage: "trash") }
                .buttonStyle(VKButtonStyle())
                .confirmationDialog("¿Borrar la copia de la 0.10.17?", isPresented: $confirmOldCopy, titleVisibility: .visible) {
                    Button("Borrar la copia", role: .destructive) {
                        if app.store.deleteOldCopy() { oldCopy = 0 } else { app.notice = "No la borré: el guardado nuevo no está disponible." }
                    }
                    Button("Cancelar", role: .cancel) {}
                } message: { Text("Lo que ves en VESPER no cambia. Después no se puede volver a la 0.10.17 con las charlas.") }
        }
    }

    // MARK: Aspecto

    private var thinkingCard: some View {
        let status = app.thinkingAvailability()
        return VKCard(title: "Pensar antes de responder", symbol: "brain",
                      caption: "Usa el modo de pensamiento propio de Gemma 4. El pensamiento nunca se muestra, no se guarda ni se lee en voz alta. Tarda más; abajo de cada respuesta se ven los tokens pensados y los tiempos reales.") {
            Toggle("Pensar antes de responder", isOn: $app.settings.thinking)
                .tint(VK.venus)
                .disabled(!ThinkingSwitch.isEnabled(busy: app.busy, supported: status.supported))
            Text(status.text)
                .font(.footnote)
                .foregroundStyle(status.supported == false ? VK.warn : VK.muted)
                .fixedSize(horizontal: false, vertical: true)
            if app.settings.thinking && status.supported != false {
                Text("Tope de pensamiento con contexto \(app.settings.contextSize): \(GenerationBudget.plan(contextSize: app.settings.contextSize, maxAnswer: app.settings.maxOutputTokens, thinking: true).thinking) tokens, aparte del máximo de respuesta.\(app.settings.contextSize < 8192 ? " Con 8192 hay más lugar." : "")")
                    .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var appearanceCard: some View {
        VKCard(title: "Aspecto", symbol: "paintpalette.fill", accent: VK.venus,
               caption: "Solo cambia los colores. Se aplica al instante y se recuerda.") {
            VStack(spacing: VK.Space.s) {
                ForEach(SkinFamily.allCases) { family in skinRow(family) }
            }
            if app.appearance.family.allowsAccentChoice {
                Text("Color").font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(AccentCatalog.all) { accent in
                        let on = app.appearance.accentID == accent.id
                        Button { app.appearance.accentID = accent.id } label: {
                            VStack(spacing: 6) {
                                Circle().fill(Color(hex: accent.primary)).frame(width: 28, height: 28)
                                    .overlay(Circle().stroke(VK.text.opacity(on ? 0.9 : 0), lineWidth: 2))
                                Text(accent.name).font(.caption2.weight(.semibold)).foregroundStyle(VK.text)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? VK.mine : VK.card))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? VK.venus : VK.line, lineWidth: on ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(accent.name)\(on ? ", elegido" : "")")
                    }
                }
            }
        }
    }

    private func skinRow(_ family: SkinFamily) -> some View {
        let t = SkinTokens.resolve(family: family, accentID: family == app.appearance.family ? app.appearance.accentID : AccentCatalog.defaultID)
        let on = app.appearance.family == family
        return Button { app.appearance.family = family } label: {
            HStack(spacing: VK.Space.m) {
                // Muestra con los colores reales de esa piel.
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: t.hex("bg")))
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: t.hex("card"))).frame(width: 26, height: 14).offset(y: 6)
                    Circle().fill(LinearGradient(colors: [Color(hex: t.hex("venus")), Color(hex: t.hex("send"))], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 12, height: 12).offset(x: -8, y: -8)
                }
                .frame(width: 44, height: 44)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VK.line, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(family.title).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                    Text(family.detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(VK.venusText) }
            }
            .padding(VK.Space.s)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? VK.mine : VK.card))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? VK.venus : VK.line, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(family.title)\(on ? ", elegida" : "")")
    }

    // MARK: Voz

    private var spanishVoices: [VoiceInfo] { VoiceCatalog.spanish(installed) }
    private var activeVoice: VoiceInfo? { VoiceCatalog.resolve(selected: app.voice.readVoiceID, in: installed) }

    private var voiceCard: some View {
        VKCard(title: "Voz", symbol: "speaker.wave.2.fill", accent: VK.venus,
               caption: "Las del iPhone no usan internet ni cuestan. Las de afuera se pagan por lo que leen. La que elijas lee el chat y habla en la conversación.") {
            Toggle(isOn: $app.voice.autoRead) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Leer respuestas automáticamente").foregroundStyle(VK.text)
                    Text("Apagado de fábrica. Empieza con la primera frase, mientras el resto se escribe.")
                        .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(VK.venus)

            if #available(iOS 26.0, *) {
                helper("Dictado de iOS 26", "Para dictar al chat sin límite de un minuto, también dentro del iPhone. La primera vez iOS baja el idioma; hasta que esté, dicta como siempre.",
                       Binding(get: { app.voice.modernDictation ?? false }, set: { app.voice.modernDictation = $0; app.dictation.prefersModern = $0 }))
            }

            Text("Voz para leer").font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
            if spanishVoices.isEmpty {
                Text("Este iPhone no tiene voces en español instaladas. Bajá una en Ajustes › Accesibilidad › Contenido hablado › Voces › Español.")
                    .font(.footnote).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
            } else {
                Button { withAnimation(.easeInOut(duration: 0.2)) { voicesOpen.toggle() } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.chosenCloudVoice != nil ? "Del iPhone: \(activeVoice?.name ?? "")" : activeVoice?.name ?? "Sin voz").foregroundStyle(VK.text).font(.subheadline.weight(.semibold))
                            if let v = activeVoice {
                                Text("\(VoiceCatalog.languageTitle(v.language)) · \(v.quality.title)")
                                    .font(.caption).foregroundStyle(VK.muted)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
                            .rotationEffect(.degrees(voicesOpen ? 180 : 0))
                    }
                    .padding(VK.Space.s)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.7)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Voz para leer: \(activeVoice?.name ?? "ninguna"). Tocá para cambiar")
                if voicesOpen {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(spanishVoices) { v in voiceRow(v) }
                        }
                    }
                    .frame(maxHeight: 320)
                    Text("El altavoz de cada voz la prueba sin cambiar la que tenés elegida. Tocá el nombre para elegirla.")
                        .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }

            cloudVoiceRow

            VStack(alignment: .leading, spacing: VK.Space.s) {
                HStack {
                    Text("Velocidad").foregroundStyle(VK.text)
                    Spacer()
                    Text(VoiceSettings.rateTitle(app.voice.rate)).font(.subheadline.weight(.semibold)).foregroundStyle(VK.muted)
                }
                Slider(value: $app.voice.rate, in: VoiceSettings.rateRange, step: 0.01).tint(VK.venus)
            }

            // Probar la voz actual (no cambia nada).
            if app.chosenCloudVoice == nil, let v = activeVoice {
                let playing = speech.playingID == "preview:" + v.id
                Button { app.previewVoice(v.id) } label: {
                    Label(playing ? "Detener la muestra" : "Probar la voz actual", systemImage: playing ? "stop.fill" : "play.fill")
                }
                .buttonStyle(VKButtonStyle())
            }
        }
        .onAppear { installed = SpeechReader.installedVoices() }
        .onDisappear { speech.stop() }
    }

    /// La voz de afuera elegida, o la puerta para elegir una.
    private var cloudVoiceRow: some View {
        let chosen = app.chosenCloudVoice
        return VStack(alignment: .leading, spacing: 6) {
            Button { cloudOpen = true } label: {
                HStack {
                    Image(systemName: "waveform").foregroundStyle(VK.venusText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chosen?.name ?? "Voces de afuera").foregroundStyle(VK.text).font(.subheadline.weight(.semibold))
                        Text(chosen.map { "\($0.service.title) · unos \($0.service.sample($0.model).text) cada 1000 letras" } ?? "ElevenLabs, xAI y Google Gemini").font(.caption).foregroundStyle(VK.muted)
                    }
                    Spacer()
                    if chosen != nil { Image(systemName: "checkmark").foregroundStyle(VK.venusText) }
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
                }
                .padding(VK.Space.s)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.7)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("voces-de-afuera")
            if let why = app.cloudVoiceTrouble { Text(why + " Mientras tanto lee la del iPhone.").font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
        }
        .sheet(isPresented: $cloudOpen) { CloudVoicesSheet().environmentObject(app).environmentObject(speech) }
    }

    // MARK: Permisos

    private var audioPermitCard: some View {
        let states = [micPermit, speechPermit]
        return VKCard(title: "Permisos de audio", symbol: "mic.fill", accent: VK.venus,
                      caption: "Sirven para dictar y para la conversación. El audio no sale del iPhone.") {
            permitRow(AudioPermit.microphone, micPermit)
            permitRow(AudioPermit.speech, speechPermit)
            if AudioPermitState.canAsk(states) {
                Button { askAudioPermits() } label: { Label("Permitir", systemImage: "checkmark") }
                    .buttonStyle(VKButtonStyle(primary: true))
            }
            if AudioPermitState.anyBlocked(states) {
                Button { openAppSettings() } label: { Label("Abrir Ajustes de VESPER", systemImage: "gear") }
                    .buttonStyle(VKButtonStyle())
                Text("Si iOS ya los bloqueó, solo se cambian en Ajustes › VESPER.")
                    .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { refreshAudioPermits() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshAudioPermits()
        }
    }

    private var agendaCard: some View {
        let states = [alarmPermit, notePermit, calendarPermit, reminderPermit]
        return VKCard(title: "Agenda", symbol: "calendar", accent: VK.venus,
                      caption: "La alarma suena aunque el iPhone esté en silencio. Calendario y Recordatorios son los del iPhone. Solo lo que le pedís en la charla.") {
            agendaRow("Alarma", alarmPermit)
            agendaRow("Avisos", notePermit)
            agendaRow("Calendario", calendarPermit)
            agendaRow("Recordatorios", reminderPermit)
            if states.contains(.notAsked) {
                Button {
                    Task {
                        await AgendaRunner.ask()
                        await refreshAgenda()
                    }
                } label: { Label("Permitir", systemImage: "checkmark") }
                    .buttonStyle(VKButtonStyle(primary: true))
            }
            if states.contains(.blocked) {
                Button { openAppSettings() } label: { Label("Abrir Ajustes de VESPER", systemImage: "gear") }
                    .buttonStyle(VKButtonStyle())
            }
        }
        .task { await refreshAgenda() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAgenda() }
        }
    }

    private func agendaRow(_ title: String, _ state: AgendaPermit) -> some View {
        HStack {
            Text(title).foregroundStyle(VK.text)
            Spacer()
            Text(state.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state == .blocked ? VK.warn : (state == .allowed ? VK.venusText : VK.muted))
        }
    }

    private func refreshAgenda() async {
        let permits = await AgendaRunner.permits()
        alarmPermit = permits.alarms
        notePermit = permits.notifications
        calendarPermit = permits.calendar
        reminderPermit = permits.reminders
    }

    private func permitRow(_ permit: AudioPermit, _ state: AudioPermitState) -> some View {
        HStack {
            Text(permit.title).foregroundStyle(VK.text)
            Spacer()
            Text(state.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state == .blocked ? VK.warn : (state == .allowed ? VK.venusText : VK.muted))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(permit.title), \(state.label)")
    }

    private func refreshAudioPermits() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: micPermit = .allowed
        case .denied: micPermit = .blocked
        case .undetermined: micPermit = .notAsked
        @unknown default: micPermit = .notAsked
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speechPermit = .allowed
        case .denied, .restricted: speechPermit = .blocked
        case .notDetermined: speechPermit = .notAsked
        @unknown default: speechPermit = .notAsked
        }
    }

    private func askAudioPermits() {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVAudioApplication.requestRecordPermission { _ in
                DispatchQueue.main.async { refreshAudioPermits() }
            }
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func voiceRow(_ v: VoiceInfo) -> some View {
        let chosen = app.chosenCloudVoice == nil && activeVoice?.id == v.id
        let playing = speech.playingID == "preview:" + v.id
        return HStack(spacing: VK.Space.s) {
            Button { app.voice.readVoiceID = v.id; withAnimation { voicesOpen = false } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                        Text("\(VoiceCatalog.languageTitle(v.language)) · \(v.quality.title)").font(.caption).foregroundStyle(VK.muted)
                    }
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark").foregroundStyle(VK.venusText) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { app.previewVoice(v.id) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "speaker.wave.2")
                    .foregroundStyle(VK.venusText)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(VK.mine.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Detener la muestra de \(v.name)" : "Probar la voz \(v.name)")
        }
        .padding(.horizontal, VK.Space.s)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? VK.mine : VK.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(chosen ? VK.venus : VK.line, lineWidth: chosen ? 1.5 : 1))
    }
}
