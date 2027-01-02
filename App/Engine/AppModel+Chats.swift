import Foundation
import SwiftUI

/// Charlas: abrir, cambiar, borrar y guardar.
extension AppModel {
    var activeThread: ChatThread? { archive.active }
    /// La charla abierta ya tiene sus mensajes en memoria.
    var chatReady: Bool { archive.active?.isLoaded ?? true }

    func newChat() {
        guard !busy else { return }
        stopIdle()
        speech.stop()
        let previous = archive.activeID
        archive.newThread()
        saveChats()
        release(previous)
    }

    func selectThread(_ id: String) {
        guard !busy, id != archive.activeID else { return }
        stopIdle()
        speech.stop()
        let previous = archive.activeID
        archive.select(id)
        saveChats()
        release(previous)
        loadActiveChat()
    }

    func deleteThread(_ id: String) {
        guard !busy else { return }
        stopIdle()
        // Tampoco queda en la memoria del motor: si no, al salir se volvería a guardar.
        Task { await LlamaEngine.shared.clear(); forgetSnapshot() }
        archive.delete(id)
        leaveProjects(thread: id)
        saveChats()
        loadActiveChat()
    }

    func saveChats() { store.save(archive) }

    /// Trae los mensajes de la charla abierta si todavía están solo en la base.
    func loadActiveChat() {
        guard let thread = archive.active, !thread.isLoaded else { startIdle(); return }
        let id = thread.id
        Task {
            guard let messages = await store.messages(of: id) else {
                notice = "No se pudieron leer los mensajes de esa charla. No se borró nada: probá abrirla de nuevo."
                return
            }
            guard let index = archive.threads.firstIndex(where: { $0.id == id }), !archive.threads[index].isLoaded else { return }
            archive.threads[index].messages = messages
            archive.threads[index].unloadedCount = nil
            startIdle()
        }
    }

    /// La charla que se deja de mirar vuelve a estar solo en la base: no ocupa memoria del modelo.
    private func release(_ id: String?) {
        guard let id, id != archive.activeID, let index = archive.threads.firstIndex(where: { $0.id == id }), archive.threads[index].isLoaded else { return }
        archive.threads[index].unloadedCount = archive.threads[index].messages.count
        archive.threads[index].messages = []
        saveChats()
    }
}
