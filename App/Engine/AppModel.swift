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
    @Published private(set) var busy = false
    /// Id del mensaje de VESPER que se está escribiendo y lo que ya se puede mostrar.
    @Published private(set) var streamingID: String?
    @Published private(set) var streamingText = ""
    @Published private(set) var engineState: EngineState = .off
    @Published private(set) var loadedInfo: LoadedModel?
    @Published private(set) var importing: String?
    @Published var notice: String?
    @Published private(set) var diag = DiagLog()

    private var cancel: CancelFlag?
    /// Bytes del último texto crudo mostrado: un pedazo viejo que llegue tarde no pisa a uno nuevo.
    private var streamedBytes = 0

    let root: URL
    var modelsDir: URL { root.appendingPathComponent("Models", isDirectory: true) }
    private var chatsURL: URL { root.appendingPathComponent("chats.json") }
    private var registryURL: URL { root.appendingPathComponent("models.json") }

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
    }

    // MARK: Modelos

    func path(of entry: ModelEntry) -> String { modelsDir.appendingPathComponent(entry.fileName).path }
    func fileExists(_ entry: ModelEntry) -> Bool { FileManager.default.fileExists(atPath: path(of: entry)) }
    var activeModel: ModelEntry? { registry.activeEntry(exists: fileExists) }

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

    private func saveRegistry() {
        do { try registry.save(to: registryURL) } catch { notice = "No se pudo guardar la lista de modelos." }
    }

    // MARK: Charlas

    var activeThread: ChatThread? { archive.active }

    func newChat() {
        guard !busy else { return }
        archive.newThread()
        saveChats()
    }

    func selectThread(_ id: String) {
        guard !busy else { return }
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

    /// Envía un mensaje: la app carga el modelo, arma el prompt, genera y guarda. El modelo solo escribe texto.
    func send(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        guard let entry = activeModel else {
            notice = "Primero importá un modelo en Modelos."
            return
        }
        archive.append(ChatMessage(role: .user, text: text))
        let history = archive.active?.promptHistory ?? []
        let replyID = archive.append(ChatMessage(role: .assistant, text: "", modelName: entry.name))
        saveChats()
        let flag = CancelFlag()
        cancel = flag
        busy = true
        streamingID = replyID
        streamingText = ""
        streamedBytes = 0
        let s = settings
        let path = path(of: entry)
        let system = Persona.systemPrompt(customNote: s.customNote)

        Task {
            do {
                if loadedInfo?.path != path || engineState != .ready { engineState = .loading }
                let info = try await LlamaEngine.shared.load(path: path, name: entry.name, contextSize: s.contextSize, gpu: s.gpu)
                loadedInfo = info
                engineState = .ready
                registry.clearFailure(entry.id)
                if let note = info.note { notice = note }
                let params = GenerationParams(maxTokens: s.maxOutputTokens, temperature: Float(s.temperature))
                let outcome = try await LlamaEngine.shared.generate(system: system, history: history, params: params, cancel: flag) { raw in
                    Task { @MainActor in self.receive(raw) }
                }
                finishReply(replyID, outcome: outcome, model: entry.name)
            } catch {
                let e = error as? VesperError ?? VesperError("error", error.localizedDescription)
                let loadFailed = engineState == .loading
                if e.code == "cancelado" {
                    archive.update(replyID) { $0.role = .notice; $0.text = "Detuviste la respuesta antes de que VESPER escribiera algo." }
                } else {
                    if loadFailed {
                        engineState = .failed(e.message)
                        loadedInfo = nil
                        registry.reportFailure(entry.id, code: e.code)
                        saveRegistry()
                    }
                    archive.update(replyID) { $0.role = .notice; $0.text = e.message }
                }
                diag.record(DiagEvent(kind: loadFailed ? .modelLoadFailed : .replyFailed, code: e.code, model: entry.name))
                endReply()
            }
        }
    }

    /// Llega el texto crudo acumulado; se muestra solo lo limpio (sin pensamiento ni marcadores, tampoco a medias).
    private func receive(_ raw: String) {
        let bytes = raw.utf8.count
        guard streamingID != nil, bytes > streamedBytes else { return }
        streamedBytes = bytes
        let visible = ReplySanitizer.parse(raw, streaming: true).visible
        if !visible.isEmpty { streamingText = visible }
    }

    private func finishReply(_ id: String, outcome: GenerationOutcome, model: String) {
        // El texto final sale del crudo COMPLETO del motor; si quedara vacío, se conserva lo que ya se mostró.
        let parsed = ReplySanitizer.parse(outcome.raw, streaming: false)
        let visible = ReplySanitizer.finalVisible(raw: outcome.raw, lastStreamed: streamingText)
        let stats = ReplyStats(promptTokens: outcome.promptTokens, generatedTokens: outcome.generatedTokens,
                               tokensPerSecond: outcome.tokensPerSecond, finish: outcome.finish)
        if !visible.isEmpty {
            archive.update(id) { $0.text = visible; $0.stats = stats }
        } else {
            let why: String
            switch outcome.finish {
            case "cancelled": why = "Detuviste la respuesta antes de que VESPER escribiera algo."
            case "background": why = "La respuesta se cortó porque la app pasó a segundo plano."
            default:
                why = parsed.thoughtOpen || !parsed.thought.isEmpty
                    ? "VESPER se quedó pensando y no llegó a escribir la respuesta (\(outcome.generatedTokens) tokens). Probá subir «Máximo de respuesta» en Configuración."
                    : "El modelo no devolvió texto."
            }
            archive.update(id) { $0.role = .notice; $0.text = why; $0.stats = stats }
        }
        if outcome.droppedMessages > 0 {
            notice = "La charla ya no entra entera en el contexto: VESPER no ve los \(outcome.droppedMessages) mensajes más viejos."
        }
        diag.record(DiagEvent(kind: .reply, code: outcome.finish, model: model, promptTokens: outcome.promptTokens,
                              generatedTokens: outcome.generatedTokens, tokensPerSecond: outcome.tokensPerSecond,
                              milliseconds: outcome.elapsedMs))
        endReply()
    }

    private func endReply() {
        busy = false
        streamingID = nil
        streamingText = ""
        cancel = nil
        saveChats()
    }

    // MARK: Ciclo de vida

    func scenePhaseChanged(active: Bool) {
        ComputeGate.shared.set(active)
        if !active { saveChats() }
    }
}
