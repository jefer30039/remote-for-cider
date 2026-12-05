import AVKit
import Shared
import SwiftUI

/// Inicio, Nuevo y Radio de Apple Music: estanterías con el título que manda Apple. Inicio es la
/// página personal (`listen-now`); Nuevo y Radio, las agrupaciones editoriales.
struct ShelvesPage: View {
    enum Source: Hashable { case home, new, radio }

    @Environment(RemoteStore.self) private var store
    @Environment(\.openRoute) private var openRoute
    let source: Source
    @State private var shelves: [HomeShelf]?
    /// `-demoOpenHero YES` (CI): abre la primera tarjeta grande al cargar. Buscarla con XCUITest tardaba
    /// minutos (con las portadas animadas en marcha cada consulta del árbol de accesibilidad es lentísima).
    @MainActor private static var heroOpened = !UserDefaults.standard.bool(forKey: "demoOpenHero")
    @State private var failure: LoadFailure?
    /// Última carga buena: al reaparecer (volver atrás, cambiar de pestaña) no se repite si es reciente.
    @State private var loadedAt: Date?

    @MainActor private static var cache: [Source: [HomeShelf]] = [:]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let shelves {
                    ForEach(Array(shelves.enumerated()), id: \.offset) { i, shelf in
                        ShelfView(shelf: shelf, slot: "s\(i)")
                    }
                } else if let failure {
                    LoadErrorView(title: "Couldn't load", failure: failure)
                } else {
                    LoadingView(page: true)
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionMenuButton() } }
        .task(id: store.loadKey) { await load() }
        .refreshable { await load(force: true) }
    }

    private var title: LocalizedStringKey {
        switch source {
        case .home: "Home"
        case .new: "New"
        case .radio: "Radio"
        }
    }

    private func load(force: Bool = false) async {
        if shelves == nil { shelves = Self.cache[source] }
        guard let api = store.api else { return }
        if !force, shelves != nil, let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
        do {
            let fresh: [HomeShelf]
            switch source {
            case .home:
                let seconds = TimeZone.current.secondsFromGMT()
                let zone = String(format: "%@%02d:%02d", seconds >= 0 ? "+" : "-", abs(seconds) / 3600, abs(seconds) % 3600 / 60)
                fresh = try await api.home(timezone: zone)
            case .new: fresh = try await api.browse(page: .theNew)
            case .radio: fresh = try await api.browse(page: .radio)
            }
            guard !Task.isCancelled else { return }
            shelves = fresh
            Self.cache[source] = fresh
            failure = nil
            loadedAt = Date()
            if !Self.heroOpened, let i = fresh.firstIndex(where: { $0.kind == .hero }),
               let route = fresh[i].items.lazy.compactMap(\.route).first?.slotted("s\(i)") {
                Self.heroOpened = true
                try? await Task.sleep(for: .seconds(2))
                openRoute(route)
            }
        } catch {
            // Salir de la página a medio cargar no es un fallo.
            if shelves == nil, !Task.isCancelled { failure = LoadFailure(error) }
        }
    }
}

/// Una estantería: título (con "›" si lleva a algún sitio) y su fila horizontal.
struct ShelfView: View {
    @Environment(RemoteStore.self) private var store
    let shelf: HomeShelf
    /// Marca de esta estantería en las rutas que abre (origen del zoom; ver `CollectionRoute.slot`).
    var slot: String? = nil
    var onTitle: (() -> Void)? = nil

    var body: some View {
        // Medidas de Apple Music en iOS 27: título de 20 pt en negrita, ~20 pt de su línea base al
        // contenido y ~40 pt entre el final de una estantería y el título de la siguiente.
        VStack(alignment: .leading, spacing: 14) {
            if let title = shelf.title, !title.isEmpty {
                Button { onTitle?() } label: {
                    HStack(spacing: 7) {
                        Text(title)
                            .font(.title3.bold())
                            .lineLimit(1)
                        if onTitle != nil {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                // Sin destino no se toca, pero sin `.disabled`: atenuaba el título (se veía gris).
                .allowsHitTesting(onTitle != nil)
                .padding(.horizontal, 20)
            }
            row
        }
        .padding(.top, 32)
    }

    @ViewBuilder private var row: some View {
        switch shelf.kind {
        case .hero:
            carousel(width: { min($0 * 0.61, 300) }, spacing: 12) { HeroCard(item: $0, slot: slot) }
        case .superHero, .feature:
            carousel(width: Self.wideWidth, spacing: 12) { FeatureCard(item: $0, slot: slot) }
        case .songs:
            SongColumns(items: shelf.items)
        case .videos:
            carousel(width: { _ in 260 }, spacing: 12) { item in
                // Cider no reproduce vídeos: se ven en el iPhone (vista previa de 30 s de los vídeos
                // musicales; los de "Más para ver", enteros), como en Android.
                Button {
                    if let url = item.videoUrl.flatMap(URL.init(string:)) { playVideo(url, title: item.name) }
                } label: { VideoTile(item: item) }
                .buttonStyle(.plain)
                .disabled(item.videoUrl == nil)
            }
        default:
            carousel(width: Self.coverWidth, spacing: 12) { item in
                CoverTile(
                    title: item.name, subtitle: item.subtitle, artwork: item.artwork, route: item.route?.slotted(slot),
                    explicit: item.explicit, circle: item.type.hasSuffix("artists"),
                    centered: item.type.hasSuffix("artists"),
                    action: item.route == nil ? { store.play(type: item.type, id: item.id) } : nil
                )
            }
        }
    }

    /// Anchos de Apple Music, en función del ancho de la página: dos carátulas y media caben con el
    /// margen de 20 pt y 12 pt entre ellas, y la tarjeta ancha mide dos carátulas más su hueco. Con tope
    /// para el iPad.
    static let coverWidth: (CGFloat) -> CGFloat = { min(($0 - 80) / 2, 190) }
    static let wideWidth: (CGFloat) -> CGFloat = { min($0 - 68, 392) }

    private func carousel<Cell: View>(width: @escaping (CGFloat) -> CGFloat, spacing: CGFloat, @ViewBuilder cell: @escaping (HomeItem) -> Cell) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: spacing) {
                ForEach(Array(shelf.items.enumerated()), id: \.offset) { _, item in
                    // El contenedor es este carrusel, que ocupa el ancho de la página.
                    cell(item).containerRelativeFrame(.horizontal) { length, _ in width(length) }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

/// Tarjeta grande 3:4 de Inicio: la imagen (o su portada animada) llena la tarjeta; sin imagen
/// vertical, la carátula cuadrada con margen sobre el color de fondo. Título y subtítulo en blanco.
private struct HeroCard: View {
    @Environment(RemoteStore.self) private var store
    let item: HomeItem
    var slot: String? = nil

    var body: some View {
        let bg = Color(hex: item.artwork?.bgColor) ?? Color(white: 0.2)
        let route = item.route?.slotted(slot)
        let card = ZStack(alignment: .bottomLeading) {
            if let video = item.tallVideo, let url = URL(string: video) {
                LoopingVideo(url: url, preview: item.tallArtwork?.sized(w: 600, h: 800), fallback: item.artwork,
                             maxSize: CGSize(width: 810, height: 1080))
            } else if let tall = item.tallArtwork?.sized(w: 600, h: 800), let url = URL(string: tall) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { bg }
                }
            } else {
                bg.overlay(alignment: .top) {
                    CoverImage(artwork: item.artwork, pixels: 500, corner: 8)
                        .aspectRatio(1, contentMode: .fit)
                        .padding(22)
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
                }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            // Como Apple Music: motivo, título y subtítulo del mismo tamaño (13 pt); el motivo en
            // minúsculas y más tenue, el título en seminegrita.
            VStack(alignment: .leading, spacing: 3) {
                if let reason = item.reason {
                    Text(reason)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                }
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    if item.explicit { ExplicitBadge(size: 10) }
                }
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(3)
                }
            }
            .foregroundStyle(.white)
            .padding(16)
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .zoomSource(route)
        Group {
            if let route {
                NavigationLink(value: route) { card }.buttonStyle(.plain)
            } else {
                Button { store.play(type: item.type, id: item.id) } label: { card }.buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("heroCard")
    }
}

/// Tarjeta panorámica del carrusel de Nuevo y Radio, con la etiqueta encima ("NUEVO ÁLBUM").
private struct FeatureCard: View {
    @Environment(RemoteStore.self) private var store
    let item: HomeItem
    var slot: String? = nil

    var body: some View {
        let route = item.route?.slotted(slot)
        let content = VStack(alignment: .leading, spacing: 2) {
            if let reason = item.reason {
                Text(reason.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(item.name)
                .font(.system(size: 20))
                .lineLimit(1)
            if let subtitle = item.subtitle {
                Text(subtitle)
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Group {
                if let wide = item.wideArtwork?.cropped(w: 1040, h: 694) ?? item.artwork?.sized(px: 694), let url = URL(string: wide) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else { Color(hex: item.artwork?.bgColor) ?? Color(.secondarySystemFill) }
                    }
                } else {
                    Color(.secondarySystemFill)
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .zoomSource(route)
            .padding(.top, 6)
        }
        if let route {
            NavigationLink(value: route) { content }.buttonStyle(.plain)
        } else {
            Button { store.play(type: item.type, id: item.id) } label: { content }.buttonStyle(.plain)
        }
    }
}

/// Vídeo en 16:9 ("Videos musicales"): Cider no los reproduce, se enseñan sin acción.
/// Reproductor a pantalla completa del sistema (con imagen en imagen), sobre lo que esté delante.
@MainActor
func playVideo(_ url: URL, title: String) {
    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
          var top = scene.keyWindow?.rootViewController else { return }
    while let next = top.presentedViewController { top = next }
    let item = AVPlayerItem(url: url)
    let meta = AVMutableMetadataItem()
    meta.identifier = .commonIdentifierTitle
    meta.value = title as NSString
    item.externalMetadata = [meta]
    let controller = AVPlayerViewController()
    controller.player = AVPlayer(playerItem: item)
    top.present(controller, animated: true) { controller.player?.play() }
}

private struct VideoTile: View {
    let item: HomeItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CoverImage(artwork: item.artwork, pixels: 520, corner: 8)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    // De los vídeos musicales solo hay la vista previa de 30 s (el completo lleva DRM).
                    if item.type == "music-videos", item.videoUrl != nil {
                        Label("Preview", systemImage: "play.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }
            HStack(spacing: 4) {
                Text(item.name).font(.footnote).lineLimit(1)
                if item.explicit { ExplicitBadge(size: 10) }
            }
            .padding(.top, 7)
            if let subtitle = item.subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Canciones en columnas de cuatro filas que se desplazan de lado ("Canciones nuevas destacadas").
private struct SongColumns: View {
    @Environment(RemoteStore.self) private var store
    let items: [HomeItem]

    var body: some View {
        let columns = stride(from: 0, to: items.count, by: 4).map { Array(items[$0..<min($0 + 4, items.count)]) }
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(columns.enumerated()), id: \.offset) { c, column in
                    VStack(spacing: 0) {
                        ForEach(Array(column.enumerated()), id: \.offset) { r, item in
                            Button {
                                let all = items.filter { $0.type.hasSuffix("songs") }.map { PlayRequest(type: $0.type, id: $0.id) }
                                let index = all.firstIndex { $0.id == item.id } ?? 0
                                store.play(all, from: index)
                            } label: {
                                SongRow(title: item.name, subtitle: item.subtitle, artwork: item.artwork, explicit: item.explicit)
                                    .frame(height: 56)
                                    .overlay(alignment: .bottom) {
                                        if r < column.count - 1 { Divider().padding(.leading, 60) }
                                    }
                            }
                            .buttonStyle(.plain)
                            .songMenu(type: item.type, id: item.id, name: item.name, artist: item.subtitle, artwork: item.artwork)
                        }
                    }
                    .containerRelativeFrame(.horizontal) { length, _ in ShelfView.wideWidth(length) }
                    .id(c)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
        }
        .scrollTargetBehavior(.viewAligned)
    }
}
