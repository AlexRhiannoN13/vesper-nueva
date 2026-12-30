import SwiftUI
import UniformTypeIdentifiers

private struct MeasurementFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(_ rows: [GenerationMetrics]) throws { data = try GenerationMetrics.export(rows) }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct GenerationMonitor: View {
    @EnvironmentObject private var app: AppModel
    @State private var file: MeasurementFile?
    @State private var exporting = false
    @State private var failed = false

    var body: some View {
        Toggle("Medir generaciones", isOn: $app.measureGenerations).disabled(app.busy)
        Text("Solo esta sesión. Exportá antes de cerrar la app. N/D indica una medición no disponible.")
            .font(.caption).foregroundStyle(VK.muted)
        if let last = app.measurements.last {
            DisclosureGroup("Última generación") {
                Text(summary(last)).font(.caption.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            Button("Exportar JSON (\(app.measurements.count))") {
                do {
                    file = try MeasurementFile(app.measurements)
                    exporting = true
                } catch { failed = true }
            }
            .buttonStyle(VKButtonStyle())
            .fileExporter(isPresented: $exporting, document: file, contentType: .json,
                          defaultFilename: "VESPER-\(AppModel.version)") { result in
                if case .failure = result { failed = true }
                file = nil
            }
            .alert("No se pudo exportar el diagnóstico", isPresented: $failed) { Button("OK") {} }
        }
        Divider()
    }

    private func summary(_ r: GenerationMetrics) -> String {
        func number(_ n: Int?) -> String { n.map { String($0) } ?? "N/D" }
        func rate(_ n: Double?) -> String { n.map { String(format: "%.2f", $0) } ?? "N/D" }
        func bytes(_ n: Int64?) -> String { n.map { ByteFormat.short($0) } ?? "N/D" }
        func heat(_ n: Int?) -> String {
            guard let n, (0...3).contains(n) else { return "N/D" }
            return ["normal", "templado", "caliente", "crítico"][n]
        }
        func yes(_ b: Bool) -> String { b ? "sí" : "no" }
        let peak = r.footprintSampledPeakBytes.flatMap { Int64(exactly: $0) }
        return """
        \(r.id.uuidString) · \(r.end.rawValue)
        Contexto pedido / real  \(r.configuredContext) / \(r.effectiveContext)
        Entrada \(number(r.promptTokens)) · KV \(number(r.reusedTokens)) · evaluados \(number(r.evaluatedTokens))
        Generados \(number(r.generatedTokens)) · descartados \(number(r.droppedMessages)) mensajes
        Primer token \(rate(r.firstTokenMs)) ms
        Prefill \(rate(r.prefillTPS)) · generación \(rate(r.generationTPS)) tok/s
        Borrador \(r.draftKind ?? "N/D") · acertó \(number(r.draftAccepted)) de \(number(r.draftProposed)) en \(number(r.draftRounds)) vueltas
        Memoria \(yes(r.memory)) · web \(yes(r.search)) · foto \(yes(r.images))
        Pensar \(yes(r.thinking)) · topes respuesta + pensamiento \(r.answerLimit) + \(r.thinkingLimit)
        Disponible antes / mínimo observado / después
        \(bytes(r.beforeBytes)) / \(bytes(r.duringMinBytes)) / \(bytes(r.afterBytes))
        Huella máxima observada \(bytes(peak)) · pico exacto N/D
        Térmico inicial / máximo observado / final
        \(heat(r.thermalStart)) / \(heat(r.thermalMaxObserved)) / \(heat(r.thermalEnd))
        """
    }
}
