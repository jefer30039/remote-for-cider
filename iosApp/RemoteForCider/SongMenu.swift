import Shared
import SwiftUI
import UIKit

/// Álbum, artista y enlace de cada canción: se consultan al tocar la acción y se recuerdan.
@MainActor
enum SongLinksCache {
    private static var cache: [String: SongLinks] = [:]

    static func get(_ api: CiderApi, _ id: String) async -> SongLinks? {
        if let hit = cache[id] { return hit }
        guard let links = try? await api.songLinks(id: id) else { return nil }
        cache[id] = links
        return links
    }
}

extension View {
    /// Menú de canción de Apple Music (mantener pulsado): arriba la tarjeta de la canción (carátula,
    /// título, artista y álbum, si se dan) y debajo las opciones (`SongMenuItems`).
    /// `nowPlaying`: es la canción que suena (miniplayer): sin «Reproducir» ni las acciones de la cola.
    func songMenu(type: String, id: String, name: String, artist: String? = nil, album: String? = nil,
                  artwork: Shared.Artwork? = nil, enabled: Bool = true, nowPlaying: Bool = false) -> some View {
        modifier(SongMenuModifier(type: type, id: id, name: name, artist: artist, album: album, artwork: artwork,
                                  enabled: enabled, nowPlaying: nowPlaying))
    }

    /// Deslizar a la derecha dentro de un `List`: al final (naranja, la primera: es la que se ejecuta al
    /// deslizar del todo) y a continuación (morado), como Apple Music. Fuera de un `List`, `queueSwipeRow`.
    func queueSwipe(type: String, id: String, store: RemoteStore) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            // Con la cola vacía solo «a continuación» (Apple Music).
            if store.hasUpNext {
                Button { store.playLast(type: type, id: id) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
                    .tint(.playLast)
            }
            Button { store.playNext(type: type, id: id) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tint(.playNext)
        }
    }
}

/// Fila pulsable sin `Button`, para las filas de canción de un `ScrollView` (álbum, playlist, artista,
/// búsqueda, estanterías): con un `Button`, mantener pulsado no saca el menú contextual de la fila ni
/// reproduce nada (iOS 27, simulador y iPhone; comprobado variante a variante en el CI 47491273407: sin
/// deslizar, sin «…», sin tarjeta o con el menú puesto en el propio botón tampoco salía; sin botón, sí).
/// Dentro de un `List` no hace falta: ahí el menú es el de la celda.
struct TapRow<Label: View>: View {
    var enabled = true
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        label
            .contentShape(Rectangle())
            .onTapGesture { if enabled { action() } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
    }
}

private struct SongMenuModifier: ViewModifier {
    let type: String
    let id: String
    let name: String
    let artist: String?
    let album: String?
    let artwork: Shared.Artwork?
    let enabled: Bool
    let nowPlaying: Bool
    @State private var addingToPlaylist = false

    /// Iconos del menú del color del texto, como Apple Music (sin esto salen del acento azul de la app).
    /// El menú de mantener pulsado sigue el aspecto del sistema, no el de la página (un álbum fuerza el
    /// oscuro), así que el color sale del aspecto de la pantalla y no de `.primary`.
    private static var iconTint: Color { SongPreviewCard.systemScheme() == .dark ? .white : .black }

    func body(content: Content) -> some View {
        Group {
            if !enabled {
                content
            } else if artwork != nil || artist != nil {
                content.contextMenu {
                    SongMenuItems(type: type, id: id, nowPlaying: nowPlaying, addToPlaylist: { addingToPlaylist = true })
                } preview: {
                    SongPreviewCard(name: name, artist: artist, album: album, artwork: artwork)
                }
                .tint(Self.iconTint)
            } else {
                content.contextMenu {
                    SongMenuItems(type: type, id: id, nowPlaying: nowPlaying, addToPlaylist: { addingToPlaylist = true })
                }
                .tint(Self.iconTint)
            }
        }
        .sheet(isPresented: $addingToPlaylist) {
            PlaylistPicker(items: [PlayRequest(type: type, id: id)], title: name)
        }
    }
}

/// Tarjeta que sale sobre el menú al mantener pulsada una canción, como Apple Music (vídeo y captura del
/// usuario, iPhone 11, 2 px por punto): carátula de 92 pt con esquinas de 14, a 16 pt de los bordes y 17 pt
/// del texto; título en seminegrita de 17, artista de 15 y álbum de 13 en gris; el ancho se ajusta al texto.
///
/// Sigue el aspecto **del sistema**, no el de la página: en modo claro es blanca con el título negro
/// aunque el álbum de debajo sea oscuro (el menú, que es del sistema, hace lo mismo).
struct SongPreviewCard: View {
    let name: String
    let artist: String?
    let album: String?
    let artwork: Shared.Artwork?
    static let artPixels: Int32 = 300

    var body: some View {
        let scheme = Self.systemScheme()
        HStack(spacing: 17) {
            CoverImage(artwork: artwork, pixels: Self.artPixels, corner: 14)
                .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let artist, !artist.isEmpty {
                    Text(artist).font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let album, !album.isEmpty {
                    Text(album).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: 190, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, 16)
        .padding(.vertical, 16)
        .padding(.trailing, 13)
        .background(scheme == .dark ? Color(red: 25 / 255, green: 24 / 255, blue: 27 / 255) : Color.white)
        .environment(\.colorScheme, scheme)
    }

    /// Claro u oscuro según el sistema, aunque la página fuerce el oscuro con `colorScheme`.
    static func systemScheme() -> ColorScheme {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.traitCollection.userInterfaceStyle == .light ? .light : .dark
    }
}

/// "…" visible al final de una fila de canción, con el mismo menú que al mantener pulsado.
struct SongMoreButton: View {
    @Environment(RemoteStore.self) private var store
    let type: String
    let id: String
    let name: String
    var tint: Color = .secondary
    @State private var addingToPlaylist = false

    var body: some View {
        Menu {
            SongMenuItems(type: type, id: id, addToPlaylist: { addingToPlaylist = true })
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        // Iconos del menú del color del texto, no del acento (como Apple Music).
        .tint(.primary)
        // La valoración se pide al tocar, para que el menú ya diga "Favorito" o "Quitar de favoritos".
        .simultaneousGesture(TapGesture().onEnded { Account.shared.loadRating(store.api, type: type, id: id) })
        .accessibilityLabel("More Options")
        .accessibilityIdentifier("songMore")
        .sheet(isPresented: $addingToPlaylist) {
            PlaylistPicker(items: [PlayRequest(type: type, id: id)], title: name)
        }
    }
}

/// Opciones del menú de canción, en el orden de Apple Music (vídeo del usuario, iOS 27): arriba una fila
/// de botones (allí Descargar · Favorita · Compartir; aquí biblioteca y favorita con el permiso de cuenta,
/// o reproducir sin él, y compartir), luego añadir a una playlist, la cola, ir al álbum o al artista y
/// sugerir menos. Lo que Cider no permite (descargar, fijar, emisora, créditos) no está.
struct SongMenuItems: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.openRoute) private var openRoute
    let type: String
    let id: String
    /// La canción que suena (mantener pulsado el miniplayer): Apple Music no ofrece ahí reproducirla ni
    /// las acciones de la cola.
    var nowPlaying = false
    let addToPlaylist: () -> Void
    private let account = Account.shared

    var body: some View {
        let rating = account.granted ? account.rating(type: type, id: id) : nil
        ControlGroup {
            if account.granted {
                if Account.isCatalog(type: type, id: id) {
                    Button("Add to Library", systemImage: "plus.circle.fill") { account.addToLibrary(store.api, type: type, id: id) }
                }
                if rating == .favorite {
                    Button("Remove from Favorites", systemImage: "star.slash.fill") { account.setRating(store.api, type: type, id: id, .unrated) }
                } else {
                    Button("Favorite", systemImage: "star.fill") { account.setRating(store.api, type: type, id: id, .favorite) }
                }
            } else if !nowPlaying {
                Button("Play", systemImage: "play.fill") { store.play(type: type, id: id) }
            }
            Button("Share", systemImage: "square.and.arrow.up.fill") {
                Task { if let url = await links()?.url.flatMap(URL.init(string:)) { share(url) } }
            }
        }
        .onAppear { if account.granted { account.loadRating(store.api, type: type, id: id) } }
        Section {
            Button("Add to a Playlist…", systemImage: "text.badge.plus", action: addToPlaylist)
        }
        if !nowPlaying {
            Section {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { store.playNext(type: type, id: id) }
                if store.hasUpNext {
                    Button("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") { store.playLast(type: type, id: id) }
                }
            }
        }
        Section {
            Button("Go to Album", systemImage: "square.stack") {
                Task { if let r = await links()?.album?.route { openRoute(r) } }
            }
            Button("Go to Artist", systemImage: "music.microphone") {
                Task { if let r = await links()?.artist?.route { openRoute(r) } }
            }
        }
        if account.granted {
            Section {
                if rating == .suggestLess {
                    Button("Undo Suggest Less", systemImage: "hand.thumbsdown.fill") { account.setRating(store.api, type: type, id: id, .unrated) }
                } else {
                    Button("Suggest Less", systemImage: "hand.thumbsdown") { account.setRating(store.api, type: type, id: id, .suggestLess) }
                }
            }
        }
    }

    private func links() async -> SongLinks? {
        guard let api = store.api else { return nil }
        return await SongLinksCache.get(api, id)
    }
}

/// Hoja del sistema para compartir, sobre lo que esté delante.
@MainActor
func share(_ url: URL) {
    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
          var top = scene.keyWindow?.rootViewController else { return }
    while let next = top.presentedViewController { top = next }
    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = top.view
    top.present(sheet, animated: true)
}

/// "Añadir a una playlist": las playlists editables de la biblioteca y "Nueva playlist…".
/// Cider deja 10 escrituras por minuto.
struct PlaylistPicker: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [PlayRequest]
    let title: String
    @State private var playlists: [LibraryPlaylist]?
    @State private var naming = false
    @State private var newName = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Button {
                    newName = ""
                    naming = true
                } label: {
                    Label("New Playlist…", systemImage: "plus")
                        .foregroundStyle(Color.appAccent)
                }
                if let playlists {
                    ForEach(playlists, id: \.id) { p in
                        Button { add(to: p.id) } label: {
                            HStack(spacing: 12) {
                                PlaylistArtwork(artwork: p.artwork)
                                    .frame(width: 48, height: 48)
                                Text(RenamedPlaylists.name(p.id) ?? p.name)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                        }
                    }
                } else {
                    LoadingView()
                }
            }
            .listStyle(.plain)
            .navigationTitle("Add to a Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .overlay(alignment: .bottom) {
                if let message {
                    Text(message)
                        .font(.footnote)
                        .padding(10)
                        .glassEffect(in: .capsule)
                        .padding(.bottom, 20)
                }
            }
        }
        .task { await load() }
        .alert("New Playlist", isPresented: $naming) {
            TextField("Playlist Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { create(newName) }
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        var all: [LibraryPlaylist] = []
        var offset: Int32 = 0
        while let page = try? await api.playlists(offset: offset, limit: 100) {
            let got = page.items.compactMap { $0 as? LibraryPlaylist }
            all += got
            offset += Int32(got.count)
            if got.isEmpty || offset >= page.total { break }
        }
        playlists = all.filter { $0.canEdit }
    }

    private func add(to id: String) {
        guard let api = store.api else { return }
        Task {
            do {
                try await api.addToPlaylist(playlistId: id, items: items)
                dismiss()
            } catch {
                message = String(localized: "Couldn't add it: \(error.localizedDescription)")
            }
        }
    }

    private func create(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let api = store.api, !trimmed.isEmpty else { return }
        Task {
            do {
                if let id = try await api.createPlaylist(name: trimmed, tracks: []) {
                    try await api.addToPlaylist(playlistId: id, items: items)
                    dismiss()
                } else {
                    message = String(localized: "Couldn't create the playlist.")
                }
            } catch {
                message = String(localized: "Couldn't create the playlist.")
            }
        }
    }
}

/// Carátula de playlist; sin carátula, una nota sobre gris (Apple Music).
struct PlaylistArtwork: View {
    let artwork: Shared.Artwork?
    var corner: CGFloat = 5

    var body: some View {
        if artwork?.url != nil {
            CoverImage(artwork: artwork, pixels: 200, corner: corner)
        } else {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(.secondarySystemFill))
                .overlay {
                    Image(systemName: "music.note.list")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
        }
    }
}

/// Nombres nuevos de playlists renombradas desde la app: se enseñan al momento, sin esperar a Cider.
@MainActor
enum RenamedPlaylists {
    private static var names: [String: String] = [:]
    static func name(_ id: String) -> String? { names[id] }
    static func set(_ id: String, _ name: String) { names[id] = name }
}
