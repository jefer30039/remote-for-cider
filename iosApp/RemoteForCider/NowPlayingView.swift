import Shared
import SwiftUI
import UIKit

/// Hoja de reproducción de Apple Music en iOS 26 (iPhone). Se abre y se cierra con su propia
/// transición desde el miniplayer (ver `PlayerSheet`).
///
/// Las piezas van a distancias fijas del borde inferior, medidas en una captura de iPhone (centros
/// desde abajo, en pt): título 355, barra de progreso 289, controles 199, volumen 112 y la fila de
/// abajo 64. La carátula ocupa lo que queda arriba, a 24 pt de los lados y 44 pt sobre el título; así
/// nada se mueve con o sin portada animada, ni al pasar a la letra o la cola.
///
/// Texto, iconos y barras son blanco translúcido **sumado** a lo que hay detrás (`.plusLighter`),
/// como la vibrancia de iOS 26: conservan el tono del fondo. Medido con "Mercury" de Steve Lacy,
/// igual en los tres canales: título +192, artista +148, iconos +120, relleno de las barras +113,
/// tiempos +70, pista +46.
struct NowPlayingView: View {
    @Environment(RemoteStore.self) private var store
    @Environment(PlayerSheet.self) private var sheet
    @Environment(\.scenePhase) private var phase

    enum Mode { case artwork, lyrics, queue }
    /// `-demoLyrics YES` / `-demoQueue YES`: la hoja abre en la letra o la cola (capturas de CI).
    @State private var mode: Mode = UserDefaults.standard.bool(forKey: "demoLyrics") ? .lyrics
        : UserDefaults.standard.bool(forKey: "demoQueue") ? .queue : .artwork
    /// Con la letra y sonando, los controles se repliegan a los 4 s sin tocar nada (Apple Music).
    @State private var controlsHidden = false
    @State private var touches = 0
    /// Mientras cambia de modo con portada animada, el fondo de colores queda debajo del vídeo: si no, a mitad
    /// del fundido se veía la página de detrás (antes lo tapaba el velo negro casi opaco de la hoja).
    @State private var fieldBase = false
    /// "Dolby Atmos", "Lossless" o "Hi-Res Lossless" según lo que Cider dice que suena.
    @State private var quality: String?
    /// Hay un dedo bajando la hoja. Si el sistema cancela el gesto (un aviso, una llamada) no llega
    /// `onEnded`, pero esto vuelve a falso: entonces la hoja se recoloca en vez de quedarse a medias.
    @GestureState private var closeDragging = false
    @State private var closeOwner = DragOwner()

    private static let modeChange = Animation.spring(response: 0.5, dampingFraction: 0.86)
    private static let controlsFade = Animation.easeInOut(duration: 0.35)

    var body: some View {
        let player = store.player
        let track = player?.track
        let playing = player?.isPlaying ?? false
        let lyrics = mode == .lyrics
        // Letra y cola comparten la cabecera pequeña (carátula de 70 pt, título y "…").
        let compact = mode != .artwork
        // Portada animada, en cuanto está su fotograma fijo (antes, la tarjeta de siempre). Con la
        // letra no: el vídeo se funde y queda el fondo de colores con la carátula en la cabecera.
        let hero = compact ? nil : store.covers.current.flatMap { $0.image == nil ? nil : $0 }
        let hideControls = lyrics && controlsHidden
        // El lector respeta el área segura (así da sus márgenes) y el contenido la cubre entera: se
        // coloca en coordenadas de pantalla, las mismas de la miniatura del miniplayer.
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let w = geo.size.width + insets.leading + insets.trailing
            let h = geo.size.height + insets.top + insets.bottom
            if w > h {
                // iPhone en horizontal (solo con la hoja abierta del todo, ver `OrientationGate`).
                landscape(size: CGSize(width: w, height: h), insets: insets, player: player, playing: playing)
                    .offset(x: -insets.leading, y: -insets.top)
            } else {
            let edge = M.edge
            let m = M(height: h)
            let titleY = h - m.title
            // Fila del título: 44 pt de alto (lo que miden los botones).
            let artBottom = titleY - 22 - m.artGap
            let artTop = insets.top + 24
            let side = max(120, min(w - 2 * m.artSide, artBottom - artTop))
            let card = CGRect(x: (w - side) / 2, y: artBottom - side, width: side, height: side)
            // Cabecera de la letra y la cola (guía de iOS 27): carátula de 74 pt al margen de la hoja,
            // alineada con la barra de progreso; 28 pt bajo la barra de estado; la cabecera mide 120 pt.
            let header = CGRect(x: edge, y: insets.top + 28, width: 74, height: 74)
            let art = compact ? header : card
            // Con portada animada, la carátula fija espera invisible en el cuadrado del vídeo que coincide con
            // ella; al pasar a letra/cola vuela de ahí a la cabecera mientras el vídeo se funde (y al volver, al
            // revés), como en Android.
            let videoCover = store.covers.current.flatMap { $0.image == nil ? nil : $0 }
            let videoSquare = CGRect(x: 0, y: CGFloat(videoCover?.squareTop ?? 1.0 / 6) * w, width: w, height: w)
            // La tarjeta crece desde el miniplayer (`SheetLayout`): empieza siendo su vidrio, el fondo del
            // reproductor la llena y el contenido va dentro a escala; cada pieza se funde en su tramo del
            // recorrido (con `shape`, el tamaño). Al abrir, el fondo llega tarde (antes se ve el vidrio del
            // miniplayer) y los controles entran a media altura; al cerrar desde abierta, los controles se
            // van enseguida y el fondo aguanta casi hasta el final (medido en Apple Music).
            let size = CGSize(width: w, height: h)
            let folding = sheet.collapsing
            let controlsIn: (Double, Double) = folding ? (0.85, 1) : (0.45, 0.85)
            // Al cerrar, el fondo se va pronto: con smoothstep(tamaño / 0,6) (Android) el vidrio seguía rojizo
            // casi hasta el miniplayer y el usuario lo veía «más teñido» que en Apple. Al abrir, Apple deja ver el
            // vidrio esmerilado casi hasta el final (a p = 0,95 aún se ve la página desenfocada detrás, vídeo del
            // usuario del 2026-12-06): el fondo entra despacio de 0,45 a 1.
            //
            // Al cerrar va con la posición (borde de arriba), no con el tamaño: el tamaño llega tarde a propósito y
            // la tarjeta aterrizaba aún con el color del reproductor, que pasaba al vidrio ya en el miniplayer
            // (marrón → gris → azul durante el rebote; grabación del usuario del 2026-12-07 con CAPRISONGS detrás).
            let backdropIn: (Double, Double) = folding ? (0.1, 0.5) : (0.45, 1)
            let backdropProgress = folding ? sheet.progress : sheet.shape
            let echoOut: (Double, Double) = folding ? (0.85, 1) : (0.35, 0.7)
            let systemScheme = SongPreviewCard.systemScheme()
            // La tarjeta y el eco del miniplayer, con el aspecto que tiene ahora la cápsula de iOS (puede ser
            // oscuro con el sistema en claro si la página de detrás es oscura).
            let capsuleScheme = sheet.capsuleScheme ?? systemScheme
            // Donde arrastrar mueve la letra y no cierra la hoja: bajo la cabecera, hasta donde llega la letra.
            let lyricsBottom: CGFloat = hideControls ? h - 40 : h - m.progress - 34
            let lyricsArea: CGRect? = lyrics ? CGRect(x: 0, y: insets.top + 120, width: w, height: max(lyricsBottom - insets.top - 120, 0)) : nil
            ZStack(alignment: .topLeading) {
                // La página de debajo se oscurece poco mientras la tarjeta crece (Apple: negro al ~0,22 · p).
                // Al bajarla con el dedo se aclara: se ve la página a la que se vuelve.
                Color.black.opacity(0.22 * min(max(sheet.shape, 0), 1) * (1 - 0.6 * min(max(sheet.drag / h, 0), 1)))
                    .allowsHitTesting(false)

                // La tarjeta empieza siendo el vidrio del miniplayer, con el aspecto de su cápsula (la hoja
                // es siempre oscura, el miniplayer no).
                Color.clear
                    .modifier(SheetCardGlass(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag, mini: sheet.miniFrame, size: size,
                                             holed: !sheet.capsuleHidden))
                    .environment(\.colorScheme, capsuleScheme)

                // El fondo del reproductor llena la tarjeta (no va a escala con el contenido).
                if hero == nil || fieldBase {
                    ColorField(artwork: track?.artwork)
                        .modifier(SheetPiece(progress: backdropProgress, from: backdropIn.0, to: backdropIn.1))
                        .modifier(SheetBackdrop(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag,
                                                mini: sheet.miniFrame, size: size))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if let hero {
                    // Con portada animada, el vídeo es el fondo de la hoja: opaco desde el principio y en un
                    // rectángulo redondeado propio dentro de la tarjeta. Sale de la miniatura del miniplayer
                    // como el cuadrado del vídeo que coincide con la carátula (`HeroFly`), con la carátula
                    // fija encima que se funde con el vídeo en el primer 30 %. Deja de verse nítido donde
                    // empieza la fila del título (en pantallas cortas el título cae dentro del vídeo 3:4).
                    let squareTop = CGFloat(hero.squareTop ?? 1.0 / 6) * w
                    ZStack(alignment: .topLeading) {
                        HeroArtwork(hero: hero, size: size, fadeEnd: titleY - 14)
                        ZStack {
                            CoverImage(artwork: track?.artwork, pixels: 120, corner: 0)
                            CoverImage(artwork: track?.artwork, pixels: 1200, corner: 0, placeholder: false)
                        }
                        .frame(width: w, height: w)
                        .offset(y: squareTop)
                        .modifier(SheetPiece(progress: sheet.shape, from: 0, to: 0.3, out: true))
                    }
                    .modifier(HeroFly(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag,
                                      from: sheet.miniArt, mini: sheet.miniFrame, size: size, squareTop: squareTop))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // El contenido va a tamaño real (como Apple Music): colocado al ancho de la tarjeta (`cw`) y pegado a
                // su borde de arriba, recortado por ella (`SheetContent`). La letra y la cola van siempre al ancho de
                // la pantalla (recolocarlas en cada fotograma movería sus saltos de línea).
                GeometryReader { cg in
                let cw = cg.size.width
                ZStack(alignment: .topLeading) {

                if lyrics {
                    // La letra sube por debajo de la cabecera y se desvanece al llegar a ella; la parte de
                    // arriba de la línea activa queda 34 pt bajo la cabecera.
                    let bottom = hideControls ? h - 40 : h - m.progress - 34
                    LyricsPanel(player: player, anchorTop: insets.top + 154)
                        .frame(width: w, height: max(bottom, 1))
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: (insets.top + 72) / max(bottom, 1)),
                                                   .init(color: .black, location: (insets.top + 134) / max(bottom, 1)),
                                                   .init(color: .black, location: 0.9),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .modifier(SheetPiece(progress: sheet.shape, from: controlsIn.0, to: controlsIn.1))
                        .transition(.opacity)
                }

                if mode == .queue {
                    // La cola pasa por debajo de la cabecera y se desvanece al llegar a ella.
                    let bottom = h - m.progress - 34
                    QueuePanel(player: player, top: insets.top + 120)
                        .frame(width: w, height: max(bottom, 1))
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: (insets.top + 96) / max(bottom, 1)),
                                                   .init(color: .black, location: (insets.top + 122) / max(bottom, 1)),
                                                   .init(color: .black, location: 0.94),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .modifier(SheetPiece(progress: sheet.shape, from: controlsIn.0, to: controlsIn.1))
                        .transition(.opacity)
                }

                if compact {
                    // Título, artista y "…" junto a la carátula pequeña; la franja entera es de la
                    // cabecera (deslizar ahí cierra la hoja, no mueve la letra ni la cola).
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle())
                            .frame(width: cw, height: insets.top + 120)
                        HStack(spacing: 0) {
                            Color.clear
                                .frame(width: 74, height: 74)
                                .contentShape(Rectangle())
                                .onTapGesture { setMode(.artwork) }
                                .accessibilityLabel("Show Artwork")
                            VStack(alignment: .leading, spacing: 0) {
                                Text(track?.name ?? " ")
                                    .font(.system(size: 17, weight: .semibold))
                                    .lineLimit(1)
                                    .vibrant(Vibrancy.title)
                                Text(track?.artistName ?? " ")
                                    .font(.system(size: 15))
                                    .lineLimit(1)
                                    .vibrant(Vibrancy.artist)
                            }
                            .padding(.horizontal, 14)
                            Spacer(minLength: 0)
                            FavoriteStar(player: player)
                            MoreMenu(player: player)
                        }
                        .padding(.leading, edge)
                        .padding(.trailing, edge - 12)
                        .frame(width: cw, height: 74)
                        .offset(y: insets.top + 28)
                    }
                    // Con la cola el cierre no va en la hoja entera (la lista se desplaza): va aquí y en
                    // los controles de abajo. En los demás modos lo lleva la hoja.
                    .simultaneousGesture(closeDrag(height: h), including: mode == .queue ? .all : .subviews)
                    .modifier(SheetPiece(progress: sheet.shape, from: controlsIn.0, to: controlsIn.1))
                    .transition(.opacity)
                }

                ZStack(alignment: .topLeading) {
                    if mode == .queue {
                        // Con la cola, los huecos entre los controles también cierran (debajo de la lista).
                        Color.clear.contentShape(Rectangle())
                            .frame(width: cw, height: m.progress + 34)
                            .position(x: cw / 2, y: h - (m.progress + 34) / 2)
                    }
                    // Asa: 60 × 5 pt, 8 pt bajo la zona segura (medida en Apple Music).
                    Capsule()
                        .fill(.white.opacity(0.25))
                        .frame(width: 60, height: 5)
                        .blendMode(.plusLighter)
                        .position(x: cw / 2, y: insets.top + 8)

                    // El "…" acaba en el margen: la fila va 12 pt más allá (el glifo de 20 pt va centrado en 44).
                    TitleRow(player: player)
                        .frame(width: cw - 2 * edge + 12, height: 44)
                        .position(x: edge + (cw - 2 * edge + 12) / 2, y: titleY)
                        .opacity(compact ? 0 : 1)
                        .allowsHitTesting(!compact)

                    Group {

                    // La barra va centrada en los 44 pt de arriba y los tiempos debajo: la caja mide 50 pt
                    // y el centro de la barra queda 3 pt por encima del de la caja.
                    LiveScrubBar(badge: quality)
                    .frame(width: cw - 2 * edge, height: 50)
                    .position(x: cw / 2, y: h - m.progress + 3)

                    transport(playing: playing, width: cw, skip: m.skipOffset, scale: m.transportScale)
                        .position(x: cw / 2, y: h - m.controls)

                    LiveVolumeRow()
                        .frame(width: cw - 2 * edge, height: 44)
                        .position(x: cw / 2, y: h - m.volume)

                    bottomRow(width: cw, spacing: m.bottomSpacing)
                        .position(x: cw / 2, y: h - m.bottom)
                    }
                    .opacity(hideControls ? 0 : 1)
                    .offset(y: hideControls ? 30 : 0)
                    .allowsHitTesting(!hideControls)
                }
                .frame(width: cw, height: h)
                .simultaneousGesture(closeDrag(height: h), including: mode == .queue ? .all : .subviews)
                .modifier(SheetPiece(progress: sheet.shape, from: controlsIn.0, to: controlsIn.1))

                }
                .frame(width: cw, height: h, alignment: .topLeading)
                }
                .modifier(SheetContent(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag,
                                       mini: sheet.miniFrame, size: size, hero: hero != nil))

                // La carátula sale de la miniatura del miniplayer (mismo sitio, tamaño y esquinas) y crece con la
                // tarjeta hasta su sitio en ella (`ArtFly`), como en Apple Music. En pausa se encoge a 0,78 con un
                // muelle (iOS). Debajo, la de 120 px del miniplayer mientras carga la grande.
                ZStack {
                    CoverImage(artwork: track?.artwork, pixels: 120, corner: 0)
                    CoverImage(artwork: track?.artwork, pixels: 1200, corner: 0, placeholder: false)
                }
                .modifier(ArtFly(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag,
                                 pause: hero != nil || playing || compact ? 1 : 0.78,
                                 to: hero != nil ? videoSquare : art,
                                 corner: hero != nil ? 0 : compact ? 6 : 10,
                                 from: sheet.miniArt, mini: sheet.miniFrame, size: size,
                                 hero: hero != nil, centered: !compact))
                .opacity(hero == nil ? 1 : 0)
                .animation(.spring(response: 0.5, dampingFraction: 0.72), value: playing)
                .allowsHitTesting(false)

                // El texto y el botón del miniplayer siguen arriba de la tarjeta al principio (y vuelven
                // enseguida al cerrar), con los colores del miniplayer de verdad.
                MiniPlayerFace(inline: sheet.miniInline, echo: true)
                    .foregroundStyle(Color.primary)
                    .environment(\.colorScheme, capsuleScheme)
                    .modifier(SheetMiniEcho(progress: sheet.progress, shape: sheet.shape, drag: sheet.drag, mini: sheet.miniFrame, size: size,
                                            from: echoOut.0, to: echoOut.1))
            }
            // Solo al cambiar la portada animada (otra canción). Atado a la portada y no a `hero`, que
            // también depende del modo: si no, al pasar a letra o cola esta curva sustituía al muelle
            // del cambio de modo en toda la hoja (y solo en las canciones con portada animada).
            .animation(.easeInOut(duration: 0.4), value: store.covers.current?.video)
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            // Cualquier toque devuelve los controles (sin quitárselo a quien lo reciba).
            .simultaneousGesture(TapGesture().onEnded { touches += 1 })
            // Deslizar hacia abajo cierra, empiece donde empiece: el gesto es simultáneo con los de los
            // botones y las barras (antes, si el dedo empezaba sobre uno de ellos, no cerraba) y solo se
            // queda los arrastres que empiezan hacia abajo. Con la letra, no sobre ella (ahí se recorre).
            // Con la cola aquí se apaga (la lista se desplaza y sus filas se arrastran) y lo llevan la
            // cabecera y los controles.
            .simultaneousGesture(closeDrag(height: h, blocked: lyricsArea), including: mode == .queue ? .subviews : .all)
            .offset(x: -insets.leading, y: -insets.top)
            }
        }
        // Al acabar de cerrar, un fotograma sin dibujarse antes de quitarla (relevo con la cápsula de iOS).
        .opacity(sheet.handedOff ? 0 : 1)
        // Modo AirPlay: el aviso de una sola vez y la tarjeta que lo explica, encima de todo y sin escalar.
        .overlay { AirPlayPromptLayer() }
        .onAppear { sheet.appeared() }
        // Abierta del todo, el iPhone ya puede girar a horizontal; al cerrar lo quita `PlayerSheet.close`.
        .onChange(of: sheet.settled, initial: true) { _, settled in
            if settled, !sheet.closing { OrientationGate.landscapeAllowed = true }
        }
        .onDisappear { OrientationGate.landscapeAllowed = false }
        .onChange(of: closeDragging) { _, on in
            if !on, sheet.drag != 0 { sheet.settle() }
        }
        // Se vuelve a leer cada 5 s: también cambia al activar o quitar Atmos, no solo con la canción.
        // Solo con la app a la vista: el silencio mantiene vivo el proceso con el iPhone bloqueado y
        // esto seguiría preguntando al PC cada 5 s durante horas.
        .task(id: "\(store.player?.track?.playParams?.id ?? "")-\(phase == .active)") {
            // La insignia de la canción anterior no vale para esta.
            if quality != nil { quality = nil }
            guard phase == .active else { return }
            while !Task.isCancelled {
                if let api = store.api, let q = try? await api.audioQuality(), !Task.isCancelled { quality = q.badge }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task(id: "\(mode)-\(store.player?.isPlaying == true)-\(touches)") {
            if controlsHidden { withAnimation(Self.controlsFade) { controlsHidden = false } }
            guard mode == .lyrics, store.player?.isPlaying == true else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation(Self.controlsFade) { controlsHidden = true } }
        }
        // Con la letra a la vista y sonando la pantalla no se apaga (en pausa sí puede).
        .onChange(of: mode == .lyrics && playing, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .foregroundStyle(.white)
        .presentationBackground(.clear)
        // La hoja siempre es oscura: barra de estado y menús en blanco.
        .preferredColorScheme(.dark)
    }

    /// La hoja entera baja con el dedo y, al soltar, decide por la velocidad proyectada (como iOS) si
    /// se recoge en el miniplayer o vuelve arriba.
    private func closeDrag(height h: CGFloat, blocked: CGRect? = nil) -> some Gesture {
        // Es de la hoja si empieza hacia abajo, más vertical que horizontal, y fuera de `blocked`.
        func claims(_ v: DragGesture.Value) -> Bool {
            closeOwner.claims(v) {
                v.translation.height > 0 && abs(v.translation.height) > abs(v.translation.width)
                    && blocked?.contains(v.startLocation) != true
            }
        }
        return DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($closeDragging) { _, state, _ in state = true }
            .onChanged { v in
                guard sheet.presented, sheet.progress == 1 || sheet.drag != 0, claims(v) else { return }
                sheet.follow(v.translation.height)
            }
            .onEnded { v in
                let mine = claims(v)
                closeOwner.release()
                guard mine else { return }
                let projected = max(v.predictedEndTranslation.height, v.translation.height)
                if projected > h * 0.3 {
                    sheet.close(velocity: v.velocity.height)
                } else {
                    sheet.settle(velocity: v.velocity.height)
                }
            }
    }

    /// Cambia entre carátula, letra y cola. Con portada animada, antes pone el fondo de colores debajo del vídeo
    /// (sin animar, un fotograma antes) y lo quita cuando ha acabado el cambio.
    private func setMode(_ new: Mode) {
        let crossesVideo = store.covers.current?.image != nil && (mode == .artwork) != (new == .artwork)
        guard crossesVideo else {
            withAnimation(Self.modeChange) { mode = new }
            return
        }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { fieldBase = true }
        DispatchQueue.main.async {
            withAnimation(Self.modeChange) { mode = new }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                withTransaction(t) { fieldBase = false }
            }
        }
    }

    /// Acción de un botón de la hoja: no cuenta si la hoja acaba de bajar con el dedo.
    private func act(_ action: () -> Void) {
        if !sheet.justDragged { action() }
    }

    /// Anterior · reproducir/pausa · siguiente, centros separados 104 pt.
    private func transport(playing: Bool, width: CGFloat, skip: CGFloat, scale: CGFloat) -> some View {
        // Radio en directo: solo detener (un cuadrado de la altura de la pausa) o reproducir, sin
        // anterior ni siguiente. Detener manda la misma orden que la pausa.
        let live = store.isLive
        return ZStack {
            if !live {
                Button { act { store.previous() } } label: {
                    Image(systemName: "backward.fill").font(.system(size: 30 * scale))
                        .frame(width: 80, height: 80).contentShape(Circle())
                }
                .offset(x: -skip)
                .accessibilityLabel("Previous")
            }
            Button { act { store.togglePlay() } } label: {
                Image(systemName: playing ? (live ? "stop.fill" : "pause.fill") : "play.fill")
                    // 39 pt de alto, como el ancho de anterior/siguiente (medido en Apple Music).
                    .font(.system(size: 49 * scale))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 80, height: 80).contentShape(Circle())
            }
            .accessibilityLabel(playing ? (live ? Text("Stop") : Text("Pause")) : Text("Play"))
            .accessibilityIdentifier("playPause")
            if !live {
                Button { act { store.next() } } label: {
                    Image(systemName: "forward.fill").font(.system(size: 30 * scale))
                        .frame(width: 80, height: 80).contentShape(Circle())
                }
                .offset(x: skip)
                .accessibilityLabel("Next")
            }
        }
        .buttonStyle(.plain)
        .frame(width: width, height: 80)
    }

    /// Letra · equipo · cola.
    private func bottomRow(width: CGFloat, spacing: CGFloat) -> some View {
        ZStack {
            SheetIcon("quote.bubble", label: "Lyrics", active: mode == .lyrics) {
                act { setMode(mode == .lyrics ? .artwork : .lyrics) }
            }
            .offset(x: -spacing)
            .accessibilityIdentifier("lyricsButton")
            if AirPlayMode.shared.enabled {
                // Modo AirPlay: computadora | AirPlay en una cápsula (como la de SharePlay de Apple Music).
                ComputerAirPlayCapsule(act: { act($0) })
            } else {
                ComputerButton(label: AnyView(
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 20))
                        .vibrant(Vibrancy.icon)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                ))
            }
            SheetIcon("list.bullet", label: "Up Next", active: mode == .queue) {
                act { setMode(mode == .queue ? .artwork : .queue) }
            }
            .overlay(alignment: .topTrailing) { queueBadge }
            .offset(x: spacing)
            .accessibilityIdentifier("queueButton")
        }
        .frame(width: width, height: 44)
    }

    /// Insignia de repetir/aleatorio sobre el icono de la cola (Apple Music).
    @ViewBuilder private var queueBadge: some View {
        let p = store.player
        let symbol: String? = p?.repeatMode == .one ? "repeat.1" : p.map { $0.repeatMode != Shared.RepeatMode.none } == true ? "repeat" : p?.shuffle == true ? "shuffle" : nil
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 7, weight: .bold))
                .frame(width: 13, height: 13)
                .background(Circle().fill(.white.opacity(0.85)))
                .foregroundStyle(.black.opacity(0.7))
                .offset(x: -6, y: 8)
                .allowsHitTesting(false)
        }
    }

    /// La hoja en horizontal (iPhone), copiada de dos capturas de Apple Music en un iPhone 11 (896 × 414 pt,
    /// `~/cider-remote-encargos/hoja-horizontal-ios/`): la carátula a la izquierda y, a la derecha, una columna con
    /// título, progreso, controles, volumen y la fila de abajo, todo al tamaño de la vertical.
    ///
    /// Medidas: carátula de alto − 82 pt centrada en (ancho / 4, alto / 2) con esquinas de 10; columna desde
    /// ancho / 2 − 19,5 hasta el área segura de la derecha; centros desde el centro de la pantalla: título −106,5,
    /// barra −49,75, controles +10,75 (anterior/siguiente a 106,5), volumen +71 y fila de abajo +146,75; asa a
    /// 16,75 pt del borde de arriba, centrada en la pantalla. Con portada animada el vídeo cuadrado ocupa el alto
    /// entero pegado a la izquierda y se funde hacia la derecha en su reflejo (`HeroLandscape`).
    ///
    /// Letra y cola (sin referencia de Apple): van en la columna, en lugar del título y los controles, con la fila
    /// de abajo para volver.
    @ViewBuilder
    private func landscape(size: CGSize, insets: EdgeInsets, player: PlayerState?, playing: Bool) -> some View {
        let w = size.width, h = size.height
        let track = player?.track
        let hero = store.covers.current.flatMap { $0.image == nil ? nil : $0 }
        let cy = h / 2
        // En pantallas anchas (iPad) la carátula no pasa de la mitad izquierda.
        let side = max(160, min(h - 82, w / 2 - 60))
        let left = w / 2 - 19.5
        let right = w - max(insets.trailing, 20)
        let cw = max(right - left, 200)
        let compact = mode != .artwork
        let panelBottom = cy + 146.75 - 34
        let panelArea = CGRect(x: left, y: 0, width: cw, height: panelBottom)
        ZStack(alignment: .topLeading) {
            if let hero {
                HeroLandscape(hero: hero, size: size, column: compact ? left : nil)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            } else {
                ColorField(artwork: track?.artwork)
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                ZStack {
                    CoverImage(artwork: track?.artwork, pixels: 120, corner: 10)
                    CoverImage(artwork: track?.artwork, pixels: 1200, corner: 10, placeholder: false)
                }
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
                .scaleEffect(playing ? 1 : 0.78)
                .animation(.spring(response: 0.5, dampingFraction: 0.72), value: playing)
                .position(x: w / 4, y: cy)
                .allowsHitTesting(false)
            }

            // Asa: 60 × 5 pt, centrada en la pantalla.
            Capsule()
                .fill(.white.opacity(0.25))
                .frame(width: 60, height: 5)
                .blendMode(.plusLighter)
                .position(x: w / 2, y: 16.75)

            if mode == .lyrics {
                // La línea activa y las cápsulas de la cola, por debajo del asa.
                LyricsPanel(player: player, anchorTop: 52)
                    .frame(width: cw, height: panelBottom)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black, location: 24 / panelBottom),
                                               .init(color: .black, location: 0.88),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .offset(x: left)
                    .transition(.opacity)
            } else if mode == .queue {
                QueuePanel(player: player, top: 48)
                    .frame(width: cw, height: panelBottom)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black, location: 30 / panelBottom),
                                               .init(color: .black, location: 0.92),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .offset(x: left)
                    .transition(.opacity)
            }

            Group {
                // El "…" acaba en el borde de la columna (la fila va 6 pt más allá).
                TitleRow(player: player)
                    .frame(width: cw + 6, height: 44)
                    .position(x: left + (cw + 6) / 2, y: cy - 106.5)

                LiveScrubBar(badge: quality)
                    .frame(width: cw, height: 50)
                    .position(x: left + cw / 2, y: cy - 49.75 + 3)

                transport(playing: playing, width: cw, skip: 106.5, scale: 1)
                    .position(x: left + cw / 2, y: cy + 10.75)

                LiveVolumeRow()
                    .frame(width: cw, height: 44)
                    .position(x: left + cw / 2, y: cy + 71)
            }
            .opacity(compact ? 0 : 1)
            .allowsHitTesting(!compact)

            bottomRow(width: cw, spacing: cw / 2 - 19)
                .position(x: left + cw / 2, y: cy + 146.75)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .animation(Self.modeChange, value: mode)
        .animation(.easeInOut(duration: 0.4), value: store.covers.current?.video)
        // La hoja baja entera con el dedo; al soltar, `PlayerSheet.close` vuelve antes a vertical.
        .offset(y: max(sheet.drag, 0))
        .contentShape(Rectangle())
        .simultaneousGesture(closeDrag(height: h, blocked: compact ? panelArea : nil),
                             including: mode == .queue ? .subviews : .all)
    }

    /// Medidas (pt). Centros desde el borde inferior de la pantalla.
    ///
    /// Apple no coloca las piezas igual en todos los iPhone: en los altos, el título, el progreso y los
    /// controles suben (el título queda siempre hacia el 95 % del alto de la portada animada 3:4). Dos
    /// puntos medidos y se interpola con el alto: un iPhone de 852 pt (captura real con "Mercury", de
    /// donde salieron las medidas de Android) y un Pro Max de 956 pt (captura real de iOS 26 con
    /// "Get Lucky": título a 390, progreso 324,6, controles 214,6, volumen 112, fila inferior 66,7,
    /// anterior/siguiente a 107, letra/cola a 114, carátula de 97 a 492 con márgenes de 23).
    struct M {
        static let edge: CGFloat = 33
        static let timesBelow: CGFloat = 21
        /// Radio de las esquinas de la pantalla del iPhone (aprox.): la hoja las lleva al moverse.
        static let screenCorner: CGFloat = 50

        /// 0 en un iPhone de 852 pt de alto (o menos), 1 en uno de 956 pt (o más).
        let t: CGFloat
        /// Pantallas más cortas que la de 852 pt: 0 ahí, 1 en un iPhone SE (667 pt, sin barra de inicio).
        /// En el SE las piezas van donde las pone Apple Music, medido en capturas reales de 750 × 1334
        /// (`~/cider-remote-encargos/referencias-apple-music-ios26/reproduccion-iphone-se/`: iOS 17
        /// `reddit-17w1ut3…` y la cola de iOS 26 `reddit-1o8g4ii…`, que coinciden en progreso, controles,
        /// volumen y fila de abajo): centros a 260 / 227,5 / 157 / 91,5 / 45 pt del borde inferior,
        /// anterior y siguiente a 99 pt del centro, fila de abajo a 114 pt y la carátula hasta 36 pt
        /// sobre la fila del título. Entre 667 y 852 pt se interpola (sin referencia de los mini).
        /// El margen lateral sigue en 33 pt (Apple usa 45 en el SE): cambiarlo toca también letra y cola.
        let u: CGFloat

        init(height: CGFloat) {
            t = min(max((height - 852) / 104, 0), 1)
            u = min(max((852 - height) / 185, 0), 1)
        }

        var artSide: CGFloat { 24 - t + 9 * u }
        var artGap: CGFloat { 44 + 8 * t - 8 * u }
        var title: CGFloat { 355 + 35 * t - 95 * u }
        var progress: CGFloat { 289 + 35 * t - 61.5 * u }
        var controls: CGFloat { 199 + 15 * t - 42 * u }
        var skipOffset: CGFloat { 104 + 3 * t - 5 * u }
        /// En el SE los controles de Apple miden el 80 % (pausa de 31,5 pt de alto frente a 39,5).
        var transportScale: CGFloat { 1 - 0.2 * u }
        var volume: CGFloat { 112 - 20.5 * u }
        var bottom: CGFloat { 64 + 2 * t - 19 * u }
        var bottomSpacing: CGFloat { 111 + 3 * t + 3 * u }
    }
}

// MARK: - Vibrancia

extension View {
    /// Blanco con opacidad `alpha` sumado a lo que hay detrás (vibrancia de la hoja de iOS 26).
    func vibrant(_ alpha: Double) -> some View {
        foregroundStyle(.white.opacity(alpha)).blendMode(.plusLighter)
    }
}

private enum Vibrancy {
    static let title = 0.75
    static let artist = 0.58
    static let icon = 0.47
    static let fill = 0.32
    static let track = 0.18
    static let time = 0.275
}

// MARK: - Título

private struct TitleRow: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.openRoute) private var openRoute
    let player: PlayerState?

    var body: some View {
        let track = player?.track
        // Estrella y "…": dos cajas de 44 pt con 4 de hueco (centros a 48 pt, como Apple Music).
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(track?.name ?? " ")
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(1)
                        .vibrant(Vibrancy.title)
                        .onTapGesture { go(album: true) }
                    if track?.isExplicit == true {
                        // El cuadro suma +46 y la letra queda recortada (se ve el fondo), como iOS.
                        Image(systemName: "e.square.fill")
                            .font(.system(size: 13))
                            .vibrant(Vibrancy.track)
                            .accessibilityLabel("Explicit")
                    }
                }
                .frame(height: 24)
                Text(track?.artistName ?? " ")
                    .font(.system(size: 20))
                    .lineLimit(1)
                    .vibrant(Vibrancy.artist)
                    .frame(height: 24)
                    .onTapGesture { go(album: false) }
            }
            Spacer(minLength: 0)
            FavoriteStar(player: player)
            MoreMenu(player: player)
        }
    }

    /// Tocar el título abre el álbum y tocar el artista, su página (Apple Music).
    private func go(album: Bool) {
        guard let api = store.api, let id = player?.track?.playParams?.id else { return }
        Task {
            let links = await SongLinksCache.get(api, id)
            if let route = (album ? links?.album : links?.artist)?.route { openRoute(route) }
        }
    }
}

/// La estrella de favorita junto al "…", como Apple Music: en iOS 27 las dos van sin círculo (en iOS 26
/// llevaban uno de 32 pt), del blanco del título.
private struct FavoriteStar: View {
    @Environment(RemoteStore.self) private var store
    @Environment(PlayerSheet.self) private var sheet: PlayerSheet?
    let player: PlayerState?

    var body: some View {
        let loved = player?.inFavorites?.boolValue == true
        Button { if sheet?.justDragged != true { store.toggleLove() } } label: {
            Image(systemName: loved ? "star.fill" : "star")
                .font(.system(size: 20, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .vibrant(0.9)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player?.track == nil)
        .accessibilityLabel(loved ? Text("Remove from Favorites") : Text("Favorite"))
        .accessibilityIdentifier("favoriteStar")
    }
}

/// "…": favorita, biblioteca, ir al álbum y al artista, aleatorio, temporizador y compartir.
private struct MoreMenu: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.openRoute) private var openRoute
    let player: PlayerState?

    /// Lo mismo que tocar el título o el artista, pero a la vista (Apple Music lo tiene en su menú).
    private func go(album: Bool) {
        guard let api = store.api, let id = player?.track?.playParams?.id else { return }
        Task {
            let links = await SongLinksCache.get(api, id)
            if let route = (album ? links?.album : links?.artist)?.route { openRoute(route) }
        }
    }

    var body: some View {
        let loved = player?.inFavorites?.boolValue == true
        Menu {
            Button(loved ? LocalizedStringKey("Remove from Favorites") : LocalizedStringKey("Favorite"), systemImage: loved ? "star.slash" : "star") {
                store.toggleLove()
            }
            if let inLibrary = player?.inLibrary?.boolValue {
                if inLibrary {
                    Button("Remove from Library", systemImage: "trash", role: .destructive) { store.toggleInLibrary() }
                } else {
                    Button("Add to Library", systemImage: "plus") { store.toggleInLibrary() }
                }
            }
            Divider()
            Button("Go to Album", systemImage: "square.stack") { go(album: true) }
            Button("Go to Artist", systemImage: "music.microphone") { go(album: false) }
            Divider()
            Button(player?.shuffle == true ? LocalizedStringKey("Turn Off Shuffle") : LocalizedStringKey("Turn On Shuffle"), systemImage: "shuffle") {
                store.toggleShuffle()
            }
            Menu {
                Button("15 Minutes") { store.sleep.set(minutes: 15, store: store) }
                Button("30 Minutes") { store.sleep.set(minutes: 30, store: store) }
                Button("45 Minutes") { store.sleep.set(minutes: 45, store: store) }
                Button("1 Hour") { store.sleep.set(minutes: 60, store: store) }
                Button("When Current Song Ends") { store.sleep.set(minutes: 0, store: store) }
                if store.sleep.active {
                    Button("Turn Off Timer", role: .destructive) { store.sleep.set(minutes: nil, store: store) }
                }
            } label: {
                if let end = store.sleep.endsAt {
                    Label { Text("Sleep Timer · \(end, style: .timer)") } icon: { Image(systemName: "moon.zzz.fill") }
                } else if store.sleep.endOfTrack {
                    Label("Sleep Timer · End of Song", systemImage: "moon.zzz.fill")
                } else {
                    Label("Sleep Timer", systemImage: "moon.zzz")
                }
            }
            if let url = player?.track?.url.flatMap(URL.init(string:)) {
                ShareLink(item: url) { Label("Share Song…", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .bold))
                .vibrant(0.9)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(player?.track == nil)
        .accessibilityLabel("More Options")
    }
}

// MARK: - Barras

/// Pista fina de iOS: sin pulgar, se ensancha mientras se arrastra. El relleno va encima de la pista
/// en la misma capa y la capa entera se suma al fondo (0,32 + 0,18 · 0,68 = 0,44).
private struct ThinTrack: View {
    let fraction: Double
    let active: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(Vibrancy.track))
                Rectangle().fill(.white.opacity(active ? 0.6 : Vibrancy.fill))
                    .frame(width: g.size.width * min(max(fraction, 0), 1))
            }
            .clipShape(Capsule())
            .compositingGroup()
            .blendMode(.plusLighter)
        }
        .frame(height: active ? 11 : 7)
    }
}

/// Barra de progreso de Apple Music con los tiempos 21 pt por debajo de su centro.
/// La barra de progreso con la posición en vivo: es la única pieza de la hoja que lee `store.progress`
/// (cambia cada segundo), así el resto no se reevalúa con cada tic. En pausa no se redibuja.
private struct LiveScrubBar: View {
    @Environment(RemoteStore.self) private var store
    let badge: String?

    var body: some View {
        if store.isLive {
            LiveBar()
        } else {
            let progress = store.progress
            TimelineView(.animation(minimumInterval: 0.25, paused: progress?.playing != true)) { _ in
                ScrubBar(position: progress?.positionNow() ?? 0, duration: progress?.durationSec ?? 0, badge: badge) {
                    store.seek(to: $0)
                }
            }
        }
    }
}

/// Radio en directo, como Apple Music: en vez de la barra y los tiempos, "EN VIVO" en el centro y a
/// cada lado la pista (mismo grosor y color), sólida hasta el 45 % de su tramo y desvanecida hacia el
/// texto. Ocupa el mismo alto que `ScrubBar` para que los controles no se muevan.
private struct LiveBar: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                side(leading: true)
                Text("LIVE")
                    .font(.system(size: 14, weight: .semibold))
                    .vibrant(Vibrancy.icon)
                    .fixedSize()
                side(leading: false)
            }
            .frame(height: 44)
            // Lo que ocupan los tiempos bajo la barra en `ScrubBar` (14 − 8).
            Color.clear.frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LIVE")
        .accessibilityIdentifier("liveBar")
    }

    private func side(leading: Bool) -> some View {
        Capsule().fill(.white.opacity(Vibrancy.track))
            .frame(height: 7)
            .mask(
                LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45), .init(color: .clear, location: 1)],
                    startPoint: leading ? .leading : .trailing, endPoint: leading ? .trailing : .leading
                )
            )
            .compositingGroup()
            .blendMode(.plusLighter)
    }
}

/// El volumen de Cider: lee `store.volume` aquí para que arrastrarlo no reevalúe la hoja entera.
private struct LiveVolumeRow: View {
    @Environment(RemoteStore.self) private var store

    var body: some View {
        VolumeRow(volume: store.volume) { store.setVolume($0) }
    }
}

struct ScrubBar: View {
    let position: Double
    let duration: Double
    var badge: String? = nil
    let onSeek: (Double) -> Void
    @Environment(PlayerSheet.self) private var sheet: PlayerSheet?
    @State private var dragging: Double?
    @State private var owner = BarDrag()

    var body: some View {
        let shown = dragging ?? position
        VStack(spacing: 0) {
            GeometryReader { g in
                ThinTrack(fraction: duration > 0 ? shown / duration : 0, active: dragging != nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        // Mueve la barra solo si el arrastre empieza en horizontal: en vertical es de la hoja
                        // (cerrarla deslizando desde aquí ya no salta de posición); sin moverse, un toque.
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard owner.update(v, busy: sheet?.justDragged == true) == .sliding else {
                                    if dragging != nil { dragging = nil }
                                    return
                                }
                                dragging = duration * min(max(v.location.x / max(g.size.width, 1), 0), 1)
                            }
                            .onEnded { v in
                                switch owner.end(v, busy: sheet?.justDragged == true) {
                                case .sliding: if let d = dragging { onSeek(d) }
                                case .undecided: onSeek(duration * min(max(v.location.x / max(g.size.width, 1), 0), 1))
                                case .ignored: break
                                }
                                dragging = nil
                            }
                    )
            }
            .frame(height: 44)
            // Centro de los tiempos 21 pt bajo el de la barra: 44 − 8 + 7 = 22 + 21.
            HStack {
                Text(formatTime(shown))
                Spacer()
                Text("\u{2212}" + formatTime(max(0, duration - shown)))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .vibrant(Vibrancy.time)
            .overlay { QualityBadge(badge: badge) }
            .frame(height: 14)
            .padding(.top, -8)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: dragging == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(formatTime(shown)) / \(formatTime(duration))")
    }
}

/// Insignia de calidad entre los tiempos, como iOS 26: el logotipo de Dolby Atmos sin recuadro en el
/// color de los tiempos (87,3 pt de ancho); "Lossless" en un recuadro translúcido con la onda.
private struct QualityBadge: View {
    let badge: String?

    var body: some View {
        if let badge {
            if badge == "Dolby Atmos" {
                Image("DolbyAtmos").resizable().scaledToFit()
                    .frame(width: 87.3, height: 12.33)
                    .vibrant(Vibrancy.time)
                    .accessibilityLabel("Dolby Atmos")
            } else {
                HStack(spacing: 6.6) {
                    Image("AppleLossless").resizable().scaledToFit().frame(width: 15, height: 9)
                    Text(badge).font(.system(size: 11, weight: .medium))
                }
                .vibrant(Vibrancy.icon)
                .padding(.leading, 6.6)
                .padding(.trailing, 7.2)
                .frame(height: 21)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }
}

/// Volumen de Cider (no el del iPhone): altavoz pequeño, barra desde 24 pt del margen y altavoz
/// grande, como la fila de volumen de Apple Music.
private struct VolumeRow: View {
    let volume: Double
    let onChange: (Double) -> Void
    @Environment(PlayerSheet.self) private var sheet: PlayerSheet?
    @State private var dragging: Double?
    @State private var owner = BarDrag()

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13))
                .frame(width: 20)
                .offset(x: -3.7)
                .vibrant(Vibrancy.icon)
            GeometryReader { g in
                ThinTrack(fraction: dragging ?? volume, active: dragging != nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard owner.update(v, busy: sheet?.justDragged == true) == .sliding else {
                                    if dragging != nil { dragging = nil }
                                    return
                                }
                                let value = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                                dragging = value
                                onChange(value)
                            }
                            .onEnded { v in
                                if owner.end(v, busy: sheet?.justDragged == true) == .undecided {
                                    onChange(min(max(v.location.x / max(g.size.width, 1), 0), 1))
                                }
                                dragging = nil
                            }
                    )
            }
            .padding(.leading, 4)
            .padding(.trailing, 13)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13))
                .frame(width: 19)
                .vibrant(Vibrancy.icon)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: dragging == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((volume * 100).rounded())) %")
    }
}

/// Icono de la fila de abajo (letra, equipo, cola).
private struct SheetIcon: View {
    let symbol: String
    let label: LocalizedStringKey
    var active = false
    let action: () -> Void

    init(_ symbol: String, label: LocalizedStringKey, active: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if active {
                    // Encendido: círculo claro con el icono recortado (se ve el fondo), como Apple Music.
                    ZStack {
                        Circle().fill(.white.opacity(0.6)).frame(width: 40, height: 40)
                        Image(systemName: symbol)
                            .font(.system(size: 21, weight: .medium))
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .blendMode(.plusLighter)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 21, weight: .medium))
                        .vibrant(Vibrancy.icon)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
