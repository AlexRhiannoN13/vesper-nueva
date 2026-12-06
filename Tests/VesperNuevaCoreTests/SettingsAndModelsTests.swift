import XCTest
@testable import VesperNuevaCore

final class SettingsTests: XCTestCase {
    func testDefaults() {
        let s = EngineSettings()
        XCTAssertEqual(s.contextSize, 4096)
        XCTAssertEqual(s.maxOutputTokens, 1024)
        XCTAssertTrue(s.gpu)
        XCTAssertEqual(s, s.clamped())
    }

    func testClamping() {
        var s = EngineSettings(contextSize: 5000, maxOutputTokens: 99999, temperature: 9, gpu: false)
        s = s.clamped()
        XCTAssertEqual(s.contextSize, 4096)
        XCTAssertEqual(s.maxOutputTokens, 2048, "Nunca más de la mitad del contexto")
        XCTAssertEqual(s.temperature, 1.5)
        var t = EngineSettings(contextSize: 2048, maxOutputTokens: 10, temperature: .nan)
        t = t.clamped()
        XCTAssertEqual(t.maxOutputTokens, 128)
        XCTAssertEqual(t.temperature, 0.8)
        XCTAssertEqual(EngineSettings(temperature: -1).clamped().temperature, 0)
    }

    func testPersistence() {
        let defaults = UserDefaults(suiteName: "vn-test-\(UUID().uuidString)")!
        XCTAssertEqual(EngineSettings.load(defaults), EngineSettings())
        var s = EngineSettings()
        s.contextSize = 8192
        s.temperature = 0.33
        s.customNote = "Nota ficticia"
        s.save(defaults)
        XCTAssertEqual(EngineSettings.load(defaults), s)
    }

    func testLoadKeyChangesOnlyWithLoadParams() {
        var a = EngineSettings()
        let key = a.loadKey
        a.temperature = 0.2
        a.maxOutputTokens = 512
        XCTAssertEqual(a.loadKey, key)
        a.gpu = false
        XCTAssertNotEqual(a.loadKey, key)
    }

    func testByteFormat() {
        XCTAssertEqual(ByteFormat.short(5_150_000_000), "5,15 GB")
        XCTAssertEqual(ByteFormat.short(812_000_000), "812 MB")
    }
}

final class ModelRegistryTests: XCTestCase {
    private func e(_ id: String, _ name: String, arch: String = "gemma4", size: String? = nil, file: String? = nil) -> ModelEntry {
        ModelEntry(id: id, name: name, fileName: file ?? "\(id)-\(name).gguf", architecture: arch, sizeLabel: size)
    }

    func testDefaultIsE4BWhenNothingChosen() {
        var r = ModelRegistry()
        r.entries = [e("a", "Gemma 4 12B It", size: "12B"), e("b", "Gemma 4 E4B It", size: "E4B"), e("c", "Qwen3 4B", arch: "qwen3")]
        XCTAssertEqual(r.activeEntry(exists: { _ in true })?.id, "b")
    }

    func testChosenModelWins() throws {
        var r = ModelRegistry()
        try r.add(e("b", "Gemma 4 E4B It"))
        try r.add(e("a", "Gemma 4 12B It"))
        XCTAssertEqual(r.activeID, "b", "El primero importado queda activo")
        try r.setActive("a")
        XCTAssertEqual(r.activeEntry(exists: { _ in true })?.id, "a")
        XCTAssertThrowsError(try r.setActive("zzz"))
    }

    func testMissingFileFallsBack() throws {
        var r = ModelRegistry()
        try r.add(e("a", "Gemma 4 12B It"))
        try r.add(e("b", "Gemma 4 E4B It"))
        try r.setActive("a")
        XCTAssertEqual(r.activeEntry(exists: { $0.id != "a" })?.id, "b")
        XCTAssertNil(r.activeEntry(exists: { _ in false }))
    }

    func testRemoveClearsActive() throws {
        var r = ModelRegistry()
        try r.add(e("a", "Uno"))
        XCTAssertEqual(r.remove("a")?.id, "a")
        XCTAssertNil(r.activeID)
        XCTAssertNil(r.remove("a"))
    }

    func testRenameValidation() throws {
        var r = ModelRegistry()
        try r.add(e("a", "Uno"))
        try r.rename("a", to: "  Mi Gemma  ")
        XCTAssertEqual(r.entries[0].name, "Mi Gemma")
        XCTAssertThrowsError(try r.rename("a", to: "   "))
        XCTAssertThrowsError(try r.rename("a", to: String(repeating: "x", count: 81)))
    }

    func testSafeFileNames() {
        XCTAssertEqual(ModelRegistry.safeFileName("gemma-4-12b-it-IQ3_XXS.gguf"), "gemma-4-12b-it-IQ3_XXS.gguf")
        XCTAssertEqual(ModelRegistry.safeFileName("../../ñandú modelo.gguf"), "and__modelo.gguf", "Sin rutas ni caracteres raros")
        XCTAssertEqual(ModelRegistry.safeFileName("ññ.gguf"), "modelo.gguf")
        XCTAssertTrue(ModelRegistry.newFileName(for: "x.gguf", id: "abcdef12").hasPrefix("abcdef-"))
    }

    func testValidateForChat() {
        XCTAssertNoThrow(try ModelRegistry.validateForChat(GGUFInfo(architecture: "gemma4")))
        XCTAssertThrowsError(try ModelRegistry.validateForChat(GGUFInfo(architecture: "gemma4", generalType: "adapter")))
        XCTAssertThrowsError(try ModelRegistry.validateForChat(GGUFInfo(architecture: "clip")))
        XCTAssertThrowsError(try ModelRegistry.validateForChat(GGUFInfo(architecture: "bert")))
    }

    func testDiskCheckHasNoSizeCap() {
        // 20 GB con 30 GB libres: entra. Ningún tope por tamaño de archivo.
        XCTAssertNoThrow(try DiskSpace.check(bytes: 20_000_000_000, free: 30_000_000_000))
        XCTAssertThrowsError(try DiskSpace.check(bytes: 5_150_000_000, free: 5_200_000_000)) { error in
            XCTAssertEqual((error as? VesperError)?.code, "sin_espacio")
        }
        XCTAssertNoThrow(try DiskSpace.check(bytes: 5, free: nil))
    }

    func testRegistryPersistence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString)/models.json")
        var r = ModelRegistry()
        var entry = e("a", "Gemma 4 E4B It")
        entry.addedAt = Date(timeIntervalSince1970: 1_800_000_000)   // ISO 8601 guarda segundos enteros
        try r.add(entry)
        try r.save(to: url)
        XCTAssertEqual(ModelRegistry.load(from: url), r)
    }

    func testGGUFHeaderReader() throws {
        // Cabecera GGUF v3 armada a mano (sin tensores): arquitectura, nombre, tamaño y tipo de archivo.
        var d = Data("GGUF".utf8)
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u64(_ v: UInt64) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 8)) }
        func str(_ s: String) { u64(UInt64(s.utf8.count)); d.append(Data(s.utf8)) }
        u32(3); u64(0); u64(4)
        str("general.architecture"); u32(8); str("gemma4")
        str("general.name"); u32(8); str("Gemma 4 E4B It")
        str("general.size_label"); u32(8); str("E4B")
        str("general.file_type"); u32(4); u32(15)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString).gguf")
        try d.write(to: url)
        let info = try GGUFReader.read(url)
        XCTAssertEqual(info.architecture, "gemma4")
        XCTAssertEqual(info.kind, "base")
        let entry = ModelRegistry.entry(id: "x", originalName: url.lastPathComponent, fileName: "x.gguf", bytes: Int64(d.count), info: info)
        XCTAssertEqual(entry.name, "Gemma 4 E4B It")
        XCTAssertEqual(entry.quantization, "Q4_K_M")
        XCTAssertEqual(entry.family, .gemma4(edge: true))
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString).gguf")
        try Data("NOPE1234".utf8).write(to: bad)
        XCTAssertThrowsError(try GGUFReader.read(bad))
    }
}
