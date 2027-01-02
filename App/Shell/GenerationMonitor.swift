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
    @State private var copied = false

    var body: some View {
        speedTest
        Divider()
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

    @ViewBuilder private var speedTest: some View {
        Text("Prueba de velocidad").font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
        Text("Escribe textos cortos de prueba. Si el modelo tiene acelerador, escribe cada uno con y sin él para comparar. Tarda varios minutos y hay que dejar la app abierta. No lee tus charlas.")
            .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        if app.phoneTest.running {
            HStack(spacing: VK.Space.s) {
                ProgressView(value: Double(app.phoneTest.done), total: Double(app.phoneTest.total)).tint(VK.venus)
                Text("\(app.phoneTest.done) de \(app.phoneTest.total)").font(.caption.monospacedDigit()).foregroundStyle(VK.muted)
                Button("Detener", role: .cancel) { app.stop() }.buttonStyle(VKButtonStyle())
            }
        } else {
            Button { copied = false; app.runPhoneTest() } label: { Label("Probar este iPhone", systemImage: "speedometer") }
                .buttonStyle(VKButtonStyle()).disabled(app.busy || app.activeModel == nil)
        }
        if let report = app.phoneTest.report, !app.phoneTest.running {
            Text(report).font(.caption.monospacedDigit()).foregroundStyle(VK.text)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: VK.Space.s) {
                Button { UIPasteboard.general.string = report; copied = true } label: { Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(VKButtonStyle(primary: true))
                ShareLink(item: report) { Image(systemName: "square.and.arrow.up") }.buttonStyle(VKButtonStyle())
            }
        }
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
