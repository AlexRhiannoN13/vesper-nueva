import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Cuentas sobre vectores normalizados: el producto escalar es el coseno.
enum VectorMath {
    /// Media y desvío de los parecidos: sirve para saber si el mejor se destaca o si todo se parece a todo.
    struct Spread: Equatable {
        private(set) var count = 0
        private var sum = 0.0
        private var squares = 0.0
        mutating func add(_ value: Float) {
            count += 1
            sum += Double(value)
            squares += Double(value) * Double(value)
        }
        var mean: Float { count == 0 ? 0 : Float(sum / Double(count)) }
        var deviation: Float {
            guard count > 1 else { return 0 }
            let m = sum / Double(count)
            return Float(max(0, squares / Double(count) - m * m).squareRoot())
        }
    }

    /// `nil` si no es un vector usable (vacío, cero o con NaN).
    static func normalized(_ v: [Float]) -> [Float]? {
        guard !v.isEmpty else { return nil }
        let length = dot(v, v).squareRoot()
        guard length.isFinite, length > 1e-8 else { return nil }
        return v.map { $0 / length }
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        return a.withUnsafeBufferPointer { x in b.withUnsafeBufferPointer { y in raw(x, y) } }
    }

    private static func raw(_ x: UnsafeBufferPointer<Float>, _ y: UnsafeBufferPointer<Float>) -> Float {
        guard let a = x.baseAddress, let b = y.baseAddress else { return 0 }
        var out: Float = 0
        #if canImport(Accelerate)
        vDSP_dotpr(a, 1, b, 1, &out, vDSP_Length(x.count))
        #else
        for i in 0..<x.count { out += a[i] * b[i] }
        #endif
        return out
    }

    static func data(_ v: [Float]) -> Data { v.withUnsafeBufferPointer { Data(buffer: $0) } }

    static func floats(_ data: Data) -> [Float] {
        var out = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return out
    }

    /// Contra un vector guardado. `nil` si las dimensiones no coinciden.
    static func dot(_ query: [Float], _ stored: Data) -> Float? {
        guard stored.count == query.count * MemoryLayout<Float>.size else { return nil }
        return dot(query, floats(stored))
    }
}
