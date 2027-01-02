import SwiftUI
import UniformTypeIdentifiers

/// Modelos: importar un GGUF desde Archivos (sin tope de tamaño, solo se mira el espacio libre) y elegir el activo.
struct ModelsScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var picking = false
    @State private var confirmDelete: ModelEntry?
    @State private var visionFor: String?
    @State private var pickingVision = false

    var body: some View {
        VKScreen(title: "Modelos", purpose: Feature.models.subtitle, symbol: Feature.models.symbol,
                 accent: VK.accent(Feature.models.accentHex), state: app.importing != nil ? .loading : nil) {
            VKCard(title: "Importar un GGUF", symbol: "square.and.arrow.down", accent: VK.accent(Feature.models.accentHex),
                   caption: "Elegí el archivo .gguf en Archivos. Se copia adentro de VESPER; podés borrar el original después.") {
                if let name = app.importing {
                    HStack(spacing: VK.Space.s) {
                        ProgressView()
                        Text("Copiando «\(name)»… Puede tardar unos minutos con archivos de varios GB.")
                            .font(.footnote).foregroundStyle(VK.muted)
                    }
                } else {
                    Button { picking = true } label: { Label("Elegir archivo", systemImage: "folder") }
                        .buttonStyle(VKButtonStyle(primary: true))
                }
                Text("De fábrica se usa Gemma 4 E4B. El texto no ve fotos solo: en el modelo que uses, agregá su mmproj.")
                    .font(.caption).foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            CatalogCard()

            if app.registry.entries.isEmpty {
                VKCard(title: "Todavía no hay modelos", symbol: "tray", accent: VK.muted,
                       caption: "VESPER Nueva no trae ningún modelo adentro: sin un GGUF importado, el chat no puede responder.") { EmptyView() }
            }

            ForEach(app.registry.entries) { entry in modelCard(entry) }

            VKCard(title: "Memoria por significado", symbol: "books.vertical", accent: VK.accent(Feature.memory.accentHex),
                   caption: app.embedder.map { "\($0.name) · \(ByteFormat.short($0.bytes))" } ?? "Usa las frases en español que trae iOS. Para que encuentre mejor, bajá «Memoria por significado» de la lista de arriba (303 MB): es el que mejor anduvo en las pruebas.") {
                if app.embedder != nil {
                    Button(role: .destructive) { app.removeEmbedder() } label: { Label("Volver al de iOS", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(VKButtonStyle())
                        .disabled(app.importing != nil)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { app.importModel(from: url) }
            case .failure(let error): app.notice = "No se pudo abrir Archivos: \(error.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $pickingVision, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            let modelID = visionFor
            switch result {
            case .success(let urls): if let url = urls.first, let modelID { app.importProjector(from: url, modelID: modelID) }
            case .failure(let error): app.notice = "No se pudo abrir Archivos: \(error.localizedDescription)"
            }
        }
        .confirmationDialog(confirmDelete.map { "¿Borrar «\($0.name)»?" } ?? "",
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            if let entry = confirmDelete {
                Button("Borrar el archivo (\(ByteFormat.short(entry.bytes)))", role: .destructive) {
                    app.deleteModel(entry.id)
                    confirmDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("Se borra la copia que está adentro de VESPER. Las charlas no se tocan.")
        }
    }

    private func modelCard(_ entry: ModelEntry) -> some View {
        let active = app.activeModel?.id == entry.id
        let exists = app.fileExists(entry)
        return VKCard(title: entry.name, symbol: active ? "checkmark.circle.fill" : "cpu",
                      accent: active ? VK.ok : VK.accent(Feature.models.accentHex), caption: details(entry)) {
            if !exists {
                Text("Falta el archivo: importalo de nuevo.").font(.footnote).foregroundStyle(VK.danger)
            }
            if let code = entry.lastError {
                Text("La última carga falló (\(code)). Probá un contexto menor o un archivo más comprimido.")
                    .font(.footnote).foregroundStyle(VK.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: VK.Space.s) {
                if active {
                    Text(app.loadedInfo?.path == app.path(of: entry) ? "En uso · cargado" : "En uso")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(VK.ok)
                } else {
                    Button("Usar este") { app.setActive(entry.id) }
                        .buttonStyle(VKButtonStyle(primary: true))
                        .disabled(!exists || app.busy)
                }
                Spacer()
                Button(role: .destructive) { confirmDelete = entry } label: { Image(systemName: "trash") }
                    .buttonStyle(VKButtonStyle())
                    .disabled(app.busy)
                    .accessibilityLabel("Borrar \(entry.name)")
            }
            if app.projectorPath(of: entry) != nil {
                Label("Visión lista", systemImage: "eye").font(.footnote).foregroundStyle(VK.ok)
            }
            Button { visionFor = entry.id; pickingVision = true } label: { Label(app.projectorPath(of: entry) == nil ? "Agregar visión (mmproj)" : "Cambiar mmproj", systemImage: "eye") }
                .buttonStyle(VKButtonStyle())
                .disabled(app.busy || app.importing != nil)
            if app.drafterPath(of: entry) != nil {
                HStack {
                    Label(speed(entry), systemImage: "hare").font(.footnote).foregroundStyle(VK.ok)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Quitar") { app.removeDrafter(entry.id) }
                        .buttonStyle(VKButtonStyle())
                        .disabled(app.busy || app.importing != nil)
                        .accessibilityLabel("Quitar el acelerador de \(entry.name)")
                }
            } else if app.loadedInfo?.path == app.path(of: entry), app.loadedInfo?.draft == .builtin {
                Label(speed(entry), systemImage: "hare").font(.footnote).foregroundStyle(VK.ok)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .gemma4 = entry.family {
                if let item = ModelCatalog.accelerator(for: entry.fileName) {
                    Text("Le falta su acelerador, un archivo aparte. La app lo mide en tu iPhone y lo usa solo si escribe más rápido.")
                        .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                    CatalogRow(item: item)
                } else {
                    Text("Este modelo admite un acelerador: un archivo aparte («mtp-gemma-4…», en GGUF). Importalo y se asocia solo.")
                        .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Lo que se midió en este iPhone, no una promesa.
    private func speed(_ entry: ModelEntry) -> String {
        guard let pace = DraftLog.load(.standard).paces[app.draftKey(entry)], pace.settled else {
            return "Acelerador listo. Se mide solo en las primeras respuestas."
        }
        return pace.helps
            ? "Acelerador en uso: \(rate(pace.speed)) tok/s contra \(rate(pace.plainSpeed)) sin él."
            : app.draftTrial[app.draftKey(entry)] == false
                ? "Acelerador descansando: acá no sumó y no ocupa memoria. Se prueba de nuevo cada tanto."
                : "Acelerador en espera: por ahora acá no suma (\(rate(pace.plainSpeed)) tok/s)."
    }

    private func rate(_ value: Double) -> String { String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",") }

    private func details(_ e: ModelEntry) -> String {
        var parts = [ByteFormat.short(e.bytes)]
        if let q = e.quantization { parts.append(q) }
        if let a = e.architecture { parts.append(a) }
        switch e.family {
        case .gemma4(let edge): parts.append(edge ? "Gemma 4 chico (sin bloque de pensamiento)" : "Gemma 4 grande (bloque de pensamiento vacío)")
        case .native: parts.append("plantilla del propio GGUF")
        }
        return parts.joined(separator: " · ")
    }
}

/// Los archivos que se probaron con VESPER, para bajarlos sin salir de la app.
struct CatalogCard: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var downloader: ModelDownloader
    @State private var open = false

    var body: some View {
        VKCard(title: "Bajar uno probado", symbol: "arrow.down.circle", accent: VK.accent(Feature.models.accentHex),
               caption: "De Hugging Face, por Wi-Fi. Podés cerrar la app mientras baja. Antes de usarlo se comprueba que sea el archivo exacto.") {
            Button { withAnimation { open.toggle() } } label: { Label(open ? "Ocultar la lista" : "Ver la lista", systemImage: open ? "chevron.up" : "chevron.down") }
                .buttonStyle(VKButtonStyle())
            if open || downloader.state != .idle {
                ForEach(shown) { item in CatalogRow(item: item) }
            }
        }
    }

    /// Un acelerador solo aparece si está el modelo de su tamaño.
    private var shown: [CatalogItem] {
        ModelCatalog.items.filter { item in
            if case .downloading(item.id, _) = downloader.state { return true }
            guard item.role == .accelerator else { return true }
            let size = ["E2B", "E4B", "12B"].first { item.file.contains($0) } ?? "?"
            return app.registry.entries.contains { $0.fileName.localizedCaseInsensitiveContains(size) && $0.architecture == "gemma4" }
        }
    }
}

/// Un archivo de la lista, con su botón y su avance. Siempre pregunta antes de bajar.
private struct CatalogRow: View {
    let item: CatalogItem
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var downloader: ModelDownloader
    @State private var asking = false

    private var installed: Bool {
        let base = (item.fileName as NSString).deletingPathExtension
        switch item.role {
        case .chat: return app.registry.entries.contains { $0.fileName.contains(base) }
        case .accelerator: return app.registry.entries.contains { $0.drafterFileName?.contains(base) == true }
        case .memory: return app.embedder?.name == base
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                Spacer()
                Text(ByteFormat.short(item.bytes)).font(.caption.monospacedDigit()).foregroundStyle(VK.muted)
            }
            Text(item.note).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            status
        }
        .padding(.vertical, 4)
        .confirmationDialog("¿Bajar «\(item.name)»?", isPresented: $asking, titleVisibility: .visible) {
            Button("Bajar \(ByteFormat.short(item.bytes))") { downloader.start(item) }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Licencia \(item.license). De \(item.repo).") }
    }

    @ViewBuilder private var status: some View {
        switch downloader.state {
        case .downloading(item.id, let share):
            HStack {
                ProgressView(value: share).tint(VK.venus)
                Text("\(Int(share * 100)) %").font(.caption.monospacedDigit()).foregroundStyle(VK.muted)
                Button("Cancelar") { downloader.cancel() }.buttonStyle(VKButtonStyle())
            }
        case .checking(item.id):
            HStack { ProgressView(); Text("Comprobando el archivo…").font(.caption).foregroundStyle(VK.muted) }
        case .failed(item.id, let why):
            Text(why).font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
            Button("Probar de nuevo") { asking = true }.buttonStyle(VKButtonStyle())
        default:
            if installed {
                Label("Ya está", systemImage: "checkmark").font(.caption).foregroundStyle(VK.ok)
            } else {
                Button("Bajar") { asking = true }.buttonStyle(VKButtonStyle()).disabled(busy || app.importing != nil)
            }
        }
    }

    private var busy: Bool { switch downloader.state { case .downloading, .checking: return true; default: return false } }
}
