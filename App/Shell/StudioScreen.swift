import SwiftUI
import UniformTypeIdentifiers

/// Los proyectos de VESPER Studio.
struct StudioScreen: View {
    @EnvironmentObject private var app: AppModel
    var open: (Feature) -> Void
    @State private var name = ""
    @State private var naming = false
    @State private var shown: Shown?
    /// A dónde ir cuando la hoja termine de cerrarse.
    @State private var next: Feature?

    private struct Shown: Identifiable { var id: String }
    private let accent = VK.accent(Feature.studio.accentHex)

    var body: some View {
        VKScreen(title: Feature.studio.title, purpose: Feature.studio.subtitle, symbol: Feature.studio.symbol, accent: accent) {
            VKCard(title: "Proyectos", symbol: Feature.studio.symbol, accent: accent,
                   caption: "Cada uno tiene su propio contexto: lo que anotes en uno no aparece en los otros ni en el resto de las charlas.") {
                Button { name = ""; naming = true } label: { Label("Nuevo proyecto", systemImage: "plus") }.buttonStyle(VKButtonStyle(primary: app.projects.isEmpty)).accessibilityIdentifier("nuevo-proyecto")
                ForEach(app.projects) { project in
                    Button { shown = Shown(id: project.id) } label: { row(project) }.buttonStyle(.plain).accessibilityLabel("Proyecto \(project.name)")
                }
            }
        }
        .alert("Nuevo proyecto", isPresented: $naming) {
            TextField("Nombre", text: $name)
            Button("Crear") { if let id = app.makeProject(name) { Task { try? await Task.sleep(for: .milliseconds(450)); shown = Shown(id: id) } } }
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(item: $shown, onDismiss: { if let feature = next { next = nil; open(feature) } }) { one in
            ProjectSheet(id: one.id) { feature in next = feature; shown = nil }
            .environmentObject(app)
        }
    }

    private func row(_ project: StudioProject) -> some View {
        HStack(spacing: VK.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.subheadline.weight(.semibold)).foregroundStyle(VK.text)
                Text("\(project.files.count == 1 ? "1 archivo" : "\(project.files.count) archivos") · \(project.notes.count == 1 ? "1 nota" : "\(project.notes.count) notas") · \(project.outside ? "puede salir" : "solo en el iPhone")").font(.caption).foregroundStyle(VK.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
        }
        .padding(VK.Space.s)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VK.mine.opacity(0.6)))
        .contentShape(Rectangle())
    }
}

/// Un proyecto por dentro.
struct ProjectSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    var open: (Feature) -> Void
    @State private var brief = ""
    @State private var note = ""
    @State private var picking = false
    @State private var tasking = false
    @State private var task: TaskRef?
    @State private var made: String?
    @State private var preview: TaskFile?
    @State private var erase = false
    @State private var allFiles = false
    @FocusState private var writing: Bool

    private struct TaskRef: Identifiable { var id: String }
    private var project: StudioProject? { app.projects.first { $0.id == id } }
    private let accent = VK.accent(Feature.studio.accentHex)

    var body: some View {
        NavigationStack {
            ScrollView {
                if let project {
                    VStack(alignment: .leading, spacing: VK.Space.l) {
                        workCard(project)
                        briefCard(project)
                        notesCard(project)
                        filesCard(project)
                        Button(role: .destructive) { erase = true } label: { Label("Borrar el proyecto", systemImage: "trash") }.buttonStyle(VKButtonStyle())
                            .confirmationDialog("¿Borrar «\(project.name)»?", isPresented: $erase, titleVisibility: .visible) {
                                Button("Borrar", role: .destructive) { app.deleteProject(id); dismiss() }
                                Button("Cancelar", role: .cancel) {}
                            } message: { Text("Se borran sus archivos y sus notas de VESPER. Los originales no se tocan, y sus charlas y tareas quedan.") }
                    }
                    .padding(VK.Space.m)
                }
            }
            .vkKeyboardDismiss()
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(project?.name ?? "Proyecto").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { keepBrief(); dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder, .pdf, .text, .sourceCode, .json, .html, .commaSeparatedText, .image, .data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { app.addToProject(id, urls) }
            }
            .sheet(item: $preview) { ProjectFileSheet(project: id, file: $0).environmentObject(app) }
            .sheet(item: $task) { TaskDetail(id: $0.id).environmentObject(app) }
            .sheet(isPresented: $tasking, onDismiss: { if let id = made { made = nil; task = TaskRef(id: id) } }) { NewTaskSheet(project: project, started: { made = $0 }).environmentObject(app) }
        }
        .onAppear { brief = project?.brief ?? "" }
        .onDisappear { keepBrief() }
    }
    private func keepBrief() { app.changeProject(id) { $0.brief = String(brief.prefix(StudioProject.maxBrief)) } }

    private func workCard(_ project: StudioProject) -> some View {
        VKCard(title: "Trabajar", symbol: "hammer", accent: accent) {
            HStack {
                Button { if app.newProjectChat(id) { open(.chat) } } label: { Label("Charla nueva", systemImage: "bubble.left") }.buttonStyle(VKButtonStyle(primary: true)).accessibilityIdentifier("charla-del-proyecto")
                Button { keepBrief(); tasking = true } label: { Label("Tarea", systemImage: Feature.tasks.symbol) }.buttonStyle(VKButtonStyle()).disabled(!project.outside || app.tasksBlocked != nil)
            }
            if !project.outside || app.tasksBlocked != nil {
                Text(!project.outside ? "Las tareas las dirige Claude: para usarlas acá, dejá que el proyecto salga del iPhone." : app.tasksBlocked ?? "").font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(isOn: Binding(get: { project.outside }, set: { now in app.changeProject(id) { $0.outside = now } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Puede salir del iPhone").foregroundStyle(VK.text)
                    Text("Los modelos de afuera que elijas pueden leer sus indicaciones, sus notas y, si el proveedor tiene permiso para archivos, partes de ellos. Apagado, acá contesta siempre el iPhone.")
                        .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(accent)
            let chats = project.threads.compactMap { one in app.archive.threads.first { $0.id == one } }.prefix(6), jobs = project.tasks.compactMap { one in app.tasks.first { $0.id == one } }.prefix(6)
            ForEach(Array(chats)) { chat in
                Button { app.selectThread(chat.id); open(.chat) } label: { line("bubble.left", chat.title, "\(chat.messageCount) mensajes") }.buttonStyle(.plain).disabled(app.busy)
            }
            ForEach(Array(jobs)) { job in
                Button { task = TaskRef(id: job.id) } label: { line(Feature.tasks.symbol, job.title, job.state.status.title) }.buttonStyle(.plain)
            }
        }
    }
    private func line(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: VK.Space.s) {
            Image(systemName: symbol).foregroundStyle(accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.subheadline).foregroundStyle(VK.text).lineLimit(1); Text(detail).font(.caption2).foregroundStyle(VK.muted) }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(VK.muted)
        }
        .contentShape(Rectangle())
    }

    private func briefCard(_ project: StudioProject) -> some View {
        VKCard(title: "Indicaciones", symbol: "text.alignleft", accent: accent, caption: "Qué es, qué reglas tiene y cómo querés que trabaje. Las lee en cada charla y en cada tarea de este proyecto.") {
            TextField("Por ejemplo: es un juego en Godot; el código va en inglés y los comentarios en español", text: $brief, axis: .vertical).lineLimit(3...10).focused($writing)
                .foregroundStyle(VK.text).padding(VK.Space.s).background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field)).accessibilityIdentifier("indicaciones-proyecto")
                .onChange(of: writing) { _, on in if !on { keepBrief() } }
        }
    }

    private func notesCard(_ project: StudioProject) -> some View {
        VKCard(title: "Lo decidido", symbol: "checkmark.seal", accent: accent, caption: "Decisiones y datos para tener presentes. En la charla también podés decir «anotá en el proyecto: …».") {
            HStack {
                TextField("Anotar algo", text: $note).foregroundStyle(VK.text).padding(VK.Space.s).background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field)).accessibilityIdentifier("nota-proyecto")
                Button { let said = app.noteInProject(id, note); if said.hasPrefix("Listo") { note = "" } else { app.notice = said } } label: { Image(systemName: "plus") }
                    .buttonStyle(VKButtonStyle(primary: !note.isEmpty)).disabled(note.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityLabel("Guardar la nota")
            }
            ForEach(project.notes.sorted { $0.at > $1.at }) { one in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(one.text).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                        Text(one.at.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(VK.muted)
                    }
                    Spacer(minLength: 0)
                    Button { app.changeProject(id) { $0.notes.removeAll { $0.id == one.id } } } label: { Image(systemName: "trash").foregroundStyle(VK.muted).frame(minWidth: 32, minHeight: 32) }
                        .buttonStyle(.plain).accessibilityLabel("Borrar la nota")
                }
            }
        }
    }

    private func filesCard(_ project: StudioProject) -> some View {
        VKCard(title: "Archivos", symbol: "doc.on.doc", accent: accent, caption: "Son copias: los originales no se tocan. De una carpeta entra lo que sea texto o código, hasta \(StudioProject.maxFiles) archivos.") {
            Button { picking = true } label: { Label(app.addingToProject ?? "Agregar archivos o una carpeta", systemImage: "folder.badge.plus") }.buttonStyle(VKButtonStyle(primary: project.files.isEmpty)).disabled(app.addingToProject != nil)
            ForEach(allFiles ? project.files : Array(project.files.prefix(12))) { file in
                Button { preview = file } label: {
                    line(file.made ? "sparkles" : "doc.text", file.name, (file.made ? "Hecho por VESPER · " : "") + "\(file.characters.formatted(.number.locale(Locale(identifier: "es_AR")))) caracteres")
                }
                .buttonStyle(.plain)
            }
            if project.files.count > 12 { Button(allFiles ? "Ver menos" : "Ver los \(project.files.count)") { withAnimation { allFiles.toggle() } }.buttonStyle(VKButtonStyle()) }
        }
    }
}

/// Un archivo del proyecto: leerlo, compartirlo o sacarlo.
struct ProjectFileSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let project: String
    let file: TaskFile
    @State private var body_ = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.m) {
                    if file.name.lowercased().hasSuffix(".md") { MarkdownView(text: String(body_.prefix(60_000)), streaming: false).foregroundStyle(VK.text) }
                    else { ScrollView(.horizontal) { Text(String(body_.prefix(60_000))).font(.caption.monospaced()).foregroundStyle(VK.text).textSelection(.enabled) } }
                    if body_.count > 60_000 { Text("Se muestra el principio. Para verlo entero, compartilo.").font(.caption).foregroundStyle(VK.muted) }
                    Button(role: .destructive) { app.removeProjectFile(file, from: project); dismiss() } label: { Label("Sacarlo del proyecto", systemImage: "trash") }.buttonStyle(VKButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(VK.Space.m)
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                if let url = app.projectFile(file, of: project) { ToolbarItem(placement: .primaryAction) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } } }
            }
        }
        .onAppear { body_ = app.projectText(file, of: project) ?? "No pude abrir el archivo." }
    }
}
