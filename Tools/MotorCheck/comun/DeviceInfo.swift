import Foundation

/// macOS no tiene os_proc_available_memory: se informa la RAM total, solo para que el motor compile y cargue.
enum DeviceInfo {
    static func availableMemory() -> Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }
    static var physicalMemory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }
}
