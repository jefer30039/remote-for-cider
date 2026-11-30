import SwiftUI

@main
struct RemoteForCiderApp: App {
    @State private var store = RemoteStore()

    init() {
        // Antes de que el emparejamiento guarde un PC: así se distingue a quien actualiza de quien es nuevo.
        WhatsNew.prepare()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}

struct RootView: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.scenePhase) private var phase
    /// Al arrancar: sin PC guardado sale la bienvenida y la nota vuela hasta su icono.
    @State private var splashWelcome = Connection.saved() == nil

    var body: some View {
        Group {
            if UserDefaults.standard.bool(forKey: "glassLab") {
                // `-glassLab YES`: banco de animaciones del sistema para copiarlas en Android (CI).
                GlassLab()
            } else if store.connection == nil {
                ConnectView()
            } else {
                MainTabs()
            }
        }
        // Continuación de la launch screen: se quita en cuanto hay contenido (Splash.swift).
        .overlay {
            if Splash.shared.visible && !UserDefaults.standard.bool(forKey: "glassLab") {
                SplashOverlay(welcome: splashWelcome)
            }
        }
        .onChange(of: phase) { old, new in
            if new == .active, old != .active {
                store.onForeground()
                Updates.shared.checkIfDue()
            }
        }
        .task { Updates.shared.checkIfDue() }
    }
}
