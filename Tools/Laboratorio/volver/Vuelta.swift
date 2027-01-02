import XCTest
@testable import VesperNuevaCore

/// Con el código de una versión anterior: abre lo que escribió la nueva, lo usa y lo guarda de nuevo (volver.sh).
final class VolverTests: XCTestCase {
    private var place: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOLVER"] ?? "/tmp/volver") }
    private func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T { try JSONDecoder().decode(type, from: Data(contentsOf: place.appendingPathComponent(name))) }

    func testLeer() throws {
        let settings = try read(HybridSettings.self, "hibrido.json")
        XCTAssertTrue(settings.online)
        XCTAssertEqual(settings.mode, .manual)
        XCTAssertEqual(settings.picked, ModelRef(provider: "anthropic", model: "claude-opus-5-6"))
        XCTAssertEqual(settings.budget.monthly, .usd(90))
        let claude = try XCTUnwrap(settings.provider("anthropic"))
        XCTAssertTrue(claude.enabled && claude.share.memory)

        XCTAssertNoThrow(try read(ImageGenSettings.self, "imagenes.json"))
        XCTAssertEqual(ImageGallery.load(place.appendingPathComponent("galeria.json")).items.count, 2)

        let book = try SpendLedger(path: place.appendingPathComponent("hibrido.sqlite").path)
        XCTAssertEqual(book.funds("anthropic").count, 1)
        XCTAssertEqual(book.month("anthropic").cost, .usd(0.03))
        guard case .success(let ticket) = book.reserve(claude, model: "claude-opus-5-6", ceiling: .usd(0.1), settings: settings, thread: nil, message: nil) else { return XCTFail("la anterior no puede apartar") }
        book.settle(ticket, state: .counted, cost: .usd(0.02), use: TokenUse(input: 10, output: 10))
        XCTAssertEqual(book.month("anthropic").cost, .usd(0.05))

        let chats = try ChatDatabase(path: place.appendingPathComponent(ChatDatabase.fileName).path)
        var archive = try chats.loadEverything()
        XCTAssertEqual(archive.active?.messages.map(\.text), ["Mirá este PDF", "Dice **esto**."])
        XCTAssertEqual(archive.active?.messages.last?.route?.provider, "Anthropic")
        XCTAssertEqual(archive.active?.messages.first?.files?.first?.name, "x.pdf")
        let before = archive
        archive.append(ChatMessage(id: "u2", role: .user, text: "Escrito en la anterior"))
        try chats.apply(ArchiveDiff.changes(from: before, to: archive))
        try JSONEncoder().encode(settings).write(to: place.appendingPathComponent("hibrido.json"))
    }
}
