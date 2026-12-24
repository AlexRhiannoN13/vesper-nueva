import Foundation
import SwiftUI

/// Estado de la app y coordinación con el motor. La app ejecuta; el modelo solo conversa.
@MainActor
final class AppModel: ObservableObject {
    enum EngineState: Equatable {
        case off
        case loading
        case ready
        case failed(String)

        var badge: VKState {
            switch self {
            case .off: return .off
            case .loading: return .loading
            case .ready: return .ready
            case .failed: return .failed
            }
        }
    }

    @Published private(set) var archive: ChatArchive
    @Published private(set) var registry: ModelRegistry
    @Published var settings: EngineSettings {
        didSet {
            // Asignar dentro de didSet no lo vuelve a llamar: se acota y se guarda acá mismo.
            let clean = settings.clamped()
            if clean != settings { settings = clean }
            clean.save(.standard)
            if clean.loadKey != oldValue.loadKey && !busy {
                Task { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
            }
        }
    }
    @Published var layout: HomeLayout {
        didSet { layout.save(.standard); VK.glow = layout.glow }
    }
    /// Piel (solo visual). Se aplica en vivo: `VK.apply` cambia los colores y la raíz se redibuja.
    @Published var appearance: AppearanceSettings {
        didSet {
            let clean = appearance.clamped()
            if clean != appearance { appearance = clean }
            clean.save(.standard)
            skinKey = VK.apply(clean)
        }
    }
    @Published private(set) var skinKey = ""
    /// Voz: lectura en voz alta (paso 2). Ajustes guardados en este iPhone.
    @Published var voice: VoiceSettings {
        didSet {
            let clean = voice.clamped()
            if clean != voice { voice = clean }
            clean.save(.standard)
        }
    }
    /// Flechita de la cabecera del chat (fila del modelo plegada o no).
    @Published var interface: InterfacePrefs {
        didSet { interface.save(.standard) }
    }
    /// Especialistas. Apagar la agenda no borra alarmas: deja de recibir pedidos.
    @Published var board: SpecialistBoard {
        didSet { board.save(.standard) }
    }
    /// Fichas. Apagar no borra. La charla solo las ve si la pregunta pega.
    @Published var memory: MemoryLibrary {
        didSet { memory.save(to: memoryURL) }
    }
    /// Una búsqueda que Gemma está contestando. Las fuentes ya están en el mensaje.
    private var pendingSearch: (replyID: String, spoken: String)?
    @Published private(set) var busy = false
    /// Id del mensaje de VESPER que se está escribiendo y lo que ya se puede mostrar.
    @Published private(set) var streamingID: String?
    @Published private(set) var streamingText = ""
    @Published private(set) var engineState: EngineState = .off
    @Published private(set) var loadedInfo: LoadedModel?
    @Published private(set) var importing: String?
    @Published var notice: String?
    @Published private(set) var diag = DiagLog()
    @Published var measureGenerations = false
    @Published private(set) var measurements: [GenerationMetrics] = []

    let speech = SpeechReader()
    let dictation = Dictation()
    let images: ImageStudioStore
    /// El chat está en pantalla: solo entonces se lee sola una respuesta.
    private(set) var chatVisible = false
    /// La pantalla de conversación está abierta: ella lee ahí, no se duplica la lectura sola.
    var conversationOpen = false
    /// La última respuesta traía la marca de despedida. No se muestra.
    var farewellMarked = false

    private var cancel: CancelFlag?
    /// Bytes del último texto crudo mostrado: un pedazo viejo que llegue tarde no pisa a uno nuevo.
    private var streamedBytes = 0

    let root: URL
    var modelsDir: URL { root.appendingPathComponent("Models", isDirectory: true) }
    private var chatsURL: URL { root.appendingPathComponent("chats.json") }
    private var registryURL: URL { root.appendingPathComponent("models.json") }
    private var memoryURL: URL { root.appendingPathComponent("memory.json") }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VESPER-Nueva", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Los modelos pesan GB y se pueden volver a importar: fuera de la copia de seguridad de iCloud.
        var models = base.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? models.setResourceValues(values)
        root = base
        archive = ChatArchive.load(from: base.appendingPathComponent("chats.json"))
        registry = ModelRegistry.load(from: base.appendingPathComponent("models.json"))
        settings = EngineSettings.load(.standard)
        let saved = HomeLayout.load(.standard)
        layout = saved
        VK.glow = saved.glow
        let look = AppearanceSettings.load(.standard)
        appearance = look
        skinKey = VK.apply(look)
        voice = VoiceSettings.load(.standard)
        interface = InterfacePrefs.load(.standard)
        board = SpecialistBoard.load(.standard)
        memory = MemoryLibrary.load(from: base.appendingPathComponent("memory.json"))
        images = ImageStudioStore(base: base)
        // Diagnóstico de voz: solo el hecho y un código; nunca el texto leído ni lo dictado.
        dictation.onEvent = { [weak self] kind, code, ms in
            Task { @MainActor in self?.diag.record(DiagEvent(kind: kind, code: code, milliseconds: ms)) }
        }
    }

    // MARK: Modelos

    func path(of entry: ModelEntry) -> String { modelsDir.appendingPathComponent(entry.fileName).path }
    func projectorPath(of entry: ModelEntry) -> String? {
        guard let name = entry.projectorFileName else { return nil }
        let path = modelsDir.appendingPathComponent(name).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    var attachmentsDir: URL { root.appendingPathComponent("Adjuntos", isDirectory: true) }
    func attachmentURL(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains(".."), !name.contains("/") else { return nil }
        let url = attachmentsDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    func fileExists(_ entry: ModelEntry) -> Bool { FileManager.default.fileExists(atPath: path(of: entry)) }
    var activeModel: ModelEntry? { registry.activeEntry(exists: fileExists) }

    /// El mismo dato que la tarjeta «Pensar» de Configuración. `supported == nil` todavía no se comprobó.
    func thinkingAvailability() -> (text: String, supported: Bool?) {
        guard let entry = activeModel else { return ("Sin modelo activo.", nil) }
        guard let info = loadedInfo, info.path == path(of: entry) else {
            return ("Se comprueba al cargar el modelo (lee su plantilla de chat).", nil)
        }
        if info.qwen35 {
            return ("\(info.name): con Pensar apagado responde directo. Prendido, piensa y después escribe.", true)
        }
        switch info.thinking {
        case .supported: return ("\(info.name) lo admite (plantilla con <|think|>).", true)
        case .unsupported(let why): return ("\(info.name) no lo admite: \(why)", false)
        }
    }

    func setActive(_ id: String) {
        do {
            try registry.setActive(id)
            saveRegistry()
            Task { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
        } catch { notice = error.localizedDescription }
    }

    func deleteModel(_ id: String) {
        guard !busy, let entry = registry.entries.first(where: { $0.id == id }) else { return }
        Task {
            if loadedInfo?.path == path(of: entry) { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
            try? FileManager.default.removeItem(atPath: path(of: entry))
            if let projector = entry.projectorFileName {
                try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(projector))
            }
            registry.remove(id)
            saveRegistry()
        }
    }

    /// Copia un GGUF elegido en Archivos. Sin tope de tamaño: solo se comprueba el espacio libre.
    func importModel(from url: URL) {
        guard importing == nil else { return }
        importing = url.lastPathComponent
        let modelsDir = modelsDir
        Task.detached(priority: .userInitiated) {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let info: GGUFInfo
                do { info = try GGUFReader.read(url) } catch let e as GGUFError { throw e.failure }
                try ModelRegistry.validateForChat(info)
                let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                try DiskSpace.check(bytes: bytes, free: DiskSpace.available(at: modelsDir))
                let id = ModelRegistry.newID()
                let fileName = ModelRegistry.newFileName(for: url.lastPathComponent, id: id)
                let destination = modelsDir.appendingPathComponent(fileName)
                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    throw VesperError("copia_fallida", "No se pudo copiar el archivo: \(error.localizedDescription)")
                }
                let entry = ModelRegistry.entry(id: id, originalName: url.lastPathComponent, fileName: fileName, bytes: bytes, info: info)
                await MainActor.run { self.finishImport(entry, error: nil) }
            } catch {
                await MainActor.run { self.finishImport(nil, error: error) }
            }
        }
    }

    private func finishImport(_ entry: ModelEntry?, error: Error?) {
        importing = nil
        if let entry {
            do {
                try registry.add(entry)
                saveRegistry()
                diag.record(DiagEvent(kind: .modelImported, model: entry.name))
                notice = "Listo: «\(entry.name)» quedó importado (\(ByteFormat.short(entry.bytes)))."
            } catch { notice = error.localizedDescription }
        } else if let error {
            diag.record(DiagEvent(kind: .importFailed, code: (error as? VesperError)?.code ?? "error"))
            notice = error.localizedDescription
        }
    }

    /// Copia un mmproj y lo deja fijo en el modelo elegido. Sin ese archivo, la foto no se manda.
    func importProjector(from url: URL, modelID: String) {
        guard importing == nil, registry.entries.contains(where: { $0.id == modelID }) else { return }
        importing = url.lastPathComponent
        let modelsDir = modelsDir
        Task.detached(priority: .userInitiated) {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let info: GGUFInfo
                do { info = try GGUFReader.read(url) } catch let e as GGUFError { throw e.failure }
                guard info.isProjector else { throw VesperError("no_es_proyector", "Ese archivo no es un proyector de visión (mmproj).") }
                let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                try DiskSpace.check(bytes: bytes, free: DiskSpace.available(at: modelsDir))
                let fileName = "mmproj-" + ModelRegistry.newFileName(for: url.lastPathComponent, id: ModelRegistry.newID())
                let destination = modelsDir.appendingPathComponent(fileName)
                do { try FileManager.default.copyItem(at: url, to: destination) } catch {
                    try? FileManager.default.removeItem(at: destination)
                    throw VesperError("copia_fallida", "No se pudo copiar el proyector: \(error.localizedDescription)")
                }
                await MainActor.run { self.finishProjector(modelID, fileName: fileName) }
            } catch {
                await MainActor.run {
                    self.importing = nil
                    self.notice = error.localizedDescription
                }
            }
        }
    }

    private func finishProjector(_ modelID: String, fileName: String) {
        importing = nil
        guard let index = registry.entries.firstIndex(where: { $0.id == modelID }) else { return }
        if let previous = registry.entries[index].projectorFileName, previous != fileName {
            try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(previous))
        }
        registry.entries[index].projectorFileName = fileName
        saveRegistry()
        Task { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
        notice = "Visión lista para «\(registry.entries[index].name)». Las fotos de este modelo ahora se ven."
    }

    private func storeJPEG(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
            try data.write(to: attachmentsDir.appendingPathComponent(name), options: .atomic)
            return name
        } catch { return nil }
    }

    private func saveRegistry() {
        do { try registry.save(to: registryURL) } catch { notice = "No se pudo guardar la lista de modelos." }
    }

    // MARK: Charlas

    var activeThread: ChatThread? { archive.active }

    func newChat() {
        guard !busy else { return }
        speech.stop()
        archive.newThread()
        saveChats()
    }

    func selectThread(_ id: String) {
        guard !busy else { return }
        speech.stop()
        archive.select(id)
        saveChats()
    }

    func deleteThread(_ id: String) {
        guard !busy else { return }
        archive.delete(id)
        saveChats()
    }

    private func saveChats() {
        do { try archive.save(to: chatsURL) } catch { notice = "No se pudieron guardar las charlas." }
    }

    func stop() { cancel?.cancel() }

    // Estado en vivo de la respuesta (todo viene del motor; nada se inventa).
    @Published private(set) var liveStarted: Date?
    @Published private(set) var liveGenerated = 0
    @Published private(set) var liveThinkingTokens = 0
    @Published private(set) var liveInThought = false
    /// Texto ya confirmado de una respuesta que se está retomando (vacío en una respuesta nueva).
    private var confirmedPrefix = ""
    private var lastPartialSave = Date.distantPast

    /// Envía el texto y, si hay, fotos o archivos. El texto no se reemplaza. Si las fotos no entran, no se manda.
    func send(_ rawText: String, images: [UIImage] = [], files: [OutgoingFile] = [], summaryShape: String? = nil, summaryWords: Int? = nil, accepted: @escaping () -> Void = {}) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let usableFiles = files.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard (!text.isEmpty || !usableFiles.isEmpty || !images.isEmpty), !busy else { return }
        guard let entry = activeModel else {
            notice = "Primero importá un modelo en Modelos."
            return
        }
        if !images.isEmpty && projectorPath(of: entry) == nil {
            notice = "Este modelo no tiene mmproj. No se pueden adjuntar fotos."
            return
        }
        var photos: [String] = []
        var bitmaps: [VisionBitmap] = []
        if !images.isEmpty {
            for image in images {
                guard let pixels = ImagePixels.rgb(from: image), let stored = storeJPEG(image) else { continue }
                photos.append(stored)
                bitmaps.append(pixels)
            }
            if bitmaps.isEmpty {
                notice = "No pude leer las fotos."
                return
            }
        }
        let shape = usableFiles.isEmpty ? nil : summaryShape
        let words = usableFiles.isEmpty ? nil : summaryWords
        if bitmaps.isEmpty && usableFiles.isEmpty, let picture = ImageAsk.extract(text) {
            speech.stop()
            dictation.cancel()
            busy = true
            accepted()
            if !board.imagesEnabled {
                Task { self.postTool(text: text, reply: SpecialistBoard.imagesOff, photos: nil, record: nil) }
                return
            }
            Task {
                let outcome = await self.images.make(prompt: picture)
                switch outcome {
                case .success(let item):
                    let name = self.stage(item)
                    let whereIt = name == nil ? "Quedó en Imágenes." : "Quedó en el chat y en Imágenes."
                    let line = "Listo. La hice con \(item.generator.label), \(item.width)×\(item.height). \(whereIt)"
                    self.postTool(text: text, reply: line, photos: name.map { [$0] }, record: { self.board.noteImages($0) })
                case .failure(let failure):
                    self.postTool(text: text, reply: "No quedó. \(failure.message).", photos: nil, record: { self.board.noteImages($0) })
                }
            }
            return
        }
        if bitmaps.isEmpty && usableFiles.isEmpty, let query = SearchAsk.extract(text) {
            speech.stop()
            dictation.cancel()
            busy = true
            accepted()
            if !board.searchEnabled {
                Task { self.postTool(text: text, reply: SpecialistBoard.searchOff, photos: nil, record: nil) }
                return
            }
            let brave = board.braveOn
            let spokenName = interface.chatName
            Task {
                let fetch = await SearchRunner.run(query: query, brave: brave)
                if let failure = fetch.failure {
                    self.postTool(text: text, reply: failure, photos: nil, record: { self.board.noteSearch($0) })
                    return
                }
                let zone = TimeZone.current
                let brief = SearchBriefBuilder.make(query: query, via: fetch.via, hits: fetch.hits, now: Date(), timeZone: zone, name: spokenName)
                guard let entry = self.activeModel else {
                    self.postTool(text: text, reply: brief.spoken, photos: nil, sources: brief.sources, record: { self.board.noteSearch($0, found: true) })
                    return
                }
                self.archive.append(ChatMessage(role: .user, text: text))
                let replyID = self.archive.append(ChatMessage(role: .assistant, text: "", modelName: entry.name, interruption: Interruption(reason: "app_cerrada", duringThought: true), sources: brief.sources))
                self.pendingSearch = (replyID, brief.spoken)
                self.saveChats()
                let clock = ClockLine.block(now: Date(), timeZone: zone)
                self.run(replyID: replyID, userID: nil, entry: entry, clock: clock, prefill: nil, confirmed: "", images: [], reserveTokens: 0, searchNote: brief.instruction, answerCap: 280)
            }
            return
        }
        if bitmaps.isEmpty && usableFiles.isEmpty, let order = MemoryAsk.extract(text) {
            speech.stop()
            dictation.cancel()
            busy = true
            accepted()
            if !memory.enabled {
                Task { self.postTool(text: text, reply: MemoryLibrary.off, photos: nil, record: nil) }
                return
            }
            let group = MemoryTitle.groupName(hint: order.group, body: order.body)
            let reply = memory.admit(group: group, title: MemoryTitle.cardTitle(order.body), body: order.body)
            Task { self.postTool(text: text, reply: reply, photos: nil, record: nil) }
            return
        }
        if bitmaps.isEmpty {
            let now = Date()
            let zone = TimeZone.current
            let reading = Agenda.parse(text, now: now, timeZone: zone)
            if case .none = reading {
                commit(text: text, entry: entry, photos: photos, bitmaps: bitmaps, files: usableFiles, summaryShape: shape, summaryWords: words, reserveTokens: 0)
                accepted()
                return
            }
            speech.stop()
            dictation.cancel()
            busy = true
            accepted()
            if !board.agendaEnabled {
                let reply = SpecialistBoard.agendaOff
                Task { self.postTool(text: text, reply: reply, photos: nil, record: nil) }
                return
            }
            Task {
                let reply = await AgendaRunner.perform(reading, timeZone: zone)
                self.postTool(text: text, reply: reply, photos: nil, record: { self.board.noteAgenda($0) })
            }
            return
        }
        speech.stop()
        dictation.cancel()
        busy = true
        let settings = self.settings
        let system = Persona.systemPrompt(customNote: settings.customNote)
        let clock = ClockLine.block(now: Date(), timeZone: .current)
        let spoken = AttachmentCompose.modelText(prompt: text, files: [], photoCount: bitmaps.count, formatLine: nil)
        Task {
            do {
                if self.loadedInfo?.path != self.path(of: entry) || self.engineState != .ready { self.engineState = .loading }
                let info = try await LlamaEngine.shared.load(path: self.path(of: entry), name: entry.name, contextSize: settings.contextSize, gpu: settings.gpu, projector: self.projectorPath(of: entry))
                self.loadedInfo = info
                self.engineState = .ready
                let earlier = self.archive.active?.promptHistory ?? []
                let count = try await LlamaEngine.shared.countImages(bitmaps, system: system, history: earlier, text: spoken, clock: clock, maxOutput: settings.maxOutputTokens, thinking: settings.thinking)
                if count.perImage.isEmpty {
                    self.notice = "No se pudieron contar los tokens de las fotos."
                    self.busy = false
                    return
                }
                if let block = AttachmentCompose.visionBlock(perImage: count.perImage, textTokens: count.textTokens, budget: count.budget) {
                    self.notice = block
                    self.busy = false
                    return
                }
                self.busy = false
                self.commit(text: text, entry: entry, photos: photos, bitmaps: bitmaps, files: usableFiles, summaryShape: shape, summaryWords: words, reserveTokens: count.imageTokens, clock: clock)
                accepted()
            } catch {
                self.notice = (error as? VesperError)?.message ?? error.localizedDescription
                self.busy = false
            }
        }
    }

    private func postTool(text: String, reply: String, photos: [String]?, sources: [SearchSource]? = nil, record: ((String) -> Void)?) {
        archive.append(ChatMessage(role: .user, text: text))
        archive.append(ChatMessage(role: .assistant, text: reply, photos: photos, sources: sources))
        record?(reply)
        saveChats()
        busy = false
    }

    private func stage(_ item: GalleryItem) -> String? {
        let source = images.url(item)
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        do {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
            let dest = attachmentsDir.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: source, to: dest)
            return item.file
        } catch { return nil }
    }

    private func commit(text: String, entry: ModelEntry, photos: [String], bitmaps: [VisionBitmap], files: [OutgoingFile], summaryShape: String?, summaryWords: Int?, reserveTokens: Int, clock: String? = nil) {
        speech.stop()
        dictation.cancel()
        let stored = files.map { ChatFile(name: $0.name, pages: $0.pages, text: $0.body, keptChars: $0.body.count, totalChars: $0.body.count) }
        let userID = archive.append(ChatMessage(role: .user, text: text, photos: photos.isEmpty ? nil : photos, files: stored.isEmpty ? nil : stored, summaryShape: summaryShape, summaryWords: summaryWords))
        let replyID = archive.append(ChatMessage(role: .assistant, text: "", modelName: entry.name,
                                                 interruption: Interruption(reason: "app_cerrada", duringThought: true)))
        saveChats()
        let stamp = clock ?? ClockLine.block(now: Date(), timeZone: .current)
        let memoryNote = MemoryLookup.note(question: text, library: memory)
        run(replyID: replyID, userID: userID, entry: entry, clock: stamp, prefill: nil, confirmed: "", images: bitmaps, reserveTokens: reserveTokens, memoryNote: memoryNote)
    }

    /// «Retomar»: rearma el contexto con la respuesta cortada como comienzo del turno del modelo y sigue desde ahí.
    /// No es el estado guardado del motor: la continuación puede salir distinta de lo que habría escrito.
    func resume(_ messageID: String) {
        guard !busy, let thread = archive.active,
              let message = thread.messages.first(where: { $0.id == messageID }),
              ResumePlan.canResume(message, in: thread) else { return }
        guard let entry = activeModel else {
            notice = "Primero importá un modelo en Modelos."
            return
        }
        speech.stop()
        dictation.cancel()
        let prefill: String?
        switch ResumePlan.plan(for: message) {
        case .continueAnswer(let prefix): prefill = prefix
        case .restart: prefill = nil
        }
        archive.update(messageID) {
            $0.interruption = Interruption(reason: "app_cerrada", duringThought: prefill == nil)
            $0.modelName = entry.name
        }
        saveChats()
        let clock = ClockLine.block(now: Date(), timeZone: .current)
        run(replyID: messageID, userID: nil, entry: entry, clock: clock, prefill: prefill, confirmed: prefill ?? "", images: [], reserveTokens: 0)
    }

    private func run(replyID: String, userID: String?, entry: ModelEntry, clock: String,
                     prefill: String?, confirmed: String, images: [VisionBitmap], reserveTokens: Int,
                     searchNote: String? = nil, answerCap: Int? = nil, memoryNote: String? = nil) {
        let flag = CancelFlag()
        cancel = flag
        busy = true
        streamingID = replyID
        confirmedPrefix = confirmed
        streamingText = confirmed
        streamedBytes = 0
        liveStarted = Date()
        liveGenerated = 0
        liveThinkingTokens = 0
        liveInThought = false
        lastPartialSave = Date()
        let s = settings
        let path = path(of: entry)
        let base = Persona.systemPrompt(customNote: s.customNote)
        var system = conversationOpen ? base + "\n" + Farewell.instruction : base
        if let searchNote { system += "\n\n" + searchNote }
        if let memoryNote { system += "\n\n" + memoryNote }
        let memoryOnly = memoryNote != nil && searchNote == nil && images.isEmpty
        let thinking = searchNote == nil && !memoryOnly && s.thinking
        let maxTokens = answerCap ?? (memoryOnly ? min(s.maxOutputTokens, 220) : s.maxOutputTokens)

        Task {
            do {
                if loadedInfo?.path != path || engineState != .ready { engineState = .loading }
                let info = try await LlamaEngine.shared.load(path: path, name: entry.name, contextSize: s.contextSize, gpu: s.gpu, projector: projectorPath(of: entry))
                loadedInfo = info
                engineState = .ready
                registry.clearFailure(entry.id)
                if let note = info.note { notice = note }
                if let userID, let message = archive.active?.messages.first(where: { $0.id == userID }), let stored = message.files, !stored.isEmpty {
                    let earlier = archive.active?.promptHistory(before: userID) ?? []
                    let outgoing = stored.map { OutgoingFile(name: $0.name, pages: $0.pages, body: $0.text) }
                    let format = message.summaryShape.flatMap(SummaryShape.init(rawValue:))?.instruction(maxWords: message.summaryWords ?? 0)
                    let fit = await LlamaEngine.shared.clipFiles(outgoing, prompt: message.text, formatLine: format, earlier: earlier,
                                                                 system: system, thinking: s.thinking, clock: clock, maxOutput: s.maxOutputTokens, reserveTokens: reserveTokens)
                    if let report = fit.report {
                        archive.update(userID) { message in
                            message.files = fit.files.enumerated().map { index, file in
                                let original = stored[index]
                                return ChatFile(name: file.name, pages: file.pages, text: file.body, keptChars: file.body.count, totalChars: original.totalChars)
                            }
                        }
                        saveChats()
                        notice = report
                    }
                }
                let history = archive.active?.promptHistory ?? []
                let params = GenerationParams(maxTokens: maxTokens, temperature: Float(s.temperature))
                let probe = measureGenerations ? GenerationProbe(memory: memoryNote != nil, search: searchNote != nil) : nil
                defer {
                    if let row = probe?.result { measurements.append(row) }
                }
                let outcome = try await LlamaEngine.shared.generate(system: system, history: history, params: params,
                                                                    thinking: thinking, clock: clock, prefill: prefill, images: images,
                                                                    reserveTokens: reserveTokens, cancel: flag, probe: probe) { progress in
                    Task { @MainActor in self.receive(progress) }
                }
                finishReply(replyID, outcome: outcome, model: entry.name, contextSize: info.contextSize)
            } catch {
                let e = error as? VesperError ?? VesperError("error", error.localizedDescription)
                let loadFailed = engineState == .loading
                let partial = streamingText
                if self.pendingSearch?.replyID == replyID {
                    if e.code == "cancelado", SearchSpeak.plain(partial).isEmpty {
                        self.archive.update(replyID) { $0.role = .notice; $0.text = "Detuviste la respuesta antes de que VESPER escribiera algo."; $0.interruption = nil }
                        self.endReply()
                        return
                    }
                    let spoken = self.pendingSearch?.spoken ?? ""
                    let cleaned = SearchSpeak.plain(partial)
                    let text = cleaned.isEmpty ? spoken : cleaned
                    self.archive.update(replyID) { $0.role = .assistant; $0.text = text; $0.interruption = nil }
                    if !text.isEmpty { self.board.noteSearch(text, found: true) }
                    self.endReply()
                    return
                }
                if e.code == "segundo_plano" {
                    // Se cortó por pasar a segundo plano: lo escrito queda confirmado y se puede retomar.
                    markInterrupted(replyID, text: partial, reason: "segundo_plano")
                } else if e.code == "cancelado" {
                    if partial.isEmpty {
                        archive.update(replyID) { $0.role = .notice; $0.text = "Detuviste la respuesta antes de que VESPER escribiera algo."; $0.interruption = nil }
                    } else {
                        archive.update(replyID) { $0.text = partial; $0.interruption = nil }
                    }
                } else {
                    if loadFailed {
                        engineState = .failed(e.message)
                        loadedInfo = nil
                        registry.reportFailure(entry.id, code: e.code)
                        saveRegistry()
                    }
                    if partial.isEmpty {
                        archive.update(replyID) { $0.role = .notice; $0.text = e.message; $0.interruption = nil }
                    } else {
                        // Lo ya escrito no se pierde; el error va aparte.
                        archive.update(replyID) { $0.text = partial; $0.interruption = nil }
                        archive.append(ChatMessage(role: .notice, text: e.message))
                    }
                }
                diag.record(DiagEvent(kind: loadFailed ? .modelLoadFailed : .replyFailed, code: e.code, model: entry.name))
                endReply()
            }
        }
    }

    /// Llega el crudo acumulado; se muestra solo lo limpio (sin pensamiento ni marcadores, tampoco a medias).
    private func receive(_ p: GenerationProgress) {
        let bytes = p.raw.utf8.count
        guard let id = streamingID, bytes > streamedBytes else { return }
        streamedBytes = bytes
        liveGenerated = p.generated
        liveThinkingTokens = p.thinkingTokens
        liveInThought = p.inThought
        let visible = confirmedPrefix.isEmpty
            ? ReplySanitizer.parse(p.raw, streaming: true).visible
            : ResumeMerge.combine(confirmed: confirmedPrefix, continuationRaw: p.raw, streaming: true)
        if !visible.isEmpty { streamingText = visible }
        // Guardado parcial: si iOS cierra la app, lo ya mostrado queda confirmado para «Retomar».
        if Date().timeIntervalSince(lastPartialSave) > 1.5 {
            lastPartialSave = Date()
            let text = streamingText
            archive.update(id) {
                $0.text = text
                $0.interruption = Interruption(reason: "app_cerrada", duringThought: text.isEmpty)
            }
            saveChats()
        }
    }

    private func markInterrupted(_ id: String, text: String, reason: String) {
        archive.update(id) {
            $0.role = .assistant
            $0.text = text
            $0.interruption = Interruption(reason: reason, duringThought: text.isEmpty)
        }
    }

    private func finishReply(_ id: String, outcome: GenerationOutcome, model: String, contextSize: Int) {
        // El texto final sale del crudo COMPLETO del motor; si quedara vacío, se conserva lo que ya se mostró.
        let parsed = ReplySanitizer.parse(outcome.raw, streaming: false)
        farewellMarked = Farewell.containsMark(outcome.raw)
        var visible = confirmedPrefix.isEmpty
            ? ReplySanitizer.finalVisible(raw: outcome.raw, lastStreamed: streamingText)
            : ResumeMerge.combine(confirmed: confirmedPrefix, continuationRaw: outcome.raw, streaming: false)
        if pendingSearch?.replyID == id {
            let cleaned = SearchSpeak.plain(visible)
            visible = cleaned.isEmpty ? (pendingSearch?.spoken ?? visible) : cleaned
        }
        let stats = ReplyStats(promptTokens: outcome.promptTokens, generatedTokens: outcome.generatedTokens,
                               tokensPerSecond: outcome.tokensPerSecond, finish: outcome.finish,
                               thinking: outcome.thinking, thinkingTokens: outcome.thinkingTokens,
                               firstVisibleMs: outcome.firstVisibleMs, totalMs: outcome.elapsedMs,
                               thinkingCapped: outcome.thinkingCapped)
        if outcome.finish == "background" {
            markInterrupted(id, text: visible, reason: "segundo_plano")
            archive.update(id) { $0.stats = stats }
        } else if !visible.isEmpty {
            archive.update(id) { $0.text = visible; $0.stats = stats; $0.interruption = nil }
            if pendingSearch?.replyID == id { board.noteSearch(visible, found: true) }
            // Leer sola: solo el texto visible ya limpio, solo con el chat en pantalla y la app activa.
            if voice.autoRead, chatVisible, appActive, !conversationOpen, outcome.finish != "cancelled" {
                if speech.speak(id: id, visibleText: visible, voiceID: voice.readVoiceID, rate: voice.rate) {
                    diag.record(DiagEvent(kind: .speechStarted, code: "lectura_automatica"))
                }
            }
        } else {
            let why: String
            switch outcome.finish {
            case "cancelled": why = "Detuviste la respuesta antes de que VESPER escribiera algo."
            default:
                if parsed.thoughtOpen || !parsed.thought.isEmpty {
                    why = outcome.thinking
                        ? "El pensamiento usó su tope y no llegó a escribir la respuesta (\(outcome.generatedTokens) tokens). Subir «Máximo de respuesta» no lo alarga."
                        : "VESPER se quedó pensando y no llegó a escribir la respuesta (\(outcome.generatedTokens) tokens). Probá subir «Máximo de respuesta» en Configuración."
                } else {
                    why = "El modelo no devolvió texto."
                }
            }
            archive.update(id) { $0.role = .notice; $0.text = why; $0.stats = stats; $0.interruption = nil }
        }
        if pendingSearch?.replyID == id, visible.isEmpty, outcome.finish != "cancelled", let spoken = pendingSearch?.spoken {
            archive.update(id) { $0.role = .assistant; $0.text = spoken; $0.interruption = nil }
            board.noteSearch(spoken, found: true)
        }
        if !visible.isEmpty, let index = archive.active?.messages.firstIndex(where: { $0.id == id }), index > 0 {
            let user = archive.active?.messages[index - 1]
            if user?.role == .user, let shape = user?.summaryShape.flatMap(SummaryShape.init(rawValue:)) {
                archive.append(ChatMessage(role: .notice, text: SummaryCheck.verdict(visible, shape: shape, maxWords: user?.summaryWords ?? 0)))
            }
        }
        // Mensajes viejos que el modelo ya no ve: aviso dentro del chat (no un cartel que se va).
        archive.noteDropped(outcome.droppedMessages, contextSize: contextSize)
        diag.record(DiagEvent(kind: .reply, code: outcome.finish, model: model, promptTokens: outcome.promptTokens,
                              generatedTokens: outcome.generatedTokens, tokensPerSecond: outcome.tokensPerSecond,
                              milliseconds: outcome.elapsedMs))
        endReply()
    }

    private func endReply() {
        busy = false
        streamingID = nil
        streamingText = ""
        confirmedPrefix = ""
        pendingSearch = nil
        liveStarted = nil
        liveInThought = false
        cancel = nil
        saveChats()
    }

    /// El último mensaje de la charla abierta se puede retomar.
    func canResume(_ message: ChatMessage) -> Bool {
        guard !busy, let t = archive.active else { return false }
        return ResumePlan.canResume(message, in: t)
    }

    // MARK: Ciclo de vida

    private(set) var appActive = true

    func scenePhaseChanged(active: Bool) {
        appActive = active
        ComputeGate.shared.set(active)
        if !active {
            // Segundo plano: se calla la voz y se corta el dictado. Lo que ya se escribió queda guardado
            // como respuesta interrumpida (si iOS cierra la app, al volver se puede retomar).
            speech.stop()
            dictation.cancel()
            conversationOpen = false
            if let id = streamingID {
                markInterrupted(id, text: streamingText, reason: "segundo_plano")
            }
            saveChats()
        }
    }

    /// El chat avisa cuándo está en pantalla. Al salir se corta la lectura y el dictado.
    func chatAppeared() { chatVisible = true }
    func chatDisappeared() {
        chatVisible = false
        conversationOpen = false
        speech.stop()
        dictation.cancel()
    }

    /// Lectura manual con el botón del altavoz de cada respuesta.
    func toggleReadAloud(_ message: ChatMessage) {
        dictation.cancel()
        let wasPlaying = speech.playingID == message.id
        if speech.toggle(id: message.id, visibleText: message.text, voiceID: voice.readVoiceID, rate: voice.rate) {
            if !wasPlaying { diag.record(DiagEvent(kind: .speechStarted, code: "lectura_manual")) }
        } else {
            diag.record(DiagEvent(kind: .speechFailed, code: "sin_voz_es"))
            notice = speech.lastError ?? "No hay nada para leer en esa respuesta."
        }
    }

    func previewVoice(_ id: String) {
        dictation.cancel()
        speech.preview(voiceID: id, rate: voice.rate)
    }
}
