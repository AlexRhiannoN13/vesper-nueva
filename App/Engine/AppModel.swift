import Foundation
import SwiftUI
import UIKit

/// Estado de la app. La app ejecuta; el modelo conversa y a lo sumo propone.
/// El trabajo está repartido: modelos, charlas, pedidos (ruteo), respuestas, memoria y ciclo de vida, cada uno en su archivo.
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

    @Published var archive: ChatArchive
    @Published var registry: ModelRegistry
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
    @Published var skinKey = ""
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
    /// Ayudas automáticas de la 0.11.
    @Published var smart: SmartPrefs {
        didSet {
            smart.save(.standard)
            if oldValue.quickReturn, !smart.quickReturn { forgetSnapshot() }
        }
    }
    /// 0.12: otro modelo, en un servidor que elige la persona. Apagado de fábrica.
    @Published var remote: RemoteSettings {
        didSet { remote.save(.standard) }
    }
    /// 0.14: modelos de afuera, con su modo, permisos y topes. Apagado de fábrica. Sin claves: van en el Llavero.
    @Published var hybrid: HybridSettings {
        didSet {
            guard hybrid != oldValue else { return }
            hybrid.save(.standard)
            // Cambió el saldo, el tope o el permiso de alguien: se le da otra oportunidad.
            for provider in hybrid.providers where provider != oldValue.provider(provider.id) { hybridRunner?.wake(provider.id) }
            refreshManual()
        }
    }
    /// En Manual, por qué el elegido no puede contestar. Se ve en el encabezado de la charla.
    @Published var manualProblem: ManualProblem?
    /// La ficha que hay que abrir al llegar a Proveedores desde un aviso.
    var askedProvider: String?
    /// El libro de gastos. Sin él no sale nada.
    let ledger: SpendLedger?
    let hybridRunner: HybridRunner?
    let reach = Reach()
    /// Modelos que informó cada proveedor, y cuándo.
    @Published var catalogs: [String: [ModelInfo]] = [:]
    @Published var catalogDates: [String: Date] = [:]
    @Published var keyLimits: [String: KeyLimit] = [:]
    /// Lo último que pasó al verificar cada uno.
    @Published var providerNotes: [String: String] = [:]
    @Published var checking: Set<String> = []
    @Published var spentToday = Money.zero
    @Published var spentMonth = Money.zero
    @Published var spendAlerts: [String] = []
    /// La respuesta en curso la escribe un modelo de afuera.
    @Published var outside = false
    /// iOS no dio más tiempo en segundo plano.
    var outsideTimedOut = false
    /// Resúmenes hechos para modelos de afuera, por charla. Solo mientras la app está abierta.
    var briefs: [String: PhoneBrief] = [:]
    /// GGUF de embeddings importado para la memoria, si hay.
    @Published var embedder: EmbedderEntry? {
        didSet { EmbedderEntry.save(embedder, .standard) }
    }
    /// Fichas. Apagar no borra. La charla solo las ve si la pregunta pega.
    @Published var memory: MemoryLibrary {
        didSet { store.save(memory) }
    }
    /// Una búsqueda que el modelo está contestando. Las fuentes ya están en el mensaje.
    var pendingSearch: (replyID: String, spoken: String, sources: Set<Int>)?
    /// Mientras responde o trabaja, la pantalla no se apaga sola: en segundo plano iOS corta la GPU.
    @Published var busy = false {
        didSet { if busy != oldValue { UIApplication.shared.isIdleTimerDisabled = busy } }
    }
    /// Qué está haciendo la app antes de escribir («Buscando…»). Es una etapa real, no un adorno.
    @Published var liveNote: String?
    /// Id del mensaje de VESPER que se está escribiendo y lo que ya se puede mostrar.
    @Published var streamingID: String?
    @Published var streamingText = ""
    @Published var engineState: EngineState = .off
    @Published var loadedInfo: LoadedModel?
    /// Si el acelerador de cada modelo se carga o descansa. Se decide una vez por apertura: cambiarlo obliga a cargar el modelo de nuevo.
    var draftTrial: [String: Bool] = [:]
    /// Descargas terminadas que esperan para importarse.
    var waitingFiles: [URL] = []
    /// La conversación en curso con «Otro modelo», para poder cortarla.
    var remoteTask: Task<Void, Never>?
    @Published var importing: String?
    @Published var notice: String?
    @Published var diag = DiagLog()
    @Published var measureGenerations = false
    @Published var measurements: [GenerationMetrics] = []
    @Published var phoneTest = PhoneTestState()
    /// La charla nueva para la que ya se adelantó la lectura.
    var prepared: String?

    /// Los proyectos de Studio.
    @Published var projects: [StudioProject] = []
    @Published var addingToProject: String?
    let speech = SpeechReader()
    /// Las voces de cada servicio de afuera, como las informó, y lo que queda en ElevenLabs.
    @Published var cloudVoices: [VoiceService: [CloudVoice]] = [:]
    @Published var elevenAccount: ElevenAccount?
    @Published var readingVoices: Set<VoiceService> = []
    @Published var voiceNotes: [VoiceService: String] = [:]
    let dictation = Dictation()
    let images: ImageStudioStore
    let downloader: ModelDownloader
    /// El chat está en pantalla: solo entonces se lee sola una respuesta.
    var chatVisible = false
    /// La pantalla de conversación está abierta: ella lee ahí, no se duplica la lectura sola.
    var conversationOpen = false
    /// La última respuesta traía la marca de despedida. No se muestra.
    var farewellMarked = false

    var cancel: CancelFlag?
    /// Búsqueda o imagen en curso, para poder detenerla.
    var toolJob: CancelFlag?
    /// Bytes del último texto crudo mostrado: un pedazo viejo que llegue tarde no pisa a uno nuevo.
    var streamedBytes = 0

    let root: URL
    var modelsDir: URL { root.appendingPathComponent("Models", isDirectory: true) }
    var registryURL: URL { root.appendingPathComponent("models.json") }

    /// Guardado e índice, fuera del hilo de la pantalla.
    let store: ChatPersistence
    let recall: MemoryEngine
    /// Trabajo de fondo con la app quieta (índice, resumen, adelantar la charla). Se corta al escribir.
    var idle: CancelFlag?

    // Estado en vivo de la respuesta (todo viene del motor; nada se inventa).
    @Published var liveStarted: Date?
    @Published var liveGenerated = 0
    @Published var liveThinkingTokens = 0
    @Published var liveInThought = false
    /// Texto ya confirmado de una respuesta que se está retomando (vacío en una respuesta nueva).
    var confirmedPrefix = ""
    var lastPartialSave = Date.distantPast
    var appActive = true

    /// Tareas por etapas: las guardadas, lo que están escribiendo y las que están en marcha.
    @Published var tasks: [TaskJob] = []
    @Published var taskLive: [String: String] = [:]
    /// Las que se están deteniendo: terminan la vuelta en curso.
    @Published var pausing = Set<String>()
    var desks: [String: TaskDesk] = [:]
    var keeper: TaskKeeper?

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
        store = ChatPersistence(root: base)
        recall = MemoryEngine(store: store)
        let opening = store.open()
        archive = opening.archive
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
        memory = opening.library
        smart = SmartPrefs.load(.standard)
        remote = RemoteSettings.load(.standard)
        hybrid = HybridSettings.load(.standard)
        ledger = try? SpendLedger(path: base.appendingPathComponent(SpendLedger.fileName).path)
        hybridRunner = ledger.map { HybridRunner(ledger: $0) }
        embedder = EmbedderEntry.load(.standard)
        images = ImageStudioStore(base: base)
        ModelDownloader.sweep(models)
        downloader = ModelDownloader(folder: models)
        // Diagnóstico de voz: solo el hecho y un código; nunca el texto leído ni lo dictado.
        dictation.prefersModern = voice.modernDictation ?? false
        dictation.onEvent = { [weak self] kind, code, ms in
            Task { @MainActor in self?.diag.record(DiagEvent(kind: kind, code: code, milliseconds: ms)) }
        }
        notice = opening.notice
        loadCatalogs()
        loadVoices()
        loadProjects()
        refreshSpend()
        loadTasks()
        downloader.onReady = { [weak self] _, file in self?.receive(file) }
        store.onProblem = { [weak self] text in Task { @MainActor in self?.notice = text } }
        recall.modelPath = { [weak self] in
            guard let self, let entry = self.embedder else { return nil }
            return self.modelsDir.appendingPathComponent(entry.fileName).path
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            Task { await EmbeddingEngine.shared.relax() }
        }
    }
}
