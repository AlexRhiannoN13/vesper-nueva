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

            if app.registry.entries.isEmpty {
                VKCard(title: "Todavía no hay modelos", symbol: "tray", accent: VK.muted,
                       caption: "VESPER Nueva no trae ningún modelo adentro: sin un GGUF importado, el chat no puede responder.") { EmptyView() }
            }

            ForEach(app.registry.entries) { entry in modelCard(entry) }

            VKCard(title: "Memoria por significado", symbol: "books.vertical", accent: VK.accent(Feature.memory.accentHex),
                   caption: app.embedder.map { "\($0.name) · \(ByteFormat.short($0.bytes))" } ?? "Usa las frases en español que trae iOS. Para que encuentre mejor, importá con el botón de arriba «granite-embedding-278m-multilingual» en GGUF (Q8_0, 303 MB): es el que mejor anduvo en las pruebas.") {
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
            } else if case .gemma4 = entry.family {
                Text("Este modelo admite un acelerador: un archivo aparte de 60 a 250 MB («mtp-gemma-4…», en GGUF). Importalo con el botón de arriba y se asocia solo.")
                    .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Lo que se midió en este iPhone, no una promesa.
    private func speed(_ entry: ModelEntry) -> String {
        guard let pace = DraftLog.load(.standard).paces[app.draftKey(entry)], pace.arms[0].speed > 0, pace.arms.dropFirst().contains(where: { $0.speed > 0 }) else {
            return "Acelerador listo. Se mide solo en las primeras respuestas."
        }
        let plain = pace.arms[0].speed, best = pace.arms[pace.best].speed
        return pace.best == 0
            ? "Acelerador en pausa: acá no rinde (\(rate(plain)) tok/s sin él)."
            : "Acelerador en uso: \(rate(best)) tok/s contra \(rate(plain)) sin él."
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
