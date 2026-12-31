import Foundation

/// Cuánta memoria va a pedir un modelo y con qué ajustes entra. Se calcula antes de cargar, con datos del GGUF.
struct ModelShape: Equatable, Sendable {
    var fileBytes: Int64
    var layers: Int
    /// Dimensión de K y V por token y por capa (suma de cabezas KV).
    var kvPerLayer: Int
    /// Capas con ventana deslizante y el largo de esa ventana (Gemma).
    var windowLayers: Int = 0
    var window: Int = 0
    /// Capas que reutilizan la caché de otra y no suman (Gemma E2B y E4B).
    var sharedLayers: Int = 0
}

enum KVPrecision: String, Codable, Sendable { case full, compact
    /// Bytes por número: f16 = 2; q8_0 = 34 bytes cada 32 valores.
    var bytesPerValue: Double { self == .full ? 2 : 34.0 / 32.0 }
}

struct LoadPlan: Equatable, Sendable {
    var context: Int
    var precision: KVPrecision
    var batch: Int
    /// Estimado, no medido.
    var estimatedBytes: Int64

    static let margin: Int64 = 700_000_000
    static let compute: Int64 = 350_000_000

    static func kvBytes(_ shape: ModelShape, context: Int, precision: KVPrecision, batch: Int) -> Int64 {
        let own = max(0, shape.layers - shape.sharedLayers)
        let windowed = min(own, shape.windowLayers)
        let full = own - windowed
        let windowCells = shape.window > 0 ? min(context, shape.window + batch) : context
        let cells = Double(full * context + windowed * windowCells)
        return Int64(cells * Double(shape.kvPerLayer) * 2 * precision.bytesPerValue)
    }

    /// Los pesos se mapean del archivo, pero con Metal cuentan como memoria de la app: se suman enteros.
    static func total(_ shape: ModelShape, context: Int, precision: KVPrecision, batch: Int) -> Int64 {
        shape.fileBytes + kvBytes(shape, context: context, precision: precision, batch: batch) + compute
    }

    /// Prefiere respetar el contexto pedido: primero achica la precisión de la caché, después el contexto.
    /// `available` es lo que iOS dice que queda para la app. `nil` = no se sabe: se intenta lo pedido.
    static func choose(shape: ModelShape, requested: Int, trained: Int, available: Int64?, preference: KVPrecision?, bigDevice: Bool) -> LoadPlan {
        let batch = bigDevice ? 512 : 256
        let top = trained > 0 ? min(requested, trained) : requested
        var sizes = [top]
        for step in [32768, 16384, 8192, 4096, 2048] where step < top { sizes.append(step) }
        let precisions: [KVPrecision] = preference.map { [$0] } ?? [.full, .compact]
        for size in sizes {
            for precision in precisions {
                let need = total(shape, context: size, precision: precision, batch: batch)
                guard let available else { return LoadPlan(context: size, precision: precision, batch: batch, estimatedBytes: need) }
                if need + margin <= available { return LoadPlan(context: size, precision: precision, batch: batch, estimatedBytes: need) }
            }
        }
        // Ni lo mínimo entra según la cuenta. La cuenta es un estimado: se intenta igual, con lo más chico.
        let last = sizes.last ?? 2048
        let precision = preference ?? .compact
        return LoadPlan(context: last, precision: precision, batch: 256, estimatedBytes: total(shape, context: last, precision: precision, batch: 256))
    }

    /// El acelerador es un lujo: entra solo si después queda aire. Si no se sabe cuánto queda, no se arriesga un cierre por él.
    static func acceleratorFits(bytes: Int64, available: Int64) -> Bool { bytes > 0 && available >= bytes + bytes / 4 + 400_000_000 }

    /// El contexto más grande que entra cómodo, para sugerirlo en Configuración.
    static func suggestion(shape: ModelShape, trained: Int, available: Int64, choices: [Int], bigDevice: Bool) -> Int? {
        choices.sorted(by: >).first { size in
            (trained <= 0 || size <= trained) &&
                total(shape, context: size, precision: .compact, batch: bigDevice ? 512 : 256) + margin * 2 <= available
        }
    }
}

/// Corta una respuesta que quedó repitiendo lo mismo. Es raro, pero en modelos chicos y charlas largas pasa.
enum RepetitionGuard {
    static func isLooping(_ text: String) -> Bool {
        let tail = Array(text.suffix(600))
        guard tail.count >= 120 else { return false }
        for size in 12...150 {
            let times = size < 30 ? 6 : 4
            guard tail.count >= size * times else { break }
            let last = tail.suffix(size)
            guard Set(last).count > 4 else { continue }
            var repeated = true
            for step in 1..<times where !tail[(tail.count - size * (step + 1))..<(tail.count - size * step)].elementsEqual(last) { repeated = false; break }
            if repeated { return true }
        }
        return false
    }
}
