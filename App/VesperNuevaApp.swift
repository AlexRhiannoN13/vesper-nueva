import SwiftUI
import UserNotifications

@main
struct VesperNuevaApp: App {
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = AlarmNotifier.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.speech)
                .environmentObject(app.dictation)
                .environmentObject(app.downloader)
                .tint(VK.venusText)
                .preferredColorScheme(app.appearance.family.isLight ? .light : .dark)
        }
        // iOS termina la descarga de un modelo con la app cerrada y la despierta un momento para guardarlo.
        .backgroundTask(.urlSession(ModelDownloader.sessionID)) { try? await Task.sleep(nanoseconds: 20_000_000_000) }
        .onChange(of: scenePhase) { _, phase in
            app.scenePhaseChanged(phase)
        }
    }
}
