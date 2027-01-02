import XCTest
@testable import VesperNuevaCore

final class PhoneTestTests: XCTestCase {
    private func row(_ on: Bool, _ kind: PhoneTest.Kind, tokens: Int, tps: Double) -> PhoneTest.Row {
        var m = GenerationMetrics(configuredContext: 4096, effectiveContext: 4096, memory: false, search: false, images: false,
                                  thinking: false, answerLimit: 160, thinkingLimit: 0, totalLimit: 160)
        m.generatedTokens = tokens
        m.generationTPS = tps
        m.prefillTPS = 400
        m.firstTokenMs = 1200
        m.thermalStart = 0
        m.thermalMaxObserved = on ? 1 : 0
        m.duringMinBytes = 2_000_000_000
        m.footprintSampledPeakBytes = 6_100_000_000
        if on { m.draftProposed = 50; m.draftAccepted = 40; m.draftRounds = 64 }
        return PhoneTest.Row(step: PhoneTest.Step(accelerated: on, kind: kind), metrics: m)
    }
    private let facts = PhoneTest.Facts(version: "0.21.0", phone: "iPhone18,2 · iOS 26.4", model: "Gemma 4 12B", bytes: 5_150_000_000, context: 4096,
                                        precision: "caché completa", draft: .assistant, firstLoad: 7.3, nextLoad: 0.7, charging: false)

    func testPairsShareTheSameHeat() {
        XCTAssertEqual(PhoneTest.pairs.count, 12)
        let places = { (on: Bool) in PhoneTest.pairs.enumerated().filter { $0.element.accelerated == on }.map(\.offset).reduce(0, +) }
        XCTAssertEqual(places(true), places(false))
        for i in stride(from: 0, to: 12, by: 2) {
            XCTAssertEqual(PhoneTest.pairs[i].kind, PhoneTest.pairs[i + 1].kind)
            XCTAssertNotEqual(PhoneTest.pairs[i].accelerated, PhoneTest.pairs[i + 1].accelerated)
        }
        XCTAssertEqual(PhoneTest.steps(compares: false).count, 3)
    }

    /// Lo que pasó con la prueba vieja en el iPhone de Alex: el teléfono arranca rápido y se frena, y el acelerador no hace nada.
    func testASlowingPhoneIsNotAnImprovement() {
        let speeds = (0..<12).map { 7.0 + 2.2 * pow(0.8, Double($0)) }
        let rows = zip(PhoneTest.pairs, speeds).map { row($0.accelerated, $0.kind, tokens: 160, tps: $1) }
        XCTAssertTrue(PhoneTest.report(rows, facts: facts).contains("Sin diferencia clara"), PhoneTest.report(rows, facts: facts))
    }

    func testSpeedIsTokensOverTime() {
        // 100 a 10 y 100 a 20: 200 tokens en 15 segundos, no 15 por segundo.
        XCTAssertEqual(PhoneTest.speed([row(true, .chat, tokens: 100, tps: 10), row(true, .chat, tokens: 100, tps: 20)])!, 200.0 / 15, accuracy: 0.001)
        XCTAssertNil(PhoneTest.speed([]))
    }

    func testReportSaysWhatWasMeasured() {
        let rows = PhoneTest.pairs.map { row($0.accelerated, $0.kind, tokens: 160, tps: $0.accelerated ? 12 : 10) }
        var known = facts
        known.gpu.read("ggml_metal_library_compile_all: loaded 9 libraries from embedded data in 4.123 sec (max single = 2.000 sec)\n")
        known.gpu.read("ggml_metal_device_init: has tensor            = true\n")
        known.rounds = "0: 140, 1: 150"
        known.gpu.read("otra línea cualquiera in 99 sec")
        let text = PhoneTest.report(rows, facts: known)
        XCTAssertTrue(text.contains("Total: 12,0 / 10,0"), text)
        XCTAssertTrue(text.contains("Acá suma: +20 %"), text)
        XCTAssertTrue(text.contains("Charla: 12,0 / 10,0 · acertó 80 de 100, 2,5 por vuelta"), text)
        XCTAssertTrue(text.contains("según cuántas propone: 0: 140, 1: 150"), text)
        XCTAssertTrue(text.contains("Gemma 4 12B · 5,15 GB"), text)
        XCTAssertTrue(text.contains("Cargar el modelo: 7,3 s la primera vez, 0,7 s después"), text)
        XCTAssertTrue(text.contains("GPU: preparar sus funciones, 4,1 s; aceleradores neuronales, sí"), text)
        XCTAssertTrue(text.contains("normal al empezar, templado como máximo"), text)
        XCTAssertFalse(text.contains("N/D"), text)
        let slower = PhoneTest.report(PhoneTest.pairs.map { row($0.accelerated, $0.kind, tokens: 160, tps: $0.accelerated ? 9 : 10) }, facts: facts)
        XCTAssertTrue(slower.contains("Acá resta: −10 %"), slower)
    }

    func testWithoutAcceleratorThereIsNothingToCompare() {
        var alone = facts
        alone.draft = .echo
        alone.nextLoad = nil
        let text = PhoneTest.report(PhoneTest.steps(compares: false).map { row(true, $0.kind, tokens: 160, tps: 8) }, facts: alone)
        XCTAssertTrue(text.contains("Total: 8,0\n"), text)
        XCTAssertTrue(text.contains("no tiene puesto"), text)
        XCTAssertFalse(text.contains("suma") || text.contains(" / "), text)
    }

    func testEveryGemmaHasItsAccelerator() {
        XCTAssertEqual(ModelCatalog.accelerator(for: "ab12-gemma-4-12B-it-IQ3_XXS.gguf")?.file, "mtp-gemma-4-12B-it-Q4_0.gguf")
        XCTAssertEqual(ModelCatalog.accelerator(for: "gemma-4-e2b-it-Q4_K_M.gguf")?.role, .accelerator)
        XCTAssertNil(ModelCatalog.accelerator(for: "Qwen3.5-9B-Q4_K_M.gguf"))
    }

    func testMissingNumbersAreNotInvented() {
        XCTAssertTrue(PhoneTest.report([], facts: facts).contains("Total: N/D / N/D"))
        XCTAssertTrue(PhoneTest.report([], facts: facts).contains("No alcanza"))
    }
}
