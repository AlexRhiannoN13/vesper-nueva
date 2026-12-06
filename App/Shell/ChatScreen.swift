import SwiftUI
import UIKit

/// Chat de texto con el modelo local. Diseño del VESPER anterior (cabecera, burbujas, compositor), sin herramientas,
/// voz, adjuntos ni memoria: eso llega en sus propios pasos.
struct ChatScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var speech: SpeechReader
    @EnvironmentObject private var dictation: Dictation
    @Environment(\.dismiss) private var dismiss
    var openModels: () -> Void

    @State private var draft = ""
    @State private var showThreads = false
    @State private var copiedID: String?
    /// Texto que ya había en el campo cuando se empezó a dictar: el dictado se agrega después.
    @State private var draftBeforeDictation = ""
    @FocusState private var focused: Bool

    private var messages: [ChatMessage] { app.activeThread?.messages ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: VK.Space.m) {
                        if messages.isEmpty { emptyState }
                        ForEach(messages) { row($0) }
                        Color.clear.frame(height: 1).id("fin")
                    }
                    .padding(.horizontal, VK.Space.m)
                    .padding(.vertical, VK.Space.s)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: app.streamingText) { _, _ in proxy.scrollTo("fin", anchor: .bottom) }
                .onChange(of: messages.count) { _, _ in withAnimation { proxy.scrollTo("fin", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("fin", anchor: .bottom) }
            }
            composer
                .padding(.horizontal, VK.Space.s)
                .padding(.bottom, VK.Space.s)
        }
        .background(VKBackdrop(tint: VK.venus))
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showThreads) { ThreadsSheet().environmentObject(app) }
        .onAppear { app.chatAppeared() }
        .onDisappear { app.chatDisappeared() }
        .alert("Dictado", isPresented: Binding(get: { dictation.message != nil }, set: { if !$0 { dictation.message = nil } })) {
            Button("Entendido", role: .cancel) { dictation.message = nil }
        } message: { Text(dictation.message ?? "") }
    }

    // MARK: Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: VK.Space.s) {
            HStack(spacing: 6) {
                smallButton("chevron.left", "Volver") { dismiss() }
                VenusMark(size: 24, working: app.busy)
                VStack(alignment: .leading, spacing: 0) {
                    Text("VESPER · Chat")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(VK.text)
                    Text(app.activeThread?.title ?? ChatThread.untitled)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VK.venusText)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 2)
                smallButton("clock.arrow.circlepath", "Charlas") { showThreads = true }
                    .disabled(app.busy)
                smallButton("square.and.pencil", "Chat nuevo") { app.newChat() }
                    .disabled(app.busy)
                // Flechita: pliega o muestra la fila del modelo (se recuerda), como en el VESPER anterior.
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) { app.interface.modelRowOpen.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(VK.muted)
                        .rotationEffect(.degrees(app.interface.modelRowOpen ? 180 : 0))
                        .frame(width: 26, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(app.interface.modelRowOpen ? "Plegar la fila del modelo" : "Mostrar la fila del modelo")
            }
            if app.interface.modelRowOpen {
            HStack(spacing: 6) {
                Button(action: openModels) {
                    HStack(spacing: 8) {
                        Circle().fill(app.engineState.badge.color).frame(width: 8, height: 8)
                        Text(app.activeModel?.name ?? "Elegí un modelo")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VK.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(VK.muted)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(VK.mine.opacity(0.75)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Modelo: \(app.activeModel?.name ?? "ninguno"). Abrir Modelos")
                Text("Local · sin internet")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(VK.muted)
                Spacer(minLength: 0)
                VKBadge(state: app.busy && app.engineState == .ready ? .thinking : app.engineState.badge)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(VK.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vkSurface(accent: VK.venus, radius: VK.Radius.card)
        .padding(.horizontal, VK.Space.s)
        .padding(.top, VK.Space.xs)
        .padding(.bottom, VK.Space.s)
    }

    private func smallButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(VK.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(VK.mine.opacity(0.7)))
                .overlay(Circle().stroke(VK.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Vacío

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: VK.Space.m) {
            VenusMark(size: 40)
            Text("Charlá con VESPER").font(.title2.weight(.bold)).foregroundStyle(VK.text)
            if app.activeModel == nil {
                Text("Todavía no hay un modelo. Importá un GGUF desde Archivos (por ejemplo Gemma 4 E4B) y volvé.")
                    .font(.subheadline).foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { openModels() } label: { Label("Ir a Modelos", systemImage: "cpu") }
                    .buttonStyle(VKButtonStyle(primary: true))
            } else {
                Text("Todo corre en este iPhone. En este paso VESPER solo conversa: no tiene herramientas, no sabe la fecha ni guarda recuerdos.")
                    .font(.subheadline).foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(VK.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vkSurface(accent: VK.venus, radius: 22)
        .padding(.top, VK.Space.l)
    }

    // MARK: Mensajes

    @ViewBuilder private func row(_ m: ChatMessage) -> some View {
        switch m.role {
        case .user: userBubble(m)
        case .notice: noticeRow(m)
        case .assistant:
            if m.id == app.streamingID {
                if app.streamingText.isEmpty { TypingBubble(label: liveLabel) } else { assistantBubble(m, text: app.streamingText, streaming: true) }
            } else {
                VStack(alignment: .leading, spacing: VK.Space.s) {
                    if !m.text.isEmpty { assistantBubble(m, text: m.text, streaming: false) }
                    if let cut = m.interruption { interruptionRow(m, cut) }
                }
            }
        }
    }

    private func userBubble(_ m: ChatMessage) -> some View {
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) {
                Text("Vos")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(VK.sendText)
                    .padding(.trailing, 6)
                Text(m.text)
                    .foregroundStyle(VK.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(LinearGradient(colors: [VK.venus.opacity(0.42), VK.send.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(VK.edgeHigh, lineWidth: 1))
                Text(hour(m.at)).font(.caption2).foregroundStyle(VK.muted)
            }
        }
    }

    private func assistantBubble(_ m: ChatMessage, text: String, streaming: Bool) -> some View {
        HStack(alignment: .top, spacing: VK.Space.s) {
            VenusMark(size: 22, working: streaming)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 8) {
                Text("VESPER")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(VK.venusText)
                Text(text)
                    .foregroundStyle(VK.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !streaming {
                    HStack(spacing: VK.Space.m) {
                        if let stats = m.stats {
                            Text(stats.line).font(.caption2.monospacedDigit()).foregroundStyle(VK.muted).lineLimit(2)
                        }
                        Text(hour(m.at)).font(.caption2).foregroundStyle(VK.muted)
                        Spacer(minLength: 0)
                        if SpeechText.prepare(m.text) != nil {
                            let reading = speech.playingID == m.id
                            Button { app.toggleReadAloud(m) } label: {
                                Image(systemName: reading ? "stop.circle.fill" : "speaker.wave.2")
                                    .foregroundStyle(reading ? VK.venusText : VK.muted)
                                    .frame(minWidth: 28, minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(reading ? "Detener la lectura" : "Leer en voz alta")
                        }
                        Button {
                            UIPasteboard.general.string = m.text
                            withAnimation { copiedID = m.id }
                        } label: {
                            Image(systemName: copiedID == m.id ? "checkmark" : "doc.on.doc").foregroundStyle(VK.muted)
                                .frame(minWidth: 28, minHeight: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copiedID == m.id ? "Copiado" : "Copiar")
                    }
                    if let model = m.modelName {
                        Text(model).font(.caption2).foregroundStyle(VK.muted.opacity(0.8)).lineLimit(1)
                    }
                }
            }
            .padding(VK.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .vkSurface(accent: VK.venus, radius: 22)
        }
    }

    /// Estado real mientras no hay texto visible: cifras del motor, sin barras de progreso inventadas.
    private func liveLabel(_ now: Date) -> String {
        if app.engineState == .loading { return "Cargando el modelo…" }
        if app.liveInThought {
            let secs = app.liveStarted.map { max(0, now.timeIntervalSince($0)) } ?? 0
            return "Pensando… \(app.liveThinkingTokens) tok · \(Int(secs)) s"
        }
        return app.liveGenerated == 0 ? "Procesando el mensaje…" : "Escribiendo…"
    }

    /// Respuesta cortada: lo escrito quedó guardado y se puede seguir desde ahí.
    private func interruptionRow(_ m: ChatMessage, _ cut: Interruption) -> some View {
        HStack(alignment: .center, spacing: VK.Space.s) {
            Image(systemName: "pause.circle").foregroundStyle(VK.warn)
            VStack(alignment: .leading, spacing: 2) {
                Text(cut.title).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                Text(m.text.isEmpty ? "VESPER todavía no había escrito nada visible; al retomar empieza la respuesta de nuevo."
                                    : "Lo escrito quedó guardado. «Retomar» sigue desde ahí sin repetirlo (puede salir distinto).")
                    .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if app.canResume(m) {
                Button("Retomar") { app.resume(m.id) }
                    .buttonStyle(.borderedProminent)
                    .tint(VK.venus)
                    .foregroundStyle(VK.onAccent)
                    .accessibilityHint("Sigue la respuesta interrumpida")
            }
        }
        .padding(VK.Space.m)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VK.warn.opacity(0.08)))
    }

    /// Avisos de la app (no los dice VESPER): errores de carga, respuestas vacías, detenidas.
    private func noticeRow(_ m: ChatMessage) -> some View {
        HStack(alignment: .top, spacing: VK.Space.s) {
            Image(systemName: "info.circle").foregroundStyle(VK.warn)
            VStack(alignment: .leading, spacing: 4) {
                Text(m.text).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                if let stats = m.stats { Text(stats.line).font(.caption2.monospacedDigit()).foregroundStyle(VK.muted) }
            }
            Spacer(minLength: 0)
        }
        .padding(VK.Space.m)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VK.warn.opacity(0.08)))
        .accessibilityLabel("Aviso de la app: \(m.text)")
    }

    private func hour(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    // MARK: Compositor

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && app.activeModel != nil }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: VK.Space.xs) {
            TextField(app.activeModel == nil ? "Primero importá un modelo" : "Escribile a VESPER…", text: $draft, axis: .vertical)
                .focused($focused)
                .lineLimit(1...6)
                .foregroundStyle(VK.text)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            // Cerrar el teclado: va DENTRO del compositor, a la izquierda del micrófono y de enviar; no flota ni los tapa.
            if focused { VKDismissKeyboardButton(size: 38).padding(.bottom, 2).transition(.scale.combined(with: .opacity)) }
            micButton
            primaryButton
        }
        .padding(VK.Space.s)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [VK.raised, VK.card], startPoint: .top, endPoint: .bottom))
                .shadow(color: VK.venus.opacity(focused ? 0.35 : 0.12), radius: focused ? 18 : 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(focused ? VK.venus.opacity(0.6) : VK.line, lineWidth: 1))
        .animation(.easeInOut(duration: 0.2), value: focused)
    }

    /// Dictado en el iPhone (sin internet): transcribe al campo de texto; la persona revisa y manda a mano.
    private var micButton: some View {
        let listening = dictation.state != .idle
        return Button {
            if !listening {
                speech.stop()
                draftBeforeDictation = draft
            }
            dictation.toggle { text in
                let base = draftBeforeDictation.trimmingCharacters(in: .whitespacesAndNewlines)
                draft = base.isEmpty ? text : base + " " + text
            }
        } label: {
            Image(systemName: listening ? "mic.fill" : "mic")
                .font(.headline.weight(.semibold))
                .foregroundStyle(listening ? VK.danger : VK.text)
                .frame(width: 42, height: 42)
                .background(Circle().fill(listening ? VK.danger.opacity(0.16) : VK.mine.opacity(0.8)))
                .overlay(Circle().stroke(listening ? VK.danger.opacity(0.6) : VK.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(app.busy)
        .opacity(app.busy ? 0.4 : 1)
        .accessibilityLabel(listening ? "Terminar el dictado" : "Dictar con el micrófono")
    }

    /// Enviar cuando hay texto; Detener mientras responde (como en el VESPER anterior).
    private var primaryButton: some View {
        let stop = app.busy
        let enabled = stop || canSend
        return Button {
            if stop { app.stop() } else if canSend { dictation.cancel(); app.send(draft); draft = "" }
        } label: {
            Image(systemName: stop ? "stop.fill" : "arrow.up")
                .font(.headline.weight(.bold))
                .foregroundStyle(VK.onAccent)
                .frame(width: 42, height: 42)
                .background(Circle().fill(enabled ? AnyShapeStyle(VK.starGradient) : AnyShapeStyle(VK.mine)))
                .shadow(color: VK.venus.opacity(enabled ? 0.5 : 0), radius: 10)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: stop)
        .accessibilityLabel(stop ? "Detener la respuesta" : "Enviar")
    }
}

/// Indicador de espera del VESPER anterior; el texto es el estado real (procesando / pensando / escribiendo).
struct TypingBubble: View {
    var label: (Date) -> String
    var body: some View {
        HStack(alignment: .center, spacing: VK.Space.s) {
            VenusMark(size: 22, working: true)
            TimelineView(.periodic(from: .now, by: 0.35)) { context in
                let step = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(VK.venus)
                            .frame(width: 7, height: 7)
                            .opacity(i == step ? 1 : 0.3)
                            .scaleEffect(i == step ? 1.2 : 1)
                    }
                    Text(label(context.date))
                        .font(.caption)
                        .foregroundStyle(VK.muted)
                        .padding(.leading, 4)
                }
                .animation(.easeInOut(duration: 0.3), value: step)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .vkSurface(radius: 18)
        }
    }
}

/// Charlas guardadas en este iPhone.
struct ThreadsSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(app.archive.threads) { t in
                    Button {
                        app.selectThread(t.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).foregroundStyle(VK.text).lineLimit(1)
                                Text("\(t.messages.count) mensajes · \(t.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(VK.muted)
                            }
                            Spacer()
                            if t.id == app.archive.activeID { Image(systemName: "checkmark").foregroundStyle(VK.venus) }
                        }
                    }
                }
                .onDelete { idx in
                    let ids = idx.map { app.archive.threads[$0].id }
                    ids.forEach { app.deleteThread($0) }
                }
            }
            .overlay {
                if app.archive.threads.isEmpty {
                    Text("Todavía no hay charlas.").foregroundStyle(VK.muted)
                }
            }
            .navigationTitle("Charlas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
        }
    }
}
