import Shared
import SwiftUI

/// Página de artista de Apple Music: cabecera con su vídeo (o la imagen editorial) fundida con el
/// fondo, nombre (o logo) y Reproducir; último lanzamiento, canciones top, estanterías y "Acerca de".
/// Los artistas de la biblioteca se buscan en el catálogo; sin él, se enseñan sus álbumes.
struct ArtistView: View {
    @Environment(RemoteStore.self) private var store
    let id: String
    let name: String
    let catalog: Bool

    @State private var page: ArtistPage?
    @State private var libraryAlbums: [LibraryAlbum]?
    @State private var failure: LoadFailure?
    @State private var loadedAt: Date?
    @State private var showAllTop = false
    @State private var showBio = false
    @State private var shareUrl: URL?
    @State private var shade = TopShadeAmount()

    @MainActor private static var cache: [String: ArtistPage] = [:]

    var body: some View {
        Group {
            if let page {
                content(page)
            } else if let libraryAlbums {
                albumsOnly(libraryAlbums)
            } else if let failure {
                // Arriba, como en las demás pantallas (que lo llevan dentro de su lista), no centrado en el alto.
                LoadErrorView(title: "Couldn't load", failure: failure)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                LoadingView()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Como Apple Music en iOS 27: compartir y "…" arriba a la derecha, igual que en un álbum.
            if let page {
                // Compartir ocupa su sitio desde que hay página (apagado hasta que llega el enlace): si
                // aparece después, la cápsula cambia de tamaño de golpe.
                ToolbarItem(placement: .topBarTrailing) {
                    if let shareUrl {
                        ShareLink(item: shareUrl, subject: Text(page.name)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .tint(.white)
                    } else {
                        Button {} label: { Label("Share", systemImage: "square.and.arrow.up") }
                            .tint(.white)
                            .disabled(true)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { moreMenu(page).tint(.white) }
            }
        }
        .task(id: "\(id)|\(store.onlineEpoch)") { await load() }
        // También cuando llega el permiso de cuenta (si la página se abrió antes, la ★ no sabría su estado).
        .task(id: "\(page?.id ?? "")|\(Account.shared.granted)") {
            if let page { Account.shared.loadArtistFavorite(store.api, id: page.id) }
        }
        .task(id: page?.id) {
            guard let api = store.api, let page, shareUrl == nil else { return }
            let url = (try? await api.collectionUrl(kind: "artists", id: page.id)).flatMap { $0.flatMap(URL.init(string:)) }
            if let url { withAnimation(Motion.content) { shareUrl = url } }
        }
    }

    /// "…" de la barra: favorito (con el permiso de cuenta), aleatorio y compartir.
    private func moreMenu(_ page: ArtistPage) -> some View {
        let account = Account.shared
        let favorite = account.artistFavorites[page.id]
        return Menu {
            if account.granted {
                Button(favorite == true ? "Remove from Favorites" : "Favorite", systemImage: favorite == true ? "star.slash" : "star") {
                    account.setArtistFavorite(store.api, id: page.id, favorite != true)
                }
                .disabled(favorite == nil)
            }
            Button("Shuffle", systemImage: "shuffle") { play(page, shuffle: true) }
            if let shareUrl {
                ShareLink(item: shareUrl, subject: Text(page.name)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityIdentifier("artistMore")
    }

    // MARK: Página del catálogo

    /// Como la página de artista de la app de Android (copiada de Apple Music): cabecera con el vídeo o
    /// la imagen editorial fundida con el fondo, el logo (o el nombre) centrado abajo e Info ·
    /// Reproducir · Aleatorio a caballo del borde; tarjeta del último lanzamiento, "Top canciones ›"
    /// (cinco, se despliegan tocando el título), estanterías y "Acerca de".
    private func content(_ page: ArtistPage) -> some View {
        let bg = (page.videoSquare != nil ? Color(hex: page.videoSquarePreview?.bgColor) : nil)
            ?? PageColor.background(hex: page.heroTall?.bgColor ?? page.artwork?.bgColor, dark: true)
            ?? Color(white: 0.12)
        let secondary = PageColor.readable(on: bg, alpha: 0.62)
        return GeometryReader { geo in
            let w = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(page, width: w, bg: bg)

                    if let latest = page.latest {
                        latestCard(latest, artistId: page.id, artistName: page.name, secondary: secondary)
                    }

                    if !page.topSongs.isEmpty {
                        topSongs(page, secondary: secondary)
                    }

                    ForEach(Array(page.shelves.enumerated()), id: \.offset) { i, shelf in
                        ShelfView(shelf: shelf, slot: "s\(i)")
                    }

                    if page.bio != nil || page.origin != nil || page.bornOrFormed != nil {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("About")
                                .font(.title3.bold())
                                .padding(.bottom, 10)
                            aboutBody(page, secondary: secondary, folded: true)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                    }
                }
                .padding(.bottom, 30)
                .foregroundStyle(.white)
            }
            // Como en el álbum: la sombra de arriba la pinta la página, desde el primer fotograma.
            .scrollEdgeEffectHidden(true, for: .top)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { TopShadeAmount.from($0) } action: { _, new in shade.value = new }
            .overlay(alignment: .top) {
                PageTopShade(color: bg, height: geo.safeAreaInsets.top + 16, amount: shade).ignoresSafeArea(edges: .top)
            }
        }
        .background(bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(isPresented: $showBio) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(page.name).font(.title2.bold())
                    aboutBody(page, secondary: .secondary, folded: false)
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// Imagen o vídeo cuadrado (1:1,08) fundido con el fondo desde el 40 %, logo a 56 pt del borde y los
    /// tres botones con la mitad del de reproducir (32 pt) por fuera.
    @ViewBuilder
    private func header(_ page: ArtistPage, width: CGFloat, bg: Color) -> some View {
        let height = width * 1.08
        ZStack(alignment: .bottom) {
            Group {
                if let video = page.videoSquare, let url = URL(string: video) {
                    LoopingVideo(url: url, preview: page.videoSquarePreview?.sized(px: 1200), fallback: page.artwork)
                } else if let hero = page.heroTall?.cropped(w: 1200, h: 1296), let url = URL(string: hero) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else { bg }
                    }
                } else if page.artwork != nil {
                    CoverImage(artwork: page.artwork, pixels: 1200, corner: 0)
                } else {
                    bg
                }
            }
            .frame(width: width, height: height)
            .clipped()
            fadeInto(bg, from: 0.4)
            // Logo editorial (PNG con transparencia); si no hay, el nombre en grande.
            Group {
                if let logo = page.logo?.png(w: 1200, h: 286), let url = URL(string: logo) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() } else { nameText(page.name) }
                    }
                    .accessibilityLabel(page.name)
                } else {
                    nameText(page.name)
                }
            }
            .frame(width: width * 0.72, height: 72, alignment: .bottom)
            .padding(.bottom, 52)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .bottom) {
            // Medidas de Apple Music (iOS 27): reproducir de 72 pt, laterales de 48 y 24 pt entre ellos.
            HStack(spacing: 24) {
                circleButton("info", size: 48, label: "Info") { showBio = true }
                Button { play(page, shuffle: false) } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.black)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(.white))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play")
                .accessibilityIdentifier("playArtist")
                // Como Apple Music en iOS 27: ★ favorito (con el permiso de cuenta; el aleatorio pasa al
                // "…" de la barra). Sin el permiso, aleatorio como antes.
                if Account.shared.granted {
                    let favorite = Account.shared.artistFavorites[page.id]
                    circleButton(favorite == true ? "star.fill" : "star", size: 48, label: favorite == true ? "Remove from Favorites" : "Favorite") {
                        Account.shared.setArtistFavorite(store.api, id: page.id, favorite != true)
                    }
                    .disabled(favorite == nil)
                    .accessibilityIdentifier("artistFavorite")
                } else {
                    circleButton("shuffle", size: 48, label: "Shuffle") { play(page, shuffle: true) }
                }
            }
            .offset(y: 36)
        }
        .padding(.bottom, 36)
    }

    private func nameText(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 34, weight: .bold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
    }

    private func circleButton(_ symbol: String, size: CGFloat, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(.white.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Tarjeta del último lanzamiento: carátula de 76 pt, fecha, título, número de canciones y "…".
    private func latestCard(_ latest: HomeItem, artistId: String, artistName: String, secondary: Color) -> some View {
        // El último lanzamiento suele estar también en la estantería de álbumes: su ruta va marcada.
        let route = latest.route?.slotted("latest")
        return NavigationLink(value: route ?? .artist(id: artistId, name: artistName, catalog: true)) {
            HStack(spacing: 12) {
                CoverImage(artwork: latest.artwork, pixels: 300, corner: 10)
                    .frame(width: 96, height: 96)
                    .zoomSource(route)
                VStack(alignment: .leading, spacing: 2) {
                    if let date = latest.releaseDate.flatMap(Self.longDate) {
                        Text(date).font(.footnote).foregroundStyle(secondary).lineLimit(1)
                    }
                    HStack(spacing: 4) {
                        Text(latest.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if latest.explicit { ExplicitBadge(size: 10) }
                    }
                    if let n = latest.trackCount?.intValue {
                        Text("^[\(n) song](inflect: true)").font(.footnote).foregroundStyle(secondary)
                    }
                }
                Spacer(minLength: 36)
            }
            .padding(12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Menu {
                Button("Play", systemImage: "play") { store.play(type: latest.type, id: latest.id) }
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { store.playNext(type: latest.type, id: latest.id) }
                Button("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") { store.playLast(type: latest.type, id: latest.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More Options")
            .padding(.trailing, 6)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    /// "Top canciones ›": cinco y, tocando el título, todas.
    @ViewBuilder
    private func topSongs(_ page: ArtistPage, secondary: Color) -> some View {
        let shown = showAllTop ? page.topSongs : Array(page.topSongs.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.content) { showAllTop.toggle() } } label: {
                HStack(spacing: 7) {
                    Text(page.topSongsTitle ?? String(localized: "Top Songs")).font(.title3.bold())
                    if page.topSongs.count > 5 {
                        Image(systemName: showAllTop ? "chevron.down" : "chevron.right")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(secondary)
                    }
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .accessibilityHint(showAllTop ? Text("Show Less") : Text("See All"))
            .padding(.horizontal, 20)
            ForEach(Array(shown.enumerated()), id: \.offset) { i, song in
                Button {
                    store.play(page.topSongs.map { PlayRequest(type: $0.type, id: $0.id) }, from: i)
                } label: {
                    HStack(spacing: 12) {
                        CoverImage(artwork: song.artwork, pixels: 150, corner: 4)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(song.name).font(.system(size: 16)).lineLimit(1)
                                if song.explicit { ExplicitBadge(size: 10) }
                            }
                            if let sub = song.subtitle {
                                Text(sub).font(.footnote).foregroundStyle(secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 36)
                    }
                    .frame(height: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .trailing) { SongMoreButton(type: song.type, id: song.id, name: song.name, tint: secondary) }
                .overlay(alignment: .bottom) {
                    if i < shown.count - 1 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 60) }
                }
                .padding(.horizontal, 20)
                .queueSwipeRow(type: song.type, id: song.id)
                .songMenu(type: song.type, id: song.id, name: song.name, artist: song.subtitle, artwork: song.artwork)
            }
        }
        .padding(.top, 10)
    }

    /// Biografía (plegada a cuatro líneas en la página; tocarla abre la hoja) y, debajo, origen,
    /// nacimiento y géneros en columna.
    @ViewBuilder
    private func aboutBody(_ page: ArtistPage, secondary: Color, folded: Bool) -> some View {
        if let bio = page.bio {
            let text = Text(Self.bioText(bio)).font(.body).multilineTextAlignment(.leading)
            if folded {
                Button { showBio = true } label: { text.lineLimit(4) }.buttonStyle(.plain)
            } else {
                text.padding(.top, 14)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            if let origin = page.origin { fact("Origin", origin, secondary) }
            if let born = page.bornOrFormed { fact("Born or Formed", born, secondary) }
            if !page.genres.isEmpty { fact("Genre", page.genres.joined(separator: ", "), secondary) }
        }
        .padding(.top, 14)
    }

    private func fact(_ label: LocalizedStringKey, _ value: String, _ secondary: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).textCase(.uppercase).font(.caption.weight(.semibold)).foregroundStyle(secondary)
            Text(value).font(.subheadline)
        }
    }

    /// Biografía de Apple: solo trae `<I>…</I>` (cursiva) y `<br>`; cualquier otra etiqueta se quita.
    private static func bioText(_ raw: String) -> AttributedString {
        var out = AttributedString()
        var italic = false
        var rest = Substring(raw)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            var chunk = AttributedString(String(rest[..<open]))
            if italic { chunk.font = .body.italic() }
            out += chunk
            let tag = rest[rest.index(after: open)..<close].lowercased()
            if tag == "i" { italic = true } else if tag == "/i" { italic = false } else if tag.hasPrefix("br") { out += AttributedString("\n") }
            rest = rest[rest.index(after: close)...]
        }
        var tail = AttributedString(String(rest))
        if italic { tail.font = .body.italic() }
        out += tail
        return out
    }

    // MARK: Artista sin catálogo

    private func albumsOnly(_ albums: [LibraryAlbum]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(albums, id: \.id) { a in
                    CoverTile(title: a.name, subtitle: a.releaseDate.map { String($0.prefix(4)) }, artwork: a.artwork,
                              route: .collection(CollectionRoute(kind: "library-albums", id: a.id, title: a.name, subtitle: a.artistName, artwork: a.artwork)))
                }
            }
            .padding(.horizontal, 20)
        }
        .navigationTitle(name)
        .toolbarTitleDisplayMode(.large)
    }

    /// `2026-12-01` → "1 de diciembre de 2026" (como Android sobre el último lanzamiento).
    private static func longDate(_ iso: String) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso) else { return nil }
        return d.formatted(date: .long, time: .omitted)
    }

    // MARK: Carga y acciones

    /// Reproduce las canciones top (como "Reproducir" en Apple Music), con o sin aleatorio.
    private func play(_ page: ArtistPage, shuffle: Bool) {
        store.setShuffle(shuffle)
        let songs = page.topSongs.map { PlayRequest(type: $0.type, id: $0.id) }
        if !songs.isEmpty {
            store.play(songs, from: shuffle ? Int.random(in: 0..<songs.count) : 0)
        } else if let first = page.shelves.first?.items.first {
            store.play(type: first.type, id: first.id)
        }
    }

    private func load() async {
        if page == nil, let hit = Self.cache[id] { page = hit }
        guard let api = store.api else { return }
        // `.task` vuelve a correr al reaparecer la página: sin repetir la consulta si es reciente.
        if page != nil, let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
        var catalogId: String? = catalog ? id : nil
        if !catalog {
            let info = try? await api.artistInfo(id: id, catalog: false)
            catalogId = info?.relationships?.catalog?.data.first?.id
        }
        if let catalogId {
            do {
                let fresh = try await api.artistPage(catalogId: catalogId)
                guard !Task.isCancelled else { return }
                page = fresh
                Self.cache[id] = fresh
                failure = nil
                loadedAt = Date()
                return
            } catch {
                if Task.isCancelled { return }
                if page == nil && catalog { failure = LoadFailure(error) }
            }
        }
        if page == nil && !catalog {
            do {
                libraryAlbums = try await api.artistAlbums(id: id, offset: 0, limit: 100).items.compactMap { $0 as? LibraryAlbum }
                failure = nil
            } catch {
                if !Task.isCancelled { failure = LoadFailure(error) }
            }
        }
    }
}
