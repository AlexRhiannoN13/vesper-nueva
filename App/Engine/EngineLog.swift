import Foundation
import llama

/// Escucha el registro de llama.cpp solo para anotar dos datos de la GPU. Lo demás se descarta: no se guarda ni se muestra.
final class EngineLog: @unchecked Sendable {
    static let shared = EngineLog()
    private let lock = NSLock()
    private var stored = GPUNotes()

    var notes: GPUNotes { lock.withLock { stored } }

    func listen() {
        llama_log_set({ _, text, _ in
            guard let text else { return }
            EngineLog.shared.add(text)
        }, nil)
    }

    private func add(_ text: UnsafePointer<CChar>) {
        // El registro tiene miles de líneas: se convierte a texto solo la que interesa.
        guard strstr(text, "has tensor") != nil || strstr(text, "compile_all: loaded") != nil else { return }
        let line = String(cString: text)
        lock.withLock { stored.read(line) }
    }
}
