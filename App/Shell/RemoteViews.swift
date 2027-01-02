import SwiftUI

/// Agentes › Otro modelo. Apagado de fábrica.
struct RemoteAgentCard: View {
    @EnvironmentObject private var app: AppModel
    @State private var token = ""
    @State private var hasKey = false

    var body: some View {
        VKCard(title: "Otro modelo", symbol: "server.rack", accent: VK.accent(Feature.agents.accentHex),
               caption: "Para una pregunta que le quede grande al iPhone. Va a un servidor que elegís vos: una PC de tu casa con llama.cpp u Ollama, o un servicio compatible con tu clave. Nada sale sin que veas el texto y toques Enviar.") {
            Toggle("Mostrar el botón en las respuestas", isOn: $app.remote.enabled).font(.subheadline).tint(VK.venus)
            if app.remote.enabled {
                field("Dirección", "http://192.168.0.10:8080", $app.remote.address)
                field("Modelo", "el que tenga el servidor", $app.remote.model)
                if !app.remote.address.isEmpty { Text(status).font(.caption).foregroundStyle(statusColor).fixedSize(horizontal: false, vertical: true) }
                if outsideHome {
                    Toggle("Ese servicio no cobra", isOn: Binding(get: { app.remote.free == true }, set: { app.remote.free = $0 ? true : nil })).font(.subheadline).tint(VK.venus)
                    if app.remote.free != true {
                        MoneyField(title: "Cobra por millón de entrada", value: $app.remote.priceIn, live: true)
                        MoneyField(title: "Cobra por millón de salida", value: $app.remote.priceOut, live: true)
                        Text("Como lo publica el servicio, en dólares por millón de tokens. Sin eso no se manda nada.").font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    SecureField(hasKey ? "Clave guardada en el Llavero" : "Clave, si pide una", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().font(.subheadline)
                    Button(hasKey && token.isEmpty ? "Borrar" : "Guardar") {
                        if token.isEmpty { RemoteKey.clear(for: app.remote.address) } else { _ = RemoteKey.save(token, for: app.remote.address) }
                        token = ""
                        hasKey = RemoteKey.value(for: app.remote.address) != nil
                    }
                    .buttonStyle(VKButtonStyle())
                    .disabled(RemoteKey.place(app.remote.address) == nil || (!hasKey && token.isEmpty))
                }
                .onChange(of: app.remote.address, initial: true) { _, address in hasKey = RemoteKey.value(for: address) != nil }
                Stepper(app.remote.history == 0 ? "Manda solo la pregunta" : "Manda también \(app.remote.history) mensajes anteriores", value: $app.remote.history, in: 0...10, step: 2)
                    .font(.subheadline)
            }
            Text("Nunca van tus indicaciones privadas, la memoria, los archivos ni las fotos. Si el servidor está en internet, lo frenan los mismos topes de Gastos.")
                .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ title: String, _ hint: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(VK.muted)
            TextField(hint, text: value).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).font(.subheadline).foregroundStyle(VK.text)
        }
    }

    private var outsideHome: Bool { (try? RemoteAsk.endpoint(app.remote.address)).map { !RemoteAsk.isLocal($0.host ?? "") } ?? false }

    private var status: String {
        do {
            let url = try RemoteAsk.endpoint(app.remote.address)
            return RemoteAsk.isLocal(url.host ?? "") ? "Está en tu red: lo que mandes no sale a internet." : "Está en internet: lo que mandes lo recibe \(url.host ?? "ese servicio"), con sus reglas."
        } catch { return (error as? VesperError)?.message ?? "Esa dirección no sirve." }
    }
    private var statusColor: Color {
        guard let url = try? RemoteAsk.endpoint(app.remote.address) else { return VK.warn }
        return RemoteAsk.isLocal(url.host ?? "") ? VK.muted : VK.warn
    }
}

/// Lo que se va a mandar, tal cual, antes de mandarlo.
struct RemoteSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let messageID: String
    @State private var question = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.m) {
                    Text("Tu pregunta").font(.caption).foregroundStyle(VK.muted)
                    TextField("Pregunta", text: $question, axis: .vertical).foregroundStyle(VK.text).lineLimit(2...10)
                    switch result {
                    case .success(let draft):
                        Text(draft.local ? "Va a \(draft.host), en tu red." : "Va por internet a \(draft.host).").font(.subheadline.weight(.semibold)).foregroundStyle(draft.local ? VK.text : VK.warn)
                        if draft.messages.count > 1 {
                            Text("Se manda esto, y nada más:").font(.caption).foregroundStyle(VK.muted)
                            Text(draft.preview).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Se manda solo la pregunta.").font(.caption).foregroundStyle(VK.muted)
                        }
                        if let problem = cost(draft).problem { Text(problem).font(.footnote).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
                        if let most = cost(draft).most { Text("Puede costar hasta \(most.text).").font(.caption).foregroundStyle(VK.muted) }
                        Button {
                            dismiss()
                            app.askRemote(draft)
                        } label: { Label("Enviar a \(draft.host)", systemImage: "paperplane") }
                            .buttonStyle(VKButtonStyle(primary: true))
                            .disabled(app.busy || cost(draft).problem != nil)
                    case .failure(let error):
                        Text(error.message).font(.footnote).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(VK.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle("Otro modelo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
        .onAppear { question = app.remoteQuestion(for: messageID)?.text ?? "" }
    }

    /// Lo máximo que puede costar, o por qué no se puede mandar. En tu red no hay nada que contar.
    private func cost(_ draft: RemoteDraft) -> (most: Money?, problem: String?) {
        guard app.remote.charges else { return (nil, nil) }
        guard let ledger = app.ledger else { return (nil, "El registro de gastos no abrió, y sin él no mando nada.") }
        switch app.remote.attempt(draft, settings: app.hybrid, ledger: ledger) {
        case .success(let attempt): return (attempt.quote.ceiling, nil)
        case .failure(let block): return (nil, block.message)
        }
    }

    private var result: Result<RemoteDraft, VesperError> {
        do { return .success(try RemoteAsk.draft(question: question, before: app.remoteQuestion(for: messageID)?.before ?? [], settings: app.remote)) }
        catch { return .failure(error as? VesperError ?? VesperError("error", error.localizedDescription)) }
    }
}
