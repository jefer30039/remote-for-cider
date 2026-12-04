import OSLog
import SwiftUI

/// Registro de la transición (`log show --predicate 'category == "hoja"'`).
let sheetLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "hoja")

/// Estado de la hoja de reproducción y de su transición desde el miniplayer (como Apple Music).
///
/// La hoja es un `fullScreenCover` que aparece y desaparece **sin animación del sistema**: la
/// transición la hace la propia hoja con `progress` (0 = miniplayer, 1 = abierta). La carátula
/// vuela desde la miniatura del miniplayer (`miniArt`, en coordenadas de la ventana) y el resto
/// sube desde la altura del miniplayer fundiéndose. Deslizar hacia abajo baja la hoja entera con el
/// dedo (`drag`, como una hoja de iOS: nada se funde ni encoge) y, al soltar, se recoge en el
/// miniplayer desde donde quedó. El zoom del sistema (`navigationTransition(.zoom)`) no sirve aquí: desde el accesorio
/// de la barra de pestañas salía descentrado y al cerrar no volvía al miniplayer.
@MainActor
@Observable
final class PlayerSheet {
    /// El `fullScreenCover` está puesto (también mientras dura la transición).
    var presented: Bool
    var progress: Double
    /// Miniatura del miniplayer en coordenadas de la ventana.
    var miniArt: CGRect = .zero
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
    var pullDistance: CGFloat { miniArt == .zero ? 600 : max(miniArt.minY - 9, 200) }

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
        settled = false
        withAnimation(animation) {
            progress = 0
            drag = 0
        } completion: {
            sheetLog.notice("cerrar: fin")
            self.closing = false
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

/// La carátula en vuelo: de `from` (miniatura del miniplayer) a `to` (su sitio en la hoja, encogida
/// a `scale` en pausa). Borde superior y tamaño van lineales con el progreso y el centro horizontal se
/// adelanta (1 − (1 − p)²), así la trayectoria es curva. Se dibuja a tamaño final y se escala (barato).
struct ArtFlight: ViewModifier, Animatable {
    var progress: Double
    var scale: Double
    /// La hoja bajada con el dedo: la carátula baja con ella.
    var drag: Double = 0
    let from: CGRect
    /// Destino: la tarjeta grande o la carátula pequeña de la cabecera de la letra. También se anima
    /// (la carátula vuela de una a otra al cambiar de modo).
    var to: CGRect
    let fromCorner: CGFloat
    var toCorner: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, CGFloat>>, CGRect.AnimatableData> {
        get { AnimatablePair(AnimatablePair(AnimatablePair(progress, scale), AnimatablePair(drag, toCorner)), to.animatableData) }
        set {
            progress = newValue.first.first.first
            scale = newValue.first.first.second
            drag = newValue.first.second.first
            toCorner = newValue.first.second.second
            to.animatableData = newValue.second
        }
    }

    /// `-demoLogFrames YES`: anota cada fotograma de la transición (para ver en CI si va fluida).
    private static let logFrames = UserDefaults.standard.bool(forKey: "demoLogFrames")

    private static func logFrame(_ p: Double) {
        if logFrames, p > 0, p < 1 { sheetLog.notice("fotograma \(p, privacy: .public)") }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        let _ = Self.logFrame(p)
        let side = to.width * scale
        let big = CGRect(x: to.midX - side / 2, y: to.midY - side / 2 + drag, width: side, height: side)
        let start = from == .zero ? CGRect(x: 24, y: to.maxY + 300, width: 30, height: 30) : from
        let w = start.width + (big.width - start.width) * p
        let top = start.minY + (big.minY - start.minY) * p
        let ahead = 1 - (1 - p) * (1 - p)
        let cx = start.midX + (big.midX - start.midX) * ahead
        let k = max(w / to.width, 0.001)
        let corner = fromCorner + (toCorner - fromCorner) * p
        content
            .frame(width: to.width, height: to.width)
            .clipShape(RoundedRectangle(cornerRadius: corner / k, style: .continuous))
            .shadow(color: .black.opacity(0.3 * p), radius: 22 / k, y: 10 / k)
            .scaleEffect(k)
            .position(x: cx, y: top + w / 2)
    }
}

/// El resto de la hoja: sube desde la altura del miniplayer y aparece fundiéndose (nada hasta el
/// 20 % del recorrido, del todo al 80 %).
struct SheetFade: ViewModifier, Animatable {
    var progress: Double
    var drag: Double
    let distance: CGFloat
    var from: Double = 0.2
    var to: Double = 0.8

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, drag) }
        set { progress = newValue.first; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        let t = min(max((p - from) / (to - from), 0), 1)
        content
            .opacity(t * t * (3 - 2 * t))
            .offset(y: (1 - p) * distance + drag)
    }
}
