import Shared
import SwiftUI

/// Miniplayer en el accesorio inferior del `TabView`: con la barra minimizada (`.inline`) lleva
/// carátula, título, artista y reproducir (como Apple Music; antes sin artista, lo echó en falta un
/// probador); desplegado lleva también "siguiente".
struct MiniPlayer: View {
    @Environment(RemoteStore.self) private var store
    @Environment(PlayerSheet.self) private var sheet
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    /// El de la cápsula, que iOS cambia según lo que haya detrás (ver `PlayerSheet.capsuleScheme`).
    @Environment(\.colorScheme) private var scheme
    @GestureState private var pullingUp = false
    @Environment(\.openRoute) private var openRoute
    @State private var addingToPlaylist = false
    var open: () -> Void

    static let artCorner: CGFloat = 6

    var body: some View {
        let track = store.player?.track
        MiniPlayerFace(inline: placement == .inline, onArt: { sheet.miniArt = $0 })
            // Con la hoja puesta, lo dibuja ella encima de su tarjeta (sale de aquí y aquí vuelve).
            .opacity(sheet.coversMini ? 0 : 1)
            // Y la cápsula de vidrio de iOS también: mientras tanto el único vidrio es el de la tarjeta de la hoja.
            .background(SystemCapsuleHider(hidden: sheet.coversMini) { ok in
                if sheet.capsuleHidden != ok { sheet.capsuleHidden = ok }
            })
            // La cápsula entera: de ese rectángulo sale la tarjeta de la hoja.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sheet.miniFrame = $0 }
            .onChange(of: placement == .inline, initial: true) { _, inline in sheet.miniInline = inline }
            .onChange(of: scheme, initial: true) { _, scheme in
                sheetLog.notice("cápsula: aspecto \(scheme == .dark ? "oscuro" : "claro", privacy: .public)")
                sheet.capsuleScheme = scheme
            }
            .contentShape(Rectangle())
            // Mantenerlo pulsado saca la tarjeta de la canción con su menú, como una fila de canción
            // (Apple Music en iOS 27, grabación del usuario del 2026-12-07). Va en la cápsula de iOS, no
            // en el contenido: así se levanta la cápsula entera (ver `MiniContextMenu`).
            .background(MiniContextMenu(song: menuSong(track), store: store,
                                        addToPlaylist: { addingToPlaylist = true }, openRoute: openRoute))
            .sheet(isPresented: $addingToPlaylist) {
                if let track, let id = track.playParams?.id {
                    PlaylistPicker(items: [PlayRequest(type: Self.songType(id), id: id)], title: track.name)
                }
            }
            // La valoración se lee antes, para que el menú ya diga «Favorito» o «Quitar de favoritos», y la
            // carátula de la tarjeta se baja ya (si no, la tarjeta salía en negro casi medio segundo).
            .task(id: track?.playParams?.id) {
                if let id = track?.playParams?.id, Account.shared.granted {
                    Account.shared.loadRating(store.api, type: Self.songType(id), id: id)
                }
                if let url = track?.artwork?.sized(px: SongPreviewCard.artPixels).flatMap({ URL(string: $0) }),
                   ImageCache.peek(url) == nil {
                    _ = await ImageCache.load(url)
                }
            }
            .onTapGesture {
                // Sin conexión, tocarlo abre el diagnóstico (y además busca el PC en la red), como Android.
                if store.unreachable {
                    store.searchNow()
                    ConnectionDoctor.shared.open = true
                } else if track != nil {
                    open()
                }
            }
            // Deslizarlo hacia arriba abre la hoja siguiendo al dedo (como Android); al soltar decide la
            // posición proyectada: un gesto corto y rápido la abre, uno lento y corto la devuelve.
            .gesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .updating($pullingUp) { _, state, _ in state = true }
                    .onChanged { v in
                        guard track != nil, !store.unreachable else { return }
                        if !sheet.pulling {
                            guard v.translation.height < 0, abs(v.translation.height) > abs(v.translation.width) else { return }
                        }
                        sheet.pull(v.translation.height)
                    }
                    .onEnded { v in
                        sheet.release(open: -v.predictedEndTranslation.height > sheet.pullDistance * 0.15,
                                      velocity: v.velocity.height)
                    }
            )
            // Si el sistema corta el gesto (al poner la hoja, por ejemplo) no llega `onEnded`: se abre del todo.
            .onChange(of: pullingUp) { _, on in
                if !on, sheet.pulling { sheet.release(open: true) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniPlayer")
    }

    /// La canción del menú de mantener pulsado; sin canción, sin conexión, con una emisora o con la hoja
    /// puesta no hay menú.
    private func menuSong(_ track: Track?) -> MiniContextMenu.Song? {
        guard let track, let id = track.playParams?.id, !id.hasPrefix("live:"),
              store.link == .online, !sheet.coversMini else { return nil }
        return MiniContextMenu.Song(type: Self.songType(id), id: id, name: track.name, artist: track.artistName,
                                    album: track.albumName, artwork: track.artwork)
    }

    static func songType(_ id: String) -> String { id.hasPrefix("i.") ? "library-songs" : "songs" }
}

/// Lo que se ve dentro del miniplayer. Lo dibujan el miniplayer y, mientras la hoja vuela, la propia hoja
/// arriba de su tarjeta (`echo`: sin miniatura —en su lugar ya está la carátula de la hoja a escala— y
/// sin responder a toques).
struct MiniPlayerFace: View {
    @Environment(RemoteStore.self) private var store
    /// Dentro de la barra minimizada: sin botón de siguiente.
    let inline: Bool
    var echo = false
    /// La miniatura, en coordenadas de la ventana.
    var onArt: ((CGRect) -> Void)? = nil

    var body: some View {
        let track = store.player?.track
        let playing = store.player?.isPlaying ?? false
        // Emisora que Cider aún no sabe nombrar (sus primeros ~20–35 s): «Radio en directo», con detener.
        let gap = track == nil && store.player?.liveGap == true && store.link == .online
        let enabled = (track != nil || gap) && store.link == .online
        // Sin enlace: mientras hay algo que esperar (conectando o buscando el PC) va la rueda en el cuadro
        // de la carátula, también si quedaba una canción; cuando ya no, el wifi tachado (como Android).
        let offline = store.link != .online
        let waiting = offline && (!store.unreachable || store.searching)
        HStack(spacing: 10) {
            CoverImage(artwork: track?.artwork, pixels: 120, corner: MiniPlayer.artCorner)
                .opacity(offline || gap ? 0 : 1)
                .background {
                    if gap {
                        RoundedRectangle(cornerRadius: MiniPlayer.artCorner, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .overlay {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                    } else if offline {
                        RoundedRectangle(cornerRadius: MiniPlayer.artCorner, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .overlay {
                                if waiting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "wifi.slash")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                    }
                }
                .frame(width: 30, height: 30)
                .opacity(echo ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onArt?($0) }
            VStack(alignment: .leading, spacing: 0) {
                Text(track?.name ?? (gap ? String(localized: "Live Radio") : status))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    // El estado (sin canción) se encoge un poco antes de cortarse; el título de una canción, no.
                    .minimumScaleFactor(track == nil ? 0.85 : 1)
                if let artist = track?.artistName, !artist.isEmpty {
                    Text(artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !inline, track == nil, store.unreachable {
                    Text(store.searching ? LocalizedStringKey("Looking for the computer on the network…") : LocalizedStringKey("Tap to see what's wrong"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            // Radio en directo: detener en vez de pausa y "siguiente" atenuado (no hay a dónde saltar).
            Button { store.togglePlay() } label: {
                Image(systemName: playing ? (store.isLive ? "stop.fill" : "pause.fill") : "play.fill")
                    .font(.system(size: 18))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 34)
            }
            if !inline {
                Button { store.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 18))
                        .frame(width: 34, height: 34)
                }
                .opacity(store.isLive ? 0.3 : 1)
                .disabled(store.isLive)
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        // Sangrías medidas en Apple Music (Pro Max): carátula a 16 pt del borde de la cápsula y el glifo
        // de "siguiente" a 23 pt del otro.
        .padding(.leading, 16)
        .padding(.trailing, inline ? 8 : 18)
        .allowsHitTesting(!echo)
        .accessibilityHidden(echo)
    }

    private var status: String {
        if store.link == .online { return String(localized: "Not Playing") }
        return store.unreachable ? String(localized: "mini.unreachable", defaultValue: "Can't reach Cider") : String(localized: "Connecting…")
    }
}
