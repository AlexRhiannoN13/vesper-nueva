import Foundation
import Network
import Security

/// Las claves de los proveedores. Viven solo en el Llavero de este iPhone: no van a iCloud, ni al respaldo, ni a ningún registro.
enum ProviderKeys {
    private static let service = "com.redskystudios.vespernueva.proveedores"

    private static func query(_ place: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: place]
    }

    /// Reemplaza la que hubiera. Si no se puede guardar, queda la anterior.
    static func save(_ value: String, for provider: ProviderConfig) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Un salto de línea pegado en el medio rompería el pedido.
        guard let place = provider.keyPlace, clean.count >= 4, clean.count <= 600, clean.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 }) else { return false }
        let fresh: [String: Any] = [kSecValueData as String: Data(clean.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(place) as CFDictionary, fresh as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query(place).merging(fresh) { _, new in new }
        item[kSecAttrSynchronizable as String] = false
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// Borra la de este lugar y las de direcciones anteriores del mismo proveedor.
    static func clear(_ provider: ProviderConfig) {
        if let place = provider.keyPlace { SecItemDelete(query(place) as CFDictionary) }
        let all: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var found: CFTypeRef?
        guard SecItemCopyMatching(all as CFDictionary, &found) == errSecSuccess, let list = found as? [[String: Any]] else { return }
        for account in list.compactMap({ $0[kSecAttrAccount as String] as? String }) where account.hasPrefix(provider.id + "|") { SecItemDelete(query(account) as CFDictionary) }
    }

    static func value(for provider: ProviderConfig) -> String? {
        guard let place = provider.keyPlace else { return nil }
        var ask = query(place)
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(ask as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Sin leer la clave.
    static func has(_ provider: ProviderConfig) -> Bool {
        guard let place = provider.keyPlace else { return false }
        return SecItemCopyMatching(query(place) as CFDictionary, nil) == errSecSuccess
    }
}

/// ¿Hay red? Solo mira el estado del iPhone: no llama a nadie.
final class Reach: ObservableObject {
    @Published private(set) var connected = true
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            DispatchQueue.main.async { if self?.connected != up { self?.connected = up } }
        }
        monitor.start(queue: DispatchQueue(label: "vesper.red"))
    }
    deinit { monitor.cancel() }
}
