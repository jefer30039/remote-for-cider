import Shared
import SwiftUI

/// Colores de la app.
extension Color {
    /// Acento de la app: el azul de Apple Music en Android (#0090FC), el mismo que la app de Android.
    static let appAccent = Color(red: 0, green: 144 / 255, blue: 252 / 255)
}

/// Álbum o playlist que abrir. `kind` como en las rutas de Cider: `albums`, `playlists`,
/// `library-albums`, `library-playlists`.
struct CollectionRoute: Hashable {
    let kind: String
    let id: String
    let title: String
    let subtitle: String?
    let artwork: Shared.Artwork?
    /// Portada animada vertical si quien abre ya la conoce (estanterías de Inicio).
    var video: String? = nil
    /// Desde dónde se abre (estantería, fijados, último lanzamiento…). Solo distingue el origen del
    /// zoom: el mismo álbum puede estar dos veces en pantalla y, con el mismo id, el zoom salía de la
    /// otra copia o volvía a ella.
    var slot: String? = nil
    /// Se abre con el empuje lateral normal, sin zoom: «Ver álbum completo» (así lo hace Apple Music).
    var plain = false

    var isPlaylist: Bool { kind.hasSuffix("playlists") }
    var isLibrary: Bool { kind.hasPrefix("library-") }
}

/// Pantallas a las que se navega dentro de una pestaña.
enum Route: Hashable {
    case playlists, artists, albums, songs
    case collection(CollectionRoute)
    /// Artista del catálogo (`catalog`) o de la biblioteca (`r.…`).
    case artist(id: String, name: String, catalog: Bool)
    /// Categoría de Buscar (curador de Apple Music): sus playlists.
    case category(id: String, name: String)
}

extension Route {
    /// La misma ruta marcada con su origen (ver `CollectionRoute.slot`).
    func slotted(_ slot: String?) -> Route {
        guard case .collection(var c) = self else { return self }
        c.slot = slot
        return .collection(c)
    }
}

extension AmItem {
    /// Lo que abre al tocarlo; `nil` si se reproduce directamente (canciones, emisoras).
    var route: Route? {
        if type == "artists" { return .artist(id: id, name: name, catalog: true) }
        if type == "library-artists" { return .artist(id: id, name: name, catalog: false) }
        if type.hasSuffix("albums") || type.hasSuffix("playlists") {
            return .collection(CollectionRoute(
                kind: type, id: id, title: name,
                subtitle: attributes?.artistName ?? attributes?.curatorName, artwork: artwork
            ))
        }
        return nil
    }
}

extension HomeItem {
    var route: Route? {
        if type == "artists" { return .artist(id: id, name: name, catalog: true) }
        if type == "library-artists" { return .artist(id: id, name: name, catalog: false) }
        if type.hasSuffix("albums") || type.hasSuffix("playlists") {
            return .collection(CollectionRoute(kind: type, id: id, title: name, subtitle: subtitle, artwork: artwork, video: tallVideo))
        }
        return nil
    }
}

/// Espacio de nombres del zoom de la pestaña: la carátula tocada es el origen de la transición.
private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

extension View {
    /// Origen del zoom de iOS 18+ (como Apple Music al abrir un álbum).
    @ViewBuilder func zoomSource(_ route: Route?) -> some View {
        modifier(ZoomSourceModifier(route: route))
    }
}

private struct ZoomSourceModifier: ViewModifier {
    @Environment(\.zoomNamespace) private var ns
    let route: Route?

    func body(content: Content) -> some View {
        if let ns, let route {
            content.matchedTransitionSource(id: route, in: ns)
        } else {
            content
        }
    }
}

/// Abre una ruta en la pila de la pestaña actual (menús contextuales, hoja de reproducción…).
private struct OpenRouteKey: EnvironmentKey {
    static let defaultValue: (Route) -> Void = { _ in }
}

extension EnvironmentValues {
    var openRoute: (Route) -> Void {
        get { self[OpenRouteKey.self] }
        set { self[OpenRouteKey.self] = newValue }
    }
}

/// Transición de una página: zoom desde su carátula, salvo las rutas marcadas `plain` (empuje normal).
private struct RouteTransition: ViewModifier {
    let route: Route
    let zoom: Namespace.ID

    func body(content: Content) -> some View {
        if case .collection(let c) = route, c.plain {
            content.navigationTransition(.automatic)
        } else {
            content.navigationTransition(.zoom(sourceID: route, in: zoom))
        }
    }
}

/// Pila de navegación de una pestaña: rutas comunes y zoom desde la carátula.
struct TabStack<Root: View>: View {
    @Namespace private var zoom
    @Binding var path: [Route]
    @ViewBuilder var root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                        .modifier(RouteTransition(route: route, zoom: zoom))
                        // Experimento: desenfoque de la página de atrás durante el zoom (ZoomBlur.swift).
                        .background(ZoomBlur(swipeDown: closesSwipingDown(route)).frame(width: 0, height: 0).accessibilityHidden(true))
                }
        }
        .environment(\.zoomNamespace, zoom)
        .environment(\.openRoute, { route in path.append(route) })
    }

    /// Cerrar la página deslizando hacia abajo desde cualquier punto (con ella arriba del todo): en álbumes,
    /// playlists y artistas. En las listas no (ahí tirar hacia abajo las actualiza).
    private func closesSwipingDown(_ route: Route) -> Bool {
        switch route {
        case .collection(let c): return !c.plain
        case .artist: return true
        default: return false
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .playlists: PlaylistsList()
        case .artists: ArtistsList()
        case .albums: AlbumsGrid()
        case .songs: SongsList()
        case .collection(let c): CollectionView(route: c)
        case .artist(let id, let name, let catalog): ArtistView(id: id, name: name, catalog: catalog)
        case .category(let id, let name): CategoryView(id: id, name: name)
        }
    }
}

/// Indicador de carga que solo aparece si tarda 0,6 s (en cargas rápidas solo parpadearía), como en Android.
/// Con `page` es la página entera la que carga y la rueda va a media pantalla: en un hueco del 60 % del alto
/// de la lista (pedido del usuario en Android, da2cee5 de `dev`). Sin `page` carga solo una parte (más
/// elementos al final de una lista, las canciones bajo una cabecera ya pintada) y va en línea.
struct LoadingView: View {
    var page = false
    @State private var show = false

    var body: some View {
        Group {
            if page {
                wheel.containerRelativeFrame(.vertical) { height, _ in height * 0.6 }
            } else {
                wheel.frame(minHeight: 80)
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            show = true
        }
    }

    private var wheel: some View {
        ZStack {
            if show { ProgressView() }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Mensaje centrado cuando no hay nada o falla la carga.
struct EmptyStateView: View {
    let title: LocalizedStringKey
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .padding(32)
    }
}

/// Por qué falló una carga: no se llegó a Cider (red o tiempo agotado) o Cider respondió con un error.
enum LoadFailure: Equatable {
    case offline
    case cider

    /// Los fallos de red llegan de Kotlin como excepciones de Ktor que envuelven el error de `URLSession`
    /// o un tiempo agotado; lo demás (un HTTP de error, una respuesta que no se entiende) es de Cider.
    init(_ error: Error) {
        let text = String(describing: error) + " " + error.localizedDescription
        let network = ["NSURLErrorDomain", "kCFErrorDomainCFNetwork", "DarwinHttpRequestException", "IOException",
                       "Timeout", "timeout", "timed out", "UnresolvedAddress"]
        self = network.contains { text.contains($0) } ? .offline : .cider
    }
}

/// Una pantalla que no pudo cargar (como Android; pedido del usuario: "un mensaje de error corto y un
/// icono", nunca el texto de la excepción). Arriba y centrado a lo ancho: icono gris, título,
/// una frase y "Reintentar"; sin conexión, además "Ver qué falla", que abre el diagnóstico.
struct LoadErrorView: View {
    @Environment(RemoteStore.self) private var store
    /// El de cada pantalla ("No se pudo cargar", "No se pudo buscar"); sin conexión se dice eso.
    let title: LocalizedStringKey
    let failure: LoadFailure
    @State private var retrying = false

    var body: some View {
        // Sin enlace con Cider, cualquier fallo es de conexión.
        let offline = failure == .offline || store.unreachable
        VStack(spacing: 0) {
            Image(systemName: offline ? "wifi.slash" : "exclamationmark.triangle")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
                .frame(height: 44)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            Text(offline ? "Can't reach Cider" : title)
                .font(.title3.weight(.semibold))
                .padding(.bottom, 6)
            Text(offline ? LocalizedStringKey("Check that your computer is on and on the same network.")
                 : LocalizedStringKey("Cider couldn't get this right now. Try again in a moment."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 320)
                .padding(.bottom, 18)
            Button {
                // Vuelve a cargar la pantalla; la rueda dura un momento para que se note aunque falle enseguida.
                retrying = true
                store.retryLoads()
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    retrying = false
                }
            } label: {
                Text("Try Again")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appAccent)
                    .opacity(retrying ? 0 : 1)
                    .overlay { if retrying { ProgressView().controlSize(.small) } }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(retrying)
            .accessibilityIdentifier("loadRetry")
            if offline {
                Button { ConnectionDoctor.shared.open = true } label: {
                    Text("See what's wrong")
                        .font(.subheadline)
                        .foregroundStyle(Color.appAccent)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 56)
    }
}

/// Iniciales sobre gris (artistas sin foto).
struct Monogram: View {
    let name: String

    var body: some View {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
        Circle()
            .fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.5)], startPoint: .top, endPoint: .bottom))
            .overlay {
                Text(letters.uppercased())
                    .font(.system(size: 200, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.01)
                    .padding(18)
                    .foregroundStyle(.white)
            }
    }
}
