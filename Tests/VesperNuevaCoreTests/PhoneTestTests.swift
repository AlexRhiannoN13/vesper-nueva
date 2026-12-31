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
        if on { m.draftProposed = 50; m.draftAccepted = 40 }
        return PhoneTest.Row(step: PhoneTest.Step(accelerated: on, kind: kind), metrics: m)
    }
    private let facts = PhoneTest.Facts(version: "0.13.0", phone: "iPhone18,2 · iOS 26.4", model: "Gemma 4 12B", bytes: 5_150_000_000, context: 4096,
                                        precision: "caché completa", draft: .assistant, loadOn: 4.2, loadOff: 3.9, charging: false)

    func testOrderBalancesHeat() {
        XCTAssertEqual(PhoneTest.steps.count, 12)
        // Con y sin acelerador, en promedio, corren en el mismo momento de la prueba.
        let places = { (on: Bool) in PhoneTest.steps.enumerated().filter { $0.element.accelerated == on }.map(\.offset).reduce(0, +) }
        XCTAssertEqual(places(true), places(false))
        for kind in PhoneTest.Kind.allCases { XCTAssertEqual(PhoneTest.steps.filter { $0.kind == kind && $0.accelerated }.count, 2) }
    }

    func testSpeedIsTokensOverTime() {
        // 100 a 10 y 100 a 20: 200 tokens en 15 segundos, no 15 por segundo.
        XCTAssertEqual(PhoneTest.speed([row(true, .chat, tokens: 100, tps: 10), row(true, .chat, tokens: 100, tps: 20)])!, 200.0 / 15, accuracy: 0.001)
        XCTAssertNil(PhoneTest.speed([]))
    }

    func testReportSaysWhatWasMeasured() {
        let rows = PhoneTest.steps.map { row($0.accelerated, $0.kind, tokens: 160, tps: $0.accelerated ? 12 : 10) }
        let text = PhoneTest.report(rows, facts: facts)
        XCTAssertTrue(text.contains("Total: 12,0 / 10,0 (+20 %)"), text)
        XCTAssertTrue(text.contains("Acertó 240 de 300"), text)
        XCTAssertTrue(text.contains("Gemma 4 12B · 5,15 GB"), text)
        XCTAssertTrue(text.contains("normal al empezar, templado como máximo"), text)
        XCTAssertFalse(text.contains("N/D"), text)
        let slower = PhoneTest.report(PhoneTest.steps.map { row($0.accelerated, $0.kind, tokens: 160, tps: $0.accelerated ? 9 : 10) }, facts: facts)
        XCTAssertTrue(slower.contains("(−10 %)"), slower)
    }

    func testMissingNumbersAreNotInvented() {
        XCTAssertTrue(PhoneTest.report([], facts: facts).contains("Total: N/D / N/D"))
    }
}
