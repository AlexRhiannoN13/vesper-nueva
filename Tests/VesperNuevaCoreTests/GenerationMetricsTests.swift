import XCTest
@testable import VesperNuevaCore

final class GenerationMetricsTests: XCTestCase {
    private func makeRow() -> GenerationMetrics {
        GenerationMetrics(configuredContext: 8192, effectiveContext: 4096, memory: true,
                          search: false, images: false, thinking: false, answerLimit: 220,
                          thinkingLimit: 0, totalLimit: 220)
    }

    func testCountsOnlyEvaluatedSuffix() {
        var row = makeRow()
        row.prefilled(tokens: 920, reused: 900, milliseconds: 500)
        XCTAssertEqual(row.evaluatedTokens, 20)
        XCTAssertEqual(row.reusedTokens, 900)
        XCTAssertEqual(row.prefillTPS, 40)
        var second = makeRow()
        second.prefilled(tokens: 100, reused: 0, milliseconds: 0)
        XCTAssertNil(second.prefillTPS)
        XCTAssertNotEqual(row.id, second.id)
    }

    func testExtremaAreSamplesNotBeforeAfterDeltas() {
        var row = makeRow()
        row.observe(available: 1, thermal: 0, footprint: 100, during: false)
        row.observe(available: 20, thermal: 2, footprint: 300, during: true)
        row.observe(available: 30, thermal: 1, footprint: nil, during: true)
        row.observe(available: 5, thermal: 0, footprint: 50, during: false)
        XCTAssertEqual(row.thermalMaxObserved, 2)
        XCTAssertEqual(row.footprintSampledPeakBytes, 300)
        XCTAssertEqual(row.duringMinBytes, 20)
        XCTAssertEqual(row.duringSamples, 2)
    }

    func testExportDoesNotSerializeSessionOrInventUnavailableValues() throws {
        let data = try GenerationMetrics.export([makeRow()])
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(Set(row.keys), ["schema", "id", "configuredContext", "effectiveContext",
            "memory", "search", "images", "thinking", "answerLimit", "thinkingLimit",
            "totalLimit", "end", "duringSamples"])
        XCTAssertEqual(row["answerLimit"] as? Int, 220)
        XCTAssertEqual(row["effectiveContext"] as? Int, 4096)
    }
}
