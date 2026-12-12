import SwiftUI

@main
struct RemoteForCiderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = RemoteStore()

    init() {
        // Lo primero: lee el informe del último cierre y deja puestos los manejadores para el siguiente.
        CrashReports.install()
        // Antes de que el emparejamiento guarde un PC: así se distingue a quien actualiza de quien es nuevo.
        WhatsNew.prepare()
        // Carátulas y fotogramas en disco entre arranques (la caché por defecto es pequeña).
        URLCache.shared = URLCache(memoryCapacity: 16 << 20, diskCapacity: 300 << 20)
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

    /// El banco de vidrio y la sonda de menús son herramientas de CI: solo existen en Debug.
    #if DEBUG
    private static let glassLab = UserDefaults.standard.bool(forKey: "glassLab")
    #else
    private static let glassLab = false
    #endif

    var body: some View {
        Group {
            if Self.glassLab {
                #if DEBUG
                // `-glassLab YES`: banco de animaciones del sistema para copiarlas en Android (CI).
                GlassLab()
                #endif
            } else if store.connection == nil {
                ConnectView()
            } else {
                MainTabs()
            }
        }
        // Continuación de la launch screen: se quita en cuanto hay contenido (Splash.swift).
        .overlay {
            if Splash.shared.visible && !Self.glassLab {
                SplashOverlay(welcome: splashWelcome)
            }
        }
        // Si la app se cerró la última vez: enviar el informe, copiarlo o nada.
        .modifier(CrashPrompt())
        .onChange(of: phase) { old, new in
            if new == .active, old != .active {
                store.onForeground()
                Updates.shared.checkIfDue()
            }
        }
        .task { Updates.shared.checkIfDue() }
    }
}
