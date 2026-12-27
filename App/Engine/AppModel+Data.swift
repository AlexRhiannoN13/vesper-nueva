import Foundation
import SwiftUI
import UIKit

/// Respaldos, limpieza de la memoria y ciclo de vida.
extension AppModel {
    // MARK: Respaldo cifrado

    func makeBackup(passphrase: String) async throws -> Data {
        store.save(archive)
        let (chats, cards) = try await store.everything()
        let content = BackupContent(app: Self.version, createdAt: Date(), archive: chats, memory: cards)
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
        startIdle()
        return "Listo: sumé \(report.threads) charlas, \(report.messages) mensajes y \(report.cards) fichas. Las fotos no viajan en el respaldo."
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    // MARK: Ciclo de vida

    func scenePhaseChanged(active: Bool) {
        appActive = active
        ComputeGate.shared.set(active)
        guard !active else { return }
        // Segundo plano: se calla la voz y se corta el dictado. Lo que ya se escribió queda guardado
        // como respuesta interrumpida (si iOS cierra la app, al volver se puede retomar).
        stopIdle()
        speech.stop()
        dictation.cancel()
        conversationOpen = false
        if let id = streamingID, toolJob == nil { markInterrupted(id, text: streamingText, reason: "segundo_plano") }
        // iOS da unos segundos para terminar de escribir en la base.
        let app = UIApplication.shared
        var token = UIBackgroundTaskIdentifier.invalid
        token = app.beginBackgroundTask { app.endBackgroundTask(token) }
        store.flush(archive)
        app.endBackgroundTask(token)
    }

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
