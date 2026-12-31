import Foundation
import SwiftUI
import UIKit

/// Importar, elegir y cargar modelos.
extension AppModel {
    func path(of entry: ModelEntry) -> String { modelsDir.appendingPathComponent(entry.fileName).path }
    func projectorPath(of entry: ModelEntry) -> String? {
        guard let name = entry.projectorFileName else { return nil }
        let path = modelsDir.appendingPathComponent(name).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    func drafterPath(of entry: ModelEntry) -> String? {
        guard let name = entry.drafterFileName else { return nil }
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
            if let drafter = entry.drafterFileName, !registry.entries.contains(where: { $0.drafterFileName == drafter }) {
                try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(drafter))
            }
            forgetSnapshot()
            saveRegistry()
        }
    }

    /// Copia un GGUF elegido en Archivos. Sin tope de tamaño: solo se comprueba el espacio libre.
    func importModel(from url: URL) {
        guard importing == nil else { return }
        importing = url.lastPathComponent
        let modelsDir = modelsDir
        let entries = registry.entries
        Task.detached(priority: .userInitiated) {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let info: GGUFInfo
                do { info = try GGUFReader.read(url) } catch let e as GGUFError { throw e.failure }
                // Un acelerador va con el Gemma 4 de su tamaño. Se elige solo.
                if info.isDrafter {
                    let fits = entries.filter { entry in
                        (try? GGUFReader.read(modelsDir.appendingPathComponent(entry.fileName))).map(info.speedsUp) ?? false
                    }
                    guard !fits.isEmpty else {
                        throw VesperError("acelerador_sin_modelo", "Ese acelerador es para otro tamaño de Gemma 4. Importá primero el modelo que le corresponde.")
                    }
                    let name = try Self.copyDrafter(url, into: modelsDir)
                    await MainActor.run { self.finishDrafter(name, for: Set(fits.map(\.id))) }
                    return
                }
                // Un modelo de embeddings no charla, pero le sirve a la memoria: va a su lugar.
                if info.isEncoder {
                    let made = try Self.copyEmbedder(url, into: modelsDir)
                    await MainActor.run { self.finishEmbedder(made) }
                    return
                }
                try ModelRegistry.validateForChat(info)
                let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let id = ModelRegistry.newID()
                let fileName = ModelRegistry.newFileName(for: url.lastPathComponent, id: id)
                let destination = modelsDir.appendingPathComponent(fileName)
                try Self.bring(url, to: destination, bytes: bytes)
                let entry = ModelRegistry.entry(id: id, originalName: url.lastPathComponent, fileName: fileName, bytes: bytes, info: info)
                await MainActor.run { self.finishImport(entry, error: nil) }
            } catch {
                await MainActor.run { self.finishImport(nil, error: error) }
            }
        }
    }

    /// Trae un archivo a la carpeta de modelos. Lo que bajó la app ya está en el mismo disco: se mueve, sin pedir otra vez el espacio.
    nonisolated static func bring(_ url: URL, to destination: URL, bytes: Int64) throws {
        let ours = url.deletingLastPathComponent().lastPathComponent.hasPrefix("bajando-")
        if !ours { try DiskSpace.check(bytes: bytes, free: DiskSpace.available(at: destination.deletingLastPathComponent())) }
        do {
            if ours { try FileManager.default.moveItem(at: url, to: destination) } else { try FileManager.default.copyItem(at: url, to: destination) }
        } catch {
            if !ours { try? FileManager.default.removeItem(at: destination) }
            throw VesperError("copia_fallida", "No se pudo copiar el archivo: \(error.localizedDescription)")
        }
    }

    /// Terminó una descarga. Si se está importando otro archivo o escribiendo una respuesta, espera su turno.
    func receive(_ file: URL) {
        waitingFiles.append(file)
        importNext()
    }

    func importNext() {
        guard !busy, importing == nil, !waitingFiles.isEmpty else { return }
        importModel(from: waitingFiles.removeFirst())
    }

    /// Restos de lo bajado. Lo que espera turno no se toca.
    private func sweepDownloads() {
        if downloader.state == .idle, waitingFiles.isEmpty { ModelDownloader.sweep(modelsDir) }
        Task { importNext() }
    }

    private func finishImport(_ entry: ModelEntry?, error: Error?) {
        importing = nil
        sweepDownloads()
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
        Task { importNext() }
        Task { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
        notice = "Visión lista para «\(registry.entries[index].name)». Las fotos de este modelo ahora se ven."
    }

    // MARK: Acelerador

    nonisolated static func copyDrafter(_ url: URL, into dir: URL) throws -> String {
        let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let name = "acelerador-" + ModelRegistry.newFileName(for: url.lastPathComponent, id: ModelRegistry.newID())
        try bring(url, to: dir.appendingPathComponent(name), bytes: bytes)
        return name
    }

    func finishDrafter(_ fileName: String, for ids: Set<String>) {
        importing = nil
        sweepDownloads()
        var old: Set<String> = []
        var names: [String] = []
        for index in registry.entries.indices where ids.contains(registry.entries[index].id) {
            if let before = registry.entries[index].drafterFileName { old.insert(before) }
            registry.entries[index].drafterFileName = fileName
            names.append("«\(registry.entries[index].name)»")
        }
        for name in old where !registry.entries.contains(where: { $0.drafterFileName == name }) {
            try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(name))
        }
        saveRegistry()
        Task { await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil }
        notice = "Acelerador listo para \(names.joined(separator: " y ")). Se usa solo si en este iPhone escribe más rápido."
    }

    func removeDrafter(_ id: String) {
        guard !busy, let index = registry.entries.firstIndex(where: { $0.id == id }), let name = registry.entries[index].drafterFileName else { return }
        registry.entries[index].drafterFileName = nil
        saveRegistry()
        Task {
            await LlamaEngine.shared.unload(); engineState = .off; loadedInfo = nil
            if !registry.entries.contains(where: { $0.drafterFileName == name }) {
                try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(name))
            }
        }
    }

    /// Con qué se guarda lo medido: cambia si cambia el modelo o el acelerador.
    func draftKey(_ entry: ModelEntry) -> String { entry.fileName + "|" + (entry.drafterFileName ?? "") }

    /// Con el acelerador descansando se mide aparte: esos números no son suyos.
    func paceKey(_ entry: ModelEntry) -> String { draftKey(entry) + (draftTrial[draftKey(entry)] == false ? "|eco" : "") }

    func storeJPEG(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
            try data.write(to: attachmentsDir.appendingPathComponent(name), options: .atomic)
            return name
        } catch { return nil }
    }

    func saveRegistry() {
        do { try registry.save(to: registryURL) } catch { notice = "No se pudo guardar la lista de modelos." }
    }

    // MARK: Modelo de embeddings para la memoria

    nonisolated static func copyEmbedder(_ url: URL, into dir: URL) throws -> EmbedderEntry {
        let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard bytes <= 1_500_000_000 else { throw VesperError("embeddings_grande", "Ese modelo de embeddings es muy grande para el iPhone. Uno de 100 a 400 MB alcanza.") }
        let name = "embed-" + ModelRegistry.newFileName(for: url.lastPathComponent, id: ModelRegistry.newID())
        try bring(url, to: dir.appendingPathComponent(name), bytes: bytes)
        return EmbedderEntry(name: (url.lastPathComponent as NSString).deletingPathExtension, fileName: name, bytes: bytes)
    }

    func finishEmbedder(_ entry: EmbedderEntry) {
        importing = nil
        sweepDownloads()
        if let old = embedder, old.fileName != entry.fileName { try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(old.fileName)) }
        embedder = entry
        notice = "Listo: «\(entry.name)» quedó para la memoria. El índice se vuelve a calcular de a poco, con la app quieta."
        startIdle()
    }

    func removeEmbedder() {
        guard let entry = embedder else { return }
        embedder = nil
        Task {
            await EmbeddingEngine.shared.close()
            try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(entry.fileName))
        }
    }

    // MARK: Cargar

    /// Carga el modelo elegido con los ajustes de ahora. No hace nada si ya está.
    func loadEngine(_ entry: ModelEntry) async throws -> LoadedModel {
        let s = settings
        let path = path(of: entry)
        if loadedInfo?.path != path || engineState != .ready { engineState = .loading }
        let key = draftKey(entry)
        if draftTrial[key] == nil {
            var log = DraftLog.load(.standard)
            draftTrial[key] = log.shouldLoad(key)
            log.save(.standard)
        }
        let useDrafter = draftTrial[key] ?? true
        let info = try await LlamaEngine.shared.load(path: path, name: entry.name, contextSize: s.contextSize, gpu: s.gpu,
                                                     projector: projectorPath(of: entry),
                                                     tuning: EngineTuning(precision: s.precision, drafting: s.drafting, drafter: useDrafter ? drafterPath(of: entry) : nil, heads: useDrafter))
        let fresh = loadedInfo != info
        if fresh {
            if let saved = DraftLog.load(.standard).paces[paceKey(entry)] { await LlamaEngine.shared.resume(saved) }
            if smart.quickReturn, let scope = kvScope {
                let ready = await LlamaEngine.shared.wake(from: kvFolder, scope: scope)
                if ready > 0 { diag.record(DiagEvent(kind: .modelLoaded, code: "charla_recuperada", model: entry.name, promptTokens: ready, generatedTokens: 0)) }
            }
        }
        loadedInfo = info
        engineState = .ready
        registry.clearFailure(entry.id)
        if fresh, let note = info.note { notice = note }
        return info
    }
}
