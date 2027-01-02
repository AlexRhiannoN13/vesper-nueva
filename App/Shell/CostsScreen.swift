import SwiftUI
import UniformTypeIdentifiers

/// Gastos: lo que va, lo que queda y lo que no se puede pasar.
struct CostsScreen: View {
    @EnvironmentObject private var app: AppModel
    var openProviders: () -> Void
    @State private var editing: Fund?
    @State private var entries: [SpendEntry] = []
    @State private var days: [(day: Date, cost: Money)] = []
    @State private var top: [(id: String, cost: Money, queries: Int)] = []
    @State private var cut = SpendLedger.Cut.model
    @State private var parts: [(name: String, totals: SpendLedger.Totals)] = []
    @State private var exporting = false
    @State private var csv = CSVFile(text: "")

    private let accent = VK.accent(Feature.costs.accentHex)

    var body: some View {
        VKScreen(title: "Gastos", purpose: Feature.costs.subtitle, symbol: Feature.costs.symbol, accent: accent) {
            if app.ledger == nil {
                VKCard(title: "Sin registro", symbol: "exclamationmark.triangle", accent: VK.danger, caption: "El registro de gastos no se pudo abrir. Mientras tanto no sale ninguna consulta. Cerrá la app y volvé a abrirla.") { EmptyView() }
            }
            nowCard
            balanceCard
            capsCard
            providersCard
            cutCard
            historyCard
        }
        .onAppear { reload() }
        .onChange(of: cut) { _, now in parts = app.ledger?.breakdown(now) ?? [] }
        .sheet(item: $editing, onDismiss: { reload() }) { FundSheet(fund: $0).environmentObject(app) }
        .fileExporter(isPresented: $exporting, document: csv, contentType: .commaSeparatedText, defaultFilename: "gastos-vesper") { result in
            if case .failure = result { app.notice = "No se pudo guardar el archivo." }
        }
    }

    private func reload() {
        app.refreshSpend()
        entries = app.ledger?.recent(limit: 30) ?? []
        days = app.ledger?.daily(days: 14) ?? []
        top = app.ledger?.topThreads() ?? []
        parts = app.ledger?.breakdown(cut) ?? []
    }

    private func name(_ id: String) -> String { app.hybrid.provider(id)?.name ?? (id == RemoteSettings.account ? "Otro modelo" : id) }

    private var nowCard: some View {
        VKCard(title: "Este mes: \(app.spentMonth.text)", symbol: "chart.bar", accent: accent, caption: "Hoy: \(app.spentToday.text). Una consulta que se cortó se cuenta por lo máximo que pudo costar.") {
            if !app.spendAlerts.isEmpty {
                ForEach(app.spendAlerts, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
            }
            bar("Hoy", app.spentToday, app.hybrid.budget.daily)
            bar("Mes", app.spentMonth, app.hybrid.budget.monthly)
            if let most = days.map(\.cost).max(), most > .zero {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(days, id: \.day) { one in
                            RoundedRectangle(cornerRadius: 3).fill(one.cost == .zero ? VK.line : accent)
                                .frame(height: max(3, 64 * CGFloat(Double(one.cost.nano) / Double(most.nano)))).frame(maxWidth: .infinity)
                                .accessibilityLabel("\(one.day.formatted(date: .abbreviated, time: .omitted)): \(one.cost.text)")
                        }
                    }
                    .frame(height: 64, alignment: .bottom)
                    Text("Últimos 14 días. El más alto: \(most.text).").font(.caption2).foregroundStyle(VK.muted)
                }
            }
        }
    }

    private func bar(_ title: String, _ spent: Money, _ cap: Money?) -> some View {
        let part = cap.map { $0 > .zero ? min(1, Double(spent.nano) / Double($0.nano)) : 1 }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(VK.text)
                Spacer()
                Text(cap.map { "\(spent.text) de \($0.text)" } ?? "\(spent.text), sin tope").font(.caption.monospacedDigit()).foregroundStyle(VK.muted)
            }
            if let part { ProgressView(value: part).tint(part >= 1 ? VK.danger : part >= app.hybrid.alertAt ? VK.warn : VK.ok) }
        }
    }

    private var balanceCard: some View {
        VKCard(title: "Saldos y créditos", symbol: "banknote", accent: accent,
               caption: "Anotados por vos, menos lo que VESPER gastó desde esa fecha. Lo que gastes por otro lado no se ve acá: actualizalo cuando quieras. Se usa primero lo que vence antes.") {
            let funds = app.ledger?.funds() ?? []
            ForEach(app.hybrid.providers.filter { app.keyLimits[$0.id] != nil }) { provider in
                Text("\(provider.name): \(app.keyLimits[provider.id]?.line ?? "")").font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(app.hybrid.providers.filter { p in funds.contains { $0.provider == p.id } }) { provider in
                let slots = app.ledger?.slots(of: provider.id) ?? []
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                    ForEach(funds.filter { $0.provider == provider.id }) { fund in
                        Button { editing = fund } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fund.label.isEmpty ? fund.kind.title : fund.label).font(.footnote).foregroundStyle(VK.text)
                                    Text(when(fund, slots.first { $0.id == fund.id })).font(.caption2).foregroundStyle(VK.muted)
                                }
                                Spacer()
                                Text(left(fund, slots.first { $0.id == fund.id })).font(.footnote.monospacedDigit()).foregroundStyle(VK.text)
                                Image(systemName: "pencil").font(.caption).foregroundStyle(VK.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if let slot = slots.first(where: { $0.id == fund.id }), let ahead = Forecast.make(slot, now: Date()) {
                            Text(ahead.line(of: fund.amount) { $0.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "es_AR"))) })
                                .font(.caption2).foregroundStyle(ahead.runsOut == nil ? VK.muted : VK.warn).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(VK.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.6)))
            }
            Menu {
                ForEach(app.hybrid.providers) { provider in Button(provider.name) { editing = Fund(provider: provider.id, amount: .zero, confirmed: false) } }
            } label: { Label("Anotar un saldo o crédito", systemImage: "plus") }
                .buttonStyle(VKButtonStyle(primary: funds.isEmpty))
        }
    }

    private func left(_ fund: Fund, _ slot: FundSlot?) -> String {
        if !fund.confirmed { return "\(fund.amount.text), sin comprobar" }
        guard let slot else { return fund.starts > Date() ? "todavía no" : "vencido" }
        return "\(slot.left.text) de \(fund.amount.text)"
    }
    private func when(_ fund: Fund, _ slot: FundSlot?) -> String {
        if !fund.confirmed { return "No se usa hasta que lo marques como acreditado" }
        let day: (Date) -> String = { $0.formatted(date: .abbreviated, time: .omitted) }
        if fund.starts > Date() { return "Desde el \(day(fund.starts))" }
        if let until = slot?.until ?? fund.ends { return (fund.kind == .monthly ? "Se renueva el " : "Vence el ") + day(until) }
        return "Anotado el \(day(fund.starts))"
    }

    /// Lo mismo, mirado de otra forma.
    private var cutCard: some View {
        VKCard(title: "En qué se fue este mes", symbol: "chart.pie", accent: accent) {
            Picker("Repartir por", selection: $cut) {
                Text("Modelo").tag(SpendLedger.Cut.model)
                Text("Modo").tag(SpendLedger.Cut.mode)
                Text("Agente").tag(SpendLedger.Cut.agent)
                Text("Tarea").tag(SpendLedger.Cut.task)
            }
            .pickerStyle(.segmented)
            if parts.isEmpty { Text(cut == .agent || cut == .task ? "Todavía no hubo agentes." : "Este mes no hubo consultas afuera.").font(.footnote).foregroundStyle(VK.muted) }
            ForEach(parts, id: \.name) { part in
                let t = part.totals
                line(label(part.name), t.cost,
                     "\(asked(t.queries)) · entraron \(count(t.input)), de caché \(count(t.cached)), salieron \(count(t.output)) tokens" + (t.reasoning > 0 ? ", \(count(t.reasoning)) pensando" : ""))
            }
        }
    }

    private func label(_ raw: String) -> String {
        switch cut {
        case .mode: return BrainMode(rawValue: raw)?.title ?? raw
        case .agent: return AgentRole(rawValue: raw)?.title ?? (raw == "director" ? "Director" : raw == "consulta" ? "Pedidos a otro modelo" : raw)
        case .task: return app.tasks.first { $0.id == raw }?.title ?? "Tarea borrada"
        case .model: return raw
        }
    }

    private var capsCard: some View {
        VKCard(title: "Topes generales", symbol: "lock.shield", accent: accent,
               caption: "Antes de mandar algo, VESPER aparta lo máximo que puede costar. Si no entra en el tope, no lo manda. Nunca compra saldo ni activa recargas.") {
            MoneyField(title: "Por consulta", value: $app.hybrid.budget.perRequest)
            MoneyField(title: "Por día", value: $app.hybrid.budget.daily)
            MoneyField(title: "Por mes", value: $app.hybrid.budget.monthly)
            Stepper("Avisar al \(Int(app.hybrid.alertAt * 100)) %", value: $app.hybrid.alertAt, in: 0.5...0.95, step: 0.05).font(.subheadline)
            Text("Revisá que las recargas automáticas estén apagadas en la web de cada proveedor: desde acá no se pueden ver.").font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var providersCard: some View {
        VKCard(title: "Por proveedor y por charla", symbol: Feature.providers.symbol, accent: accent) {
            let used = (app.hybrid.providers + [app.hybrid.eleven, ProviderConfig(kind: .custom, id: RemoteSettings.account, name: "Otro modelo")]).compactMap { p in app.ledger.map { (p, $0.month(p.id)) } }.filter { $0.1.queries > 0 }
            if used.isEmpty { Text("Este mes no hubo consultas afuera.").font(.footnote).foregroundStyle(VK.muted) }
            ForEach(used, id: \.0.id) { provider, sum in
                line(provider.name, sum.cost, "\(asked(sum.queries)) · entraron \(count(sum.input)), de caché \(count(sum.cached)), salieron \(count(sum.output)) tokens")
            }
            if !top.isEmpty {
                Divider()
                ForEach(top, id: \.id) { one in line(app.archive.threads.first { $0.id == one.id }?.title ?? "Charla borrada", one.cost, asked(one.queries)) }
            }
            Button { openProviders() } label: { Label("Abrir Proveedores", systemImage: "chevron.right") }.buttonStyle(VKButtonStyle())
        }
    }

    private func asked(_ n: Int) -> String { n == 1 ? "1 consulta" : "\(n) consultas" }
    private func count(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "es_AR"))) }

    private func line(_ title: String, _ cost: Money, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(VK.text).lineLimit(1)
                Spacer()
                Text(cost.text).font(.footnote.monospacedDigit()).foregroundStyle(VK.text)
            }
            Text(detail).font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var historyCard: some View {
        VKCard(title: "Últimas consultas", symbol: "list.bullet", accent: accent, caption: "Solo números y nombres de modelos. Nunca el texto.") {
            if entries.isEmpty { Text("Todavía no hay.").font(.footnote).foregroundStyle(VK.muted) }
            ForEach(entries) { e in
                line("\(name(e.provider)) · \(e.model)", e.cost, "\(e.at.formatted(date: .numeric, time: .shortened)) · \(e.state.title) · \(count(e.use.totalInput))+\(count(e.use.output)) tokens")
            }
            if !entries.isEmpty {
                Button {
                    csv = CSVFile(text: app.ledger?.csv(names: Dictionary(app.hybrid.providers.map { ($0.id, $0.name) } + [(RemoteSettings.account, "Otro modelo")], uniquingKeysWith: { a, _ in a })) ?? "")
                    exporting = true
                } label: { Label("Guardar el historial (CSV)", systemImage: "square.and.arrow.down") }
                    .buttonStyle(VKButtonStyle())
            }
        }
    }
}

struct CSVFile: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// Anotar o corregir un saldo.
struct FundSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var fund: Fund
    @State private var amount: Money?
    @State private var expires = false
    @State private var known = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tipo", selection: $fund.kind) { ForEach(Fund.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                    TextField("Nombre, si querés", text: $fund.label)
                    MoneyField(title: fund.kind == .monthly ? "Por mes" : "Cuánto hay", value: $amount, live: true)
                } footer: {
                    Text(fund.kind == .monthly ? "Cada mes arranca entero y lo que sobra se pierde." : "El número que ves hoy en la web del proveedor.")
                }
                Section {
                    DatePicker(fund.kind == .monthly ? "Primer día" : "Vale desde", selection: $fund.starts)
                    Toggle(fund.kind == .monthly ? "Termina en una fecha" : "Vence", isOn: $expires)
                    if expires { DatePicker("Hasta", selection: Binding(get: { fund.ends ?? Date().addingTimeInterval(30 * 86_400) }, set: { fund.ends = $0 })) }
                    Toggle("Ya comprobé que está acreditado", isOn: $fund.confirmed)
                } footer: { Text("Sin esa marca, VESPER no lo cuenta ni lo usa. Lo gastado antes de «desde» no se descuenta.") }
                if known {
                    Section {
                        Button("Actualizar: el saldo es este desde ahora") { fund.starts = Date(); save() }.disabled(fund.kind == .monthly || amount == nil)
                        Button("Borrar", role: .destructive) { app.ledger?.deleteFund(fund.id); dismiss() }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(app.hybrid.provider(fund.provider)?.name ?? "Saldo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save() }.disabled((amount ?? .zero) <= .zero) }
            }
        }
        .onAppear {
            known = app.ledger?.funds(fund.provider).contains { $0.id == fund.id } ?? false
            amount = fund.amount > .zero ? fund.amount : nil
            expires = fund.ends != nil
        }
    }

    private func save() {
        fund.amount = amount ?? .zero
        if !expires { fund.ends = nil } else if fund.ends == nil { fund.ends = Date().addingTimeInterval(30 * 86_400) }
        do { try app.ledger?.save(fund) } catch { app.notice = "No se pudo guardar el saldo." }
        app.hybridRunner?.wake(fund.provider)
        app.refreshSpend()
        dismiss()
    }
}
