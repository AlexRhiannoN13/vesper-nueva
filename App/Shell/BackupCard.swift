import SwiftUI
import UniformTypeIdentifiers

/// Respaldo cifrado, a mano. El archivo va a donde la persona elija en Archivos; la app no lo manda a ningún lado.
struct BackupCard: View {
    @EnvironmentObject private var app: AppModel
    private enum Step: Identifiable {
        case make, open(Data)
        var id: String { if case .make = self { return "crear" }; return "abrir" }
    }
    @State private var step: Step?
    @State private var file: BackupFile?
    @State private var exporting = false
    @State private var picking = false

    var body: some View {
        VKCard(title: "Respaldo", symbol: "lock.doc", accent: VK.venus,
               caption: "Guarda charlas, textos de archivos y fichas en un archivo cifrado con una frase tuya. Las fotos y los modelos no entran. Si perdés la frase, no se puede abrir.") {
            HStack(spacing: VK.Space.s) {
                Button { step = .make } label: { Label("Crear", systemImage: "square.and.arrow.up") }
                    .buttonStyle(VKButtonStyle(primary: true))
                    .fileExporter(isPresented: $exporting, document: file, contentType: BackupFile.type, defaultFilename: "VESPER-respaldo") { result in
                        switch result {
                        case .success: app.notice = "Listo: el respaldo quedó guardado. Anotá la frase en un lugar seguro."
                        case .failure(let error): app.notice = "No se guardó el respaldo: \(error.localizedDescription)"
                        }
                        file = nil
                    }
                Button { picking = true } label: { Label("Restaurar", systemImage: "square.and.arrow.down") }
                    .buttonStyle(VKButtonStyle())
                    .fileImporter(isPresented: $picking, allowedContentTypes: [BackupFile.type, .data]) { result in
                        guard case .success(let url) = result else { return }
                        let secured = url.startAccessingSecurityScopedResource()
                        defer { if secured { url.stopAccessingSecurityScopedResource() } }
                        do { step = .open(try Data(contentsOf: url)) } catch { app.notice = "No pude leer ese archivo." }
                    }
            }
            .disabled(app.busy)
        }
        .sheet(item: $step) { step in
            switch step {
            case .make:
                PassphraseSheet(creating: true) { phrase in
                    file = BackupFile(data: try await app.makeBackup(passphrase: phrase))
                    // La hoja tiene que cerrarse antes de abrir Archivos.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { exporting = true }
                }
            case .open(let data):
                PassphraseSheet(creating: false) { phrase in app.notice = try await app.restoreBackup(data, passphrase: phrase) }
            }
        }
    }
}

private struct PassphraseSheet: View {
    @Environment(\.dismiss) private var dismiss
    var creating: Bool
    var action: (String) async throws -> Void
    @State private var phrase = ""
    @State private var again = ""
    @State private var problem = ""
    @State private var working = false

    private var ready: Bool {
        phrase.count >= BackupEnvelope.minimumPassphrase && (!creating || phrase == again) && !working
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: VK.Space.m) {
                Text(creating ? "Elegí una frase de al menos \(BackupEnvelope.minimumPassphrase) caracteres. No se guarda en ningún lado." : "Escribí la frase con la que creaste el respaldo. Lo que ya tenés no se borra: se suma lo que falte.")
                    .font(.subheadline).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                field("Frase", $phrase)
                if creating { field("La misma frase", $again) }
                if creating, !again.isEmpty, phrase != again { Text("Las frases no son iguales.").font(.footnote).foregroundStyle(VK.warn) }
                if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(VK.danger).fixedSize(horizontal: false, vertical: true) }
                Button {
                    working = true
                    problem = ""
                    Task {
                        do { try await action(phrase); dismiss() } catch { problem = (error as? VesperError)?.message ?? error.localizedDescription }
                        working = false
                    }
                } label: { Label(working ? "Trabajando…" : (creating ? "Crear respaldo" : "Restaurar"), systemImage: "lock") }
                    .buttonStyle(VKButtonStyle(primary: true))
                    .disabled(!ready)
                Spacer()
            }
            .padding(VK.Space.m)
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(creating ? "Crear respaldo" : "Restaurar respaldo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
        .interactiveDismissDisabled(working)
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        SecureField(label, text: text)
            .textContentType(.oneTimeCode)
            .foregroundStyle(VK.text)
            .padding(VK.Space.s)
            .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
    }
}
