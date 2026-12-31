import Foundation
import os

/// Datos reales del iPhone, sin estimar nada por nuestra cuenta.
enum DeviceInfo {
    /// Memoria que la app todavía puede usar antes de que iOS la cierre (os_proc_available_memory).
    static func availableMemory() -> Int64 { Int64(os_proc_available_memory()) }
    static var physicalMemory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    /// El nombre interno del aparato, como «iPhone18,2».
    static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normal"
        case .fair: return "templado"
        case .serious: return "caliente"
        case .critical: return "crítico"
        @unknown default: return "desconocido"
        }
    }

    static var line: String {
        "Memoria disponible para la app: \(ByteFormat.short(availableMemory())) (os_proc_available_memory) · RAM total: \(ByteFormat.short(physicalMemory)) · Temperatura: \(thermal)"
    }
}
