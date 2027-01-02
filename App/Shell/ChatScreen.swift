import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Chat con el modelo local. El scroll no persigue si subís a leer, el «+» abre Pensar y los adjuntos,
/// y se pueden elegir burbujas para copiar. Lo que la app propone hacer espera un toque o un «sí».
struct ChatScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var speech: SpeechReader
    @EnvironmentObject private var dictation: Dictation
    @Environment(\.dismiss) private var dismiss
    var openModels: () -> Void
    var open: (Feature) -> Void

    @ObservedObject private var inbox = IntentInbox.shared
    @State private var draft = ""
    @State private var cover: ChatCover?
    @State private var copiedID: String?
    /// Texto que ya había en el campo cuando se empezó a dictar: el dictado se agrega después.
    @State private var draftBeforeDictation = ""
    @FocusState private var focused: Bool
    /// El usuario está abajo: los tokens nuevos siguen el final. Si sube a leer, queda en false.
    @State private var stickToTail = true
    @State private var choosing = false
    @State private var picked = BubbleSelection()
    /// Dónde está cada burbuja, solo mientras se eligen. Fuera del estado de la vista: guardarlo no redibuja la charla.
    @State private var rows = RowFrames()
    @State private var showPlus = false
    @State private var copiedSelection = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var pickingFile = false
    @State private var pendingImages: [UIImage] = []
    @State private var pendingFiles: [OutgoingFile] = []
    @State private var showConversation = false
    @State private var openPhoto: String?
    @State private var openSources: Set<String> = []
    @State private var openMemories: Set<String> = []
    @State private var openRoutes: Set<String> = []
    /// Archivo que se está leyendo, y la página si hay que reconocer texto.
    @State private var readingFile: String?
    @AppStorage("vesper.summary.shape") private var summaryShape = SummaryShape.paragraphs.rawValue
    @AppStorage("vesper.summary.maxWords") private var summaryMaxWords = 0

    private var messages: [ChatMessage] { app.activeThread?.messages ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        if messages.isEmpty {
                            emptyState
                                .padding(.horizontal, VK.Space.m)
                                .padding(.vertical, VK.Space.s)
                        } else {
                            LazyVStack(alignment: .leading, spacing: VK.Space.m) {
                                ForEach(messages) { selectable($0) }
                                Color.clear.frame(height: 1).id("fin")
                            }
                            .padding(.horizontal, VK.Space.m)
                            .padding(.vertical, VK.Space.s)
                            .coordinateSpace(name: "chatList")
                            .onPreferenceChange(RowFrameKey.self) { [rows] in rows.frames = $0 }
                            .background(alignment: .top) {
                                TailScrollProbe { distance, userMoving in
                                    let near = ScrollFollow.isNearTail(distanceFromTail: distance)
                                    if userMoving { stickToTail = near } else if near { stickToTail = true }
                                }
                                .frame(width: 0, height: 0)
                            }
                        }
                    }
                    .id(app.archive.activeID ?? "sin-charla")
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: app.streamingText) { _, _ in follow(proxy) }
                    .onChange(of: messages.count) { _, _ in follow(proxy) }
                    .onChange(of: app.archive.activeID) { _, _ in
                        choosing = false
                        picked = BubbleSelection()
                        stickToTail = true
                        guard !messages.isEmpty else { return }
                        DispatchQueue.main.async { proxy.scrollTo("fin", anchor: .bottom) }
                    }
                    .onAppear {
                        stickToTail = true
                        guard !messages.isEmpty else { return }
                        proxy.scrollTo("fin", anchor: .bottom)
                    }
                    if !stickToTail && !messages.isEmpty {
                        Button {
                            stickToTail = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("fin", anchor: .bottom) }
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(VK.text)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(VK.card.opacity(0.94)))
                                .overlay(Circle().stroke(VK.line, lineWidth: 1))
                                .shadow(color: VK.shadow, radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, VK.Space.m)
                        .padding(.bottom, VK.Space.s)
                        .accessibilityLabel("Ir a la última línea")
                        .transition(.opacity)
                    }
                }
            }
            if choosing { selectionBar } else {
                composer
                    .padding(.horizontal, VK.Space.s)
                    .padding(.bottom, VK.Space.s)
            }
        }
        .background(VKBackdrop(tint: VK.venus))
        .toolbar(.hidden, for: .navigationBar)
        // Dos letras: un toque de más no alcanza para despertar al modelo.
        .onChange(of: draft.count >= 2) { _, writing in if writing { app.prepareWhileTyping() } }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        loaded.append(image)
                    }
                }
                if loaded.isEmpty { app.notice = "No pude leer esas imágenes." }
                else { pendingImages.append(contentsOf: loaded) }
                photoItems = []
                showPlus = false
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.pdf, .plainText, .image, .commaSeparatedText, UTType(filenameExtension: "md") ?? .plainText], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                attach(urls)
            case .failure(let error): app.notice = "No se pudo abrir Archivos: \(error.localizedDescription)"
            }
        }
        .sheet(item: $cover) { item in
            switch item {
            case .threads:
                ThreadsSheet().environmentObject(app)
            case .remote(let id):
                RemoteSheet(messageID: id).environmentObject(app)
            case .partial(let line):
                NavigationStack {
                    PartialTextView(text: line.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(VK.bg.ignoresSafeArea())
                        .navigationTitle("Seleccionar texto")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { cover = nil } } }
                }
            }
        }
        .fullScreenCover(isPresented: $showConversation) {
            ConversationScreen().environmentObject(app)
        }
        .fullScreenCover(isPresented: Binding(get: { openPhoto != nil }, set: { if !$0 { openPhoto = nil } })) {
            if let name = openPhoto, let url = app.attachmentURL(name) {
                ChatPhotoViewer(url: url) { openPhoto = nil }
            }
        }
        .onAppear {
            app.chatAppeared()
            take(inbox.order)
        }
        .onChange(of: inbox.order) { _, order in take(order) }
        .onChange(of: app.busy) { _, busy in if !busy { take(inbox.order) } }
        .onChange(of: app.chatReady) { _, ready in if ready { take(inbox.order) } }
        .onDisappear {
            app.chatDisappeared()
            showConversation = false
        }
        .alert("Dictado", isPresented: Binding(get: { dictation.message != nil }, set: { if !$0 { dictation.message = nil } })) {
            Button("Entendido", role: .cancel) { dictation.message = nil }
        } message: { Text(dictation.message ?? "") }
    }

    /// Un pedido de afuera espera a que VESPER esté libre. Sin modelo, la pregunta queda en el campo.
    private func take(_ order: IntentInbox.Order?) {
        guard let order, !app.busy, app.chatReady else { return }
        inbox.order = nil
        switch order {
        case .talk: if app.canAnswer { showConversation = true } else { app.notice = "Primero importá un modelo en Modelos." }
        case .ask(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            if !app.canAnswer { draft = text }
            app.send(text)
        }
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
                    Text((app.activeProject.map { $0.name + " · " } ?? "") + (app.activeThread?.title ?? ChatThread.untitled))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VK.venusText)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 2)
                smallButton("clock.arrow.circlepath", "Charlas") { cover = .threads }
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
                Button { if away { open(.providers) } else { openModels() } } label: {
                    HStack(spacing: 8) {
                        Circle().fill(badge.color).frame(width: 8, height: 8)
                        Text(modelLine)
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
                .accessibilityLabel("Modelo: \(modelLine). Abrir \(away ? "Proveedores" : "Modelos")")
                modeMenu
                Spacer(minLength: 0)
                if heads == nil { VKBadge(state: badge) }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            if app.hybrid.online, app.hybrid.mode != .local {
                Button { open(.costs) } label: {
                    Text(spendLine).font(.caption2.monospacedDigit()).foregroundStyle(app.spendAlerts.isEmpty ? VK.muted : VK.warn).lineLimit(1).minimumScaleFactor(0.8)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre Gastos")
            }
            }
            // Antes de mandar, aunque la fila esté plegada: si el elegido no puede, se dice quién va a contestar.
            if let heads {
                Button {
                    if app.manualProblem?.provider != nil { app.askedProvider = app.manualProblem?.provider; open(.providers) }
                    else { open(app.manualProblem?.money == true ? .costs : .providers) }
                } label: {
                    Label(heads, systemImage: app.canFallHome ? "iphone" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aviso-manual")
                .accessibilityHint("Abre donde se arregla")
            }
        }
        .padding(VK.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vkSurface(accent: VK.venus, radius: VK.Radius.card)
        .padding(.horizontal, VK.Space.s)
        .padding(.top, VK.Space.xs)
        .padding(.bottom, VK.Space.s)
    }

    /// Contesta uno de afuera elegido a mano.
    private var away: Bool { app.hybrid.online && app.hybrid.mode == .manual }

    /// Lo que frena al elegido en Manual, dicho antes de mandar.
    private var heads: String? {
        guard away, !app.busy else { return nil }
        let offline = !app.reach.connected && app.pickedModel?.provider.isLocal != true
        guard let why = app.manualProblem?.text ?? (offline ? "No hay conexión." : nil) else { return nil }
        return (app.canFallHome ? "Va a contestar el iPhone. " : "No hay quién conteste. ") + why
    }

    private var modelLine: String {
        if away { return app.pickedModel?.model.name ?? "Elegí un modelo de afuera" }
        return app.activeModel?.name ?? "Elegí un modelo"
    }

    private var badge: VKState {
        if app.outside { return .thinking }
        if away { return app.busy ? .loading : app.reach.connected ? .ready : .off }
        return app.busy && app.engineState == .ready ? .thinking : app.engineState.badge
    }

    private var spendLine: String {
        var parts = [app.reach.connected ? "Con conexión" : "Sin conexión"]
        parts.append("hoy \(app.spentToday.text)" + (app.hybrid.budget.daily.map { " de \($0.text)" } ?? ""))
        parts.append("mes \(app.spentMonth.text)" + (app.hybrid.budget.monthly.map { " de \($0.text)" } ?? ""))
        return parts.joined(separator: " · ")
    }

    /// Quién contesta. Con los de afuera apagados, es un cartel que lleva a prenderlos.
    private var modeMenu: some View {
        Menu {
            if app.hybrid.online {
                ForEach(BrainMode.offered) { mode in
                    Button { app.setMode(mode) } label: {
                        Label(mode.title + (mode == app.hybrid.mode ? " (elegido)" : ""), systemImage: mode.symbol)
                    }
                }
                Divider()
            }
            Button { open(.providers) } label: { Label("Proveedores", systemImage: Feature.providers.symbol) }
            Button { open(.costs) } label: { Label("Gastos", systemImage: Feature.costs.symbol) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: (app.hybrid.online ? app.hybrid.mode : .local).symbol)
                Text((app.hybrid.online ? app.hybrid.mode : .local).title)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(VK.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .disabled(app.busy)
        .accessibilityLabel("Quién contesta: \((app.hybrid.online ? app.hybrid.mode : .local).title)")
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
            if !app.canAnswer {
                Text("Todavía no hay un modelo. Importá un GGUF desde Archivos (por ejemplo Gemma 4 E4B) y volvé.")
                    .font(.subheadline).foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { openModels() } label: { Label("Ir a Modelos", systemImage: "cpu") }
                    .buttonStyle(VKButtonStyle(primary: true))
            } else {
                Text(app.hybrid.online && app.hybrid.mode != .local
                     ? "La memoria, la voz y las herramientas corren en este iPhone. Las respuestas pueden venir de un modelo de afuera: debajo de cada una se ve quién contestó, qué se mandó y cuánto costó."
                     : "La charla, la memoria y la voz corren en este iPhone. Usan internet solo la búsqueda y las imágenes de FLUX, cuando las pedís. Lo que tengas anotado o hayas charlado antes aparece si viene al caso, y se ve de dónde salió.")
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

    private func selectable(_ m: ChatMessage) -> some View {
        let on = picked.contains(m.id)
        return HStack(alignment: .top, spacing: 6) {
            if choosing {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? VK.venusText : VK.muted)
                    .padding(.top, 8)
                    .frame(width: 34)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named("chatList"))
                            .onChanged { drag in
                                guard let hit = rows.frames.first(where: { $0.value.minY <= drag.location.y && drag.location.y <= $0.value.maxY })?.key else { return }
                                guard !picked.contains(hit) else { return }
                                picked.insert(hit)
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                    )
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            row(m)
        }
        .background(
            // Medir cada fila todo el tiempo redibujaba la charla entera en cada cuadro, y al reabrirla podía no terminar nunca.
            Group { if choosing { GeometryReader { g in
                Color.clear.preference(key: RowFrameKey.self, value: [m.id: g.frame(in: .named("chatList"))])
            } } }
        )
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? VK.venus.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { if choosing { picked.toggle(m.id) } }, including: choosing ? .all : .subviews)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45, maximumDistance: 8).onEnded { _ in
                guard !choosing else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                speech.stop()
                VKKeyboard.hide()
                focused = false
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    choosing = true
                    picked = BubbleSelection()
                    picked.insert(m.id)
                }
            },
            including: choosing ? .subviews : .all
        )
        .accessibilityAction(named: "Elegir varias") {
            choosing = true
            picked.toggle(m.id)
        }
    }

    @ViewBuilder private func row(_ m: ChatMessage) -> some View {
        switch m.role {
        case .user: userBubble(m)
        case .notice: noticeRow(m)
        case .assistant:
            if m.id == app.streamingID {
                if app.streamingText.isEmpty {
                    if app.liveInThought { ThinkingHold(tokens: app.liveThinkingTokens, started: app.liveStarted) }
                    else { TypingBubble(label: liveLabel) }
                } else { assistantBubble(m, text: app.streamingText, streaming: true) }
            } else {
                VStack(alignment: .leading, spacing: VK.Space.s) {
                    if let photos = m.photos, !photos.isEmpty { photoStrip(photos) }
                    if !m.text.isEmpty { assistantBubble(m, text: m.text, streaming: false) }
                    if let proposal = m.proposal, !choosing { proposalRow(m, proposal) }
                    if let cut = m.interruption { interruptionRow(m, cut) }
                }
            }
        }
    }

    private func photoStrip(_ photos: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(photos.enumerated()), id: \.offset) { _, name in
                    if let url = app.attachmentURL(name), let image = RowCache.thumbnail(url) {
                        Button {
                            guard !choosing else { return }
                            openPhoto = name
                        } label: {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 180, height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(!choosing)
                        .accessibilityLabel("Abrir la imagen")
                    }
                }
            }
        }
    }

    private func userBubble(_ m: ChatMessage) -> some View {
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) {
                VStack(alignment: .trailing, spacing: 8) {
                    Text(app.interface.chatName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VK.sendText)
                    if let photos = m.photos, !photos.isEmpty { photoStrip(photos) }
                    if let files = m.files, !files.isEmpty {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                Text(fileLine(file)).font(.caption2).foregroundStyle(VK.muted).lineLimit(2)
                            }
                        }
                    } else if let attachment = m.attachment, attachment.kind == "file" {
                        Label(attachment.name, systemImage: "doc.fill").font(.footnote).lineLimit(1)
                    }
                    if !m.text.isEmpty {
                        Text(m.text)
                            .foregroundStyle(VK.text)
                            .chatTextSelection(enabled: !choosing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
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
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    VenusMark(size: 16, working: streaming)
                    Text("VESPER")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VK.venusText)
                }
                MarkdownView(text: text, streaming: streaming)
                    .foregroundStyle(VK.text)
                    .chatTextSelection(enabled: !choosing)
                    .fixedSize(horizontal: false, vertical: true)
                if let sources = m.sources, !sources.isEmpty, !choosing {
                    sourceDrawer(m.id, sources)
                }
                if let recalled = m.recalled, !recalled.isEmpty, !choosing, !streaming { memoryDrawer(m.id, recalled) }
                if !streaming && !choosing {
                    HStack(spacing: VK.Space.m) {
                        if let stats = m.stats {
                            Text(stats.line).font(.caption2.monospacedDigit()).foregroundStyle(VK.muted).lineLimit(2)
                        }
                        Text(hour(m.at)).font(.caption2).foregroundStyle(VK.muted)
                        Spacer(minLength: 0)
                        if RowCache.speakable(m.text) {
                            let reading = speech.playingID == m.id
                            Button { app.toggleReadAloud(m) } label: {
                                Image(systemName: reading ? "stop.circle.fill" : "speaker.wave.2")
                                    .foregroundStyle(reading ? VK.venusText : VK.muted)
                                    .frame(minWidth: 28, minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(reading ? "Detener la lectura" : "Leer en voz alta")
                        }
                        if app.remote.ready, app.hasRemoteQuestion(for: m.id) {
                            Button { cover = .remote(m.id) } label: {
                                Image(systemName: "server.rack").foregroundStyle(VK.muted).frame(minWidth: 28, minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            .disabled(app.busy)
                            .accessibilityLabel("Preguntarle a otro modelo")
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
                    if let route = m.route { routeDrawer(m.id, route) }
                }
            }
            .padding(VK.Space.m)
            .frame(maxWidth: 520, alignment: .leading)
            .vkSurface(accent: VK.venus, radius: 22)
            Spacer(minLength: 28)
        }
    }

    /// Quién contestó, cuánto costó y, al tocar, qué viajó y por qué.
    private func routeDrawer(_ id: String, _ route: RouteStamp) -> some View {
        let open = openRoutes.contains(id)
        return VStack(alignment: .leading, spacing: 4) {
            Button { if open { openRoutes.remove(id) } else { openRoutes.insert(id) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: route.outside ? "network" : "iphone")
                    Text(route.line).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                }
                .font(.caption2)
                .foregroundStyle(VK.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(route.line). \(open ? "Cerrar el detalle" : "Ver qué se mandó")")
            if open { Text(route.detail).font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func sourceDrawer(_ id: String, _ sources: [SearchSource]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if openSources.contains(id) { openSources.remove(id) } else { openSources.insert(id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                    Text("Busqué en internet")
                    Image(systemName: openSources.contains(id) ? "chevron.up" : "chevron.down")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(VK.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(openSources.contains(id) ? "Cerrar las fuentes" : "Busqué en internet")
            if openSources.contains(id) {
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((source.number.map { "[\($0)] " } ?? "") + source.title).font(.caption).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                        if let read = source.read {
                            Text(read ? "Leí la página" : "Solo vi el recorte del buscador").font(.caption2).foregroundStyle(VK.muted)
                        }
                        if let warning = source.warning {
                            Text(warning).font(.caption2).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
                        }
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                Text(source.url).font(.caption2).foregroundStyle(VK.venusText).lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
    }

    /// De dónde salió lo que recordó: fichas y charlas anteriores que entraron en esta respuesta.
    private static func consulted(_ items: [RecalledItem]) -> String {
        let cards = items.filter { $0.kind != "proyecto" }.count, project = cards < items.count
        return project ? "Consulté el proyecto" + (cards == 0 ? "" : cards == 1 ? " y 1 recuerdo" : " y \(cards) recuerdos") : cards == 1 ? "Consulté 1 recuerdo" : "Consulté \(cards) recuerdos"
    }
    private func memoryDrawer(_ id: String, _ items: [RecalledItem]) -> some View {
        let open = openMemories.contains(id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { if open { openMemories.remove(id) } else { openMemories.insert(id) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "books.vertical")
                    Text(Self.consulted(items))
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(VK.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Cerrar los recuerdos" : "Ver los recuerdos que consulté")
            if open {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.caption.weight(.semibold)).foregroundStyle(VK.text)
                        Text(item.text).font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// Algo que la app propone. No pasa nada hasta que la persona dice que sí.
    @ViewBuilder private func proposalRow(_ m: ChatMessage, _ proposal: ActionProposal) -> some View {
        switch proposal.state {
        case .pending:
            VStack(alignment: .leading, spacing: VK.Space.s) {
                // Si el mensaje ya es la pregunta, no se repite.
                if !proposal.isQuestion(in: m) {
                    Text(proposal.question).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: VK.Space.s) {
                    Button(proposal.kind == .memory ? "Anotalo" : "Sí") { app.accept(m.id) }
                        .buttonStyle(VKButtonStyle(primary: true))
                    Button("No") { app.reject(m.id) }
                        .buttonStyle(VKButtonStyle())
                    if proposal.usesInternet {
                        Label("Usa internet", systemImage: "globe").font(.caption2).foregroundStyle(VK.muted)
                    }
                    Spacer(minLength: 0)
                }
                .disabled(app.busy)
            }
            .padding(VK.Space.m)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VK.venus.opacity(0.08)))
        case .accepted:
            if proposal.kind == .memory, !proposal.isQuestion(in: m) {
                Label("Anotado en \(proposal.group ?? "Memoria")", systemImage: "checkmark").font(.caption2).foregroundStyle(VK.muted)
            }
        case .rejected: EmptyView()
        }
    }

    /// Estado real mientras no hay texto visible: cifras del motor, sin barras de progreso inventadas.
    private func liveLabel(_ now: Date) -> String {
        if app.engineState == .loading { return "Cargando el modelo…" }
        if let note = app.liveNote { return note }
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

    private func hour(_ date: Date) -> String { RowCache.hour(date) }

    // MARK: Compositor

    private var canSend: Bool {
        let typed = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let attached = !pendingImages.isEmpty || !pendingFiles.isEmpty
        return (typed || attached) && app.canAnswer && app.chatReady && readingFile == nil
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: VK.Space.xs) {
            if !pendingFiles.isEmpty { formatBar }
            if !pendingImages.isEmpty || !pendingFiles.isEmpty { pendingChip }
            if let readingFile {
                HStack(spacing: VK.Space.s) {
                    ProgressView()
                    Text(readingFile).font(.caption).foregroundStyle(VK.muted).lineLimit(1)
                }
                .padding(.horizontal, VK.Space.s)
            }
            HStack(alignment: .bottom, spacing: VK.Space.xs) {
            plusButton
            TextField(!app.canAnswer ? "Primero importá un modelo" : "Escribile a VESPER…", text: $draft, axis: .vertical)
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

    /// Enviar cuando hay texto; conversar si el campo está vacío; detener mientras responde.
    private var primaryButton: some View {
        let stop = app.busy
        let talk = !stop && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingImages.isEmpty && pendingFiles.isEmpty
        let enabled = stop || talk || canSend
        return Button {
            if stop { app.stop() }
            else if talk {
                dictation.cancel()
                speech.stop()
                focused = false
                showConversation = true
            } else if canSend {
                dictation.cancel()
                stickToTail = true
                let images = pendingImages
                let files = pendingFiles
                let shape = summaryShape
                let words = summaryMaxWords
                app.send(draft, images: images, files: files, summaryShape: shape, summaryWords: words) {
                    draft = ""
                    clearPending()
                }
            }
        } label: {
            Image(systemName: stop ? "stop.fill" : (talk ? "waveform" : "arrow.up"))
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
        .accessibilityLabel(stop ? "Detener la respuesta" : (talk ? "Conversar" : "Enviar"))
    }

    /// «+»: Pensar+ al lado del interruptor, y adjuntar una imagen o un archivo. Sin texto de ayuda.
    private var plusButton: some View {
        let status = app.thinkingAvailability()
        let thinkingLit = app.settings.thinking && status.supported != false
        return Button { showPlus = true } label: {
            Image(systemName: "plus")
                .font(.headline.weight(.semibold))
                .foregroundStyle(thinkingLit ? VK.venusText : VK.text)
                .frame(width: 42, height: 42)
                .background(Circle().fill(thinkingLit ? VK.venus.opacity(0.18) : VK.mine.opacity(0.8)))
                .overlay(Circle().stroke(thinkingLit ? VK.venus.opacity(0.7) : VK.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Más")
        .accessibilityHint("Abrir Pensar+")
        .popover(isPresented: $showPlus, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            plusPanel
                .presentationCompactAdaptation(.popover)
        }
    }

    private var plusPanel: some View {
        let status = app.thinkingAvailability()
        return VStack(alignment: .leading, spacing: VK.Space.s) {
            Toggle("Pensar+", isOn: $app.settings.thinking)
                .font(.subheadline.weight(.semibold))
                .tint(VK.venus)
                .disabled(!ThinkingSwitch.isEnabled(busy: app.busy, supported: status.supported))
            PhotosPicker(selection: $photoItems, matching: .images) {
                Label("Imágenes", systemImage: "photo")
            }
            .buttonStyle(VKButtonStyle())
            Button {
                showPlus = false
                pickingFile = true
            } label: { Label("Archivos", systemImage: "doc") }
                .buttonStyle(VKButtonStyle())
        }
        .padding(VK.Space.m)
        .frame(width: 230, alignment: .leading)
        .background(VK.card)
    }

    private var pendingChip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: VK.Space.s) {
                ForEach(Array(pendingImages.indices), id: \.self) { index in
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 2) {
                            Image(uiImage: pendingImages[index]).resizable().scaledToFill().frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("Foto \(index + 1)").font(.caption2).foregroundStyle(VK.muted)
                        }
                        Button { pendingImages.remove(at: index) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(VK.text)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Quitar Foto \(index + 1)")
                    }
                }
                ForEach(Array(pendingFiles.enumerated()), id: \.offset) { index, file in
                    HStack(spacing: 6) {
                        Image(systemName: "doc.fill").foregroundStyle(VK.venusText)
                        Text(file.name).font(.footnote).foregroundStyle(VK.text).lineLimit(1)
                        Button { pendingFiles.remove(at: index) } label: {
                            Image(systemName: "xmark").foregroundStyle(VK.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Quitar \(file.name)")
                    }
                }
            }
            .padding(.horizontal, VK.Space.s)
            .padding(.top, VK.Space.xs)
        }
    }

    private var formatBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: VK.Space.xs) {
                ForEach(SummaryShape.allCases, id: \.rawValue) { shape in
                    Button(shape.label) { summaryShape = shape.rawValue }
                        .buttonStyle(VKButtonStyle(primary: summaryShape == shape.rawValue))
                }
            }
            HStack {
                Text("Palabras").font(.caption).foregroundStyle(VK.muted)
                TextField("0 = libre", text: Binding(
                    get: { summaryMaxWords == 0 ? "" : String(summaryMaxWords) },
                    set: { summaryMaxWords = Int($0.filter(\.isNumber)) ?? 0 }
                ))
                .keyboardType(.numberPad)
                .foregroundStyle(VK.text)
            }
        }
        .padding(.horizontal, VK.Space.s)
    }

    private func clearPending() {
        pendingImages = []
        pendingFiles = []
    }

    private func fileLine(_ file: ChatFile) -> String {
        var parts = [file.name]
        if let pages = file.pages, pages > 0 { parts.append("\(pages) páginas") }
        if file.keptChars < file.totalChars {
            parts.append("\(file.keptChars) de \(file.totalChars) caracteres")
        } else {
            parts.append("\(file.totalChars) caracteres")
        }
        return parts.joined(separator: " · ")
    }

    /// Lee los archivos fuera de la pantalla, de a uno. Un PDF escaneado o una foto de un texto pasa por el lector del iPhone.
    private func attach(_ urls: [URL]) {
        guard readingFile == nil, !urls.isEmpty else { return }
        readingFile = "Leyendo…"
        Task {
            var notes: [String] = []
            let keep = app.keepsOriginals ? app.attachmentsDir : nil
            for url in urls {
                let name = url.lastPathComponent
                readingFile = "Leyendo \(name)…"
                do {
                    let reading = try await Task.detached(priority: .userInitiated) {
                        try await DocumentReader.read(url, keep: keep) { page, total in
                            Task { @MainActor in readingFile = "Reconociendo el texto de \(name): página \(page) de \(total)" }
                        }
                    }.value
                    pendingFiles.append(reading.file)
                    if let note = reading.note { notes.append(note) }
                } catch { notes.append((error as? VesperError)?.message ?? "No pude leer \(name).") }
            }
            readingFile = nil
            if !notes.isEmpty { app.notice = notes.joined(separator: " ") }
        }
    }

    private var selectionBar: some View {
        let lines = copyLines
        let chosen = picked.ordered(lines)
        let payload = ChatCopy.text(chosen)
        let ids = messages.map(\.id)
        let one = picked.count == 1 ? chosen.first : nil
        let canMark = one.map { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        return VStack(spacing: VK.Space.s) {
            Text(picked.isEmpty ? "Tocá las burbujas o arrastrá sobre los círculos para elegir varias" : (picked.count == 1 ? "1 elegida" : "\(picked.count) elegidas"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(VK.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: VK.Space.s) {
                    Button {
                        UIPasteboard.general.string = payload
                        copiedSelection = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedSelection = false }
                    } label: {
                        Label(copiedSelection ? "Copiado" : "Copiar", systemImage: copiedSelection ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(VKButtonStyle(primary: true))
                    .disabled(payload.isEmpty)
                    if payload.isEmpty {
                        Button {} label: { Label("Compartir", systemImage: "square.and.arrow.up") }
                            .buttonStyle(VKButtonStyle())
                            .disabled(true)
                    } else {
                        ShareLink(item: payload) { Label("Compartir", systemImage: "square.and.arrow.up") }
                            .buttonStyle(VKButtonStyle())
                    }
                    Button {
                        if let one { cover = .partial(TextPick(id: one.id, text: one.text)) }
                    } label: {
                        Label("Texto", systemImage: "text.cursor")
                    }
                    .buttonStyle(VKButtonStyle())
                    .disabled(!canMark)
                    .accessibilityLabel("Seleccionar parte del texto")
                    .accessibilityHint(canMark ? "Abre esa burbuja para marcar un tramo y copiarlo" : "Elegí una sola burbuja")
                    Button(picked.coversAll(ids) ? "Ninguna" : "Todas") {
                        picked.toggleAll(ids)
                    }
                    .buttonStyle(VKButtonStyle())
                    Button("Listo") {
                        withAnimation { choosing = false; picked = BubbleSelection(); copiedSelection = false }
                    }
                    .buttonStyle(VKButtonStyle())
                }
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, VK.Space.s)
        .padding(.vertical, VK.Space.s)
    }

    private var copyLines: [ChatCopyLine] {
        messages.map { m in
            let author: ChatCopyAuthor = switch m.role {
            case .user: .user
            case .assistant: .assistant
            case .notice: .notice
            }
            let typed = m.id == app.streamingID ? app.streamingText : m.text
            let text = m.role == .user
                ? AttachmentCompose.copyLine(text: typed, photoCount: m.photos?.count ?? 0, fileNames: (m.files ?? []).map(\.name))
                : typed
            return ChatCopyLine(id: m.id, author: author, text: text)
        }
    }

    /// Baja al final solo si el usuario ya estaba ahí y no está eligiendo burbujas.
    private func follow(_ proxy: ScrollViewProxy) {
        guard ScrollFollow.shouldFollowTail(wasNearTail: stickToTail, choosingMessages: choosing) else { return }
        proxy.scrollTo("fin", anchor: .bottom)
    }
}

enum ChatLinks {
    @MainActor static func view(_ text: String) -> Text { RowCache.links(text).map { Text($0) } ?? Text(text) }
}

/// Imagen del chat, a pantalla completa, con guardar en Fotos.
struct ChatPhotoViewer: View {
    var url: URL
    var close: () -> Void
    @State private var phase = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit().padding(.horizontal, 8)
            }
            VStack {
                HStack {
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(VKButtonStyle())
                        .accessibilityLabel("Cerrar")
                    Spacer()
                }
                Spacer()
                Button(action: save) {
                    Label(phase.isEmpty ? "Guardar en Fotos" : phase, systemImage: phase == "Guardada" ? "checkmark.circle.fill" : "square.and.arrow.down")
                }
                .buttonStyle(VKButtonStyle(primary: phase == "Guardada" || phase == "Guardando…"))
                .disabled(phase == "Guardando…")
            }
            .padding(VK.Space.m)
        }
    }

    private func save() {
        guard phase != "Guardando…", let data = try? Data(contentsOf: url) else { return }
        phase = "Guardando…"
        ImageStudioStore.writeToPhotos(data) { message in
            phase = message ?? "Guardada"
        }
    }
}

/// Mientras piensa no hay texto visible: una tarjeta, no una pastilla perdida en el negro.
struct ThinkingHold: View {
    var tokens: Int
    var started: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let secs = started.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? 0
            VStack(alignment: .leading, spacing: VK.Space.m) {
                HStack(spacing: VK.Space.s) {
                    VenusMark(size: 36, working: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pensando").font(.title3.weight(.bold)).foregroundStyle(VK.text)
                        Text("\(tokens) tok · \(secs) s")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(VK.venusText)
                    }
                }
                Text("La respuesta se escribe acá cuando termina el pensamiento. Podés detenerla.")
                    .font(.subheadline)
                    .foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(VK.Space.l)
            .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
            .vkSurface(accent: VK.venus, radius: 22)
        }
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
                                Text("\(t.messageCount) mensajes · \(t.updatedAt.formatted(date: .abbreviated, time: .shortened))")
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

/// Una sola hoja a la vez. Dos `.sheet` en la misma vista: en el iPhone una no llega a abrirse.
private enum ChatCover: Identifiable {
    case threads
    case partial(TextPick)
    case remote(String)
    var id: String {
        switch self {
        case .threads: return "threads"
        case .partial(let line): return "partial-\(line.id)"
        case .remote(let id): return "remote-\(id)"
        }
    }
}

/// Una burbuja abierta para copiar solo un tramo, con el selector de texto del sistema.
private struct TextPick: Identifiable {
    let id: String
    let text: String
}

/// `Text.textSelection` dentro de una hoja no marca el tramo. `UITextView` sí: se mantiene apretado y se arrastra.
private struct PartialTextView: UIViewRepresentable {
    var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        view.textContainer.lineFragmentPadding = 0
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.alwaysBounceVertical = true
        view.dataDetectorTypes = []
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        view.textColor = UIColor(vkHex: VK.tokens.hex("text"))
        view.tintColor = UIColor(vkHex: VK.tokens.hex("venus"))
    }
}

private extension UIColor {
    convenience init(vkHex: UInt32) {
        self.init(red: CGFloat((vkHex >> 16) & 0xFF) / 255, green: CGFloat((vkHex >> 8) & 0xFF) / 255, blue: CGFloat(vkHex & 0xFF) / 255, alpha: 1)
    }
}

private final class RowFrames: @unchecked Sendable { var frames: [String: CGRect] = [:] }

private struct RowFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Lee el scroll real (iOS 17) para saber si el dedo dejó el final. No usa el crecimiento del texto como si fuera un gesto.
private struct TailScrollProbe: UIViewRepresentable {
    var onUpdate: (Double, Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.onUpdate = onUpdate
        uiView.arm()
    }

    final class Probe: UIView {
        var onUpdate: ((Double, Bool) -> Void)?
        private var obs: NSKeyValueObservation?
        private var tries = 0
        /// El dedo estuvo abajo: la inercia que sigue también es del usuario, no de un `scrollTo` de la app.
        private var finger = false

        deinit { obs?.invalidate() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            arm()
        }

        func arm() {
            guard obs == nil, tries < 12 else { return }
            guard let scroll = nearestScroll() else {
                tries += 1
                DispatchQueue.main.async { [weak self] in self?.arm() }
                return
            }
            obs = scroll.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
                guard let self else { return }
                if scroll.isTracking { self.finger = true }
                let userMoving = scroll.isTracking || (self.finger && (scroll.isDragging || scroll.isDecelerating))
                if !scroll.isTracking && !scroll.isDecelerating { self.finger = false }
                let maxOffsetY = max(CGFloat(0), scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                let distance = Double(maxOffsetY - scroll.contentOffset.y)
                let moving = userMoving
                DispatchQueue.main.async { [weak self] in self?.onUpdate?(distance, moving) }
            }
        }

        private func nearestScroll() -> UIScrollView? {
            var view: UIView? = superview
            while let current = view {
                if let scroll = current as? UIScrollView { return scroll }
                view = current.superview
            }
            return nil
        }
    }
}

/// `.textSelection` no acepta un ternario: `.enabled` y `.disabled` son tipos distintos y Xcode no compila.
private extension View {
    @ViewBuilder func chatTextSelection(enabled: Bool) -> some View {
        if enabled { self.textSelection(.enabled) } else { self }
    }
}
