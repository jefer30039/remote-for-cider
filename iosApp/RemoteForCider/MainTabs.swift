import SwiftUI

enum AppTab: String {
    case home, new, radio, library, search
}

/// Pestañas de Apple Music en iOS 26: la barra se minimiza al desplazar hacia abajo y el
/// miniplayer va encima de ella (o dentro, minimizada) como accesorio.
struct MainTabs: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    // `-demoTab library` / `-demoOpenPlayer YES`: para las capturas del simulador en CI.
    @State private var tab = AppTab(rawValue: UserDefaults.standard.string(forKey: "demoTab") ?? "") ?? .home
    @State private var sheet = PlayerSheet(open: UserDefaults.standard.bool(forKey: "demoOpenPlayer"))

    /// La pila con la nota musical de la pestaña Biblioteca de Apple Music; si el símbolo no existe en
    /// este sistema, la pila sola (un nombre desconocido dejaría la pestaña sin icono).
    private static let libraryIcon = ["music.note.square.stack.fill", "music.square.stack.fill"]
        .first { UIImage(systemName: $0) != nil } ?? "square.stack.fill"

    /// `-demoArtist <id de catálogo>` (CI): abre esa página de artista encima de la pestaña inicial.
    /// Novedades pendientes; con `sheet(item:)` la hoja recibe la lista al presentarse (con
    /// `isPresented` capturaba la lista vacía de antes y salía en blanco).
    @State private var whatsNew: WhatsNew.Batch?
    @State private var doctor = ConnectionDoctor.shared
    @State private var paths: [AppTab: [Route]] = {
        guard let id = UserDefaults.standard.string(forKey: "demoArtist") else { return [:] }
        let tab = AppTab(rawValue: UserDefaults.standard.string(forKey: "demoTab") ?? "") ?? .home
        return [tab: [.artist(id: id, name: "", catalog: true)]]
    }()

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { new in
            // Tocar Buscar estando en Buscar enfoca el campo y abre el teclado (como Android).
            if new == .search, tab == .search { SearchFocus.shared.request() }
            tab = new
        })) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                TabStack(path: path(.home)) { ShelvesPage(source: .home) }
            }
            Tab("New", systemImage: "square.grid.2x2.fill", value: AppTab.new) {
                TabStack(path: path(.new)) { ShelvesPage(source: .new) }
            }
            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: AppTab.radio) {
                TabStack(path: path(.radio)) { ShelvesPage(source: .radio) }
            }
            Tab("Library", systemImage: Self.libraryIcon, value: AppTab.library) {
                TabStack(path: path(.library)) { LibraryView() }
            }
            Tab(value: AppTab.search, role: .search) {
                TabStack(path: path(.search)) { SearchView() }
            }
        }
        .tint(.appAccent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayer { sheet.open() }
                .environment(sheet)
                // «Ir al álbum/artista» desde el menú de mantener pulsado: en la pestaña actual (el accesorio
                // está fuera de las pilas y sin esto no hacía nada).
                .environment(\.openRoute, { route in paths[tab, default: []].append(route) })
        }
        // Sin animación del sistema: la transición desde el miniplayer la hace la hoja (PlayerSheet).
        .fullScreenCover(isPresented: $sheet.presented) {
            NowPlayingView()
                .environment(sheet)
                // Desde la hoja (título → álbum, artista → su página): se cierra y se abre en la pestaña actual.
                .environment(\.openRoute, { route in
                    // Un segundo toque mientras se cierra no apila la página otra vez.
                    guard !sheet.closing else { return }
                    sheet.close()
                    paths[tab, default: []].append(route)
                })
        }
        .environment(sheet)
        // Aviso de actualización (una vez por versión): flota bajo la fila de botones, sin tapar nada.
        .overlay(alignment: .top) { UpdateBanner() }
        // Avisos breves (cola, favoritos, biblioteca), 26 pt por encima del miniplayer.
        .overlay { HudOverlay().environment(sheet) }
        // Modo AirPlay (experimental): el selector del sistema, casi invisible, para abrirlo por código.
        .background(alignment: .topLeading) {
            RoutePickerHost().frame(width: 44, height: 44).opacity(0.02).allowsHitTesting(false).accessibilityHidden(true)
        }
        .onOpenURL { AirPlayMode.shared.handle(url: $0) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { AirPlayMode.shared.appBecameReady(foreground: true) }
        }
        .onChange(of: store.link, initial: true) { _, link in
            if link == .online {
                AirPlayMode.shared.bridgeHost = store.connection?.host
                AirPlayMode.shared.appBecameReady(foreground: false)
            }
        }
        // Novedades tras actualizar (una vez por versión; no a quien acaba de emparejar).
        .sheet(item: $whatsNew) { batch in WhatsNewSheet(items: batch.items) }
        // Diagnóstico de la conexión (miniplayer sin conexión o "…" › Comprobar la conexión).
        .sheet(isPresented: $doctor.open) { ConnectionDoctorSheet() }
        // `-demoDoctor <estado>` (CI): abre el diagnóstico nada más aparecer.
        .onAppear { if UserDefaults.standard.string(forKey: "demoDoctor") != nil { doctor.open = true } }
        .task {
            let items = WhatsNew.pending()
            guard !items.isEmpty else { return }
            // Primero el aviso de cierre, si lo hay: una hoja y una alerta a la vez se estorban.
            while CrashReports.shared.report != nil { try? await Task.sleep(for: .milliseconds(300)) }
            try? await Task.sleep(for: .milliseconds(600))
            whatsNew = WhatsNew.Batch(items: items)
        }
    }

    private func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding(get: { paths[tab] ?? [] }, set: { paths[tab] = $0 })
    }
}

