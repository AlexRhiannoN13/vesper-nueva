import CommonCrypto
import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Cifra y abre respaldos. AES-256-GCM con una clave sacada de la frase de la persona (PBKDF2-SHA256).
/// La frase no se guarda en ningún lado: sin ella, el respaldo no se abre.
enum BackupBox {
    static let rounds: UInt32 = 600_000

    static func seal(_ content: BackupContent, passphrase: String) throws -> Data {
        guard passphrase.count >= BackupEnvelope.minimumPassphrase else {
            throw VesperError("frase_corta", "La frase tiene que tener al menos \(BackupEnvelope.minimumPassphrase) caracteres.")
        }
        var salt = Data(count: BackupEnvelope.saltSize)
        let made = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, BackupEnvelope.saltSize, $0.baseAddress!) }
        guard made == errSecSuccess else { throw VesperError("respaldo", "iOS no dio números al azar para cifrar.") }
        var envelope = BackupEnvelope(rounds: rounds, salt: salt, sealed: Data())
        let secret = try derive(passphrase, envelope)
        let box = try AES.GCM.seal(try content.encoded(), using: secret, authenticating: envelope.header)
        guard let sealed = box.combined else { throw VesperError("respaldo", "No se pudo cifrar el respaldo.") }
        envelope.sealed = sealed
        return envelope.encoded()
    }

    static func open(_ data: Data, passphrase: String) throws -> BackupContent {
        let envelope = try BackupEnvelope.decode(data)
        let secret = try derive(passphrase, envelope)
        let plain: Data
        do { plain = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: secret, authenticating: envelope.header) } catch {
            throw VesperError("frase_incorrecta", "No se abrió: la frase no es esa, o el archivo está dañado.")
        }
        return try BackupContent.decode(plain)
    }

    private static func derive(_ passphrase: String, _ envelope: BackupEnvelope) throws -> SymmetricKey {
        // La misma frase escrita con otro teclado (acentos compuestos) tiene que dar la misma clave.
        let secret = Array(passphrase.precomposedStringWithCanonicalMapping.utf8).map { Int8(bitPattern: $0) }
        let salt = [UInt8](envelope.salt)
        var out = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), envelope.rounds, &out, out.count)
        guard status == kCCSuccess else { throw VesperError("respaldo", "No se pudo preparar la clave del respaldo.") }
        return SymmetricKey(data: out)
    }
}

struct BackupFile: FileDocument {
    static let type = UTType(exportedAs: "com.redskystudios.vespernueva.respaldo", conformingTo: .data)
    static var readableContentTypes: [UTType] { [type, .data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
