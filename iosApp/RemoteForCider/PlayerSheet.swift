import OSLog
import SwiftUI

/// Registro de la transición (`log show --predicate 'category == "hoja"'`).
let sheetLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "hoja")

/// Estado de la hoja de reproducción y de su transición desde el miniplayer, copiada de Apple Music en
/// iOS 27 (medidas en `~/cider-remote-encargos/animacion-reproductor-apple-music-ios/LEEME.md`).
///
/// La hoja es un `fullScreenCover` que aparece y desaparece **sin animación del sistema**: la
/// transición la hace la propia hoja con `progress` (0 = miniplayer, 1 = abierta). **El miniplayer
/// entero se convierte en el reproductor**: la cápsula de vidrio crece del rectángulo del miniplayer
/// (`miniFrame`, en coordenadas de la ventana) a la pantalla (`SheetCardGlass`) y, dentro de ella, la
/// hoja completa crece desde la miniatura (`miniArt`) como una tarjeta redondeada (`SheetCard`). Deslizar hacia abajo baja la hoja entera con el dedo (`drag`: a tamaño completo, nada se
/// funde ni encoge) y, al soltar, se encoge hasta el miniplayer desde donde quedó. El zoom del sistema
/// (`navigationTransition(.zoom)`) no sirve aquí: desde el accesorio de la barra de pestañas salía
/// descentrado, al cerrar no volvía al miniplayer y no deja abrir siguiendo al dedo.
@MainActor
@Observable
final class PlayerSheet {
    /// El `fullScreenCover` está puesto (también mientras dura la transición).
    var presented: Bool
    var progress: Double
    /// Miniatura del miniplayer en coordenadas de la ventana.
    var miniArt: CGRect = .zero
    /// La cápsula del miniplayer en coordenadas de la ventana: de ahí sale la tarjeta y ahí vuelve.
    var miniFrame: CGRect = .zero
    /// El miniplayer va dentro de la barra minimizada (sin botón de siguiente).
    var miniInline = false
    /// Cuánto ha bajado la hoja con el dedo (pt).
    var drag: CGFloat = 0
    /// La hoja ya está dibujada y su carátula tapa la miniatura: el miniplayer puede esconder la suya.
    /// Antes se escondía al pedir la hoja y, mientras el sistema la ponía (un par de fotogramas), la
    /// miniatura se veía en negro.
    var coversMini: Bool
    /// Abierta del todo y quieta: tapa la página, así que los vídeos de debajo se pausan. Deja de
    /// estarlo en cuanto se empieza a bajar con el dedo o a cerrar.
    private(set) var settled: Bool
    /// Cerrándose (hasta que acaba la animación): no se atienden más cierres ni gestos.
    private(set) var closing = false
    /// Cerrándose desde abierta del todo: los controles se van enseguida y el fondo aguanta casi hasta el
    /// final (al revés que al abrir). Un cierre desde medio camino (se soltó el miniplayer antes de
    /// abrir) usa los umbrales de abrir, para que nada cambie de golpe.
    private(set) var collapsing = false
    /// La última vez que la hoja siguió al dedo.
    @ObservationIgnored private var lastFollow = Date.distantPast
    /// La hoja baja con el dedo o acaba de hacerlo: el botón sobre el que empezó el gesto no debe actuar al
    /// soltar (se mueve con la hoja y el dedo sigue encima).
    var justDragged: Bool { drag != 0 || Date().timeIntervalSince(lastFollow) < 0.35 }

    init(open: Bool = false) {
        presented = open
        progress = open ? 1 : 0
        coversMini = open
        settled = open
    }

    /// Se está abriendo: la hoja aún no ha aparecido y, cuando lo haga, anima de 0 a 1.
    private var opening = false
    /// Abriéndose con el dedo (miniplayer deslizado hacia arriba): `progress` sigue al arrastre hasta soltar.
    private(set) var pulling = false

    /// Lo que hay que subir el dedo desde el miniplayer para abrirla del todo.
    var pullDistance: CGFloat {
        if miniFrame != .zero { return max(miniFrame.minY, 200) }
        return miniArt == .zero ? 600 : max(miniArt.minY - 9, 200)
    }

    /// El miniplayer se arrastra hacia arriba: la hoja aparece en 0 (sin animar) y sigue al dedo.
    func pull(_ translation: CGFloat) {
        guard !closing else { return }
        if !presented {
            sheetLog.notice("abrir con el dedo: miniatura \(self.miniArt.debugDescription, privacy: .public)")
            progress = 0
            opening = false
            pulling = true
            withoutAnimation { presented = true }
        }
        guard pulling else { return }
        withoutAnimation { progress = min(max(-translation / pullDistance, 0), 1) }
    }

    /// Se soltó el dedo (o el sistema canceló el gesto): se abre del todo o se recoge en el miniplayer.
    func release(open: Bool) {
        guard pulling else { return }
        pulling = false
        sheetLog.notice("soltar en \(self.progress, privacy: .public) abrir=\(open, privacy: .public)")
        guard open else { return close() }
        withAnimation(Motion.sheetOpen) { progress = 1 } completion: {
            if self.progress == 1, self.drag == 0, !self.closing { self.settled = true }
        }
    }

    func open() {
        guard !presented else { return }
        sheetLog.notice("abrir: miniatura \(self.miniArt.debugDescription, privacy: .public)")
        progress = 0
        opening = true
        withoutAnimation { presented = true }
    }

    /// La hoja ya está en pantalla (dibujada en 0, la carátula sobre la miniatura): ahora se anima.
    /// Antes se animaba a los 34 ms de pedirla y la presentación tardaba más: aparecía ya abierta.
    func appeared() {
        coversMini = true
        guard opening else { return }
        opening = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(17))
            sheetLog.notice("abrir: animación")
            withAnimation(Motion.sheetOpen) { self.progress = 1 } completion: {
                sheetLog.notice("abrir: fin")
                if self.progress == 1, self.drag == 0, !self.closing { self.settled = true }
            }
        }
    }

    /// Un segundo cierre mientras dura el primero no hace nada: su `withAnimation` no cambiaría ningún
    /// valor, el `completion` saltaría enseguida y quitaría la hoja a mitad del vuelo.
    func close(animation: Animation = Motion.sheetClose) {
        guard presented, !closing else { return }
        sheetLog.notice("cerrar desde \(self.progress, privacy: .public)")
        closing = true
        collapsing = progress > 0.9
        settled = false
        withAnimation(animation) {
            progress = 0
            drag = 0
        } completion: {
            sheetLog.notice("cerrar: fin")
            self.closing = false
            self.collapsing = false
            if self.progress == 0 {
                self.withoutAnimation {
                    self.coversMini = false
                    self.presented = false
                }
            }
        }
    }

    /// Vuelve a abrirse del todo (gesto que no llega a cerrar, o cancelado por el sistema).
    func settle() {
        guard presented, !closing else { return }
        withAnimation(Motion.sheetSettle) {
            progress = 1
            drag = 0
        } completion: {
            if self.progress == 1, self.drag == 0, !self.closing { self.settled = true }
        }
    }

    /// Sigue al dedo (sin animación); hacia arriba apenas se mueve.
    func follow(_ translation: CGFloat) {
        guard !closing else { return }
        lastFollow = Date()
        if settled { settled = false }
        withoutAnimation { drag = translation >= 0 ? translation : translation / 5 }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, body)
    }
}

/// De quién es un arrastre: se decide con su primer movimiento y vale hasta que acaba. Así el cierre de la
/// hoja puede convivir con los botones y las barras (gesto simultáneo) sin moverse a la vez que ellos.
final class DragOwner {
    private var start: CGPoint?
    private var mine = false

    func claims(_ value: DragGesture.Value, _ rule: () -> Bool) -> Bool {
        if start != value.startLocation {
            start = value.startLocation
            mine = rule()
        }
        return mine
    }

    func release() {
        start = nil
        mine = false
    }
}

/// Arrastre sobre una barra fina (progreso, volumen): la mueve si empieza en horizontal; en vertical no es
/// para ella (baja la hoja); sin moverse es un toque.
final class BarDrag {
    enum Intent { case undecided, sliding, ignored }
    private var start: CGPoint?
    private var intent = Intent.undecided

    /// `busy`: la hoja ya baja con el dedo.
    func update(_ value: DragGesture.Value, busy: Bool) -> Intent {
        if start != value.startLocation {
            start = value.startLocation
            intent = .undecided
        }
        if busy { intent = .ignored }
        if intent == .undecided {
            let t = value.translation
            if abs(t.width) >= 4, abs(t.width) >= abs(t.height) {
                intent = .sliding
            } else if abs(t.height) >= 8 {
                intent = .ignored
            }
        }
        return intent
    }

    func end(_ value: DragGesture.Value, busy: Bool) -> Intent {
        let result = update(value, busy: busy)
        start = nil
        intent = .undecided
        return result
    }
}

/// Dónde está la cápsula de vidrio en un punto de la transición: sus cuatro bordes van linealmente del
/// miniplayer (`mini`) a la pantalla entera, bajada lo que marque el dedo (`drag`).
struct SheetCardGeometry {
    let rect: CGRect
    let corner: CGFloat

    init(progress: Double, drag: Double, mini: CGRect, size: CGSize) {
        // El muelle de cerrar se pasa un poco del miniplayer: se deja, es el rebote de Apple.
        let p = CGFloat(min(max(progress, -0.08), 1.02))
        let start = mini == .zero ? Self.fallback(size) : mini
        rect = Self.mix(start, CGRect(x: 0, y: CGFloat(drag), width: size.width, height: size.height), p)
        // Esquinas: las de la cápsula → las de la pantalla; abierta del todo, ninguna (las pone el
        // teléfono), salvo mientras baja con el dedo.
        corner = Self.corner(from: start.height / 2, p: p, drag: CGFloat(drag))
    }

    static func fallback(_ size: CGSize) -> CGRect {
        CGRect(x: size.width * 0.2, y: size.height - 110, width: size.width * 0.6, height: 50)
    }

    static func mix(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
        let x0 = a.minX + (b.minX - a.minX) * p
        let y0 = a.minY + (b.minY - a.minY) * p
        let x1 = a.maxX + (b.maxX - a.maxX) * p
        let y1 = a.maxY + (b.maxY - a.maxY) * p
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 1), height: max(y1 - y0, 1))
    }

    static func corner(from start: CGFloat, p: CGFloat, drag: CGFloat) -> CGFloat {
        let q = min(max(p, 0), 1)
        let screen = NowPlayingView.M.screenCorner
        let flying = start + (screen - start) * q
        let open = CGFloat(SheetPhase.smooth(Double(q), 0.85, 1))
        return max(flying * (1 - open), min(drag * 0.8, screen))
    }
}

/// Dónde está la hoja (la tarjeta del reproductor) dentro de la cápsula: sus bordes van linealmente de
/// **la miniatura del miniplayer** a la pantalla entera. Se dibuja a escala **ancho de la tarjeta / ancho
/// de la pantalla**, pegada arriba, y la tarjeta la recorta por abajo con sus esquinas redondeadas: al
/// principio es casi cuadrada (lo de arriba de la hoja, como una miniatura) y va ganando alto. Medido en
/// Apple Music (fotogramas 91 y 92 del vídeo del usuario: bordes a 66/246 × 510/872 pt y a 45/301 × 348/880).
struct SheetContentGeometry {
    let rect: CGRect
    let scale: CGFloat
    let corner: CGFloat

    init(progress: Double, drag: Double, art: CGRect, mini: CGRect, size: CGSize) {
        let p = CGFloat(min(max(progress, -0.08), 1.02))
        var start = art
        if start == .zero {
            let m = mini == .zero ? SheetCardGeometry.fallback(size) : mini
            start = CGRect(x: m.minX + 16, y: m.midY - 15, width: 30, height: 30)
        }
        rect = SheetCardGeometry.mix(start, CGRect(x: 0, y: CGFloat(drag), width: size.width, height: size.height), p)
        scale = max(rect.width / max(size.width, 1), 0.01)
        // Esquinas: las de la miniatura (6 pt) → las de la pantalla.
        corner = SheetCardGeometry.corner(from: 6, p: p, drag: CGFloat(drag))
    }
}

enum SheetPhase {
    /// 0 hasta `a`, 1 desde `b`, suave entre los dos.
    static func smooth(_ p: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((p - a) / max(b - a, 0.0001), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// La hoja entera como tarjeta que crece desde la miniatura del miniplayer: a escala, pegada arriba y
/// recortada con esquinas redondeadas. Solo cambian el recorte y la transformación (la hoja se dibuja a su
/// tamaño de siempre).
struct SheetCard: ViewModifier, Animatable {
    var progress: Double
    var drag: Double
    let art: CGRect
    let mini: CGRect
    let size: CGSize

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, drag) }
        set { progress = newValue.first; drag = newValue.second }
    }

    /// `-demoLogFrames YES`: anota cada fotograma de la transición (para ver en CI si va fluida).
    private static let logFrames = UserDefaults.standard.bool(forKey: "demoLogFrames")

    private static func logFrame(_ p: Double) {
        if logFrames, p > 0, p < 1 { sheetLog.notice("fotograma \(p, privacy: .public)") }
    }

    func body(content: Content) -> some View {
        let _ = Self.logFrame(progress)
        let g = SheetContentGeometry(progress: progress, drag: drag, art: art, mini: mini, size: size)
        content
            // Lo que cabe en la tarjeta a esa escala: todo el ancho y, de alto, lo de arriba.
            .frame(width: size.width, height: min(g.rect.height / g.scale, size.height), alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: g.corner / g.scale, style: .continuous))
            .scaleEffect(g.scale, anchor: .topLeading)
            .offset(x: g.rect.minX, y: g.rect.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// El fondo de la tarjeta mientras vuela: el vidrio del miniplayer, que crece con ella. La hoja lo tapa
/// según se va volviendo opaca; abierta del todo ya no está.
struct SheetCardGlass: ViewModifier, Animatable {
    var progress: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, drag) }
        set { progress = newValue.first; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetCardGeometry(progress: progress, drag: drag, mini: mini, size: size)
        let shown = min(SheetPhase.smooth(progress, 0, 0.08), 1 - SheetPhase.smooth(progress, 0.92, 1))
        content
            .frame(width: g.rect.width, height: g.rect.height)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: max(g.corner, 0.1), style: .continuous))
            .opacity(shown)
            .offset(x: g.rect.minX, y: g.rect.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
    }
}

/// El texto y el botón del miniplayer, arriba de la tarjeta mientras vuela: a su tamaño (sin escalar) y
/// repartidos al ancho de la tarjeta. Visible de 0 a `from` y desvanecido en `to`.
struct SheetMiniEcho: ViewModifier, Animatable {
    var progress: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize
    var from: Double
    var to: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, drag) }
        set { progress = newValue.first; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetCardGeometry(progress: progress, drag: drag, mini: mini, size: size)
        content
            .frame(width: g.rect.width, height: mini == .zero ? 50 : mini.height)
            .opacity(1 - SheetPhase.smooth(progress, from, to))
            .offset(x: g.rect.minX, y: g.rect.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
    }
}

/// Una pieza de la hoja que aparece fundiéndose entre `from` y `to` del recorrido (no se mueve: va con
/// la tarjeta).
struct SheetPiece: ViewModifier, Animatable {
    var progress: Double
    var from: Double
    var to: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(SheetPhase.smooth(progress, from, to))
    }
}

/// La carátula fija en su sitio de la hoja (`to`: la tarjeta grande o la carátula pequeña de la cabecera
/// de la letra), encogida a `scale` en pausa. Al cambiar de modo vuela de un sitio al otro. Se dibuja a
/// tamaño final y se escala (barato).
struct ArtPlace: ViewModifier, Animatable {
    var scale: Double
    var to: CGRect
    var corner: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<Double, CGFloat>, CGRect.AnimatableData> {
        get { AnimatablePair(AnimatablePair(scale, corner), to.animatableData) }
        set {
            scale = newValue.first.first
            corner = newValue.first.second
            to.animatableData = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let side = max(to.width * scale, 1)
        let k = max(side / max(to.width, 1), 0.001)
        content
            .frame(width: to.width, height: to.width)
            .clipShape(RoundedRectangle(cornerRadius: corner / k, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 22 / k, y: 10 / k)
            .scaleEffect(k)
            .position(x: to.midX, y: to.midY)
    }
}
