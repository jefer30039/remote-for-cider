import OSLog
import Shared
import SwiftUI

private let pageLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "paginas")

/// Canción de un álbum o playlist.
struct TrackItem: Identifiable, Hashable {
    let type: String
    let id: String
    let number: Int?
    /// Disco en álbumes de varios discos (catálogo: `discNumber`; biblioteca: cuando la numeración vuelve a empezar).
    var disc: Int = 1
    let title: String
    let artist: String?
    let durationMs: Int64?
    let artwork: Shared.Artwork?
    var explicit = false
    /// Falso en las del catálogo aún no publicadas (sin `playParams`): atenuadas y sin tocar.
    var available = true

    var request: PlayRequest { PlayRequest(type: type, id: id) }
}

/// Lo ya cargado de los álbumes y playlists abiertos hace poco: al volver, la página sale entera.
@MainActor
enum CollectionCache {
    static var tracks: [String: [TrackItem]] = [:]
    static var covers: [String: AnimatedCover] = [:]
    static var extras: [String: AlbumExtras] = [:]
    /// Enlaces de compartir ya resueltos, y las páginas que no tienen (playlists privadas…).
    static var shareUrls: [String: URL] = [:]
    static var noShare: Set<String> = []
}

private func dissolveSmooth(_ t: CGFloat) -> CGFloat {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
}

extension View {
    /// La portada de un álbum o playlist al desplazar, copiada de Android (`Modifier.dissolveOnScroll`,
    /// Library.kt, medido allí en dos grabaciones de Apple Music): sube al 68 % de la velocidad de la página
    /// hasta `threshold` y ahí se queda fija; desde ese punto se desenfoca poco a poco con el desplazamiento
    /// (del todo en 70 pt) y a la vez se funde con el fondo a lo largo de `fadeLength`, mientras el título y
    /// las canciones pasan por encima. `rest`: su borde superior con la página sin desplazar. Se calcula al
    /// dibujar (`visualEffect`): desplazar no vuelve a evaluar la página. El radio 21 equivale a los 36 dp
    /// de `BlurEffect` de Android (σ = 0,577 · radio + 0,5).
    func dissolveOnScroll(rest: CGFloat, threshold: CGFloat, fadeLength: CGFloat) -> some View {
        visualEffect { content, geo in
            let s = max(rest - geo.frame(in: .scrollView).minY, 0)
            return content
                .blur(radius: dissolveSmooth((s - threshold) / 70) * 21)
                .opacity(1 - dissolveSmooth((s - threshold) / fadeLength))
                .offset(y: s - min(s, threshold) * 0.68)
        }
    }
}

/// Sombra del borde de arriba de una página con portada bajo la barra (álbum, playlist, artista): el
/// color de la página, casi opaco bajo la hora y la batería y fundido hasta justo debajo de los botones.
/// Hace lo que el borde de desplazamiento del sistema, pero está desde el primer fotograma y crece con
/// la página en el zoom (la del sistema aparecía de golpe al acabar la apertura; lo vio el usuario).
/// Cuánto se ve la sombra de arriba (0 con la página sin desplazar, 1 a partir de unos 48 pt). Va en un
/// objeto aparte para que al desplazar solo se vuelva a evaluar la sombra y no la página entera.
@Observable final class TopShadeAmount {
    var value: CGFloat = 0

    /// De la geometría de la lista: en pasos del 5 % para no cambiar en cada punto.
    static func from(_ geometry: ScrollGeometry) -> CGFloat {
        let t = min(max((geometry.contentOffset.y + geometry.contentInsets.top) / 48, 0), 1)
        return (t * 20).rounded() / 20
    }
}

struct PageTopShade: View {
    let color: Color
    let height: CGFloat
    /// Sin él, siempre visible.
    var amount: TopShadeAmount? = nil

    var body: some View {
        let shown = amount?.value ?? 1
        ZStack {
            // Debajo del tinte, el desenfoque progresivo de lo que pasa por detrás (como el del sistema).
            TopBlur()
            LinearGradient(stops: Self.stops(color), startPoint: .top, endPoint: .bottom)
        }
            .frame(maxWidth: .infinity)
            .frame(height: max(height, 0))
            // Solo al desplazar (pedido del usuario): con la página arriba del todo no se ve y entra poco a
            // poco con los primeros puntos de desplazamiento.
            .opacity(shown)
            .animation(.linear(duration: 0.12), value: shown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Curva suave en muchos tramos: con pocos se ve una línea donde cambia la pendiente.
    private static func stops(_ color: Color) -> [Gradient.Stop] {
        (0...12).map { i in
            let t = Double(i) / 12
            let s = t * t * (3 - 2 * t)
            return Gradient.Stop(color: color.opacity(0.8 * (1 - s)), location: t)
        }
    }
}

/// Página de álbum o playlist de Apple Music: portada animada a todo el ancho (o carátula en
/// tarjeta), título, artista, datos, Reproducir/Aleatorio, canciones, pie y estanterías. El fondo es
/// el tono de la carátula; tocar una canción la reproduce y encola detrás las siguientes.
struct CollectionView: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.openRoute) private var openRoute
    @Environment(\.colorScheme) private var scheme
    let route: CollectionRoute

    @State private var tracks: [TrackItem]?
    @State private var failure: LoadFailure?
    @State private var cover: AnimatedCover?
    @State private var extras: AlbumExtras?
    @State private var traits: [String] = []
    @State private var renaming = false
    @State private var newName = ""
    @State private var addingToPlaylist = false
    @State private var confirmingRemove = false
    /// Enlace de Apple Music para Compartir; sin enlace (playlist propia sin publicar) no hay botón.
    @State private var shareUrl: URL?
    @State private var shade = TopShadeAmount()
    /// Se pidió el enlace y no hay: el botón de compartir se quita.
    @State private var shareMissing = false
    /// Ya se sabe si hay portada animada y datos del álbum (mientras no, se reserva la línea de datos).
    @State private var coverSettled = false
    /// Última carga completa: al reaparecer la página (volver atrás) no se repite si es reciente.
    @State private var loadedAt: Date?

    private var key: String { "\(route.kind)/\(route.id)" }
    /// El enlace de compartir, también el de una visita anterior a la misma página.
    private var knownShareUrl: URL? { shareUrl ?? CollectionCache.shareUrls[key] }
    /// Se espera que haya enlace: todo menos las playlists de la biblioteca, mientras no se sepa que no.
    private var shareExpected: Bool { !shareMissing && !route.id.hasPrefix("p.") && !CollectionCache.noShare.contains(key) }

    var body: some View {
        let bg = PageColor.background(hex: cover?.bgColor ?? route.artwork?.bgColor, dark: scheme == .dark)
            ?? Color(white: scheme == .dark ? 0.17 : 0.55)
        let secondary = PageColor.readable(on: bg, alpha: 0.62)
        let tall = route.video ?? cover?.tall
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    header(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing, top: geo.safeAreaInsets.top, tall: tall, bg: bg, secondary: secondary)
                    trackList(secondary: secondary)
                    footer(secondary: secondary)
                    completeAlbumRow()
                    if let shelves = extras?.shelves, !shelves.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(shelves.enumerated()), id: \.offset) { i, shelf in
                                ShelfView(shelf: shelf, slot: "s\(i)", onTitle: shelf.view == "more-by-artist" ? { toArtist() } : nil)
                            }
                        }
                        .padding(.top, 18)
                        .padding(.bottom, 30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PageColor.lowered(bg))
                    }
                }
            }
            // La sombra del borde de arriba la pinta la página (`PageTopShade`), no el sistema: la del
            // sistema solo aparece al terminar la transición de apertura, de golpe sobre la portada.
            .scrollEdgeEffectHidden(true, for: .top)
            // Siempre bajo la barra; sin portada animada la cabecera deja ese hueco arriba.
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { TopShadeAmount.from($0) } action: { _, new in shade.value = new }
            .overlay(alignment: .top) {
                PageTopShade(color: bg, height: geo.safeAreaInsets.top + 16, amount: shade).ignoresSafeArea(edges: .top)
            }
        }
        .background(bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Como Apple Music en iOS 27: compartir y "…" arriba (la barra los agrupa en una cápsula);
            // añadir y favorito van en la fila de botones y en el menú.
            // Compartir ocupa su sitio desde el primer fotograma (apagado hasta que llega el enlace): antes
            // aparecía después y la cápsula cambiaba de tamaño de golpe. Las playlists de la biblioteca casi
            // nunca tienen enlace: ahí solo sale si llega.
            if knownShareUrl != nil || shareExpected {
                ToolbarItem(placement: .topBarTrailing) {
                    if let url = knownShareUrl {
                        ShareLink(item: url, subject: Text(route.title)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .tint(.white)
                    } else {
                        Button {} label: { Label("Share", systemImage: "square.and.arrow.up") }
                            .tint(.white)
                            .disabled(true)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu.tint(.white) }
        }
        // Botones de la barra en blanco, como el texto de la página (sin el color de acento).
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: "\(key)|\(store.onlineEpoch)") { await load() }
        // También cuando llega el permiso de cuenta (si la página se abrió antes, el "+" se quedaba apagado).
        .task(id: "\(key)|\(Account.shared.granted)") { Account.shared.loadLibraryId(store.api, type: route.kind, id: route.id) }
        .task(id: key) {
            guard let api = store.api, knownShareUrl == nil, !CollectionCache.noShare.contains(key) else { return }
            do {
                let text: String? = try await api.collectionUrl(kind: route.kind, id: route.id)
                if let url = text.flatMap(URL.init(string:)) {
                    CollectionCache.shareUrls[key] = url
                    withAnimation(Motion.content) { shareUrl = url }
                } else {
                    CollectionCache.noShare.insert(key)
                    withAnimation(Motion.content) { shareMissing = true }
                }
            } catch {}
        }
        .alert("Rename Playlist", isPresented: $renaming) {
            TextField("Playlist Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
        .sheet(isPresented: $addingToPlaylist) {
            PlaylistPicker(items: (tracks ?? []).filter(\.available).map(\.request), title: route.title)
        }
    }

    // MARK: Cabecera

    @ViewBuilder
    private func header(width: CGFloat, top: CGFloat, tall: String?, bg: Color, secondary: Color) -> some View {
        VStack(spacing: 0) {
            if let tall, let url = URL(string: tall) {
                // Portada animada 3:4 a todo el ancho; el título se apoya en el degradado.
                ZStack {
                    LoopingVideo(url: url, preview: cover?.tallPreview?.sized(w: 1200, h: 1600), fallback: route.artwork)
                    fadeInto(bg)
                }
                .frame(width: width, height: width * 4 / 3)
                .clipped()
                .dissolveOnScroll(rest: 0, threshold: 170, fadeLength: 450)
                .padding(.bottom, -72)
            } else {
                CoverImage(artwork: route.artwork, pixels: 800, corner: 10)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: min(width * 0.66, 300))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
                    .dissolveOnScroll(rest: 12 + top, threshold: 105, fadeLength: 200)
                    .padding(.top, 12 + top)
                    .padding(.bottom, 18)
            }

            Text(RenamedPlaylists.name(route.id) ?? route.title)
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 30)
            if let subtitle = route.subtitle, !subtitle.isEmpty {
                Button { toArtist() } label: {
                    Text(subtitle)
                        .font(.system(size: 20))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(route.isPlaylist)
                .padding(.top, 2)
                .padding(.horizontal, 30)
            }
            let q = quality
            let metaLine = metaLine
            if metaLine != nil || q.atmos || q.lossless {
                HStack(spacing: 5) {
                    if let meta = metaLine { Text(meta) }
                    if q.atmos {
                        if metaLine != nil { Text(verbatim: "·") }
                        // Logotipo oficial (vector), con las mayúsculas algo mayores que las del texto.
                        Image("DolbyAtmos").resizable().scaledToFit().frame(height: 10)
                            .accessibilityLabel("Dolby Atmos")
                    }
                    if q.lossless {
                        if metaLine != nil || q.atmos { Text(verbatim: "·") }
                        Image("AppleLossless").resizable().scaledToFit().frame(height: 8)
                        Text(q.hiRes ? "Hi-Res Lossless" : "Lossless")
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(secondary)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .padding(.top, 6)
            } else if !route.isPlaylist, !coverSettled {
                // Hueco de la línea "Género · año" mientras llega: al aparecer no empuja los botones.
                Text(verbatim: " ")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }

            actionRow
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 22)
        }
    }

    /// "Género • año" en álbumes; "Actualizada hace 2 d" en playlists. Los logos de Dolby Atmos y
    /// Lossless van aparte (`qualityLogos`), detrás, como en Apple Music.
    private var metaLine: String? {
        var parts: [String] = []
        if route.isPlaylist {
            if let iso = cover?.lastModified, let date = ISO8601DateFormatter().date(from: iso) {
                let ago = RelativeDateTimeFormatter()
                ago.unitsStyle = .short
                parts.append(String(localized: "Updated \(ago.localizedString(for: date, relativeTo: .now))"))
            }
        } else {
            if let genre = cover?.genre { parts.append(genre) }
            if let year = cover?.releaseYear { parts.append(year) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Rasgos de audio del álbum o de alguna canción de la playlist: (Atmos, Lossless, Hi-Res).
    private var quality: (atmos: Bool, lossless: Bool, hiRes: Bool) {
        let all = (cover?.audioTraits ?? []) + traits
        return (all.contains("atmos"), all.contains("lossless") || all.contains("hi-res-lossless"), all.contains("hi-res-lossless"))
    }

    /// Álbum de la biblioteca con menos canciones que el del catálogo: "Ver álbum completo".
    private var fullAlbumId: String? {
        guard route.kind == "library-albums", let id = cover?.catalogId, let full = cover?.trackCount?.intValue,
              let have = tracks?.count, have < full else { return nil }
        return id
    }

    // MARK: Canciones

    @ViewBuilder
    private func trackList(secondary: Color) -> some View {
        if let tracks {
            LazyVStack(spacing: 0) {
                // Línea fina de margen a margen sobre la primera canción, como Apple Music.
                Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
                    .padding(.horizontal, 20)
                let discs = route.isPlaylist ? 1 : (tracks.map(\.disc).max() ?? 1)
                // Por posición: una playlist puede llevar la misma canción dos veces (ids repetidos).
                ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                    // Álbumes de varios discos: "Disco 1", "Disco 2"… encima de su primera canción.
                    if discs > 1, i == 0 || tracks[i - 1].disc != t.disc {
                        Text("Disc \(t.disc)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.top, i == 0 ? 4 : 22)
                            .padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)
                    }
                    RowTap(bare: RowLab.variant == 3, action: { play(from: i) }) {
                        if route.isPlaylist {
                            // Medidas de Apple Music: miniatura de 48 pt, fila de 56, título de 16 y artista de 13.
                            HStack(spacing: 12) {
                                CoverImage(artwork: t.artwork, pixels: 150, corner: 5)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(t.title).font(.system(size: 16)).foregroundStyle(.white).lineLimit(1)
                                        if t.explicit { ExplicitBadge(size: 10) }
                                    }
                                    Text(t.artist ?? "").font(.footnote).foregroundStyle(secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Color.clear.frame(width: 36)
                            }
                            .frame(height: 56)
                        } else {
                            HStack(spacing: 0) {
                                // Número centrado en su columna y fila de 52 pt (Apple Music).
                                Text(t.number.map(String.init) ?? "")
                                    .font(.system(size: 16))
                                    .monospacedDigit()
                                    .foregroundStyle(secondary)
                                    .frame(width: 22)
                                    .padding(.trailing, 9)
                                Text(t.title).font(.system(size: 16)).foregroundStyle(.white).lineLimit(1)
                                if t.explicit { ExplicitBadge(size: 10).padding(.leading, 4) }
                                Spacer(minLength: 8)
                                Color.clear.frame(width: 36)
                            }
                            .frame(height: 52)
                        }
                    }
                    // Solo en el botón de la fila: puesto al final lo heredaba también el "…".
                    .accessibilityIdentifier("trackRow")
                    .disabled(!t.available)
                    .opacity(t.available ? 1 : 0.4)
                    // Fuera del botón de la fila: dentro de su etiqueta el menú no recibiría el toque.
                    .modifier(RowLabInnerMenu(on: RowLab.variant == 7, type: t.type, id: t.id, name: t.title))
                    .overlay(alignment: .trailing) {
                        if t.available, RowLab.variant != 2, RowLab.variant != 3 { SongMoreButton(type: t.type, id: t.id, name: t.title, tint: secondary) }
                    }
                    .overlay(alignment: .bottom) {
                        // Entre canciones empieza bajo el título; la última va de margen a margen (Apple Music).
                        Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
                            .padding(.leading, i == tracks.count - 1 ? 0 : (route.isPlaylist ? 60 : 31))
                    }
                    .padding(.horizontal, 20)
                    .queueSwipeRow(type: t.type, id: t.id, enabled: t.available && RowLab.swipes)
                    .songMenu(type: t.type, id: t.id, name: t.title, artist: RowLab.variant == 4 ? nil : (t.artist ?? route.subtitle),
                              album: route.isPlaylist ? nil : route.title, artwork: RowLab.variant == 4 ? nil : (t.artwork ?? route.artwork),
                              enabled: t.available && RowLab.variant < 6)
                }
            }
        } else if let failure {
            LoadErrorView(title: "Couldn't load", failure: failure)
        } else {
            LoadingView()
        }
    }

    @ViewBuilder
    private func footer(secondary: Color) -> some View {
        if let tracks, !tracks.isEmpty {
            let minutes = Int((Double(tracks.compactMap(\.durationMs).reduce(0, +)) / 60000).rounded())
            // Como Apple Music en iOS (captura de CAPRISONGS) y Android: el sello primero, luego fecha,
            // canciones y minutos, y el copyright.
            VStack(alignment: .leading, spacing: 2) {
                if extras?.digitalMaster == true {
                    HStack(spacing: 7) {
                        Image("AppleDigitalMaster").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 12.5, height: 11.6)
                        Text("Apple Digital Master")
                    }
                    .padding(.bottom, 11)
                }
                if let date = extras?.releaseDate.flatMap(Self.parseDate) {
                    Text(date.formatted(date: .long, time: .omitted))
                }
                Text("^[\(tracks.count) song](inflect: true), ^[\(minutes) minute](inflect: true)")
                if let copyright = extras?.copyright {
                    Text(copyright)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("albumFooter")
            .font(.system(size: 15))
            .foregroundStyle(secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }

    /// "Ver álbum completo", bajo el pie y antes de las estanterías, como Apple Music (captura del usuario
    /// en su iPhone 11, 2026-12-04; antes iba en la cabecera, con icono y en seminegrita): línea fina de
    /// margen a margen y el texto a 17 pt en blanco, sin icono. Medido a 2 px/pt: de la línea a lo alto de
    /// las mayúsculas, 20,5 pt; de la línea base al final de la sección, 30 pt (fila de 62,5 pt); del
    /// pie a la línea, 29,5 pt desde su última línea base. Se toca en toda la fila.
    @ViewBuilder
    private func completeAlbumRow() -> some View {
        if let fullId = fullAlbumId {
            Button {
                openRoute(.collection(CollectionRoute(kind: "albums", id: fullId, title: route.title, subtitle: route.subtitle, artwork: route.artwork)))
            } label: {
                Text("Show Complete Album")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 16)
                    .padding(.bottom, 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5) }
            .padding(.horizontal, 20)
            .padding(.top, 1)
            .accessibilityIdentifier("completeAlbum")
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: s)
    }

    // MARK: Menú

    private var moreMenu: some View {
        let account = Account.shared
        let inside = account.inLibrary(type: route.kind, id: route.id)
        let favorite = account.rating(type: route.kind, id: route.id)
        return Menu {
            // Fila de arriba (como Apple Music): añadir, favorito y compartir.
            if account.granted || knownShareUrl != nil {
                ControlGroup {
                    if account.granted {
                        Button(inside == true ? "In Library" : "Add", systemImage: inside == true ? "checkmark" : "plus") {
                            if inside == true { confirmingRemove = true } else { account.addToLibrary(store.api, type: route.kind, id: route.id) }
                        }
                        .disabled(inside == nil)
                        Button(favorite == .favorite ? "Favorited" : "Favorite", systemImage: favorite == .favorite ? "star.fill" : "star") {
                            account.setRating(store.api, type: route.kind, id: route.id, favorite == .favorite ? .unrated : .favorite)
                        }
                    }
                    if let url = knownShareUrl {
                        ShareLink(item: url, subject: Text(route.title)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            Section {
                Button("Add to a Playlist…", systemImage: "text.badge.plus") { addingToPlaylist = true }
                    .disabled(tracks?.isEmpty ?? true)
            }
            Section {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { store.playNext(type: route.kind, id: route.id) }
                Button { store.playLast(type: route.kind, id: route.id) } label: {
                    Label { Text("Play Last"); Text(verbatim: route.title) } icon: { Image(systemName: "text.line.last.and.arrowtriangle.forward") }
                }
            }
            if route.kind == "library-playlists" || (!route.isPlaylist && route.subtitle != nil) {
                Section {
                    if route.kind == "library-playlists" {
                        Button("Rename…", systemImage: "pencil") {
                            newName = RenamedPlaylists.name(route.id) ?? route.title
                            renaming = true
                        }
                    }
                    if !route.isPlaylist, route.subtitle != nil {
                        Button("Go to Artist", systemImage: "music.microphone") { toArtist() }
                    }
                }
            }
            if account.granted {
                Section {
                    if favorite == .suggestLess {
                        Button("Undo Suggest Less", systemImage: "hand.thumbsdown.fill") { account.setRating(store.api, type: route.kind, id: route.id, .unrated) }
                    } else {
                        Button("Suggest Less", systemImage: "hand.thumbsdown") { account.setRating(store.api, type: route.kind, id: route.id, .suggestLess) }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        // La valoración se pide al tocar, para que el menú ya diga "Favorito" o no.
        .simultaneousGesture(TapGesture().onEnded { account.loadRating(store.api, type: route.kind, id: route.id) })
        .accessibilityIdentifier("collectionMenu")
    }

    /// Botones bajo el título, como Apple Music en iOS 27: aleatorio (círculo), Reproducir (cápsula) y
    /// "+"/"✓" para la biblioteca (círculo; sin el permiso de cuenta, reproducir al final). Fila compacta
    /// y centrada, medida en una captura de Apple Music: cápsula ≈ 40 % del ancho de la pantalla (172 pt
    /// en 440), círculos del alto de la cápsula (52 pt) y 16 pt entre piezas.
    private var actionRow: some View {
        let account = Account.shared
        let inside = account.inLibrary(type: route.kind, id: route.id)
        return HStack(spacing: 16) {
            circleButton("Shuffle", systemImage: "shuffle", id: "shuffleCollection") { play(shuffle: true) }
            Button { play(shuffle: false) } label: {
                Label("Play", systemImage: "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 172, height: 52)
                    .background(.white, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("playCollection")
            if account.granted {
                circleButton(inside == true ? "In Library" : "Add to Library", systemImage: inside == true ? "checkmark" : "plus", id: "libraryToggle") {
                    if inside == true { confirmingRemove = true } else { account.addToLibrary(store.api, type: route.kind, id: route.id) }
                }
                .disabled(inside == nil)
            } else {
                circleButton("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward", id: "playLastCollection") {
                    store.playLast(type: route.kind, id: route.id)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .confirmationDialog("Remove from Library?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { account.removeFromLibrary(store.api, type: route.kind, id: route.id) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func circleButton(_ title: LocalizedStringKey, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    // MARK: Acciones

    private func play(shuffle: Bool) {
        guard let api = store.api else { return }
        Task { try? await api.playCollection(type: route.kind, id: route.id, shuffle: KotlinBoolean(value: shuffle)) }
    }

    /// Cider no empieza una colección en la canción N: reproduce esa y encola detrás las siguientes.
    private func play(from index: Int) {
        guard let list = tracks, index < list.count, list[index].available else { return }
        if index == 0 {
            play(shuffle: false)
            return
        }
        let available = list.enumerated().filter { $0.element.available || $0.offset == index }
        let start = available.firstIndex { $0.offset == index } ?? 0
        store.play(available.map { $0.element.request }, from: start)
    }

    private func toArtist() {
        guard let api = store.api, !route.isPlaylist else { return }
        Task {
            if let artist = try? await api.albumArtist(kind: route.kind, id: route.id), let r = artist.route { openRoute(r) }
        }
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard let api = store.api, !name.isEmpty else { return }
        RenamedPlaylists.set(route.id, name)
        Task { try? await api.renamePlaylist(id: route.id, name: name) }
    }

    // MARK: Carga

    private func load() async {
        let cached = CollectionCache.tracks[key]
        if tracks == nil { tracks = cached }
        if cover == nil, let hit = CollectionCache.covers[key] { cover = hit; coverSettled = true }
        guard let api = store.api else { return }
        // `.task` vuelve a correr al reaparecer la página (volver de "Ir al artista"…): sin repetir todo.
        if let loadedAt, tracks != nil, Date().timeIntervalSince(loadedAt) < 120 { return }
        // La portada animada y los datos del álbum se aplican en cuanto llegan, sin esperar a las canciones
        // (en una playlist grande tardan segundos), y con animación: la cabecera cambia de alto.
        async let coverDone: Void = loadCover(api)
        // Cider no dice qué canciones de la biblioteca no se pueden reproducir: se pregunta a Apple a la vez.
        async let unplayable: Set<String> = route.isLibrary
            ? ((try? await api.libraryUnplayable(type: route.kind == "library-albums" ? "albums" : "playlists", id: route.id, max: 1000)) ?? [])
            : []
        let started = Date()
        pageLog.notice("\(route.kind, privacy: .public)/\(route.id, privacy: .public): pidiendo canciones")
        do {
            var fresh = try await Self.loadTracks(api, route)
            // Sin nada en pantalla, la lista sale ya y las no disponibles se atenúan al saberse.
            if tracks == nil { tracks = fresh }
            failure = nil
            pageLog.notice("\(route.id, privacy: .public): \(fresh.count) canciones en \(Date().timeIntervalSince(started)) s")
            let off = await unplayable
            if !off.isEmpty { fresh = fresh.map { var t = $0; t.available = !off.contains(t.id); return t } }
            guard !Task.isCancelled else { return }
            tracks = fresh
            CollectionCache.tracks[key] = fresh
        } catch {
            if Task.isCancelled { return }
            pageLog.error("\(route.id, privacy: .public): \(String(describing: error), privacy: .public)")
            if tracks == nil { failure = LoadFailure(error) }
        }
        await coverDone
        guard !Task.isCancelled else { return }
        // Álbumes: pie y estanterías del álbum de catálogo. Playlists: rasgos de audio de sus canciones.
        if route.isPlaylist {
            if let catalog = route.kind == "playlists" ? route.id : cover?.catalogId {
                traits = (try? await api.playlistAudioTraits(catalogId: catalog)) ?? []
            }
        } else if let catalog = route.kind == "albums" ? route.id : cover?.catalogId {
            if let hit = CollectionCache.extras[catalog] { extras = hit }
            if let fresh = try? await api.albumExtras(catalogId: catalog) {
                extras = fresh
                CollectionCache.extras[catalog] = fresh
            }
        }
        if !Task.isCancelled, failure == nil { loadedAt = Date() }
    }

    private func loadCover(_ api: CiderApi) async {
        let fresh = try? await api.animatedCover(kind: route.kind, id: route.id)
        guard !Task.isCancelled else { return }
        if let fresh { CollectionCache.covers[key] = fresh }
        withAnimation(Motion.content) {
            if let fresh { cover = fresh }
            coverSettled = true
        }
    }

    nonisolated private static func loadTracks(_ api: CiderApi, _ c: CollectionRoute) async throws -> [TrackItem] {
        if c.isLibrary {
            let album = c.kind == "library-albums"
            var songs: [LibrarySong] = []
            var offset: Int32 = 0
            while true {
                let page: Page<LibrarySong>
                if album {
                    page = try await api.albumSongs(id: c.id, offset: offset, limit: 100)
                } else {
                    page = try await api.playlistSongs(id: c.id, offset: offset, limit: 100)
                }
                let got = page.items.compactMap { $0 as? LibrarySong }
                songs += got
                offset += Int32(got.count)
                if got.isEmpty || offset >= page.total { break }
            }
            // Cider no da el disco de las canciones de la biblioteca: un disco nuevo empieza cuando la
            // numeración vuelve a bajar.
            var disc = 1
            var last = 0
            return songs.map { s in
                let n = s.trackNumber?.intValue
                if album, let n { if n < last { disc += 1 }; last = n }
                return TrackItem(type: "library-songs", id: s.id, number: album ? n : nil, disc: disc, title: s.name,
                                 artist: s.artistName, durationMs: s.durationMs, artwork: s.artwork)
            }
        }
        let items = try await api.catalogTracks(type: c.kind, id: c.id)
        return items.enumerated().map { i, t in
            TrackItem(type: t.type, id: t.id, number: t.attributes?.trackNumber?.intValue ?? (i + 1),
                      disc: t.attributes?.discNumber?.intValue ?? 1, title: t.name, artist: t.attributes?.artistName,
                      durationMs: t.attributes?.durationInMillis?.int64Value, artwork: t.artwork,
                      available: t.attributes?.playParams != nil)
        }
    }
}

/// Vídeo en bucle sin sonido con su fotograma fijo de espera (o la carátula, si no hay fotograma).
/// Solo corre mientras se ve: se pausa al salir de pantalla (otra página encima, otra pestaña) y con la
/// hoja de reproducción abierta del todo encima, que no avisa con `onDisappear` a lo que tapa.
struct LoopingVideo: View {
    let url: URL
    let preview: String?
    var fallback: Shared.Artwork? = nil
    /// Resolución tope que se pide del HLS (las tarjetas pequeñas no necesitan la de pantalla completa).
    var maxSize = CoverVideo.fullSize
    @Environment(PlayerSheet.self) private var sheet: PlayerSheet?
    @State private var video: CoverVideo?
    @State private var visible = false

    var body: some View {
        ZStack {
            if let preview, let previewURL = URL(string: preview) {
                AsyncImage(url: previewURL) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { CoverImage(artwork: fallback, pixels: 600, corner: 0) }
                }
            } else {
                CoverImage(artwork: fallback, pixels: 600, corner: 0)
            }
            if let video { VideoLayer(player: video.player) }
        }
        .clipped()
        // `.task` vuelve a correr cada vez que la vista reaparece: el reproductor se conserva (antes se
        // creaba otro, se volvía a pedir el HLS y el vídeo empezaba de cero tras el fotograma fijo).
        .task(id: url) {
            if video?.url != url { video = CoverVideo(url: url, maxSize: maxSize) }
            sync()
        }
        .onAppear { visible = true; sync() }
        .onDisappear { visible = false; sync() }
        .onChange(of: sheet?.settled) { sync() }
    }

    private func sync() {
        video?.wanted = visible && sheet?.settled != true
    }
}


// MARK: - Variantes de prueba de la fila (temporal: por qué no sale el menú al mantener pulsado)

/// `-demoRowVariant N` (recorrido `testRowMenuVariants`): 0 la fila normal; 1 sin deslizar; 2 además sin
/// «…»; 3 además sin botón (toque simple); 4 sin deslizar y con el menú sin tarjeta (como la 0.5.1);
/// 5 la normal sin el parche del zoom (`-demoNoZoomPatch YES`); 6 menú de UIKit puesto en la lista;
/// 7 sin deslizar y con el menú directamente en el botón.
enum RowLab {
    static let variant = UserDefaults.standard.integer(forKey: "demoRowVariant")
    static let noZoomPatch = UserDefaults.standard.bool(forKey: "demoNoZoomPatch")
    static var swipes: Bool { variant == 0 || variant == 5 || variant == 6 }
}

struct RowTap<Label: View>: View {
    let bare: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        if bare {
            label.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            Button(action: action) { label }.buttonStyle(.plain)
        }
    }
}

struct RowLabInnerMenu: ViewModifier {
    let on: Bool
    let type: String
    let id: String
    let name: String

    func body(content: Content) -> some View {
        if on {
            content.contextMenu { SongMenuItems(type: type, id: id, addToPlaylist: {}) }
        } else {
            content
        }
    }
}
