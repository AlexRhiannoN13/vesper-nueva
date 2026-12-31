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
        .onChange(of: scenePhase) { _, phase in
            app.scenePhaseChanged(phase)
        }
    }
}
