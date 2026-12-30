import Foundation

/// Independiente de ChatArchive. Sin texto libre, nombres de archivos, fechas ni IDs del chat.
struct GenerationMetrics: Encodable, Sendable {
    enum End: String, Encodable, Sendable { case stop, length, context, cancelled, background, repeticion, failed }
    let id = UUID()
    let schema = 3
    let configuredContext: Int
    let effectiveContext: Int
    let memory: Bool
    let search: Bool
    let images: Bool
    let thinking: Bool
    let answerLimit: Int
    let thinkingLimit: Int
    let totalLimit: Int
    var droppedMessages: Int?
    var end: End = .failed
    var promptTokens: Int?
    var reusedTokens: Int?
    var evaluatedTokens: Int?
    var generatedTokens: Int?
    var firstTokenMs: Double?
    var prefillMs: Double?
    var prefillTPS: Double?
    var generationTPS: Double?
    var beforeBytes: Int64?
    var duringMinBytes: Int64?
    var afterBytes: Int64?
    var footprintSampledPeakBytes: UInt64?
    var thermalStart: Int?
    var thermalMaxObserved: Int?
    var thermalEnd: Int?
    var duringSamples = 0
    /// 0.11: cómo quedó armada la caché en esta carga.
    var kvPrecision: String?
    /// 0.11: el turno anterior quedó procesado de antemano, con la app quieta.
    var settledBefore: Bool?
    var checkpointRestored: Bool?
    /// 0.12: borrador usado, cuántos tokens propuso, cuántos acertó y en cuántas vueltas se escribió.
    var draftKind: String?
    var draftProposed: Int?
    var draftAccepted: Int?
    var draftRounds: Int?

    mutating func prefilled(tokens: Int, reused: Int, milliseconds: Double) {
        promptTokens = tokens
        reusedTokens = reused
        evaluatedTokens = tokens - reused
        prefillMs = milliseconds
        if milliseconds > 0 { prefillTPS = Double(tokens - reused) * 1000 / milliseconds }
    }

    mutating func observe(available: Int64, thermal: Int?, footprint: UInt64?, during: Bool) {
        if during {
            duringSamples += 1
            duringMinBytes = min(duringMinBytes ?? available, available)
        }
        if let thermal { thermalMaxObserved = max(thermalMaxObserved ?? thermal, thermal) }
        if let footprint { footprintSampledPeakBytes = max(footprintSampledPeakBytes ?? footprint, footprint) }
    }

    static func export(_ rows: [Self]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(rows)
    }
}
