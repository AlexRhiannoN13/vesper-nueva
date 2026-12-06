import SwiftUI
import UIKit

// Inicio y editor «Editar interfaz», con el diseño del VESPER anterior (HomeScreen.swift, build 10).
// Solo lo que existe: el mosaico del chat y, en el menú, Modelos, Configuración y Editar interfaz.

struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    var open: (Feature) -> Void

    @State private var editing = false
    @State private var wiggle = false
    @State private var editingTile: HomeTile?
    @State private var showTexts = false
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VK.Space.m) {
                topBar
                if app.layout.heroVisible {
                    VesperChatHero(title: app.layout.effectiveHeroTitle, subtitle: app.layout.effectiveHeroSubtitle, busy: app.busy) {
                        if !editing { open(.chat) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if editing {
                            HStack(spacing: 4) {
                                editBadge("pencil", "Editar textos") { showTexts = true }
                                editBadge("minus", "Ocultar") { withAnimation { app.layout.hide(HomeLayout.hero) } }
                            }
                            .offset(x: 6, y: -6)
                        }
                    }
                }
                if !app.layout.gridIsEmpty || editing {
                    studioHeader
                }
                if editing { editBar }
                grid
                if editing { editFooter }
            }
            .padding(.horizontal, VK.Space.m)
            .padding(.bottom, VK.Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(VKBackdrop(tint: VK.venus))
        .vkStatusScrim()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $editingTile) { TileEditSheet(tile: $0).environmentObject(app) }
        .sheet(isPresented: $showTexts) { HomeTextsSheet().environmentObject(app) }
        .confirmationDialog("¿Volver al orden original?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Orden original", role: .destructive) { withAnimation { app.layout.resetToFactory() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Vuelven el orden, los tamaños, los nombres, los textos y el brillo de fábrica.")
        }
    }

    // MARK: Arriba: estrella + palabra + menú

    private var topBar: some View {
        HStack(spacing: VK.Space.s) {
            VenusMark(size: 30, working: app.busy)
            Text("VESPER")
                .font(.title2.weight(.heavy))
                .tracking(3)
                .foregroundStyle(VK.text)
            Spacer()
            if editing {
                Button("Listo") { stopEditing() }
                    .font(.headline)
                    .buttonStyle(VKButtonStyle(primary: true))
            }
            Menu {
                ForEach(Feature.menuFeatures, id: \.self) { feature in
                    Button { open(feature) } label: { Label(feature.title, systemImage: feature.symbol) }
                }
                Divider()
                Button { startEditing() } label: { Label("Editar interfaz", systemImage: "square.grid.3x3.square") }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(VK.text)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(VK.raised))
                    .overlay(Circle().stroke(VK.line, lineWidth: 1))
            }
            .accessibilityLabel("Menú")
        }
        .padding(.top, VK.Space.xs)
    }

    private var studioHeader: some View {
        HStack(spacing: VK.Space.s) {
            VenusMark(size: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.layout.effectiveStudioTitle)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(VK.text)
                Text(app.layout.effectiveSlogan)
                    .font(.caption)
                    .foregroundStyle(VK.muted)
            }
            Spacer()
            if editing { editBadge("pencil", "Editar textos") { showTexts = true } }
        }
        .padding(.top, VK.Space.s)
    }

    private var editBar: some View {
        VStack(alignment: .leading, spacing: VK.Space.s) {
            Text("Editando: arrastrá o usá ‹ › para mover, ↔ para el ancho, ✎ para renombrar y – para ocultar.")
                .font(.footnote)
                .foregroundStyle(VK.muted)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Chat arriba, como tarjeta grande", isOn: Binding(get: { app.layout.chatOnTop }, set: { v in withAnimation { app.layout.chatOnTop = v } }))
                .font(.subheadline)
                .tint(VK.venus)
        }
        .padding(VK.Space.m)
        .vkSurface(accent: VK.venus, radius: 18)
    }

    private var editFooter: some View {
        VStack(alignment: .leading, spacing: VK.Space.s) {
            if !app.layout.hiddenTiles.isEmpty {
                Text("Ocultos").font(.headline).foregroundStyle(VK.text).padding(.top, VK.Space.s)
                ForEach(app.layout.hiddenTiles) { tile in
                    HStack {
                        Image(systemName: Feature(rawValue: tile.id)?.symbol ?? "square").foregroundStyle(accent(tile))
                        Text(app.layout.title(tile)).foregroundStyle(VK.text)
                        Spacer()
                        Button("Mostrar") { withAnimation { app.layout.show(tile.id) } }
                            .buttonStyle(VKButtonStyle())
                    }
                }
            }
            Button(role: .destructive) { confirmReset = true } label: { Label("Orden original", systemImage: "arrow.counterclockwise") }
                .buttonStyle(VKButtonStyle())
                .padding(.top, VK.Space.s)
        }
        .padding(.top, VK.Space.s)
    }

    // MARK: Grilla (1 o 2 de ancho)

    private var grid: some View {
        VStack(spacing: 12) {
            ForEach(Array(HomeLayout.rows(app.layout.visible).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row) { tile in tileCell(tile) }
                    if row.count == 1 && !row[0].wide { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }

    private func accent(_ tile: HomeTile) -> Color { VK.accent(Feature(rawValue: tile.id)?.accentHex ?? 0x9E8CFF) }

    @ViewBuilder private func tileCell(_ tile: HomeTile) -> some View {
        let feature = Feature(rawValue: tile.id)
        let base = HomeTileView(title: app.layout.title(tile), subtitle: app.layout.subtitle(tile),
                                symbol: feature?.symbol ?? "square", accent: accent(tile), wide: tile.wide)
            .rotationEffect(.degrees(editing ? (wiggle ? 1.2 : -1.2) : 0))
            .animation(editing ? .easeInOut(duration: 0.13).repeatForever(autoreverses: true) : .default, value: wiggle)
            .overlay(alignment: .topLeading) {
                if editing { editBadge("minus", "Ocultar") { withAnimation { app.layout.hide(tile.id) } }.offset(x: -6, y: -6) }
            }
            .overlay(alignment: .topTrailing) {
                if editing {
                    HStack(spacing: 4) {
                        editBadge("chevron.left", "Mover antes") { withAnimation { app.layout.shift(tile.id, by: -1) } }
                        editBadge("chevron.right", "Mover después") { withAnimation { app.layout.shift(tile.id, by: 1) } }
                    }
                    .offset(x: 6, y: -6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if editing {
                    HStack(spacing: 4) {
                        editBadge(tile.wide ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.right", "Cambiar ancho") {
                            withAnimation { app.layout.update(tile.id) { $0.wide.toggle() } }
                        }
                        editBadge("pencil", "Renombrar") { editingTile = tile }
                    }
                    .padding(8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: VK.Radius.card))
            .accessibilityLabel(app.layout.title(tile))
            .accessibilityAddTraits(.isButton)
        if editing {
            base
                .onTapGesture { editingTile = tile }
                .draggable(tile.id) {
                    HomeTileView(title: app.layout.title(tile), subtitle: "", symbol: feature?.symbol ?? "square", accent: accent(tile), wide: false).frame(width: 160)
                }
                .dropDestination(for: String.self) { items, _ in
                    guard let id = items.first, id != tile.id else { return false }
                    withAnimation { app.layout.move(id, before: tile.id) }
                    return true
                }
        } else {
            base
                .onTapGesture { if let feature { open(feature) } }
                .onLongPressGesture(minimumDuration: 0.45) { startEditing() }
        }
    }

    private func editBadge(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(VK.text)
                .frame(width: 28, height: 28)
                .background(Circle().fill(VK.mine))
                .overlay(Circle().stroke(VK.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func startEditing() {
        guard !editing else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation { editing = true }
        wiggle = true
    }

    private func stopEditing() {
        withAnimation { editing = false }
        wiggle = false
    }
}

/// Tarjeta grande del chat, arriba de todo (diseño del VESPER anterior).
struct VesperChatHero: View {
    var title: String
    var subtitle: String
    var busy: Bool
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: VK.Space.m) {
                VenusMark(size: 46, working: busy)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(VK.heroFill))
                    .overlay(Circle().stroke(VK.starGradient, lineWidth: 1.5))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(VK.text)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(VK.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(VK.onAccent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(VK.starGradient))
            }
            .padding(VK.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: VK.Radius.window, style: .continuous)
                    .fill(VK.heroFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: VK.Radius.window, style: .continuous)
                            .fill(RadialGradient(colors: [VK.venus.opacity(0.35), .clear], center: .topLeading, startRadius: 4, endRadius: 320))
                    )
                    .shadow(color: VK.venus.opacity(0.25), radius: 20, y: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: VK.Radius.window, style: .continuous).stroke(VK.edgeHigh, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Abrir \(title)")
    }
}

/// Mosaico angosto (ícono arriba) o ancho (ícono al costado).
struct HomeTileView: View {
    var title: String
    var subtitle: String
    var symbol: String
    var accent: Color
    var wide: Bool

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .center, spacing: VK.Space.m) {
                    ModuleAvatar(symbol: symbol, accent: accent, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title3.weight(.bold)).foregroundStyle(VK.text).lineLimit(1).minimumScaleFactor(0.8)
                        Text(subtitle).font(.subheadline).foregroundStyle(VK.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: VK.Space.s) {
                    ModuleAvatar(symbol: symbol, accent: accent, size: 50)
                    Text(title).font(.headline).foregroundStyle(VK.text).lineLimit(2).minimumScaleFactor(0.8)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(VK.muted).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            }
        }
        .padding(VK.Space.m)
        .vkSurface(accent: accent.opacity(min(1, VK.glow)))
        .shadow(color: accent.opacity(VK.glow > 1 ? 0.28 * (VK.glow - 1) : 0), radius: 16)
    }
}

// MARK: - Hojas de edición

struct TileEditSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    var tile: HomeTile
    @State private var title = ""
    @State private var subtitle = ""
    @State private var wide = false
    @FocusState private var typing: Bool

    var body: some View {
        let feature = Feature(rawValue: tile.id)
        NavigationStack {
            Form {
                Section("Texto") {
                    TextField("Nombre", text: $title)
                        .focused($typing)
                    TextField("Descripción", text: $subtitle, axis: .vertical)
                        .focused($typing)
                    Toggle("Ancho doble", isOn: $wide)
                }
                Section {
                    Button("Volver a los textos de fábrica") {
                        title = feature?.title ?? title
                        subtitle = feature?.subtitle ?? subtitle
                    }
                }
            }
            .vkKeyboardDismiss()
            .safeAreaInset(edge: .bottom) { keyboardBar(typing) }
            .navigationTitle(app.layout.title(tile))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save(feature); dismiss() } }
            }
            .onAppear {
                title = app.layout.title(tile)
                subtitle = app.layout.subtitle(tile)
                wide = tile.wide
            }
        }
    }

    private func save(_ feature: Feature?) {
        let t = HomeLayout.custom(title, factory: feature?.title ?? "", max: 40)
        let s = HomeLayout.custom(subtitle, factory: feature?.subtitle ?? "", max: 120)
        let w = wide
        app.layout.update(tile.id) { item in
            item.title = t
            item.subtitle = s
            item.wide = w
        }
    }
}

struct HomeTextsSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var heroTitle = ""
    @State private var heroSubtitle = ""
    @State private var studioTitle = ""
    @State private var slogan = ""
    @State private var glow: Double = 1
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Tarjeta del chat") {
                    TextField("Título", text: $heroTitle)
                        .focused($typing)
                    TextField("Descripción", text: $heroSubtitle, axis: .vertical)
                        .focused($typing)
                }
                Section("Estudio") {
                    TextField("Título", text: $studioTitle)
                        .focused($typing)
                    TextField("Eslogan", text: $slogan, axis: .vertical)
                        .focused($typing)
                }
                Section {
                    Slider(value: $glow, in: HomeLayout.glowRange)
                    Button("Brillo original") { glow = 1 }
                } header: {
                    Text("Brillo de color de los mosaicos: \(Int(glow * 100)) %")
                } footer: {
                    Text("0 % deja los mosaicos lisos; 200 % suma un halo del color de cada uno.")
                }
                Section {
                    Button("Textos originales") {
                        heroTitle = HomeLayout.defaultHeroTitle; heroSubtitle = HomeLayout.defaultHeroSubtitle
                        studioTitle = HomeLayout.defaultStudioTitle; slogan = HomeLayout.defaultSlogan
                    }
                }
            }
            .vkKeyboardDismiss()
            .safeAreaInset(edge: .bottom) { keyboardBar(typing) }
            .navigationTitle("Textos del inicio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save(); dismiss() } }
            }
            .onAppear {
                heroTitle = app.layout.effectiveHeroTitle; heroSubtitle = app.layout.effectiveHeroSubtitle
                studioTitle = app.layout.effectiveStudioTitle; slogan = app.layout.effectiveSlogan
                glow = app.layout.glow
            }
        }
    }

    private func save() {
        var l = app.layout
        l.heroTitle = HomeLayout.custom(heroTitle, factory: HomeLayout.defaultHeroTitle, max: 40)
        l.heroSubtitle = HomeLayout.custom(heroSubtitle, factory: HomeLayout.defaultHeroSubtitle, max: 140)
        l.studioTitle = HomeLayout.custom(studioTitle, factory: HomeLayout.defaultStudioTitle, max: 40)
        l.slogan = HomeLayout.custom(slogan, factory: HomeLayout.defaultSlogan, max: 90)
        l.glow = glow
        app.layout = l
    }
}

/// Botón para cerrar el teclado dentro de la hoja (reduce el área del formulario; no flota sobre nada).
@ViewBuilder func keyboardBar(_ typing: Bool) -> some View {
    if typing {
        HStack { Spacer(); VKDismissKeyboardButton() }
            .padding(.horizontal, VK.Space.m)
            .padding(.vertical, 6)
    }
}
