import SwiftUI

/// Biblioteca. Dos puertas, la misma ficha: el chat con «Memorizar» y el alta manual.
struct MemoryScreen: View {
    @EnvironmentObject private var app: AppModel
    @State private var creating = false

    var body: some View {
        VKScreen(title: "Memoria", purpose: Feature.memory.subtitle, symbol: Feature.memory.symbol,
                 accent: VK.accent(Feature.memory.accentHex)) {
            VKCard(title: "Biblioteca", symbol: "books.vertical", accent: VK.accent(Feature.memory.accentHex),
                   caption: app.memory.enabled
                    ? "Activada. Consulta una ficha solo si la pregunta pega. «Memorizar» guarda. Desactivarla no borra nada."
                    : "Desactivada. No lee ni escribe. Las fichas siguen guardadas.") {
                Toggle("Memoria activada", isOn: $app.memory.enabled)
                    .font(.subheadline)
                    .tint(VK.venus)
                Button { creating = true } label: { Label("Crear nueva memoria", systemImage: "plus") }
                    .buttonStyle(VKButtonStyle(primary: true))
            }
            if app.memory.groups.isEmpty {
                Text("Todavía no hay fichas. Desde el chat: «Memorizar algo de Mora: …». O creala acá.")
                    .font(.footnote)
                    .foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(app.memory.groups) { group in
                    NavigationLink {
                        MemoryGroupScreen(groupID: group.id)
                    } label: {
                        groupRow(group)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sheet(isPresented: $creating) { MemoryEditor(groupName: "", title: "", body: "", fresh: true) }
    }

    private func groupRow(_ group: MemoryGroup) -> some View {
        HStack(alignment: .top, spacing: VK.Space.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text(group.name).font(.headline).foregroundStyle(VK.text)
                Text(group.cards.first?.body ?? "")
                    .font(.footnote)
                    .foregroundStyle(VK.muted)
                    .lineLimit(2)
                Text(group.cards.count == 1 ? "1 ficha" : "\(group.cards.count) fichas")
                    .font(.caption)
                    .foregroundStyle(VK.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(VK.muted)
        }
        .padding(VK.Space.m)
        .vkSurface(accent: VK.accent(Feature.memory.accentHex), radius: 18)
    }
}

struct MemoryGroupScreen: View {
    @EnvironmentObject private var app: AppModel
    var groupID: String
    @State private var adding = false
    @State private var editing: MemoryCard?

    private var group: MemoryGroup? { app.memory.groups.first { $0.id == groupID } }

    var body: some View {
        VKScreen(title: group?.name ?? "Memoria", purpose: "Todas las fichas de este grupo. Se editan acá, sin hablarle.",
                 symbol: "book", accent: VK.accent(Feature.memory.accentHex)) {
            if let group {
                ForEach(group.cards) { card in
                    Button { editing = card } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(card.title).font(.headline).foregroundStyle(VK.text)
                            Text(card.body).font(.subheadline).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(VK.Space.m)
                        .vkSurface(accent: VK.accent(Feature.memory.accentHex), radius: 18)
                    }
                    .buttonStyle(.plain)
                }
                Button { adding = true } label: { Label("Agregar ficha", systemImage: "plus") }
                    .buttonStyle(VKButtonStyle(primary: true))
            } else {
                Text("Este grupo ya no está.")
                    .font(.footnote)
                    .foregroundStyle(VK.muted)
            }
        }
        .sheet(isPresented: $adding) {
            MemoryEditor(groupName: group?.name ?? "", title: "", body: "", fresh: true, lockedGroup: true)
        }
        .sheet(item: $editing) { card in
            MemoryEditor(groupName: group?.name ?? "", title: card.title, body: card.body, fresh: false, lockedGroup: true, cardID: card.id, groupID: groupID)
        }
    }
}

struct MemoryEditor: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var groupName: String
    @State var title: String
    @State var bodyText: String
    var fresh: Bool
    var lockedGroup: Bool = false
    var cardID: String?
    var groupID: String?
    @State private var note = ""

    init(groupName: String, title: String, body: String, fresh: Bool, lockedGroup: Bool = false, cardID: String? = nil, groupID: String? = nil) {
        _groupName = State(initialValue: groupName)
        _title = State(initialValue: title)
        _bodyText = State(initialValue: body)
        self.fresh = fresh
        self.lockedGroup = lockedGroup
        self.cardID = cardID
        self.groupID = groupID
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.m) {
                    if !lockedGroup {
                        field("Título", text: $groupName)
                    }
                    field(lockedGroup && fresh ? "Título de la ficha (opcional)" : "Título de la ficha", text: $title)
                    Text("Contenido").font(.caption).foregroundStyle(VK.muted)
                    TextField("Lo que querés que recuerde", text: $bodyText, axis: .vertical)
                        .lineLimit(4...10)
                        .foregroundStyle(VK.text)
                        .padding(VK.Space.s)
                        .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
                    if !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(VK.text).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(action: save) { Label(fresh ? "Guardar" : "Guardar cambios", systemImage: "checkmark") }
                        .buttonStyle(VKButtonStyle(primary: true))
                    if !fresh, let cardID, let groupID {
                        Button(role: .destructive) {
                            app.memory.delete(group: groupID, card: cardID)
                            dismiss()
                        } label: { Label("Borrar ficha", systemImage: "trash") }
                            .buttonStyle(VKButtonStyle())
                    }
                }
                .padding(VK.Space.m)
            }
            .background(VK.bg.ignoresSafeArea())
            .navigationTitle(fresh ? "Nueva memoria" : "Editar ficha")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(VK.muted)
            TextField(label, text: text)
                .foregroundStyle(VK.text)
                .padding(VK.Space.s)
                .background(RoundedRectangle(cornerRadius: VK.Radius.small).fill(VK.field))
        }
    }

    private func save() {
        let content = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard content.count >= 2 else { note = "Escribí el contenido."; return }
        if let cardID, let groupID, !fresh {
            let cardTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            app.memory.update(group: groupID, card: cardID, title: cardTitle.isEmpty ? MemoryTitle.cardTitle(content) : cardTitle, body: content)
            dismiss()
            return
        }
        let group = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = group.isEmpty ? MemoryTitle.guess(content) : group
        let cardTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        note = app.memory.admit(group: named, title: cardTitle.isEmpty ? MemoryTitle.cardTitle(content) : cardTitle, body: content)
        if note.hasPrefix("Listo") || note.contains("ya está") { dismiss() }
    }
}
