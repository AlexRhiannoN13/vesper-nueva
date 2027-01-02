import SwiftUI

/// Contenedor principal: el inicio (grilla de VESPER Estudio) y cada sección real como destino.
/// Sumar una sección en un paso futuro = un caso en `Feature` + una línea en `screen(for:)`.
struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var inbox = IntentInbox.shared
    @State private var path: [Feature] = []

    var body: some View {
        NavigationStack(path: $path) {
            HomeView { path.append($0) }
                .navigationDestination(for: Feature.self) { screen(for: $0) }
        }
        // Cambiar de piel redibuja todo en vivo. La pila de navegación vive en `path` (afuera), así que se vuelve a la
        // misma pantalla (Configuración) sin reiniciar la app.
        .id(app.skinKey)
        // Siri, Atajos o el Botón de acción: se va al chat, y el chat toma el pedido.
        .onChange(of: inbox.order) { _, order in if order != nil, path.last != .chat { path = [.chat] } }
        .onAppear { if inbox.order != nil, path.last != .chat { path = [.chat] } }
        .background(VK.bg.ignoresSafeArea())
        .overlay(alignment: .bottom) { NoticeToast() }
    }

    @ViewBuilder private func screen(for feature: Feature) -> some View {
        switch feature {
        case .chat: ChatScreen(openModels: { path.append(.models) }, open: { path.append($0) })
        case .images: ImageGenStudio().environmentObject(app.images)
        case .agents: AgentsScreen()
        case .models: ModelsScreen()
        case .settings: SettingsScreen { path.append(.models) }
        case .memory: MemoryScreen()
        case .providers: ProvidersScreen { path.append(.costs) }
        case .costs: CostsScreen { path.append(.providers) }
        case .tasks: TasksScreen { path.append($0) }
        case .studio: StudioScreen { path.append($0) }
        }
    }
}

/// Aviso corto de la app (no del modelo): importaciones, errores, contexto. Se cierra solo o tocándolo.
struct NoticeToast: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let text = app.notice {
            Text(text)
                .font(.footnote)
                .foregroundStyle(VK.text)
                .padding(.horizontal, VK.Space.m)
                .padding(.vertical, VK.Space.s)
                .vkSurface(accent: VK.venus, radius: 18)
                .padding(.horizontal, VK.Space.m)
                .padding(.bottom, 90)
                .onTapGesture { app.notice = nil }
                .task(id: text) {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if app.notice == text { app.notice = nil }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}
