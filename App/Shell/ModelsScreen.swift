import SwiftUI
import UniformTypeIdentifiers

/// Modelos: importar un GGUF desde Archivos (sin tope de tamaño, solo se mira el espacio libre) y elegir el activo.
struct ModelsScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var picking = false
    @State private var confirmDelete: ModelEntry?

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
                Text("De fábrica se usa Gemma 4 E4B (por ejemplo gemma-4-E4B-it-Q4_K_M.gguf). También funciona el 12B (gemma-4-12B-it-IQ3_XXS.gguf de bartowski, 5,15 GB) con contexto 4096: importá los dos y elegí cuál usar acá abajo.")
                    .font(.caption).foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if app.registry.entries.isEmpty {
                VKCard(title: "Todavía no hay modelos", symbol: "tray", accent: VK.muted,
                       caption: "VESPER Nueva no trae ningún modelo adentro: sin un GGUF importado, el chat no puede responder.") { EmptyView() }
            }

            ForEach(app.registry.entries) { entry in modelCard(entry) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { app.importModel(from: url) }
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
        }
    }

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
