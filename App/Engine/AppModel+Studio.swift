import Foundation

/// VESPER Studio: proyectos con sus archivos, sus decisiones, sus charlas y sus tareas. Todo queda en el iPhone;
/// lo que viaja a un modelo de afuera depende del permiso de cada proyecto y del de cada proveedor.
extension AppModel {
    /// El proyecto de la charla abierta.
    var activeProject: StudioProject? { archive.activeID.flatMap { id in projects.first { $0.threads.contains(id) } } }

    func loadProjects() {
        let root = root
        Task {
            let found = await Task.detached(priority: .utility) { ProjectStore.all(in: root) }.value
            projects = projects + found.filter { one in !projects.contains { $0.id == one.id } }
        }
    }

    @discardableResult
    func makeProject(_ name: String) -> String? {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !clean.isEmpty else { return nil }
        let project = StudioProject(name: clean)
        guard ProjectStore.save(project, in: root) else { notice = "No pude guardar el proyecto."; return nil }
        projects.insert(project, at: 0)
        return project.id
    }

    func changeProject(_ id: String, _ body: (inout StudioProject) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        var fresh = projects[i]
        body(&fresh)
        guard fresh != projects[i] else { return }
        fresh.updatedAt = Date()
        guard ProjectStore.save(fresh, in: root) else { notice = "No pude guardar el proyecto."; return }
        projects[i] = fresh
    }

    /// Borra sus archivos y sus notas. Las charlas y las tareas quedan, sueltas.
    func deleteProject(_ id: String) {
        ProjectStore.delete(id, in: root)
        projects.removeAll { $0.id == id }
    }

    /// Abre una charla nueva adentro del proyecto.
    func newProjectChat(_ id: String) -> Bool {
        guard !busy else { notice = "Esperá a que termine la respuesta."; return false }
        newChat()
        guard let thread = archive.activeID else { return false }
        move(thread: thread, to: id)
        return true
    }
    func move(thread: String, to id: String?) {
        for project in projects where project.threads.contains(thread) && project.id != id { changeProject(project.id) { $0.threads.removeAll { $0 == thread } } }
        if let id { changeProject(id) { if !$0.threads.contains(thread) { $0.threads.insert(thread, at: 0) } } }
    }
    func leaveProjects(thread: String) { move(thread: thread, to: nil) }

    func noteInProject(_ id: String, _ text: String) -> String {
        guard !SecretGuard.isSecret(text) else { return "Eso parece una clave: no la guardo." }
        var ok = false, name = ""
        changeProject(id) { ok = $0.note(text); name = $0.name }
        return ok ? "Listo, quedó anotado en «\(name)»." : "No había nada para anotar."
    }

    // MARK: Archivos

    func projectText(_ file: TaskFile, of id: String) -> String? { ProjectStore.text(file, of: id, in: root) }

    /// El archivo con su nombre de verdad, para compartir.
    func projectFile(_ file: TaskFile, of id: String) -> URL? {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("compartir-" + file.id, isDirectory: true)
        // Un archivo de una carpeta lleva su camino en el nombre: para compartir alcanza el final.
        let to = place.appendingPathComponent(file.name.split(separator: "/").last.map(String.init) ?? file.name)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: to)
        return (try? FileManager.default.copyItem(at: TaskStore.file(file, in: ProjectStore.folder(id, in: root)), to: to)) == nil ? nil : to
    }

    /// Suma archivos o carpetas enteras. De una carpeta entra lo que sea texto o código, con su camino. Volver a sumar la misma actualiza lo que cambió.
    func addToProject(_ id: String, _ urls: [URL]) {
        guard addingToProject == nil, var project = projects.first(where: { $0.id == id }) else { return }
        addingToProject = "Leyendo…"
        let root = root, first = Set(project.files.map(\.id))
        Task {
            defer { addingToProject = nil }
            var problems: [String] = [], added = 0
            for url in urls {
                let secured = url.startAccessingSecurityScopedResource()
                defer { if secured { url.stopAccessingSecurityScopedResource() } }
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    addingToProject = "Leyendo \(url.lastPathComponent)…"
                    let now = project
                    let result = await Task.detached(priority: .userInitiated) { () -> (StudioProject, Int, Int) in
                        var project = now, count = 0
                        let found = ProjectStore.walk(url)
                        for one in found.files {
                            guard let data = try? Data(contentsOf: one), let text = String(data: data, encoding: .utf8), !text.isEmpty,
                                  (try? ProjectStore.add(ProjectStore.inner(one, from: url), text, made: false, replace: true, to: &project, in: root)) != nil else { continue }
                            count += 1
                        }
                        return (project, count, found.left + found.files.count - count)
                    }.value
                    project = result.0
                    added += result.1
                    if result.2 > 0 { problems.append("De \(url.lastPathComponent) quedaron afuera \(result.2) archivos.") }
                } else {
                    addingToProject = "Leyendo \(url.lastPathComponent)…"
                    do {
                        let file = try await Task.detached(priority: .userInitiated) { try await DocumentReader.read(url) { _, _ in } }.value.file
                        _ = try ProjectStore.add(file.name, file.body, made: false, replace: true, to: &project, in: root)
                        added += 1
                    } catch { problems.append((error as? VesperError)?.message ?? "No pude leer \(url.lastPathComponent).") }
                }
            }
            let files = project.files
            // Una tarea pudo entregar algo mientras se leía: eso también queda.
            changeProject(id) { now in now.files = files + now.files.filter { one in !first.contains(one.id) && !files.contains { $0.id == one.id } } }
            notice = (added == 0 ? "No sumé ningún archivo." : added == 1 ? "Sumé 1 archivo." : "Sumé \(added) archivos.") + (problems.isEmpty ? "" : " " + problems.joined(separator: " "))
        }
    }
    func removeProjectFile(_ file: TaskFile, from id: String) { changeProject(id) { ProjectStore.remove(file, from: &$0, in: root) } }

    // MARK: Lo que lee un modelo

    /// Los archivos se leen fuera de la pantalla y hasta un límite: un proyecto grande no puede trabar la charla.
    func projectNote(_ project: StudioProject, question: String, room: Int, files: Bool = true, leaves: Bool = false) async -> (text: String, item: RecalledItem)? {
        let root = root
        return await Patience.wait(6) {
            await Task.detached(priority: .userInitiated) { () -> (text: String, item: RecalledItem) in
                var texts: [(name: String, text: String)] = [], size = 0
                if files {
                    for file in project.files where size < 8_000_000 {
                        guard let text = ProjectStore.text(file, of: project.id, in: root) else { continue }
                        size += text.utf8.count
                        texts.append((file.name, text))
                    }
                }
                let made = ProjectContext.note(project, question: question, files: texts, room: room, leaves: leaves)
                let what = made.used.isEmpty ? "Las indicaciones y lo anotado." : "Las indicaciones, lo anotado y partes de \(made.used.joined(separator: ", "))."
                return (made.text, RecalledItem(kind: "proyecto", title: "Proyecto \(project.name)", text: what))
            }.value
        }
    }

    /// Lo que una tarea recibe de su proyecto. Un archivo con una clave adentro no va, y se avisa.
    func projectFiles(_ project: StudioProject) -> (files: [OutgoingFile], kept: [String]) {
        var out: [OutgoingFile] = [], kept: [String] = []
        for file in project.files {
            guard let text = projectText(file, of: project.id) else { continue }
            if SecretGuard.holdsKey(text) { kept.append(file.name) } else { out.append(OutgoingFile(name: file.name, pages: nil, body: text)) }
        }
        return (out, kept)
    }

    /// Lo que hizo la tarea vuelve al proyecto. Nunca pisa un archivo que ya estaba.
    func keepResults(_ job: TaskJob) {
        guard let id = job.project, projects.contains(where: { $0.id == id }), job.state.status == .done else { return }
        changeProject(id) { project in
            for file in job.files where file.made {
                if let text = taskText(file, of: job.id) { _ = try? ProjectStore.add(file.name, text, made: true, to: &project, in: root) }
            }
        }
    }
}
