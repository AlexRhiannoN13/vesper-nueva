import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension AgentStatus {
    var title: String {
        switch self {
        case .running: return "Trabajando"
        case .paused: return "En pausa"
        case .needsYes: return "Espera tu sí"
        case .needsMoney: return "Llegó a un límite"
        case .done: return "Terminada"
        case .failed: return "Se detuvo"
        case .cancelled: return "Cancelada"
        }
    }
    var color: Color {
        switch self {
        case .running: return VK.venusText
        case .done: return VK.ok
        case .needsYes, .needsMoney: return VK.warn
        case .failed: return VK.danger
        case .paused, .cancelled: return VK.muted
        }
    }
}

/// Encargos largos: se crean acá, se ven trabajar y se pueden pausar o retomar.
struct TasksScreen: View {
    @EnvironmentObject private var app: AppModel
    var open: (Feature) -> Void
    @State private var creating = false
    @State private var made: String?
    @State private var shown: Shown?

    private struct Shown: Identifiable { var id: String }
    private let accent = VK.accent(Feature.tasks.accentHex)

    var body: some View {
        VKScreen(title: Feature.tasks.title, purpose: Feature.tasks.subtitle, symbol: Feature.tasks.symbol, accent: accent) {
            VKCard(title: "Nueva tarea", symbol: "plus.circle", accent: accent,
                   caption: "Claude arma un plan, usa herramientas de verdad y puede repartir partes a ayudantes más baratos. Todo entra en un solo límite de gasto, que elegís antes de empezar.") {
                if let why = app.tasksBlocked {
                    Text(why).font(.footnote).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true)
                    Button { open(why.contains("saldo") ? .costs : .providers) } label: { Label("Arreglarlo", systemImage: "chevron.right") }.buttonStyle(VKButtonStyle(primary: true))
                } else {
                    Button { creating = true } label: { Label("Crear una tarea", systemImage: "plus") }.buttonStyle(VKButtonStyle(primary: true)).accessibilityIdentifier("crear-tarea")
                }
                Text("Con la app cerrada no trabaja. Si salís, le pide a iOS seguir un rato; si iOS no lo deja, queda en pausa y sigue cuando volvés.").font(.caption2).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !app.tasks.isEmpty {
                VKCard(title: "Tus tareas", symbol: Feature.tasks.symbol, accent: accent) {
                    ForEach(app.tasks) { job in
                        Button { shown = Shown(id: job.id) } label: { row(job) }.buttonStyle(.plain)
                            .accessibilityLabel("Tarea \(job.title), \(job.state.status.title)")
                    }
                }
            }
        }
        .sheet(isPresented: $creating, onDismiss: { if let id = made { made = nil; shown = Shown(id: id) } }) { NewTaskSheet { made = $0 }.environmentObject(app) }
        .sheet(item: $shown) { TaskDetail(id: $0.id).environmentObject(app) }
    }

    private func row(_ job: TaskJob) -> some View {
        HStack(alignment: .top, spacing: VK.Space.s) {
            Circle().fill(job.state.status.color).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text).multilineTextAlignment(.leading)
                let ready = job.plan.filter { $0.state == .listo }.count
                Text(job.state.status.title + (job.plan.isEmpty ? "" : " · \(ready) de \(job.plan.count) pasos") + " · \(job.spent.text)").font(.caption).foregroundStyle(VK.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
        }
        .padding(VK.Space.s)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.6)))
        .contentShape(Rectangle())
    }
}

/// Qué hacer, con qué permisos y hasta cuánto.
struct NewTaskSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Con esto la tarea trabaja adentro de un proyecto de Studio: con sus archivos, y lo que haga vuelve ahí.
    var project: StudioProject? = nil
    var started: (String) -> Void
    @State var request = ""
    @State private var files: [OutgoingFile] = []
    @State private var pictures: [(name: String, picture: MadePicture)] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var permits = TaskPermits()
    @State private var limit: Money? = .usd(0.50)
    @State private var each: Money?
    @State private var minutes = 15
    @State private var model = "claude-opus-5-6"
    @State private var effort = Effort.medium
    @State private var picking = false
    @State private var reading: String?
    @State private var picksPeer = false

    private var choices: [ModelInfo] {
        let all = app.taskProvider.flatMap { app.catalogs[$0.id] } ?? []
        let good = all.filter { $0.id.hasPrefix("claude-") && $0.thinks != false }
        return good.contains { $0.id == model } ? good : [ModelInfo(id: model, name: "Claude Opus 5.6")] + good
    }
    private var cap: Money? { [app.hybrid.budget.perRequest, app.taskProvider?.budget.perRequest].compactMap { $0 }.min() }

    var body: some View {
        NavigationStack {
            Form {
                if let project {
                    Section { Label("\(project.name): lleva sus indicaciones, lo anotado y \(project.files.count) archivos", systemImage: Feature.studio.symbol).font(.footnote) }
                }
                Section("Qué querés que haga") {
                    TextField("Contalo con detalle: qué hay que entregar y qué tener en cuenta", text: $request, axis: .vertical).lineLimit(4...12).accessibilityIdentifier("pedido-tarea")
                    ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                        HStack { Label(file.name, systemImage: "doc.text").lineLimit(1); Spacer(); Button(role: .destructive) { files.remove(at: index) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).accessibilityLabel("Quitar \(file.name)") }
                    }
                    ForEach(Array(pictures.enumerated()), id: \.offset) { index, one in
                        HStack { Label(one.name, systemImage: "photo").lineLimit(1); Spacer(); Button(role: .destructive) { pictures.remove(at: index) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).accessibilityLabel("Quitar \(one.name)") }
                    }
                    Button { picking = true } label: { Label(reading ?? "Agregar archivos", systemImage: "paperclip") }.disabled(reading != nil)
                    if sendsPhotos {
                        PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .images) { Label("Agregar fotos o capturas", systemImage: "photo.on.rectangle") }.disabled(reading != nil)
                    } else {
                        Text("De una imagen viaja solo el texto que tenga. Para que la mire, permitile a Anthropic recibir fotos en Proveedores.").font(.caption).foregroundStyle(VK.muted)
                    }
                }
                Section {
                    Toggle("Buscar y leer en internet", isOn: $permits.web)
                    Toggle("Repartir a ayudantes", isOn: $permits.helpers)
                    Toggle("Buscar en mi memoria", isOn: $permits.memory)
                    Toggle("Mirar mi agenda", isOn: $permits.agendaRead)
                    Toggle("Proponer recordatorios y eventos", isOn: $permits.agendaWrite)
                    Toggle("Proponer recuerdos", isOn: $permits.remember)
                } header: { Text("Qué puede usar") } footer: { Text("Anthropic va a leer el pedido, los archivos que agregues y lo que encuentre con esto. Crear algo en tu agenda o en tu memoria te pide el sí cada vez.") }
                Section {
                    if models.isEmpty {
                        Text("Para crear imágenes hace falta xAI o Google Gemini, con su clave, en Proveedores.").font(.footnote).foregroundStyle(VK.muted)
                    } else {
                        Toggle("Crear imágenes", isOn: Binding(get: { permits.pictures != nil }, set: { on in permits.pictures = on ? MediaOrder(models[0]) : nil })).accessibilityIdentifier("tarea-imagenes")
                        if let order = permits.pictures {
                            Picker("Con", selection: Binding(get: { order.model }, set: { model in var next = order; next.model = model; permits.pictures = next.clean })) { ForEach(models) { Text($0.title).tag($0) } }
                            Picker("Tamaño", selection: Binding(get: { order.size }, set: { size in permits.pictures?.size = size })) { ForEach(order.model.sizes, id: \.self) { Text($0).tag($0) } }
                        }
                    }
                } header: { Text("Imágenes") } footer: {
                    if let order = permits.pictures, let most = each ?? cap, order.clean.ceiling > most { Text("Cada una puede costar \(order.clean.ceiling.text) y acá permitís hasta \(most.text) por vuelta: subilo en «Cada vuelta, hasta» o elegí un tamaño menor.").foregroundStyle(VK.warn) }
                    else if let order = permits.pictures { Text("\(order.price.text) cada una. Antes de crear cada una te muestra la descripción y te pide el sí. Cuenta en el límite de la tarea.") }
                }
                Section {
                    if let peer = permits.peer {
                        Button { picksPeer = true } label: { LabeledContent("Modelo", value: peer.title) }.accessibilityIdentifier("tarea-otro-modelo")
                        Button("No usar otro modelo", role: .destructive) { permits.peer = nil }
                    } else {
                        Button { picksPeer = true } label: { Label("Elegir un modelo más barato", systemImage: "arrow.triangle.branch") }.accessibilityIdentifier("tarea-otro-modelo")
                    }
                } header: { Text("Para lo sencillo") } footer: {
                    if let peer = permits.peer, let why = app.peerTrouble(peer, permits) { Text(why).foregroundStyle(VK.warn) }
                    else if let peer = permits.peer { Text("Claude le puede pasar a \(peer.title) pedidos como resumir, traducir o sacar datos, con el texto de tus archivos. Sale de tu saldo de ahí y cuenta en el límite de la tarea.") }
                    else { Text("Uno de otro proveedor, para usar también ese saldo. Claude sigue dirigiendo y revisa lo que contesta.") }
                }
                Section {
                    MoneyField(title: "Hasta", value: $limit, live: true)
                    if cap != nil { MoneyField(title: "Cada vuelta, hasta", value: $each, live: true) }
                    Stepper("Hasta \(minutes) minutos de trabajo", value: $minutes, in: 5...60, step: 5)
                } header: { Text("Límite de esta tarea") } footer: {
                    Text("Cuenta todo: el director, los ayudantes y los reintentos. Tus topes por día y por mes también valen." + (cap.map { " Tu tope por consulta es \($0.text): si acá ponés más, vale solo para las vueltas de esta tarea. Con archivos largos, \($0.text) puede no alcanzar." } ?? ""))
                }
                Section("Quién la dirige") {
                    Picker("Modelo", selection: $model) { ForEach(choices) { Text($0.name).tag($0.id) } }
                    Picker("Cuánto piensa", selection: $effort) { ForEach([Effort.low, .medium, .high, .xhigh], id: \.self) { Text($0.title).tag($0) } }
                    if model.hasPrefix("claude-opus-5-6") { Text("Anthropic guarda 30 días lo que recibe este modelo.").font(.caption).foregroundStyle(VK.muted) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle("Nueva tarea").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Empezar") {
                        guard let limit, let id = app.makeTask(request, files: files, pictures: pictures, permits: permits, limit: limit, perCall: each == cap ? nil : each, minutes: minutes, model: model, effort: effort, project: project?.id) else { return }
                        dismiss()
                        started(id)
                    }
                    .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (limit ?? .zero) <= .zero || reading != nil || permits.peer.map { app.peerTrouble($0, permits) != nil } == true)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .text, .sourceCode, .json, .html, .image], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { attach(urls) }
            }
            .sheet(isPresented: $picksPeer) {
                ModelPickerSheet(chosen: permits.peer?.ref) { ref in
                    guard let p = app.hybrid.provider(ref.provider) else { return }
                    permits.peer = TaskPeer(ref: ref, title: "\(app.info(ref.model, of: p).name) de \(p.name)")
                }
                .environmentObject(app)
            }
            .onChange(of: photos) { _, items in if !items.isEmpty { attach(items) } }
        }
        .onAppear {
            permits.memory = app.taskProvider?.share.memory ?? false
            each = cap
            switch app.hybrid.preference {
            case .saving: limit = .usd(0.25); effort = .low
            case .balanced: break
            case .quality: limit = .usd(1.50); effort = .high
            }
        }
    }

    private var sendsPhotos: Bool { app.taskProvider?.share.photos == true }
    private var models: [MediaModel] { app.pictureModels }

    private func attach(_ items: [PhotosPickerItem]) {
        reading = "Preparando las fotos…"
        Task {
            var missed = 0
            for item in items where pictures.count < 10 {
                let data = try? await item.loadTransferable(type: Data.self)
                let made = await Task.detached(priority: .userInitiated) { data.flatMap { ImagePixels.picture($0, side: TaskPicture.side) } }.value
                if let made { pictures.append((name: "foto \(pictures.count + 1).jpg", picture: made)) } else { missed += 1 }
            }
            photos = []
            reading = nil
            if missed > 0 { app.notice = missed == 1 ? "No pude abrir una foto." : "No pude abrir \(missed) fotos." }
        }
    }

    private func attach(_ urls: [URL]) {
        reading = "Leyendo…"
        Task {
            var problems: [String] = []
            for url in urls {
                reading = "Leyendo \(url.lastPathComponent)…"
                if sendsPhotos, pictures.count < 10, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true, UTType(filenameExtension: url.pathExtension)?.conforms(to: .svg) != true {
                    if let made = await Task.detached(priority: .userInitiated, operation: { ImagePixels.picture(url, side: TaskPicture.side) }).value {
                        pictures.append((name: url.deletingPathExtension().lastPathComponent + ".jpg", picture: made))
                        continue
                    }
                }
                do {
                    var file = try await Task.detached(priority: .userInitiated) { try await DocumentReader.read(url) { _, _ in } }.value.file
                    // Dos con el mismo nombre se pisarían.
                    if files.contains(where: { $0.name.caseInsensitiveCompare(file.name) == .orderedSame }) { file.name = "\(files.count + 1)-" + file.name }
                    files.append(file)
                } catch { problems.append((error as? VesperError)?.message ?? "No pude leer \(url.lastPathComponent).") }
            }
            reading = nil
            if !problems.isEmpty { app.notice = problems.joined(separator: " ") }
        }
    }
}

/// Una tarea por dentro: el plan, lo que está haciendo, los ayudantes, lo que pide y lo que entregó.
struct TaskDetail: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var erase = false
    @State private var extending = false
    @State private var widening = false
    @State private var unfolded = Set<String>()
    @State private var preview: TaskFile?

    private var job: TaskJob? { app.tasks.first { $0.id == id } }
    private let accent = VK.accent(Feature.tasks.accentHex)

    var body: some View {
        NavigationStack {
            ScrollView {
                if let job {
                    VStack(alignment: .leading, spacing: VK.Space.l) {
                        statusCard(job)
                        if job.state.status == .needsYes { yesCard(job) }
                        if let text = job.state.outcome, job.state.status == .done { resultCard(job, text) }
                        if !job.plan.isEmpty { planCard(job) }
                        if !job.files.isEmpty { filesCard(job) }
                        if !job.helpers.isEmpty { helpersCard(job) }
                        stepsCard(job)
                        Button(role: .destructive) { erase = true } label: { Label("Borrar la tarea", systemImage: "trash") }.buttonStyle(VKButtonStyle()).disabled(job.running)
                            .confirmationDialog("¿Borrar esta tarea y sus archivos?", isPresented: $erase, titleVisibility: .visible) {
                                Button("Borrar", role: .destructive) { app.deleteTask(id); dismiss() }
                                Button("Cancelar", role: .cancel) {}
                            } message: { Text("No se puede deshacer. Lo gastado queda en Gastos.") }
                    }
                    .padding(VK.Space.m)
                }
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle("Tarea").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .sheet(item: $preview) { file in FilePreview(file: file, task: id).environmentObject(app) }
        }
    }

    private func statusCard(_ job: TaskJob) -> some View {
        VKCard(title: job.title, symbol: Feature.tasks.symbol, accent: accent) {
            HStack {
                if job.running { ProgressView().controlSize(.small) }
                Text(job.state.status.title).font(.subheadline.weight(.semibold)).foregroundStyle(job.state.status.color).accessibilityIdentifier("estado-tarea")
                Spacer()
                Text("\(job.spent.text) de \(job.state.limits.total.text)").font(.caption.monospacedDigit()).foregroundStyle(VK.muted)
            }
            ProgressView(value: min(1, Double(job.spent.nano) / Double(max(1, job.state.limits.total.nano)))).tint(accent)
            if job.running, let now = app.taskLive[id], !now.isEmpty { Text(now.suffix(280)).font(.footnote).foregroundStyle(VK.muted).lineLimit(5) }
            if job.running, app.pausing.contains(id) { Text("Termina esta vuelta, que ya está paga, y se detiene.").font(.footnote).foregroundStyle(VK.text) }
            if !job.running, job.state.status != .done, job.state.status != .needsYes, let why = job.state.outcome { Text(why).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true) }
            HStack {
                switch job.state.status {
                case .running:
                    if app.pausing.contains(id) {
                        Button { app.pauseTask(id, now: true) } label: { Label("Cortar ya", systemImage: "stop.fill") }.buttonStyle(VKButtonStyle())
                    } else {
                        Button { app.pauseTask(id) } label: { Label("Pausar", systemImage: "pause.fill") }.buttonStyle(VKButtonStyle())
                    }
                    Button { app.cancelTask(id) } label: { Label("Cancelar", systemImage: "xmark") }.buttonStyle(VKButtonStyle())
                case .paused, .failed:
                    Button { app.runTask(id) } label: { Label("Seguir", systemImage: "play.fill") }.buttonStyle(VKButtonStyle(primary: true))
                    Button { app.cancelTask(id) } label: { Label("Cancelar", systemImage: "xmark") }.buttonStyle(VKButtonStyle())
                case .needsMoney where job.state.tight != nil:
                    Button { widening = true } label: { Label("Permitir vueltas más caras", systemImage: "arrow.up.right") }.buttonStyle(VKButtonStyle(primary: true)).accessibilityIdentifier("permitir-vueltas")
                    Button { app.cancelTask(id) } label: { Label("Terminar acá", systemImage: "xmark") }.buttonStyle(VKButtonStyle())
                case .needsMoney where job.state.walled == true:
                    Button { app.runTask(id) } label: { Label("Seguir", systemImage: "play.fill") }.buttonStyle(VKButtonStyle(primary: true))
                    Button { app.cancelTask(id) } label: { Label("Terminar acá", systemImage: "xmark") }.buttonStyle(VKButtonStyle())
                case .needsMoney:
                    Button { extending = true } label: { Label("Sumar presupuesto", systemImage: "plus") }.buttonStyle(VKButtonStyle(primary: true))
                    Button { app.cancelTask(id) } label: { Label("Terminar acá", systemImage: "xmark") }.buttonStyle(VKButtonStyle())
                case .needsYes, .done, .cancelled: EmptyView()
                }
            }
            .confirmationDialog("¿Cuánto puede costar cada vuelta de esta tarea?", isPresented: $widening, titleVisibility: .visible) {
                if let need = job.state.tight {
                    // Redondeado para arriba, a cinco centavos.
                    let step: Int64 = 50_000_000, first = Money(nano: (need.nano + step - 1) / step * step)
                    Button("Hasta \(first.text)") { app.widenTask(id, to: first) }
                    if first + first <= job.state.limits.total { Button("Hasta \((first + first).text)") { app.widenTask(id, to: first + first) } }
                }
                Button("Cancelar", role: .cancel) {}
            } message: { Text("Vale solo para esta tarea, que sigue sin poder pasar de \(job.state.limits.total.text) en total. Tu tope por consulta no cambia.") }
            .confirmationDialog("¿Cuánto más puede gastar esta tarea?", isPresented: $extending, titleVisibility: .visible) {
                ForEach([0.25, 0.5, 1.0, 2.0], id: \.self) { more in Button("Hasta \(Money.usd(more).text) más") { app.extendTask(id, by: .usd(more)) } }
                Button("Cancelar", role: .cancel) {}
            } message: { Text("También suma 10 minutos y 16 vueltas. Tus topes por día y por mes no cambian.") }
        }
    }

    private func yesCard(_ job: TaskJob) -> some View {
        VKCard(title: "Necesito tu sí", symbol: "hand.raised", accent: VK.warn, caption: "No hago ninguna de estas cosas sin que la apruebes.") {
            ForEach(job.waiting, id: \.id) { call in
                VStack(alignment: .leading, spacing: 6) {
                    Text(Director.describe(call, job.permits)).font(.subheadline).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Sí, hacelo") { app.answerTask(id, call.id, yes: true) }.buttonStyle(VKButtonStyle(primary: true))
                        Button("No") { app.answerTask(id, call.id, yes: false) }.buttonStyle(VKButtonStyle())
                    }
                }
            }
        }
    }

    private func resultCard(_ job: TaskJob, _ text: String) -> some View {
        VKCard(title: "Resultado", symbol: "checkmark.seal", accent: VK.ok) {
            MarkdownView(text: text).foregroundStyle(VK.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !job.state.sources.isEmpty {
                Text("Fuentes").font(.caption.weight(.semibold)).foregroundStyle(VK.muted)
                ForEach(job.state.sources.prefix(20), id: \.self) { one in if let url = URL(string: one) { Link(destination: url) { Text(one).font(.caption2).lineLimit(1).foregroundStyle(VK.venusText) } } }
            }
            ShareLink(item: Director.report(job)) { Label("Compartir el informe", systemImage: "square.and.arrow.up") }.buttonStyle(VKButtonStyle())
        }
    }

    private func planCard(_ job: TaskJob) -> some View {
        VKCard(title: "Plan", symbol: "list.bullet.clipboard", accent: accent) {
            ForEach(Array(job.plan.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: VK.Space.s) {
                    Image(systemName: step.state == .listo ? "checkmark.circle.fill" : step.state == .en_curso ? "circle.dotted" : step.state == .descartado ? "minus.circle" : "circle")
                        .foregroundStyle(step.state == .listo ? VK.ok : step.state == .en_curso ? VK.venusText : VK.muted)
                    Text(step.title).font(.footnote).foregroundStyle(step.state == .descartado ? VK.muted : VK.text).strikethrough(step.state == .descartado).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func filesCard(_ job: TaskJob) -> some View {
        VKCard(title: "Archivos", symbol: "folder", accent: accent) {
            ForEach(job.files) { file in
                HStack {
                    if file.isPicture, let image = RowCache.thumbnail(app.taskPicture(file, of: id), side: 240) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
                    }
                    Button { preview = file } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name).font(.footnote.weight(.semibold)).foregroundStyle(VK.text).lineLimit(1)
                            Text((file.made ? "lo hizo esta tarea" : "lo agregaste vos") + " · \(file.measure)").font(.caption2).foregroundStyle(VK.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if file.made, !job.running, let url = app.taskFile(file, of: id) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Compartir \(file.name)") }
                }
            }
        }
    }

    private func helpersCard(_ job: TaskJob) -> some View {
        VKCard(title: "Ayudantes", symbol: "person.2", accent: accent) {
            ForEach(job.helpers) { helper in
                let open = unfolded.contains(helper.id)
                VStack(alignment: .leading, spacing: 4) {
                    Button { if open { unfolded.remove(helper.id) } else { unfolded.insert(helper.id) } } label: {
                        HStack {
                            Image(systemName: helper.role.symbol).foregroundStyle(accent).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(helper.role.title).font(.footnote.weight(.semibold)).foregroundStyle(VK.text)
                                Text("\(helper.state.status.title) · \(name(helper.state.model)) · \(helper.state.spent.text)").font(.caption2).foregroundStyle(VK.muted)
                            }
                            Spacer()
                            if helper.state.status == .running { ProgressView().controlSize(.mini) }
                            Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(VK.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open {
                        Text(helper.ask).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                        ForEach(helper.state.steps) { step($0) }
                        if let text = helper.state.outcome { Text(text.prefix(1500)).font(.caption).foregroundStyle(VK.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
        }
    }

    private func stepsCard(_ job: TaskJob) -> some View {
        let all = job.state.steps, open = unfolded.contains("todo")
        return VKCard(title: "Lo que fue haciendo", symbol: "clock.arrow.circlepath", accent: accent) {
            if all.isEmpty { Text("Todavía nada.").font(.footnote).foregroundStyle(VK.muted) }
            ForEach(open ? all : Array(all.suffix(6))) { step($0) }
            if all.count > 6 { Button(open ? "Ver menos" : "Ver los \(all.count)") { if open { unfolded.remove("todo") } else { unfolded.insert("todo") } }.font(.caption) }
        }
    }

    private func step(_ one: AgentState.Step) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: one.kind == .problem ? "exclamationmark.triangle" : one.kind == .tool ? "wrench" : one.kind == .web ? "globe" : one.kind == .answer ? "checkmark" : "brain")
                .font(.caption2).foregroundStyle(one.kind == .problem ? VK.warn : VK.muted)
            VStack(alignment: .leading, spacing: 1) {
                Text(one.title).font(.caption).foregroundStyle(VK.text).lineLimit(2)
                if let detail = one.detail, !detail.isEmpty { Text(detail).font(.caption2).foregroundStyle(VK.muted).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if one.running == true { ProgressView().controlSize(.mini) } else if let cost = one.cost, cost > .zero { Text(cost.text).font(.caption2.monospacedDigit()).foregroundStyle(VK.muted) }
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ model: String) -> String { app.taskProvider.map { app.info(model, of: $0).name } ?? model }
}

struct FilePreview: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let file: TaskFile
    let task: String

    var body: some View {
        NavigationStack {
            ScrollView {
                if file.isPicture {
                    if let image = RowCache.thumbnail(app.taskPicture(file, of: task), side: 2048) {
                        Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(VK.Space.m).accessibilityLabel("Imagen \(file.name)")
                    } else { Text("No pude abrirla.").foregroundStyle(VK.muted).padding(VK.Space.m) }
                } else {
                Text(app.taskText(file, of: task).map { $0.count > 60_000 ? String($0.prefix(60_000)) + "\n…" : $0 } ?? "No pude abrirlo.")
                    .font(.footnote.monospaced()).foregroundStyle(VK.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(VK.Space.m)
                }
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }
}
