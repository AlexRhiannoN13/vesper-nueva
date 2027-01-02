import XCTest
@testable import VesperNuevaCore

/// Escribe en disco lo que guarda esta versión, con todo lo nuevo prendido, para abrirlo con una anterior (volver.sh).
final class VolverTests: XCTestCase {
    private var place: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOLVER"] ?? "/tmp/volver") }

    func testEscribir() throws {
        var settings = HybridSettings()
        settings.online = true
        settings.mode = .manual
        settings.picked = ModelRef(provider: "anthropic", model: "claude-opus-5-6")
        settings.budget.monthly = .usd(90)
        settings.voiceInLocal = true
        settings.eleven.budget.monthly = .usd(3)
        let at = try XCTUnwrap(settings.providers.firstIndex { $0.id == "anthropic" })
        settings.providers[at].enabled = true
        settings.providers[at].share.photos = true
        settings.providers[at].share.originals = true
        settings.providers[at].share.memory = true
        settings.providers[at].tools = ["claude-opus-5-6": Array(NativeTool.allCases)]
        settings.providers[at].efforts = ["claude-opus-5-6": .max]
        try JSONEncoder().encode(settings).write(to: place.appendingPathComponent("hibrido.json"))

        var images = ImageGenSettings.factory(fluxKey: true, apple: true)
        images.outside = MediaOrder(.grokImage); images.clip = MediaOrder(.grokVideoLite)
        try JSONEncoder().encode(images).write(to: place.appendingPathComponent("imagenes.json"))
        var gallery = ImageGallery()
        gallery.add(GalleryItem(file: "a.jpg", prompt: "Un faro", generator: .flux, width: 1, height: 1, at: Date(), by: "Grok Imagine 2", cost: .usd(0.04)))
        gallery.add(GalleryItem(file: "b.mp4", prompt: "Olas", generator: .flux, width: 0, height: 0, at: Date(), by: "Grok Video", video: true, cost: .usd(0.1)))
        gallery.save(place.appendingPathComponent("galeria.json"))

        let book = try SpendLedger(path: place.appendingPathComponent("hibrido.sqlite").path)
        try book.save(Fund(id: "f", provider: "anthropic", kind: .monthly, label: "Crédito mensual", amount: .usd(100), starts: Date().addingTimeInterval(-3600)))
        guard case .success(let ticket) = book.reserve(settings.providers[at], model: "claude-opus-5-6", ceiling: .usd(0.1), settings: settings, thread: nil, message: nil, task: "t1", agent: "director") else { return XCTFail("no apartó") }
        book.settle(ticket, state: .counted, cost: .usd(0.03), use: TokenUse(input: 1000, output: 100, used: [NativeTool.allCases[0]: 1]))

        let chats = try ChatDatabase(path: place.appendingPathComponent(ChatDatabase.fileName).path)
        var archive = ChatArchive()
        archive.append(ChatMessage(id: "u1", role: .user, text: "Mirá este PDF", files: [ChatFile(name: "x.pdf", pages: 3, text: "texto", keptChars: 5, totalChars: 5, original: "x-entero.pdf")]))
        var sent = SentReceipt(); sent.files = 1; sent.photos = 2; sent.originals = 1
        archive.append(ChatMessage(id: "a1", role: .assistant, text: "Dice **esto**.", sources: [SearchSource(id: "s", title: "T", url: "https://a.example.com")],
                                   route: RouteStamp(mode: .manual, outside: true, provider: "Anthropic", model: "Claude Opus 5.6", cost: .usd(0.03), sent: sent)))
        try chats.apply(ArchiveDiff.changes(from: ChatArchive(), to: archive))
    }
}
