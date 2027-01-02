import SwiftUI

/// Modelos de afuera: quién contesta, con qué clave, qué puede recibir y hasta cuánto puede gastar.
struct ProvidersScreen: View {
    @EnvironmentObject private var app: AppModel
    var openCosts: () -> Void
    @State private var editing: ProviderConfig?
    @State private var choosing = false
    @State private var voices = false
    @State private var pc = false
    /// La PC recién conectada: su ficha se abre cuando la hoja anterior terminó de cerrarse.
    @State private var joined: String?
    /// Un perfil que pide subir el tope por consulta: se pregunta antes.
    @State private var raising: (PowerProfile, Money)?

    private let accent = VK.accent(Feature.providers.accentHex)

    var body: some View {
        VKScreen(title: "Proveedores", purpose: Feature.providers.subtitle, symbol: Feature.providers.symbol, accent: accent) {
            brainCard
            if app.hybrid.online { powerCard }
            listCard
            if app.hybrid.online { travelCard }
        }
        .sheet(item: $editing) { ProviderSheet(id: $0.id).environmentObject(app) }
        .sheet(isPresented: $choosing) { ModelPickerSheet().environmentObject(app) }
        .sheet(isPresented: $pc, onDismiss: { if let id = joined { joined = nil; editing = app.hybrid.provider(id) } }) { PCSheet { joined = $0 }.environmentObject(app) }
        .sheet(isPresented: $voices) { CloudVoicesSheet().environmentObject(app).environmentObject(app.speech) }
        .onAppear {
            guard let id = app.askedProvider else { return }
            app.askedProvider = nil
            // Recién cuando la pantalla terminó de entrar: antes, la hoja no se abre.
            Task { try? await Task.sleep(for: .milliseconds(450)); editing = app.hybrid.provider(id) }
        }
    }

    private var brainCard: some View {
        VKCard(title: "Quién contesta", symbol: "brain.head.profile", accent: accent,
               caption: "Con esto apagado no sale nada del iPhone y VESPER funciona como siempre.") {
            Toggle("Usar modelos de afuera", isOn: $app.hybrid.online).tint(VK.venus).disabled(app.busy)
            if app.hybrid.online {
                ForEach(BrainMode.offered) { mode in
                    let on = app.hybrid.mode == mode
                    Button { app.setMode(mode) } label: {
                        HStack(spacing: VK.Space.m) {
                            Image(systemName: mode.symbol).foregroundStyle(on ? VK.venusText : VK.muted).frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                                Text(mode.detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(VK.venusText) }
                        }
                        .padding(VK.Space.s)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? VK.mine : VK.card))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? VK.venus : VK.line, lineWidth: on ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(app.busy)
                    .accessibilityLabel("Modo \(mode.title)\(on ? ", elegido" : "")")
                }
                if app.hybrid.mode == .manual {
                    Button { choosing = true } label: {
                        Label(app.pickedModel.map { "\($0.model.name) · \($0.provider.name)" } ?? "Elegir el modelo", systemImage: "cpu")
                    }
                    .buttonStyle(VKButtonStyle(primary: app.pickedModel == nil))
                    .accessibilityIdentifier("elegir-modelo")
                }
                if app.hybrid.mode == .automatic || app.hybrid.mode == .hybrid {
                    Picker("Qué priorizar", selection: $app.hybrid.preference) { ForEach(RoutePreference.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    Text(preferenceText).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                    let allowed = app.hybrid.providers.filter { $0.enabled && $0.automatic }
                    Text(allowed.isEmpty ? "Todavía no autorizaste a ninguno: contesta siempre el iPhone. Se autoriza en la ficha de cada proveedor." : "Puede elegir entre: " + allowed.map(\.name).joined(separator: ", ") + ".")
                        .font(.caption).foregroundStyle(allowed.isEmpty ? VK.warn : VK.text).fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $app.hybrid.fallbackLocal) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Si ninguno puede, contesta el iPhone").foregroundStyle(VK.text)
                        Text("Se ve en la respuesta. Si ya había empezado a escribir, no se pide de nuevo.").font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(VK.venus)
            }
        }
    }

    private var powerCard: some View {
        let now = PowerProfile.current(app.hybrid)
        return VKCard(title: "Cuánta potencia", symbol: "gauge.with.dots.needle.67percent", accent: accent,
                      caption: "Un toque ajusta cuánto piensa, cuánta charla viaja, cuánto escribe y a quién elige VESPER. Después podés cambiar cada cosa.") {
            ForEach(PowerProfile.allCases) { one in
                Button { if let cap = one.raisesCap(app.hybrid) { raising = (one, cap) } else { one.apply(&app.hybrid, raisingCap: false) } } label: {
                    HStack(spacing: VK.Space.m) {
                        Image(systemName: one.symbol).foregroundStyle(now == one ? VK.venusText : VK.muted).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.title).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                            Text(one.detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if now == one { Image(systemName: "checkmark.circle.fill").foregroundStyle(VK.venusText) }
                    }
                    .padding(VK.Space.s)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(now == one ? VK.mine : VK.card))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(now == one ? VK.venus : VK.line, lineWidth: now == one ? 1.5 : 1))
                }
                .buttonStyle(.plain).disabled(app.busy)
                .accessibilityLabel("Perfil \(one.title)\(now == one ? ", elegido" : "")")
            }
            if now == nil { Text("Ahora: un ajuste tuyo.").font(.caption).foregroundStyle(VK.muted) }
        }
        .confirmationDialog(raising.map { "\($0.0.title) necesita hasta \($0.1.text) por consulta" } ?? "", isPresented: Binding(get: { raising != nil }, set: { if !$0 { raising = nil } }), titleVisibility: .visible) {
            if let (one, cap) = raising {
                Button("Subir el tope por consulta a \(cap.text)") { one.apply(&app.hybrid, raisingCap: true); raising = nil }
                Button("Dejar mi tope de \(app.hybrid.budget.perRequest?.text ?? "hoy")") { one.apply(&app.hybrid, raisingCap: false); raising = nil }
                Button("Cancelar", role: .cancel) { raising = nil }
            }
        } message: { Text("Los topes por día y por mes no cambian. Con tu tope actual anda igual, pero las respuestas pueden salir más cortas.") }
    }

    private var preferenceText: String {
        switch app.hybrid.preference {
        case .saving: return "Solo lo difícil va afuera, al modelo más barato que alcance."
        case .balanced: return "Lo difícil va afuera. Lo intermedio también, si hay un crédito por vencer o el iPhone está exigido."
        case .quality: return "Lo difícil y lo intermedio van afuera, a modelos más capaces."
        }
    }

    private var listCard: some View {
        VKCard(title: "Proveedores", symbol: Feature.providers.symbol, accent: accent,
               caption: "Cada uno tiene su clave, sus permisos y sus topes. Las claves van al Llavero de este iPhone y no salen en el respaldo.") {
            VStack(spacing: VK.Space.s) {
                ForEach(app.hybrid.providers) { provider in row(provider) }
            }
            Button {
                let fresh = ProviderConfig(kind: .custom, name: "Mi servidor")
                app.hybrid.providers.append(fresh)
                editing = fresh
            } label: { Label("Agregar uno compatible con OpenAI", systemImage: "plus") }
                .buttonStyle(VKButtonStyle())
            Button { pc = true } label: { Label("Conectar tu PC: Ollama, llama.cpp o LM Studio", systemImage: "desktopcomputer") }.buttonStyle(VKButtonStyle())
            Button { voices = true } label: { Label("Voces: ElevenLabs y las de tus proveedores", systemImage: "waveform") }
                .buttonStyle(VKButtonStyle())
            Button { openCosts() } label: { Label("Abrir Gastos", systemImage: Feature.costs.symbol) }
                .buttonStyle(VKButtonStyle())
        }
    }

    private func row(_ provider: ProviderConfig) -> some View {
        let key = ProviderKeys.has(provider)
        let state: (String, Color) = !provider.enabled ? ("Apagado", VK.muted) : provider.needsKey && !key ? ("Falta la clave", VK.warn)
            : provider.billing == .prepaid && !provider.unfunded && app.fundsLeft(provider.id) == nil ? ("Falta el saldo", VK.warn) : ("Listo", VK.ok)
        return Button { editing = provider } label: {
            HStack(spacing: VK.Space.s) {
                Circle().fill(state.1).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                    Text(state.0 + (provider.enabled ? " · " + provider.billing.title : "")).font(.caption).foregroundStyle(VK.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
            }
            .padding(VK.Space.s)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(provider.name), \(state.0). Configurar")
    }

    private var travelCard: some View {
        VKCard(title: "Cuánto viaja y cuánto escribe", symbol: "arrow.up.arrow.down", accent: accent,
               caption: "Vale para todos. Más charla y más largo cuestan más. Qué puede recibir cada uno se elige en su ficha.") {
            picker("Charla que puede viajar", $app.hybrid.maxContext, HybridSettings.contextChoices) { "\($0 / 1000)k" }
            picker("Respuesta, como mucho", $app.hybrid.maxAnswer, HybridSettings.answerChoices) { "\($0)" }
            Text("En tokens. Si el tope por consulta no alcanza, VESPER pide una respuesta más corta.").font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Cuánto piensa antes de contestar").font(.subheadline).foregroundStyle(VK.text)
                Picker("Cuánto piensa", selection: $app.hybrid.effort) {
                    Text("Nada").tag(Effort.none)
                    Text("Poco").tag(Effort.low)
                    Text("Medio").tag(Effort.medium)
                    Text("Mucho").tag(Effort.high)
                }
                .pickerStyle(.segmented)
                Text("Lo que piensa se cobra como respuesta. Si el modelo no acepta ese nivel, usa el más cercano.").font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func picker(_ title: String, _ value: Binding<Int>, _ choices: [Int], _ label: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(VK.text)
            Picker(title, selection: value) { ForEach(choices, id: \.self) { Text(label($0)).tag($0) } }.pickerStyle(.segmented)
        }
    }
}

/// Un monto. En un tope se guarda recién al terminar de escribir, y sacarlo es un toque aparte: borrar para corregir no puede dejarlo sin tope.
struct MoneyField: View {
    var title: String
    @Binding var value: Money?
    /// En una hoja con «Guardar», el botón necesita el número mientras se escribe.
    var live = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(VK.text)
            Spacer()
            if !live, value != nil, !focused {
                Button { value = nil; text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(VK.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Dejar sin tope: \(title)")
            }
            Text("US$").font(.caption).foregroundStyle(VK.muted)
            TextField(live ? "0" : "sin tope", text: $text)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($focused)
                .frame(width: 92).padding(6)
                .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
                .foregroundStyle(!text.isEmpty && Money.parse(text) == nil ? VK.danger : VK.text)
                .accessibilityLabel(title)
        }
        .onAppear { if !focused { text = value.map(Self.plain) ?? "" } }
        .onChange(of: value) { _, now in if !focused { text = now.map(Self.plain) ?? "" } }
        .onChange(of: text) { _, now in if live, focused { value = Money.parse(now) } }
        .onChange(of: focused) { _, on in if !on { commit() } }
        .onDisappear { commit() }
    }
    private func commit() {
        if !live, let money = Money.parse(text) { if money != value, Self.plain(money) != value.map(Self.plain) { value = money } }
        text = value.map(Self.plain) ?? ""
    }
    static func plain(_ money: Money) -> String {
        var out = String(format: "%.4f", money.usd)
        while out.hasSuffix("0") { out.removeLast() }
        if out.hasSuffix(".") { out.removeLast() }
        return out.replacingOccurrences(of: ".", with: ",")
    }
}

/// La ficha de un proveedor.
struct ProviderSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var key = ""
    @State private var hasKey = false
    @State private var confirm = false
    @State private var balance: Money?
    /// Lo anotado, leído al abrir y después de cada cambio.
    @State private var left: Money?
    @State private var funding: Fund?
    @State private var browsing = false

    private var provider: Binding<ProviderConfig> {
        Binding(get: { app.hybrid.provider(id) ?? ProviderConfig(kind: .custom, id: id) },
                set: { fresh in if let i = app.hybrid.providers.firstIndex(where: { $0.id == id }) { app.hybrid.providers[i] = fresh } })
    }
    private var kind: ProviderKind { provider.wrappedValue.kind }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.l) {
                    accessCard
                    if missing { needsCard }
                    if kind == .anthropic { opusCard }
                    modelsCard
                    shareCard
                    moneyCard
                    Button(role: .destructive) { confirm = true } label: {
                        Label(kind == .custom ? "Eliminar este proveedor" : "Borrar la clave y volver a fábrica", systemImage: "trash")
                    }
                    .buttonStyle(VKButtonStyle())
                    .disabled(app.busy)
                    .confirmationDialog("¿Borrar la clave y la configuración de \(provider.wrappedValue.name)?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Borrar", role: .destructive) { app.removeProvider(id); dismiss() }
                        Button("Cancelar", role: .cancel) {}
                    } message: { Text("El historial de gastos y los saldos anotados quedan.") }
                }
                .padding(VK.Space.m)
            }
            .vkKeyboardDismiss()
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(provider.wrappedValue.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .onAppear { hasKey = ProviderKeys.has(provider.wrappedValue); left = app.fundsLeft(id) }
        .onChange(of: app.keyLimits[id]) { _, _ in left = app.fundsLeft(id) }
        .onChange(of: provider.wrappedValue.address) { _, _ in hasKey = ProviderKeys.has(provider.wrappedValue) }
    }

    private var accessCard: some View {
        VKCard(title: "Acceso", symbol: "key", caption: kind.privacy) {
            Toggle("Permitir que VESPER lo use", isOn: provider.enabled).tint(VK.venus)
            Toggle(isOn: provider.automatic) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("VESPER lo puede elegir sola").foregroundStyle(VK.text)
                    Text("En Automático y en Híbrido. Si marcás favoritos, elige solo entre ellos.").font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(VK.venus).disabled(!provider.wrappedValue.enabled)
            if provider.wrappedValue.enabled, provider.wrappedValue.automatic {
                Stepper("Prioridad \(provider.wrappedValue.priority) de 5\(provider.wrappedValue.priority == 1 ? ", primero" : "")", value: provider.priority, in: 1...5).font(.subheadline)
                Text("Antes que la prioridad va el crédito que vence primero.").font(.caption2).foregroundStyle(VK.muted)
            }
            if kind == .custom { field("Nombre", "Mi servidor", provider.name) }
            field("Dirección", "https://…/v1", provider.address).keyboardType(.URL)
            if let problem = addressProblem { Text(problem).font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
            SecureField(hasKey ? "Hay una clave guardada. Pegá otra para reemplazarla" : kind == .custom ? "Clave, si pide una" : "Pegá tu clave", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled().foregroundStyle(VK.text)
                .padding(VK.Space.s).background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
                .accessibilityLabel("Clave")
            HStack {
                Button {
                    if app.saveKey(key, for: id) { key = ""; hasKey = true } else { app.providerNotes[id] = "Esa clave no sirve: revisá que no tenga espacios y que la dirección esté bien." }
                } label: { Text(hasKey ? "Reemplazar" : "Guardar y leer modelos") }
                    .buttonStyle(VKButtonStyle(primary: !key.isEmpty)).disabled(key.isEmpty)
                Button { app.verify(id) } label: { Text(app.checking.contains(id) ? "Probando…" : "Verificar") }
                    .buttonStyle(VKButtonStyle()).disabled(app.checking.contains(id) || (!hasKey && kind != .custom))
                if hasKey {
                    Button { ProviderKeys.clear(provider.wrappedValue); hasKey = false; app.providerNotes[id] = "Clave borrada."; app.refreshManual() } label: { Image(systemName: "trash") }
                        .buttonStyle(VKButtonStyle()).accessibilityLabel("Borrar la clave")
                }
            }
            if let note = app.providerNotes[id] { Text(note).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true) }
            Text("Verificar lee todos los modelos que tu clave puede usar: no gasta tokens." + (app.catalogDates[id].map { " Última lista: \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""))
                .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var needsFunds: Bool { provider.wrappedValue.billing == .prepaid && left == nil && !provider.wrappedValue.unfunded }
    private var missing: Bool { !provider.wrappedValue.enabled || (provider.wrappedValue.needsKey && !hasKey) || app.catalogs[id] == nil || needsFunds }

    /// Todo lo que falta, junto, para no enterarse de a uno.
    private var needsCard: some View {
        VKCard(title: "Qué falta para usarlo", symbol: "checklist", accent: VK.warn) {
            step(provider.wrappedValue.enabled, "Permiso", provider.wrappedValue.enabled ? "prendido" : "prendé «Permitir que VESPER lo use», arriba")
            if provider.wrappedValue.needsKey { step(hasKey, "Clave", hasKey ? "guardada en el Llavero" : "pegala arriba") }
            let count = app.catalogs[id]?.count
            step(count != nil, "Modelos y precios", count.map { $0 == 1 ? "1 leído" : "\($0) leídos" } ?? (app.checking.contains(id) ? "leyendo…" : "se leen solos al guardar la clave; si no, tocá «Verificar»"))
            if provider.wrappedValue.billing == .prepaid {
                step(!needsFunds, "Saldo", left.map { "quedan \($0.text)" } ?? (provider.wrappedValue.unfunded ? "sin anotar: lo frenan tus topes" : "\(provider.wrappedValue.name) no deja leerlo con la clave"))
                if needsFunds { balanceField; trustToggle }
            }
        }
    }

    private func step(_ done: Bool, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: VK.Space.s) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? VK.ok : VK.warn)
            (Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text) + Text("  " + detail).font(.caption).foregroundStyle(VK.muted)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "hecho" : "falta")
    }

    private var balanceField: some View {
        VStack(alignment: .leading, spacing: 6) {
            MoneyField(title: "Saldo que ves hoy", value: $balance, live: true)
            Button("Anotar el saldo") {
                guard let amount = balance else { return }
                app.noteBalance(amount, for: id)
                left = app.fundsLeft(id)
                balance = nil
                VKKeyboard.hide()
            }
            .buttonStyle(VKButtonStyle(primary: true)).disabled((balance ?? .zero) <= .zero)
            Text("El que ya está acreditado, como figura en la web de \(provider.wrappedValue.name). VESPER va descontando lo que gasta. Las fechas de vencimiento y otros créditos se anotan en Gastos.")
                .font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var trustToggle: some View {
        toggle("Usarlo sin anotar el saldo", "Lo frenan solo tus topes por consulta, por día y por mes. Si el saldo se termina, \(provider.wrappedValue.name) rechaza el pedido; si tenés la recarga automática prendida en su web, puede cobrarte.", provider.unfunded)
    }

    private var addressProblem: String? {
        do {
            let url = try provider.wrappedValue.base()
            return url.host == URL(string: kind.address)?.host || kind == .custom ? nil : "No es la dirección de fábrica. La clave guardada para otra dirección no se usa acá."
        } catch { return provider.wrappedValue.address.isEmpty ? nil : (error as? VesperError)?.message }
    }

    private var shareCard: some View {
        VKCard(title: "Qué puede recibir", symbol: "hand.raised", caption: "Siempre va tu pregunta. Los mensajes anteriores van como se ven en la charla; lo que leíste de tu agenda, nunca: solo una tarea a la que se lo permitas la puede mirar. Lo demás, solo si lo prendés. Algo que parezca una clave o una tarjeta no sale nunca.") {
            Picker("Mensajes anteriores", selection: provider.share.history) {
                ForEach(SharePolicy.historyChoices, id: \.self) { Text($0 == 0 ? "Ninguno" : "\($0) mensajes anteriores").tag($0) }
            }
            .tint(VK.venusText)
            toggle("Resumen de la charla", "Para que siga el hilo de lo más viejo. Puede traer datos tuyos que hayan salido en la charla.", provider.share.summary)
            toggle("Recuerdos", "Solo las fichas que vengan al caso.", provider.share.memory)
            if provider.wrappedValue.share.memory { toggle("Pedazos de otras charlas", "Solo los que vengan al caso.", provider.share.pastChats) }
            toggle("Indicaciones privadas", "Las que escribiste en Configuración.", provider.share.notes)
            toggle("Archivos", "El texto de los PDF y documentos que adjuntes.", provider.share.files)
            if provider.wrappedValue.share.files, [.anthropic, .openai, .gemini].contains(kind) {
                toggle("PDF enteros", "Con sus gráficos y tablas, hasta 100 páginas y 12 MB. Cuesta más que mandar solo el texto; si no entra en tu tope, va el texto.", provider.share.originals)
            }
            if kind != .groq, kind != .custom { toggle("Fotos", "Las que adjuntes, achicadas y sin el lugar donde se sacaron. Solo con un modelo que las mire.", provider.share.photos) }
        }
    }

    /// Lo que hace falta para que Opus 5.6 conteste, y el botón para dejarlo contestando.
    private var opusCard: some View {
        let config = provider.wrappedValue, opus = app.info(ProviderSheet.opus, of: config), listed = app.catalogs[id]?.contains { $0.id == ProviderSheet.opus } ?? false
        let using = app.hybrid.mode == .manual && app.hybrid.picked == ModelRef(provider: id, model: ProviderSheet.opus)
        return VKCard(title: "Claude Opus 5.6", symbol: "brain", accent: VK.accent(Feature.providers.accentHex), caption: "Para lo difícil: código, documentos largos y planes. Anthropic guarda 30 días lo que le mandás a este modelo.") {
            step(hasKey, "Clave", hasKey ? "guardada" : "falta pegarla, arriba")
            step(listed, "Tu clave lo puede usar", listed ? "aparece en tu lista" : app.catalogs[id] == nil ? "se sabe al leer los modelos" : "no aparece en tu lista")
            step(left != nil || config.unfunded, "Crédito", left.map { "quedan \($0.text), según lo anotado" } ?? (config.unfunded ? "sin anotar: lo frenan tus topes" : "anotalo cuando lo veas acreditado"))
            Button { funding = Fund(provider: id, kind: .monthly, label: "Crédito mensual", amount: .zero, confirmed: false) } label: { Label("Anotar un crédito que se renueva cada mes", systemImage: "calendar.badge.plus") }
                .buttonStyle(VKButtonStyle())
            Button { app.testFree(id, model: opus) } label: { Label(app.checking.contains(id) ? "Probando…" : "Probar sin gastar", systemImage: "checkmark.seal") }
                .buttonStyle(VKButtonStyle()).disabled(!hasKey || app.checking.contains(id))
            Button { app.use(ProviderSheet.opus, of: id) } label: { Label(using ? "Opus 5.6 contesta en Manual" : "Que conteste Opus 5.6", systemImage: using ? "checkmark.circle.fill" : "arrow.right.circle") }
                .buttonStyle(VKButtonStyle(primary: !using)).disabled(using || !hasKey || !config.enabled || app.busy)
                .accessibilityIdentifier("usar-opus")
        }
        .sheet(item: $funding, onDismiss: { left = app.fundsLeft(id) }) { FundSheet(fund: $0).environmentObject(app) }
    }
    static let opus = "claude-opus-5-6"

    private var modelsCard: some View {
        let config = provider.wrappedValue, on = config.tools.values.reduce(0) { $0 + $1.count }
        return VKCard(title: "Modelos y herramientas", symbol: "wrench.and.screwdriver", caption: "Entrá a cada modelo para prender sus herramientas, elegir cuánto piensa y ver qué sabe hacer.") {
            Button { browsing = true } label: { Label(app.catalogs[id].map { $0.count == 1 ? "Ver 1 modelo" : "Ver \($0.count) modelos" } ?? "Todavía no hay lista", systemImage: "list.bullet") }
                .buttonStyle(VKButtonStyle()).disabled(app.catalogs[id] == nil)
                .accessibilityIdentifier("ver-modelos")
            if on > 0 { Text(on == 1 ? "1 herramienta prendida." : "\(on) herramientas prendidas.").font(.caption).foregroundStyle(VK.muted) }
        }
        .sheet(isPresented: $browsing) { ModelPickerSheet(only: id).environmentObject(app) }
    }

    private var moneyCard: some View {
        VKCard(title: "Plata", symbol: Feature.costs.symbol, accent: VK.accent(Feature.costs.accentHex), caption: kind.balance) {
            if kind.billings.count > 1 {
                Picker("Cómo cobra", selection: provider.billing) { ForEach(kind.billings, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            }
            switch provider.wrappedValue.billing {
            case .prepaid:
                if let left {
                    Text("Quedan \(left.text), según lo anotado.").font(.subheadline).foregroundStyle(VK.text)
                    balanceField
                }
                if !needsFunds { trustToggle }
            case .free: Text("Elegilo solo si tu cuenta está en el plan gratis: VESPER no cuenta costo.").font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
            case .postpaid: Text("Te cobra lo que uses. Necesita un tope por mes.").font(.caption).foregroundStyle(VK.warn)
            case .own: Text("Solo para un servidor tuyo que no cobra: VESPER no cuenta costo ni aplica topes.").font(.caption).foregroundStyle(VK.muted)
            }
            if let limit = app.keyLimits[id] { Text(limit.line).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true) }
            if kind == .gemini {
                toggle("Permitir consultas sin techo", "Google no deja limitar cuántas veces usa sus herramientas. Con esto prendido, en Manual una consulta con herramientas puede costar más que tu tope. Apagado, no se usan.", provider.loose)
            }
            if kind == .xai {
                toggle("Permitir consultas sin techo", "xAI no frena lo que el modelo piensa. Con esto prendido, en Manual una consulta puede costar más que tu tope. Apagado, VESPER le pide que no piense, y si ese modelo no puede, no la manda.", provider.loose)
            }
            if provider.wrappedValue.billing.chargesMoney {
                MoneyField(title: "Tope por consulta", value: provider.budget.perRequest)
                MoneyField(title: "Tope por día", value: provider.budget.daily)
                MoneyField(title: "Tope por mes", value: provider.budget.monthly)
                Text("Los topes generales de Gastos también valen: manda el más bajo.").font(.caption2).foregroundStyle(VK.muted)
            }
        }
    }

    private func field(_ title: String, _ hint: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(VK.muted)
            TextField(hint, text: value).textInputAutocapitalization(.never).autocorrectionDisabled().font(.subheadline).foregroundStyle(VK.text)
                .accessibilityLabel(title)
        }
    }
    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(VK.text)
                Text(detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(VK.venus)
    }
}

/// Elegir el modelo de Manual, marcar favoritos y escribir un precio que falte.
struct ModelPickerSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Solo los de este proveedor, para configurarlos.
    var only: String? = nil
    /// Para elegir uno que no es el de la charla: devuelve el elegido y no cambia nada más.
    var chosen: ModelRef? = nil
    var choose: ((ModelRef) -> Void)? = nil
    @State private var search = ""
    @State private var pricing: Priced?
    /// Los proveedores desplegados. Vienen plegados: con varios, la lista no termina nunca.
    @State private var open = Set<String>()

    private struct Priced: Identifiable { var provider: String; var model: ModelInfo; var id: String { provider + model.id } }

    private var ready: [ProviderConfig] { app.hybrid.providers.filter { (only == nil ? $0.enabled : $0.id == only) && (choose == nil || $0.kind != .anthropic) } }
    private var current: ModelRef? { choose == nil ? app.pickedModel.map { ModelRef(provider: $0.provider.id, model: $0.model.id) } : chosen }
    private var wanted: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if ready.isEmpty { Text("Primero prendé un proveedor y guardá su clave.").foregroundStyle(VK.muted) }
                ForEach(ready) { provider in
                    let models = list(provider)
                    // Buscando se ven todos los que coinciden, esté plegado o no.
                    let unfolded = !wanted.isEmpty || open.contains(provider.id)
                    Section {
                        header(provider, shown: models.count, unfolded: unfolded)
                        if unfolded {
                            if models.isEmpty { Text(empty(provider)).font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
                            ForEach(models) { row($0, provider) }
                            if !wanted.isEmpty, !models.contains(where: { $0.id == wanted }) {
                                Button("Usar «\(wanted)» tal cual") { pick(wanted, provider) }.font(.footnote)
                            }
                        }
                    }
                    .listRowBackground(VK.card)
                }
            }
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(VK.bg.ignoresSafeArea())
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar en todos")
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .navigationTitle(only == nil ? "Modelo de afuera" : "Modelos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
            .sheet(item: $pricing) { ModelSheet(provider: $0.provider, model: $0.model).environmentObject(app) }
        }
        .onAppear {
            if ready.count == 1 { open = [ready[0].id] }
            app.readCatalogs()
        }
    }

    private func header(_ provider: ProviderConfig, shown: Int, unfolded: Bool) -> some View {
        let total = app.catalogs[provider.id]?.count
        let count = app.checking.contains(provider.id) && total == nil ? "leyendo los modelos…" : total == nil ? "sin lista todavía" : wanted.isEmpty ? (total == 1 ? "1 modelo" : "\(total ?? 0) modelos") : "\(shown) de \(total ?? 0)"
        let chosen = current.flatMap { $0.provider == provider.id ? app.info($0.model, of: provider).name : nil }
        return Button {
            guard wanted.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.2)) { if open.remove(provider.id) == nil { open.insert(provider.id) } }
        } label: {
            HStack(spacing: VK.Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name).font(.headline).foregroundStyle(VK.text)
                    Text(count + (chosen.map { " · elegido: \($0)" } ?? "") + (provider.billing == .prepaid && !provider.unfunded && app.fundsLeft(provider.id) == nil ? " · falta el saldo" : "")).font(.caption).foregroundStyle(chosen == nil ? VK.muted : VK.venusText).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted).rotationEffect(.degrees(unfolded ? 90 : 0))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(provider.name), \(count), \(unfolded ? "desplegado" : "plegado")")
        .accessibilityIdentifier("grupo-\(provider.id)")
    }

    private func empty(_ provider: ProviderConfig) -> String {
        if app.catalogs[provider.id] != nil { return wanted.isEmpty ? "No devolvió ningún modelo para charlar." : "Nada con ese nombre." }
        if app.checking.contains(provider.id) { return "Leyendo los modelos de tu clave…" }
        if provider.needsKey, !ProviderKeys.has(provider) { return "Falta la clave. Se guarda en su ficha, en Proveedores." }
        return app.providerNotes[provider.id] ?? "Tocá «Verificar» en su ficha para traer la lista."
    }

    /// Los favoritos primero.
    private func list(_ provider: ProviderConfig) -> [ModelInfo] {
        let all = (app.catalogs[provider.id] ?? []).filter { ModelNames.contains(wanted, $0) }
        return all.filter { provider.favorites.contains($0.id) } + all.filter { !provider.favorites.contains($0.id) }
    }

    private func row(_ model: ModelInfo, _ provider: ProviderConfig) -> some View {
        let chosen = current == ModelRef(provider: provider.id, model: model.id), star = provider.favorites.contains(model.id)
        return HStack(spacing: VK.Space.s) {
            Button { if only == nil { pick(model.id, provider) } else { pricing = Priced(provider: provider.id, model: model) } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).foregroundStyle(VK.text)
                    Text(detail(model, provider)).font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel(only == nil ? "Usar \(model.name)" : "Configurar \(model.name)")
            if chosen { Image(systemName: "checkmark").foregroundStyle(VK.venusText) }
            Button { pricing = Priced(provider: provider.id, model: model) } label: { Image(systemName: "slider.horizontal.3").foregroundStyle((provider.tools[model.id] ?? []).isEmpty ? VK.muted : VK.venusText) }
                .accessibilityLabel("Herramientas y ajustes de \(model.name)")
            Button { toggleStar(model.id, provider.id) } label: { Image(systemName: star ? "star.fill" : "star").foregroundStyle(star ? VK.warn : VK.muted) }
                .accessibilityLabel(star ? "Quitar de favoritos" : "Marcar como favorito")
        }
        .buttonStyle(.plain)
    }

    private func detail(_ model: ModelInfo, _ provider: ProviderConfig) -> String {
        var parts: [String] = []
        if !provider.billing.chargesMoney { parts.append(provider.billing == .free ? "plan gratis" : "sin costo") }
        else if let price = provider.prices[model.id] ?? model.price {
            parts.append(price.isFree ? "gratis" : "entra \(MoneyField.plain(price.input)), sale \(MoneyField.plain(price.output)) US$ por millón" + (price.source == .person ? " (tuyo)" : ""))
        } else if provider.kind == .custom { parts.append("sin precio: escribilo para usarlo") } else {
            let high = Price.assumed(for: model.id)
            parts.append("no se publica el precio: cuento \(MoneyField.plain(high.input)) y \(MoneyField.plain(high.output)) US$ por millón hasta que lo escribas")
        }
        if let context = model.context { parts.append(context >= 1_000_000 ? "1M de contexto" : "\(context / 1000)k de contexto") }
        if !model.capsThinking, model.thinks ?? true { parts.append(provider.loose ? "puede costar más que tu tope" : model.least == Effort.none ? "se usa sin pensar, para cumplir el tope" : "no se puede asegurar el tope") }
        return parts.joined(separator: " · ")
    }

    private func pick(_ model: String, _ provider: ProviderConfig) {
        let ref = ModelRef(provider: provider.id, model: model)
        if let choose { choose(ref) } else { app.hybrid.picked = ref }
        dismiss()
    }
    private func toggleStar(_ model: String, _ provider: String) {
        guard let i = app.hybrid.providers.firstIndex(where: { $0.id == provider }) else { return }
        if let j = app.hybrid.providers[i].favorites.firstIndex(of: model) { app.hybrid.providers[i].favorites.remove(at: j) } else { app.hybrid.providers[i].favorites.append(model) }
    }
}

/// Un modelo por dentro: qué sabe hacer, sus herramientas, cuánto piensa y cuánto cuesta.
struct ModelSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let provider: String
    let model: ModelInfo
    @State private var pricing = false

    private var config: ProviderConfig { app.hybrid.provider(provider) ?? ProviderConfig(kind: .custom, id: provider) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.l) {
                    toolsCard
                    effortCard
                    factsCard
                }
                .padding(VK.Space.m)
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(model.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .sheet(isPresented: $pricing) { PriceSheet(provider: provider, model: model).environmentObject(app).presentationDetents([.medium]) }
        }
    }

    private var toolsCard: some View {
        let offers = NativeTool.offers(config.kind, model.id)
        return VKCard(title: "Habilidades y herramientas", symbol: "wrench.and.screwdriver", caption: "Las ejecuta \(config.name) en sus servidores. Vienen apagadas. El modelo decide cuándo usarlas, y VESPER aparta el costo máximo antes de mandar.") {
            if offers.isEmpty { Text("Este modelo no tiene herramientas propias que VESPER pueda usar con un costo conocido.").font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
            ForEach(offers, id: \.tool) { offer in
                Toggle(isOn: Binding(get: { config.tools[model.id]?.contains(offer.tool) ?? false }, set: { set(offer.tool, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(offer.tool.title, systemImage: offer.tool.symbol).foregroundStyle(VK.text)
                        Text(offer.detail).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                        if !offer.capped, !config.loose { Text("Para usarla, prendé «Permitir consultas sin techo» en la ficha de \(config.name).").font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .tint(VK.venus)
                .accessibilityIdentifier("herramienta-\(offer.tool.rawValue)")
            }
            if !offers.isEmpty { Text("Como mucho \(SpendQuote.mostUses) usos por respuesta, o menos si no entran en tu tope por consulta.").font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
            if let missing = NativeTool.missing(config.kind) { Text(missing).font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var effortCard: some View {
        if let efforts = model.efforts, !efforts.isEmpty {
            VKCard(title: "Cuánto piensa", symbol: "brain", caption: "Lo que piensa se cobra como respuesta. Vale para Manual.") {
                Picker("Cuánto piensa", selection: Binding(get: { config.efforts[model.id] }, set: { set($0) })) {
                    Text("Como el general (\((model.closest(to: app.hybrid.effort) ?? app.hybrid.effort).title.lowercased()))").tag(Effort?.none)
                    ForEach(efforts, id: \.self) { Text($0.title).tag(Effort?.some($0)) }
                }
                .tint(VK.venusText)
            }
        }
    }

    private var factsCard: some View {
        VKCard(title: "Qué sabe hacer", symbol: "info.circle") {
            fact("Mirar fotos", model.seesPhotos(config.kind) ? "sí" : model.sees == false ? "no" : "no se sabe: no se las mando")
            fact("Leer PDF enteros", model.readsPDF(config.kind) ? "sí" : "no, recibe solo el texto")
            if let context = model.context { fact("Contexto", context >= 1_000_000 ? "1 millón de tokens" : "\(context / 1000) mil tokens") }
            if let most = model.maxOutput { fact("Respuesta más larga", "\(most / 1000) mil tokens") }
            if let retires = model.retires { fact("Deja de funcionar", retires) }
            if config.kind == .anthropic, model.id.hasPrefix("claude-opus-5-6") { Text("Anthropic guarda 30 días lo que recibe este modelo.").font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
            if config.billing.chargesMoney {
                let price = config.prices[model.id] ?? model.price
                fact("Precio por millón", price.map { "entra \(MoneyField.plain($0.input)), sale \(MoneyField.plain($0.output)) US$" } ?? "no se publica")
                Button("Corregir el precio") { pricing = true }.buttonStyle(VKButtonStyle())
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.footnote).foregroundStyle(VK.muted)
            Spacer()
            Text(value).font(.footnote).foregroundStyle(VK.text).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func change(_ body: (inout ProviderConfig) -> Void) { if let i = app.hybrid.providers.firstIndex(where: { $0.id == provider }) { body(&app.hybrid.providers[i]) } }
    private func set(_ tool: NativeTool, _ on: Bool) {
        change { p in
            var now = p.tools[model.id] ?? []
            now.removeAll { $0 == tool }
            if on { now.append(tool) }
            p.tools[model.id] = now.isEmpty ? nil : now
        }
    }
    private func set(_ effort: Effort?) { change { $0.efforts[model.id] = effort } }
}

/// El precio de un modelo, si no se conoce o cambió.
struct PriceSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let provider: String
    let model: ModelInfo
    @State private var input: Money?
    @State private var output: Money?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: VK.Space.m) {
                Text("En dólares por millón de tokens, como lo publica el proveedor. Los topes se calculan con esto.").font(.footnote).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                MoneyField(title: "Entrada", value: $input, live: true)
                MoneyField(title: "Salida", value: $output, live: true)
                HStack {
                    Button("Guardar") {
                        if let input, let output { set((saved ?? model.price ?? Price(input: input, output: output)).corrected(input: input, output: output)) }
                        dismiss()
                    }
                    .buttonStyle(VKButtonStyle(primary: true)).disabled(input == nil || output == nil)
                    if saved != nil { Button("Usar el publicado") { set(nil); dismiss() }.buttonStyle(VKButtonStyle()) }
                }
                Spacer()
            }
            .padding(VK.Space.l)
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(model.name).navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { let now = saved ?? model.price; input = now?.input; output = now?.output }
    }
    private var saved: Price? { app.hybrid.provider(provider)?.prices[model.id] }
    private func set(_ price: Price?) {
        guard let i = app.hybrid.providers.firstIndex(where: { $0.id == provider }) else { return }
        app.hybrid.providers[i].prices[model.id] = price
    }
}
