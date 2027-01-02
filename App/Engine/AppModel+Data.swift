import Foundation
import SwiftUI
import UIKit

/// Respaldos, limpieza de la memoria y ciclo de vida.
extension AppModel {
    // MARK: Respaldo cifrado

    func makeBackup(passphrase: String) async throws -> Data {
        store.save(archive)
        let (chats, cards) = try await store.everything()
        var content = BackupContent(app: Self.version, createdAt: Date(), archive: chats, memory: cards)
        let root = root, mine = projects
        content.projects = mine.isEmpty ? nil : await Task.detached(priority: .userInitiated) { mine.map { ProjectCopy($0, in: root) } }.value
        return try await Task.detached(priority: .userInitiated) { try BackupBox.seal(content, passphrase: passphrase) }.value
    }

    /// Suma lo del respaldo a lo que hay. No borra ni pisa nada.
    func restoreBackup(_ data: Data, passphrase: String) async throws -> String {
        guard !busy else { throw VesperError("ocupada", "Esperá a que termine la respuesta.") }
        let content = try await Task.detached(priority: .userInitiated) { try BackupBox.open(data, passphrase: passphrase) }.value
        stopIdle()
        store.save(archive)
        let (chats, cards, report) = try await store.merge(content)
        archive = chats
        memory = cards
        // Un proyecto que ya está no se toca: el de acá puede ser más nuevo.
        var back = 0
        for copy in content.projects ?? [] where !projects.contains(where: { $0.id == copy.project.id }) {
            if let project = copy.restore(in: root) { projects.append(project); back += 1 }
        }
        startIdle()
        return "Listo: sumé \(report.threads) charlas, \(report.messages) mensajes\(back == 0 ? "" : ", \(back == 1 ? "1 proyecto" : "\(back) proyectos")") y \(report.cards) fichas. Las fotos, las tareas y las claves no viajan en el respaldo."
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    // MARK: Ciclo de vida

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            appActive = true
            ComputeGate.shared.set(.open)
            wakeTasks()
            return
        case .inactive:
            // Centro de control, un cartel de permiso, el selector de apps: la respuesta espera y después sigue.
            // Lo escrito se guarda ya, por si después iOS cierra la app.
            if appActive { ComputeGate.shared.set(.paused) }
            store.save(archive)
            return
        default: break
        }
        appActive = false
        ComputeGate.shared.set(.closed)
        // Segundo plano: se calla la voz y se corta el dictado. Lo que ya se escribió queda guardado
        // como respuesta interrumpida (si iOS cierra la app, al volver se puede retomar).
        stopIdle()
        speech.stop()
        dictation.cancel()
        conversationOpen = false
        if let id = streamingID, toolJob == nil, !outside { markInterrupted(id, text: streamingText, reason: "segundo_plano") }
        // iOS da unos segundos para terminar de escribir en la base.
        let app = UIApplication.shared
        let token = app.beginBackgroundTask()
        store.flush(archive)
        let scope = readScope
        Task {
            await keepRead(scope)
            app.endBackgroundTask(token)
        }
    }

    // MARK: Lo ya leído de la charla

    /// De qué charla es lo que el motor tiene leído ahora. `nil` = no hay nada que guardar.
    var readScope: String? { smart.quickReturn && engineState == .ready ? kvScope : nil }

    /// Escribe en disco lo ya leído, si hay lugar de sobra.
    func keepRead(_ scope: String?) async {
        let folder = kvFolder
        guard let scope, DiskSpace.available(at: folder).map({ $0 > 3_000_000_000 }) ?? false else { return }
        await LlamaEngine.shared.hibernate(to: folder, scope: scope)
    }

    /// Carpeta fuera de la copia de iCloud: son datos que se pueden volver a calcular.
    var kvFolder: URL {
        var folder = root.appendingPathComponent("Motor", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        return folder
    }

    /// Lo guardado sirve solo para esta charla, con estas indicaciones, este resumen y el mismo día.
    var kvScope: String? {
        guard let thread = archive.active else { return nil }
        return KVSnapshot.mark(thread.id, systemPrompt, thread.summary?.block ?? "", settings.thinking ? "piensa" : "")
    }

    /// Lo leído de una charla borrada no queda en el disco.
    func forgetSnapshot() { KVSnapshot.remove(in: kvFolder) }

    /// El chat avisa cuándo está en pantalla. Al salir se corta la lectura y el dictado.
    func chatAppeared() {
        chatVisible = true
        warmUpIfWanted()
    }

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
        if speech.toggle(id: message.id, visibleText: message.text, voiceID: voiceToRead, rate: voice.rate) {
            if !wasPlaying { diag.record(DiagEvent(kind: .speechStarted, code: "lectura_manual")) }
        } else {
            diag.record(DiagEvent(kind: .speechFailed, code: "sin_voz_es"))
            notice = speech.lastError ?? "No hay nada para leer en esa respuesta."
        }
    }

    func previewVoice(_ id: String) {
        dictation.cancel()
        _ = voiceToRead
        // Tocar «probar» es pedirlo: vale también en Local.
        var open = hybrid
        open.voiceInLocal = true
        speech.cloud.prepare(ledger: ledger, settings: open)
        speech.preview(voiceID: id, rate: voice.rate)
    }
}
