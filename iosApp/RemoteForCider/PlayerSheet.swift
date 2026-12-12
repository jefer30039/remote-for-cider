import OSLog
import SwiftUI
import UIKit

/// Registro de la transición (`log show --predicate 'category == "hoja"'`).
let sheetLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "hoja")

/// Estado de la hoja de reproducción y de su transición desde el miniplayer, copiada de Apple Music en
/// iOS 27 (medidas en `~/cider-remote-encargos/animacion-reproductor-apple-music-ios/LEEME.md`).
///
/// La hoja es un `fullScreenCover` que aparece y desaparece **sin animación del sistema**: la
/// transición la hace la propia hoja con `progress` (0 = miniplayer, 1 = abierta). **El miniplayer
/// entero se convierte en el reproductor**: la tarjeta crece del rectángulo del miniplayer (`miniFrame`, en
/// coordenadas de la ventana) a la pantalla (`SheetLayout`): empieza siendo su vidrio, el fondo del
/// reproductor la llena y su contenido va dentro a escala. Deslizar hacia abajo baja la hoja entera con el dedo (`drag`: a tamaño completo, nada se
/// funde ni encoge) y, al soltar, se encoge hasta el miniplayer desde donde quedó. El zoom del sistema
/// (`navigationTransition(.zoom)`) no sirve aquí: desde el accesorio de la barra de pestañas salía
/// descentrado, al cerrar no volvía al miniplayer y no deja abrir siguiendo al dedo.
@MainActor
@Observable
final class PlayerSheet {
    /// El `fullScreenCover` está puesto (también mientras dura la transición).
    var presented: Bool
    /// Posición de la tarjeta (su borde de arriba): 0 = miniplayer, 1 = abierta.
    var progress: Double
    /// Tamaño de la tarjeta y fundidos: igual que `progress` salvo al cerrar, que va con otro muelle.
    var shape: Double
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
    /// La cápsula de vidrio que iOS dibuja bajo el miniplayer (`tabViewBottomAccessory`) se puede esconder
    /// mientras la hoja está puesta (`SystemCapsuleHider` la encontró): entonces el único vidrio es el de la
    /// tarjeta y no hace falta dejarle hueco. Si no (otra versión de iOS), la tarjeta le deja el hueco de antes.
    var capsuleHidden = false
    /// Aspecto con el que iOS pinta ahora la cápsula del miniplayer. Las piezas pequeñas de vidrio de iOS 26/27
    /// pasan solas a oscuro si lo que tienen detrás es oscuro (la cápsula sobre la página azul de CAPRISONGS sale
    /// azul oscuro con texto blanco aunque el sistema esté en claro); una tarjeta grande no. La tarjeta de la hoja
    /// y su eco del miniplayer usan este aspecto para aterrizar con el mismo color que la cápsula (grabación del
    /// usuario del 2026-12-07: en claro la tarjeta llegaba azul clara y la cápsula la cambiaba de golpe a oscura).
    var capsuleScheme: ColorScheme?
    /// Final del cierre: la hoja ya no se dibuja y la cápsula y el miniplayer de iOS han vuelto, pero el
    /// `fullScreenCover` aún no se ha quitado (lo hace al fotograma siguiente). Quitarlo en el mismo momento en
    /// que volvía la cápsula dejaba un fotograma con los dos vidrios uno encima del otro: un destello más claro
    /// al acabar el rebote (grabación del usuario del 2026-12-07, fotograma 135: +14 de brillo).
    private(set) var handedOff = false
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
        shape = open ? 1 : 0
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
            shape = 0
            opening = false
            pulling = true
            handedOff = false
            withoutAnimation { presented = true }
        }
        guard pulling else { return }
        let p = min(max(-translation / pullDistance, 0), 1)
        withoutAnimation {
            progress = p
            shape = p
        }
    }

    /// Se soltó el dedo (o el sistema canceló el gesto): se abre del todo o se recoge en el miniplayer.
    /// `velocity`: la del dedo al soltar (pt/s, positiva hacia abajo); la hoja la conserva, sin pararse.
    func release(open: Bool, velocity: CGFloat = 0) {
        guard pulling else { return }
        pulling = false
        sheetLog.notice("soltar en \(self.progress, privacy: .public) abrir=\(open, privacy: .public)")
        // `progress` recorre la distancia de arrastre por unidad; la tarjeta, el alto hasta el miniplayer.
        let rate = -Double(velocity / max(pullDistance, 1))
        guard open else { return close(velocity: velocity * Self.miniTop(miniFrame) / max(pullDistance, 1)) }
        let remaining = 1 - progress
        let v = remaining > 0.02 ? min(max(rate / remaining, 0), 40) : 0
        withAnimation(.interpolatingSpring(Motion.sheetOpenSpring, initialVelocity: v)) {
            progress = 1
            shape = 1
        } completion: {
            if self.progress == 1, self.drag == 0, !self.closing { self.settled = true }
        }
    }

    func open() {
        guard !presented else { return }
        sheetLog.notice("abrir: miniatura \(self.miniArt.debugDescription, privacy: .public)")
        progress = 0
        shape = 0
        opening = true
        handedOff = false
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
            withAnimation(Motion.sheetOpen) {
                self.progress = 1
                self.shape = 1
            } completion: {
                sheetLog.notice("abrir: fin")
                if self.progress == 1, self.drag == 0, !self.closing { self.settled = true }
            }
        }
    }

    /// Un segundo cierre mientras dura el primero no hace nada: su `withAnimation` no cambiaría ningún
    /// valor, el `completion` saltaría enseguida y quitaría la hoja a mitad del vuelo.
    ///
    /// `velocity`: la del dedo al soltar (pt/s, positiva hacia abajo). El borde de arriba sale con esa
    /// velocidad, sin pararse: antes el muelle arrancaba quieto y la tarjeta frenaba en seco al soltar y
    /// luego volvía a acelerar (el «rebote» que vio el usuario comparando con Apple Music).
    func close(velocity: CGFloat = 0) {
        guard presented, !closing else { return }
        // En horizontal, primero vuelve a vertical (el miniplayer, al que vuelve la tarjeta, solo existe ahí) y
        // luego cierra como siempre.
        if OrientationGate.isLandscape {
            guard !rotatingToClose else { return }
            rotatingToClose = true
            OrientationGate.toPortrait { [weak self] in
                self?.rotatingToClose = false
                self?.close()
            }
            return
        }
        OrientationGate.landscapeAllowed = false
        sheetLog.notice("cerrar desde \(self.progress, privacy: .public) arrastre \(self.drag, privacy: .public) v \(velocity, privacy: .public)")
        closing = true
        collapsing = shape > 0.9
        settled = false
        // Borde de arriba = miniTop · (1 − progress) + drag. Se mueve fotograma a fotograma con muelles
        // calculados aquí (no con `withAnimation`): con dos `withAnimation` seguidos sobre los mismos
        // modificadores SwiftUI no respetaba las curvas (el tamaño caía antes que la posición, al revés que en
        // Apple Music; visto en el registro del simulador y en el vídeo del usuario).
        let minY = Self.miniTop(miniFrame)
        let p0 = progress, d0 = drag, k0 = shape
        let left = minY * CGFloat(p0) - d0  // lo que le falta al borde de arriba hasta el miniplayer
        // Como Android: sobre lo que falta (con un mínimo del 20 % de la pantalla) y acotada a 4/s.
        let screen = Self.miniTop(.zero) + 110
        let v0 = left > 4 ? min(max(Double(velocity / max(left, screen * 0.2)), 0), Motion.sheetCloseMaxVelocity) : 0
        ticker.run { [weak self] t in
            guard let self else { return true }
            let f = SheetSpring.remaining(t, response: Motion.sheetCloseResponse, damping: Motion.sheetCloseDamping, velocity: v0)
            let g = SheetSpring.remaining(t, response: Motion.sheetCloseSizeResponse, damping: 1, velocity: 0)
            // Termina cuando acaban los dos muelles (con un umbral mayor el final era un salto).
            let finished = t > 0.2 && abs(f) < 0.0005 && g < 0.0005
            self.withoutAnimation {
                self.progress = finished ? 0 : p0 * f
                self.drag = finished ? 0 : d0 * CGFloat(f)
                self.shape = finished ? 0 : k0 * g
            }
            if finished {
                sheetLog.notice("cerrar: fin")
                // Relevo en dos pasos: primero la hoja deja de dibujarse y vuelven la cápsula y el miniplayer
                // (mismo fotograma), y al siguiente se quita el `fullScreenCover`.
                self.withoutAnimation {
                    self.handedOff = true
                    self.coversMini = false
                }
                DispatchQueue.main.async {
                    self.closing = false
                    self.collapsing = false
                    self.withoutAnimation { self.presented = false }
                }
            }
            return finished
        }
    }

    /// Mueve la hoja en cada fotograma de la pantalla (cierre).
    @ObservationIgnored private let ticker = FrameTicker()
    /// Cerrando desde horizontal: esperando a que la pantalla vuelva a vertical.
    @ObservationIgnored private var rotatingToClose = false

    /// Borde de arriba del miniplayer (el mismo valor que usa `SheetLayout` si aún no se ha medido).
    static func miniTop(_ mini: CGRect) -> CGFloat {
        if mini != .zero { return mini.minY }
        return (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.height }.first ?? 896) - 110
    }

    /// Vuelve a abrirse del todo (gesto que no llega a cerrar, o cancelado por el sistema).
    func settle(velocity: CGFloat = 0) {
        guard presented, !closing else { return }
        let v = drag > 4 ? min(max(Double(-velocity / drag), 0), 40) : 0
        withAnimation(.interpolatingSpring(Motion.sheetSettleSpring, initialVelocity: v)) {
            progress = 1
            shape = 1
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

/// Dónde está cada capa de la hoja en un punto de la transición (medido en Apple Music para iOS 27; ver
/// `~/cider-remote-encargos/animacion-reproductor-apple-music-ios/LEEME.md`).
///
/// - **Tarjeta** (`card`): sus bordes van del miniplayer (`mini`) a la pantalla. El de arriba sigue a
///   `progress` (al cerrar se pasa un poco del miniplayer y vuelve) y el tamaño a `shape` (sin rebote).
///   Empieza siendo el vidrio del miniplayer y el fondo del reproductor la llena entera.
/// - **Contenido** (textos, controles): a **tamaño real**, colocado al ancho de la tarjeta y pegado a su borde
///   de arriba, recortado por ella (vídeo del usuario con Apple Music del 2026-12-06: el título, la estrella y
///   los botones están desde el principio a su tamaño y a su distancia del borde de arriba). Solo la carátula
///   crece, desde la miniatura (`ArtFly`). Antes iba todo a escala alto/alto y se veía como una captura rígida.
/// - **Portada animada** (`hero`): el vídeo a escala es opaco y va en un rectángulo redondeado propio,
///   metido en la tarjeta con un margen de ~10 pt que se cierra en la segunda mitad (Apple, fotogramas
///   90–95 de su vídeo; lo midió la sesión de Android).
struct SheetLayout {
    let card: CGRect
    let cardCorner: CGFloat
    let scale: CGFloat
    let origin: CGPoint
    let contentCorner: CGFloat

    init(progress: Double, shape: Double, drag: Double, mini: CGRect, size: CGSize, hero: Bool) {
        let start = mini == .zero
            ? CGRect(x: size.width * 0.2, y: size.height - 110, width: size.width * 0.6, height: 50)
            : mini
        let p = CGFloat(min(max(progress, -0.3), 1.05))
        let k = CGFloat(min(max(shape, 0), 1))
        // El arrastre se suma (no se escala con `progress`): al cerrar los dos van al mismo muelle y el borde
        // va en línea recta, sin frenar al soltar.
        let top = start.minY * (1 - p) + CGFloat(drag)
        let width = start.width + (size.width - start.width) * k
        let height = start.height + (size.height - start.height) * k
        card = CGRect(x: start.minX * (1 - k), y: top, width: max(width, 1), height: max(height, 1))
        // Esquinas: las de la cápsula → las de la pantalla; abierta del todo, ninguna (las pone el
        // teléfono), salvo mientras baja con el dedo.
        let screen = NowPlayingView.M.screenCorner
        let flying = start.height / 2 + (screen - start.height / 2) * k
        let open = CGFloat(SheetPhase.smooth(Double(k), 0.85, 1))
        cardCorner = max(flying * (1 - open), min(CGFloat(drag) * 0.8, screen))
        let margin = hero ? 10 * (1 - CGFloat(SheetPhase.smooth(Double(k), 0.4, 1))) : 0
        scale = max((card.height - 2 * margin) / max(size.height, 1), 0.01)
        origin = CGPoint(x: card.minX + margin, y: card.minY + margin)
        contentCorner = max(cardCorner - margin, 0)
        // Apple Music no encoge el reproductor: lo coloca a tamaño real al ancho de la tarjeta (o, con portada
        // animada, al del rectángulo del vídeo, que sí va a escala) y lo recorta por ella.
        content = hero
            ? CGRect(x: origin.x, y: origin.y, width: size.width * scale, height: size.height * scale)
            : card
    }

    /// Rectángulo (en pantalla) donde va el contenido de la hoja, a tamaño real y recortado.
    let content: CGRect
}

enum SheetPhase {
    /// 0 hasta `a`, 1 desde `b`, suave entre los dos.
    static func smooth(_ p: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((p - a) / max(b - a, 0.0001), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// Los tres valores que mueven la transición (posición, tamaño y arrastre), para los modificadores.
typealias SheetMotionData = AnimatablePair<AnimatablePair<Double, Double>, Double>

/// Rectángulo redondeado en una posición dada (en las coordenadas de la vista que recorta).
struct CardShape: Shape {
    var rect: CGRect
    var corner: CGFloat

    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
    }
}

/// El contenido de la hoja dentro de la tarjeta: a tamaño real, colocado a su ancho y pegado arriba a la
/// izquierda, recortado por la tarjeta (o por el rectángulo del vídeo con portada animada).
struct SheetContent: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize
    let hero: Bool

    var animatableData: SheetMotionData {
        get { AnimatablePair(AnimatablePair(progress, shape), drag) }
        set { progress = newValue.first.first; shape = newValue.first.second; drag = newValue.second }
    }

    /// `-demoLogFrames YES`: anota cada fotograma de la transición (para ver en CI si va fluida).
    private static let logFrames = UserDefaults.standard.bool(forKey: "demoLogFrames")

    private static func logFrame(_ progress: Double, _ shape: Double) {
        if logFrames, shape > 0, shape < 1 {
            sheetLog.notice("fotograma \(progress, privacy: .public) \(shape, privacy: .public)")
        }
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: hero)
        let _ = Self.logFrame(progress, shape)
        let box = g.content
        content
            .frame(width: max(box.width, 1), height: size.height, alignment: .topLeading)
            .clipShape(CardShape(rect: CGRect(x: 0, y: 0, width: box.width, height: box.height),
                                 corner: hero ? g.contentCorner : g.cardCorner))
            .offset(x: box.minX, y: box.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// El fondo del reproductor (campo de color) llenando la tarjeta: se dibuja a pantalla completa y la
/// tarjeta lo recorta (así no hay que redibujarlo a otro tamaño en cada fotograma).
struct SheetBackdrop: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize

    var animatableData: SheetMotionData {
        get { AnimatablePair(AnimatablePair(progress, shape), drag) }
        set { progress = newValue.first.first; shape = newValue.first.second; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: false)
        content
            .frame(width: size.width, height: size.height)
            .offset(y: drag)
            .clipShape(CardShape(rect: g.card, corner: g.cardCorner))
    }
}

/// La tarjeta mientras vuela: el vidrio del miniplayer, que crece con ella. El fondo del reproductor lo
/// tapa según se va volviendo opaco; abierta del todo ya no está.
struct SheetCardGlass: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize
    /// Dejar hueco a la cápsula de iOS (solo si no se pudo esconder).
    var holed = true

    var animatableData: SheetMotionData {
        get { AnimatablePair(AnimatablePair(progress, shape), drag) }
        set { progress = newValue.first.first; shape = newValue.first.second; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: false)
        // Visible hasta el final del cierre: durante el rebote el borde del vidrio tiene que verse (en Android
        // al usuario le molestó que desapareciera justo ahí). Al quitar la hoja, el miniplayer de verdad tiene
        // el mismo vidrio en el mismo sitio.
        let shown = 1 - SheetPhase.smooth(shape, 0.94, 1)
        // Vidrio esmerilado (`.regular`), como el de Apple: desenfoca y aclara la página con sus colores (vídeo del
        // usuario del 2026-12-06; con `.clear` y un velo negro la página se leía nítida detrás y la tarjeta se
        // veía oscura). Antes se probó `.regular` y la parte que sobra por debajo del miniplayer al rebotar
        // tapaba la barra de pestañas esmerilada; Apple hace lo mismo (la barra queda debajo del vidrio).
        //
        // La cápsula de vidrio del miniplayer la pone iOS (`tabViewBottomAccessory`) y sigue debajo aunque su
        // contenido se esconda: con la tarjeta pequeña había dos vidrios superpuestos, la cápsula se veía más
        // clara y al quitar la hoja bajaba de golpe (lo vio el usuario: «un vidrio sobre el otro»). Por eso, ya
        // pequeña, la tarjeta deja un hueco con la forma de la cápsula y ahí solo se ve el vidrio de iOS.
        //
        // Desde el 2026-12-06 la cápsula de iOS se esconde mientras la hoja está puesta (`holed` falso): con el
        // hueco, durante el rebote la tarjeta se pasaba por debajo del hueco y quedaba más alta que la cápsula,
        // y se veían los dos vidrios a la vez con colores distintos (lo vio el usuario en su iPhone).
        let hole = holed ? 1 - SheetPhase.smooth(shape, 0.06, 0.2) : 0
        let rect = RoundedRectangle(cornerRadius: max(g.cardCorner, 0.1), style: .continuous)
        content
            .frame(width: g.card.width, height: g.card.height)
            .glassEffect(.regular, in: rect)
            .opacity(shown)
            .offset(x: g.card.minX, y: g.card.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .mask {
                ZStack(alignment: .topLeading) {
                    Rectangle()
                    if mini != .zero, hole > 0 {
                        Capsule(style: .continuous)
                            .frame(width: mini.width, height: mini.height)
                            .offset(x: mini.minX, y: mini.minY)
                            .blendMode(.destinationOut)
                            .opacity(hole)
                    }
                }
                .compositingGroup()
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
            .allowsHitTesting(false)
    }
}

/// El texto y el botón del miniplayer, arriba de la tarjeta mientras vuela: a su tamaño (sin escalar) y
/// repartidos al ancho de la tarjeta. Visible de 0 a `from` y desvanecido en `to`.
struct SheetMiniEcho: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    let mini: CGRect
    let size: CGSize
    var from: Double
    var to: Double

    var animatableData: SheetMotionData {
        get { AnimatablePair(AnimatablePair(progress, shape), drag) }
        set { progress = newValue.first.first; shape = newValue.first.second; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: false)
        content
            .frame(width: g.card.width, height: mini == .zero ? 50 : mini.height)
            .opacity(1 - SheetPhase.smooth(shape, from, to))
            .offset(x: g.card.minX, y: g.card.minY)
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
    /// Al revés: visible hasta `from` y desvanecida en `to`.
    var out = false

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = SheetPhase.smooth(progress, from, to)
        content.opacity(out ? 1 - t : t)
    }
}

/// Con portada animada: lo que tarda el vídeo en llegar desde la miniatura del miniplayer a su sitio en la
/// tarjeta (va a escala, como en Apple Music).
private let flyEnd = 0.55

/// `true` = la carátula sale de la miniatura y viaja sola a su sitio (variante B, como Android): la que eligió
/// el usuario comparando las dos en su iPhone (2026-12-05, «definitivamente b es el correcto»).
/// `false` = recorrido de Apple Music: la carátula o el vídeo van desde el primer fotograma en su sitio de
/// la hoja a escala, pegados arriba a la izquierda de la tarjeta y con el texto del miniplayer encima.
private let artFromThumbnail = true

/// Avance del vuelo desde la miniatura (1 = ya en su sitio de la hoja).
private func flight(_ shape: Double) -> CGFloat {
    artFromThumbnail ? CGFloat(min(max(shape / flyEnd, 0), 1)) : 1
}

/// La carátula fija: sale de la miniatura del miniplayer (`from`, mismo sitio, tamaño y esquinas) y crece a lo
/// largo de todo el recorrido hasta su sitio en la tarjeta (`to`, en coordenadas de la hoja abierta: la
/// tarjeta grande o la carátula pequeña de la cabecera de la letra, encogida a `pause` en pausa). Como Apple
/// Music (vídeo del usuario del 2026-12-06): el tamaño de la carátula avanza casi en línea recta con la
/// tarjeta y su sitio va con ella (centrada en su ancho, o al margen izquierdo en la cabecera). Al cambiar
/// de modo vuela de un sitio al otro. Se dibuja a tamaño final y se escala (barato).
///
/// Con portada animada (`hero`) espera invisible sobre el cuadrado del vídeo, que va a escala (`HeroFly`).
struct ArtFly: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    var pause: Double
    var to: CGRect
    var corner: CGFloat
    let from: CGRect
    let mini: CGRect
    let size: CGSize
    var hero = false
    /// En la vista de carátula va centrada en la tarjeta; en la cabecera de letra/cola, al margen izquierdo.
    var centered = true

    var animatableData: AnimatablePair<SheetMotionData, AnimatablePair<AnimatablePair<Double, CGFloat>, CGRect.AnimatableData>> {
        get { AnimatablePair(AnimatablePair(AnimatablePair(progress, shape), drag), AnimatablePair(AnimatablePair(pause, corner), to.animatableData)) }
        set {
            progress = newValue.first.first.first
            shape = newValue.first.first.second
            drag = newValue.first.second
            pause = newValue.second.first.first
            corner = newValue.second.first.second
            to.animatableData = newValue.second.second
        }
    }

    /// Destino de la carátula, avance del vuelo y radio de sus esquinas al llegar.
    private func goal(_ g: SheetLayout) -> (target: CGRect, a: CGFloat, edge: CGFloat) {
        let side = max(to.width * pause, 1)
        if hero {
            return (CGRect(x: g.origin.x + (to.midX - side / 2) * g.scale,
                           y: g.origin.y + (to.midY - side / 2) * g.scale,
                           width: side * g.scale, height: side * g.scale),
                    flight(shape), max(g.cardCorner, corner * g.scale))
        }
        let box = g.content
        let midX = centered ? box.midX + (to.midX - size.width / 2) : box.minX + to.midX
        return (CGRect(x: midX - side / 2, y: box.minY + to.midY - side / 2, width: side, height: side),
                artFromThumbnail ? CGFloat(min(max(shape, 0), 1)) : 1, corner)
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: hero)
        let (target, a, edge) = goal(g)
        // Lo que la tarjeta se pasa del miniplayer al rebotar: la miniatura baja con ella.
        let below = max(g.card.minY - (mini == .zero ? g.card.minY : mini.minY), 0)
        let start = from == .zero ? target : from.offsetBy(dx: 0, dy: below)
        let rect = CGRect(x: start.minX + (target.minX - start.minX) * a,
                          y: start.minY + (target.minY - start.minY) * a,
                          width: start.width + (target.width - start.width) * a,
                          height: start.height + (target.height - start.height) * a)
        let radius = MiniPlayer.artCorner + (edge - MiniPlayer.artCorner) * a
        let k = max(rect.width / max(to.width, 1), 0.001)
        content
            .frame(width: to.width, height: to.width)
            .clipShape(RoundedRectangle(cornerRadius: radius / k, style: .continuous))
            .shadow(color: .black.opacity(0.3 * Double(a)), radius: 22 / k, y: 10 / k)
            .scaleEffect(k)
            .position(x: rect.midX, y: rect.midY)
            .frame(width: size.width, height: size.height)
    }
}

/// La portada animada: sale de la miniatura del miniplayer como el cuadrado del vídeo que coincide con la
/// carátula (`squareTop`); en el primer 55 % del recorrido el recorte crece hasta el vídeo entero (arriba con
/// smoothstep, abajo a ritmo constante) mientras llega a su sitio en la tarjeta (`SheetLayout`: su propio
/// rectángulo redondeado con margen). Desde ahí va con la tarjeta.
struct HeroFly: ViewModifier, Animatable {
    var progress: Double
    var shape: Double
    var drag: Double
    let from: CGRect
    let mini: CGRect
    let size: CGSize
    /// Borde superior del cuadrado de la carátula dentro del vídeo, en pt de la hoja abierta.
    let squareTop: CGFloat

    var animatableData: SheetMotionData {
        get { AnimatablePair(AnimatablePair(progress, shape), drag) }
        set { progress = newValue.first.first; shape = newValue.first.second; drag = newValue.second }
    }

    func body(content: Content) -> some View {
        let g = SheetLayout(progress: progress, shape: shape, drag: drag, mini: mini, size: size, hero: true)
        let w = size.width, h = size.height
        let start = from == .zero
            ? CGRect(x: g.origin.x, y: g.origin.y + squareTop * g.scale, width: w * g.scale, height: w * g.scale)
            : from.offsetBy(dx: 0, dy: max(g.card.minY - (mini == .zero ? g.card.minY : mini.minY), 0))
        let a = flight(shape)
        let s0 = start.width / max(w, 1)
        let k = max(s0 + (g.scale - s0) * a, 0.001)
        let ease = a * a * (3 - 2 * a)
        let cropTop = squareTop * (1 - ease)
        let cropBottom = (squareTop + w) + (h - squareTop - w) * a
        // El borde de arriba del recorte va de la miniatura a su sitio en la tarjeta.
        let x = start.minX + (g.origin.x - start.minX) * a
        let top = start.minY + (g.origin.y - start.minY) * a
        let radius = MiniPlayer.artCorner + (g.contentCorner - MiniPlayer.artCorner) * a
        content
            .frame(width: w, height: h, alignment: .topLeading)
            .clipShape(CropShape(top: cropTop, bottom: cropBottom, radius: radius / k))
            .scaleEffect(k, anchor: .topLeading)
            .offset(x: x, y: top - k * cropTop)
            .frame(width: w, height: h, alignment: .topLeading)
    }
}

/// Rectángulo redondeado de `top` a `bottom` a todo el ancho.
struct CropShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: CGRect(x: rect.minX, y: top, width: rect.width, height: max(bottom - top, 0)),
             cornerRadius: radius, style: .continuous)
    }
}

/// Muelle amortiguado calculado a mano: fracción que falta por recorrer a los `t` s (1 → 0; negativa si se
/// pasa). `velocity`: velocidad inicial hacia el destino, en recorridos por segundo.
enum SheetSpring {
    static func remaining(_ t: Double, response: Double, damping z: Double, velocity v0: Double) -> Double {
        let w = 2 * Double.pi / response
        if z >= 1 { return (1 + (w - v0) * t) * exp(-w * t) }
        let wd = w * (1 - z * z).squareRoot()
        return exp(-z * w * t) * (cos(wd * t) + (z * w - v0) / wd * sin(wd * t))
    }
}

/// Llama a un bloque en cada fotograma de la pantalla con el tiempo desde que empezó, hasta que devuelve
/// `true`.
final class FrameTicker: NSObject {
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var step: ((Double) -> Bool)?

    func run(_ step: @escaping (Double) -> Bool) {
        stop()
        self.step = step
        start = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        step = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        // Se calcula para cuando el fotograma salga a pantalla, no para cuando se prepara.
        let t = max(link.targetTimestamp - start, 0)
        if step?(t) ?? true { stop() }
    }
}

/// Esconde la cápsula de vidrio que iOS pone bajo el miniplayer (`tabViewBottomAccessory`) mientras la hoja la
/// sustituye: va en el fondo del miniplayer, sube por las vistas de UIKit hasta el contenedor del accesorio y
/// lo deja con alfa 0 (el contenido del miniplayer ya está escondido entonces). Se repone en el mismo momento
/// en que se quita la hoja. `found` dice si lo encontró.
struct SystemCapsuleHider: UIViewRepresentable {
    var hidden: Bool
    var found: (Bool) -> Void

    func makeUIView(context _: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context _: Context) {
        view.found = found
        view.apply(hidden)
    }

    final class Probe: UIView {
        var found: ((Bool) -> Void)?
        private weak var target: UIView?
        private var wantsHidden = false
        private var logged = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            // Solo para el registro: si iOS cambia el aspecto de la cápsula también en UIKit.
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Probe, _: UITraitCollection) in
                sheetLog.notice("cápsula (UIKit): aspecto \(self.traitCollection.userInterfaceStyle == .dark ? "oscuro" : "claro", privacy: .public)")
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        func apply(_ hide: Bool) {
            wantsHidden = hide
            if target == nil, window != nil { target = locate() }
            target?.alpha = hide ? 0 : 1
        }

        /// Se busca al aparecer el miniplayer (no al abrir la hoja): así la tarjeta sabe desde su primer
        /// fotograma si debe dejar hueco a la cápsula.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            if target == nil { target = locate() }
            if wantsHidden { target?.alpha = 0 }
            let ok = target != nil
            DispatchQueue.main.async { [found] in found?(ok) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // UIKit puede reponer el alfa al recolocar la barra: se vuelve a aplicar.
            if wantsHidden, let target, target.alpha != 0 { target.alpha = 0 }
        }

        /// El contenedor del accesorio: el antecesor más alto con «Accessory» en el nombre de su clase, sin
        /// pasar de la barra de pestañas. Si no hay, la primera vista de vidrio o efecto por encima.
        private func locate() -> UIView? {
            var chain: [String] = []
            var accessory: UIView?
            var glass: UIView?
            var v = superview
            while let cur = v, !(cur is UIWindow) {
                let name = NSStringFromClass(type(of: cur))
                chain.append(name)
                if name.range(of: "accessory", options: .caseInsensitive) != nil {
                    accessory = cur
                } else if name.contains("UITabBar") || name.contains("TabBarController") {
                    break
                }
                if glass == nil, cur is UIVisualEffectView || name.contains("Glass") { glass = cur }
                v = cur.superview
            }
            let pick = accessory ?? glass
            if !logged {
                logged = true
                sheetLog.notice("cápsula de iOS: \(pick.map { NSStringFromClass(type(of: $0)) } ?? "no encontrada", privacy: .public) · \(chain.joined(separator: " > "), privacy: .public)")
            }
            return pick
        }
    }
}
