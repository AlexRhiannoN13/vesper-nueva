import Foundation

/// Un trabajo de ayuda no puede dejar esperando a la respuesta: si no llega a tiempo, se sigue sin él.
/// El trabajo no se corta (puede ser una llamada al sistema que no se puede cortar); solo se deja de esperarlo.
enum Patience {
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<T?, Never>?
        init(_ waiting: CheckedContinuation<T?, Never>) { self.waiting = waiting }
        func give(_ value: T?) {
            lock.lock()
            let one = waiting
            waiting = nil
            lock.unlock()
            one?.resume(returning: value)
        }
    }

    static func wait<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let limit = Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                once.give(nil)
            }
            Task {
                once.give(await work())
                limit.cancel()
            }
        }
    }
}
