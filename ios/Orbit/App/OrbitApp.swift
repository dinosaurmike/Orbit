import SwiftUI

@main
struct OrbitApp: App {
    var body: some Scene {
        WindowGroup {
            if inTests { Color.black } else { MainView() }
        }
    }
}

private struct MainView: View {
    @State private var companion = Companion()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        RootView(companion: companion)
            .onChange(of: phase, initial: true) { _, now in
                switch now {
                case .active: companion.appear()
                case .background: companion.disappear()
                default: break   // a glance at Control Center doesn't interrupt anything
                }
            }
    }
}

struct RootView: View {
    @Bindable var companion: Companion

    var body: some View {
        ZStack {
            if companion.screen == .settings { SettingsView(companion: companion) }
            else if !companion.settings.setupDone { WelcomeView(companion: companion, settings: companion.settings) }
            else { FaceView(companion: companion) }
        }
        .background(.black)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
    }
}
