import SwiftUI

/// Conectar un modelo que corre en la PC. Queda como un proveedor más, sin costo.
struct PCSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    var made: (String) -> Void
    @State private var server = PCServer.ollama
    @State private var host = ""
    @State private var key = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Programa", selection: $server) { ForEach(PCServer.allCases) { Text($0.title).tag($0) } }
                    TextField("Dirección de la PC, como 192.168.0.10", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).accessibilityIdentifier("direccion-pc")
                    SecureField("Clave, si le pusiste una", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text(server.setup) }
                Section {
                    Text("En tu casa alcanza con estar en la misma red. Para usarla desde afuera, poné la PC y el iPhone en una VPN como Tailscale, o publicala con https y clave. VESPER no manda nada a una dirección de internet sin https.")
                        .font(.footnote).foregroundStyle(VK.muted)
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(VK.warn) }
            }
            .scrollContentBackground(.hidden).background(VK.bg.ignoresSafeArea())
            .navigationTitle("Conectar tu PC").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Conectar") { connect() }.disabled(host.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func connect() {
        do {
            var fresh = ProviderConfig(kind: .custom, name: server == .other ? "Mi PC" : "Mi PC, con \(server.title)", address: try server.address(host))
            fresh.billing = .own
            fresh.enabled = true
            app.hybrid.providers.append(fresh)
            if !key.isEmpty, !app.saveKey(key, for: fresh.id) { app.notice = "No pude guardar la clave: cargala en la ficha." } else if key.isEmpty, app.hybrid.online { app.verify(fresh.id) }
            dismiss()
            made(fresh.id)
        } catch { problem = (error as? VesperError)?.message ?? "Esa dirección no sirve." }
    }
}
