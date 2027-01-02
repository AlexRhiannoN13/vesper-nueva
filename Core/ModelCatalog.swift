import Foundation

/// Archivos que se pueden bajar desde la app, fijados por SHA-256. Son los mismos que se midieron en Tools/MotorCheck.
struct CatalogItem: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable { case chat, accelerator, memory }
    var id: String { sha256 }
    var role: Role
    var name: String
    var note: String
    var repo: String
    /// La versión exacta del repositorio: si el autor sube otra, esta dirección sigue dando el archivo que se probó.
    var commit: String
    var file: String
    /// Aproximado, para avisar. Lo que decide es el SHA-256.
    var bytes: Int64
    var sha256: String
    var license: String

    /// Siempre el sitio de Hugging Face, por https.
    var url: URL? { URL(string: "https://huggingface.co/\(repo)/resolve/\(commit)/\(file)") }
    var page: URL? { URL(string: "https://huggingface.co/\(repo)") }
    var fileName: String { (file as NSString).lastPathComponent }
}

enum ModelCatalog {
    static let items: [CatalogItem] = [
        CatalogItem(role: .chat, name: "Gemma 4 E2B", note: "El más rápido y el que menos calienta. Para charla corta y pedidos.",
                    repo: "unsloth/gemma-4-E2B-it-qat-GGUF", commit: "66a399f68ddd113b06dff02fca9523e55465d11d", file: "gemma-4-E2B-it-qat-UD-Q4_K_XL.gguf", bytes: 2_620_000_000,
                    sha256: "e531007218dfab990486a5de7676a6932d6ea8dea233d1f698d7c21cf8a16889", license: "Apache-2.0"),
        CatalogItem(role: .accelerator, name: "Acelerador de Gemma 4 E2B", note: "Va con el E2B.",
                    repo: "unsloth/gemma-4-E2B-it-qat-GGUF", commit: "66a399f68ddd113b06dff02fca9523e55465d11d", file: "MTP/mtp-gemma-4-E2B-it-Q4_0.gguf", bytes: 59_000_000,
                    sha256: "586f2460b909008640981ec34060aa864e03c144fbabfb3173c4335087e4aae0", license: "Apache-2.0"),
        CatalogItem(role: .chat, name: "Gemma 4 E4B", note: "El equilibrio: escribe bien y sigue siendo ágil.",
                    repo: "unsloth/gemma-4-E4B-it-qat-GGUF", commit: "8c5a9e4fd5482e2be20fe0bf013b4c262a8f4265", file: "gemma-4-E4B-it-qat-UD-Q4_K_XL.gguf", bytes: 4_216_000_000,
                    sha256: "df0fd4ee07072c607c29a0a1cb4f98918426cca12f45a2776bdd6ee6d09a4de3", license: "Apache-2.0"),
        CatalogItem(role: .accelerator, name: "Acelerador de Gemma 4 E4B", note: "Va con el E4B.",
                    repo: "unsloth/gemma-4-E4B-it-qat-GGUF", commit: "8c5a9e4fd5482e2be20fe0bf013b4c262a8f4265", file: "MTP/mtp-gemma-4-E4B-it-Q4_0.gguf", bytes: 60_000_000,
                    sha256: "423074e537504b4f9ec5eafed5c639fac82c96631626efccacdd3c4039b20605", license: "Apache-2.0"),
        CatalogItem(role: .chat, name: "Gemma 4 12B", note: "El que mejor razona de los tres, y el más lento.",
                    repo: "bartowski/gemma-4-12B-it-GGUF", commit: "2ae7d41be21ca62de00a2d320ee9cec50daa3aa6", file: "gemma-4-12B-it-IQ3_XXS.gguf", bytes: 5_150_000_000,
                    sha256: "3a85fa01d72d3f5c30c4ae723f6a42e8ad0f6d4df366776b9628e1135e06f4c3", license: "Apache-2.0"),
        CatalogItem(role: .accelerator, name: "Acelerador de Gemma 4 12B", note: "Va con el 12B.",
                    repo: "bartowski/gemma-4-12B-it-GGUF", commit: "2ae7d41be21ca62de00a2d320ee9cec50daa3aa6", file: "mtp-gemma-4-12B-it-Q4_0.gguf", bytes: 323_000_000,
                    sha256: "2fd5d63c1d303215deb0d045c6fcd34960217d3076ba1743ddcf3cf816b95590", license: "Apache-2.0"),
        CatalogItem(role: .memory, name: "Memoria por significado", note: "Encuentra recuerdos aunque se digan con otras palabras.",
                    repo: "bartowski/granite-embedding-278m-multilingual-GGUF", commit: "61fba13303a369d52a088ccb745be93ecc2034f3", file: "granite-embedding-278m-multilingual-Q8_0.gguf", bytes: 303_000_000,
                    sha256: "b8b3ebc5f98d179493adf28e6e9e16508766ed85b72cedfbd9bc1540c4905a23", license: "Apache-2.0")
    ]

    /// El acelerador probado para este archivo de Gemma 4, si hay uno de su tamaño.
    static func accelerator(for fileName: String) -> CatalogItem? {
        items.first { item in
            item.role == .accelerator && ["E2B", "E4B", "12B"].contains { item.file.contains($0) && fileName.localizedCaseInsensitiveContains($0) }
        }
    }

    static func item(_ sha: String) -> CatalogItem? { items.first { $0.sha256 == sha } }
}
