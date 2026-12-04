import ObjectiveC
import QuartzCore
import os
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Registro del experimento (`log show --predicate 'category == "zoom"'`).
let zoomLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "zoom")

/// Lo mismo, guardado en memoria para leerlo en un iPhone sin Mac: Acerca de › mantener pulsado el icono
/// (`GestureLogView`). El usuario prueba el gesto, copia el registro y lo pega en el chat.
@MainActor
enum GestureLog {
    private(set) static var lines: [String] = []

    static func add(_ text: String) {
        zoomLog.notice("ZOOM \(text, privacy: .public)")
        let seconds = CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)
        lines.append(String(format: "%07.2f ", seconds) + text)
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
    }

    static func clear() { lines.removeAll() }
}

/// El registro de gestos, con un botón para copiarlo. Pantalla oculta de diagnóstico: sin traducir.
struct GestureLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = GestureLog.lines.joined(separator: "\n")
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: text.isEmpty ? "(empty)" : text)
                    .font(.system(size: 10, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .navigationTitle(Text(verbatim: "Gesture Log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        GestureLog.clear()
                        text = ""
                    } label: { Text(verbatim: "Clear") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: { Text(verbatim: copied ? "Copied" : "Copy") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(.appAccent)
    }
}

/// Puerta del cierre deslizando hacia abajo. El cierre con el dedo del sistema (la página se encoge siguiendo
/// al dedo) y el arrastre de la lista compiten por el mismo gesto; cuando gana la lista la página se queda
/// quieta y solo se cierra al soltar (lo vio el usuario en su iPhone 11: casi siempre desde la portada o el
/// título, casi nunca desde las canciones). Esta pieza va en la lista y la lista tiene que esperar a que
/// falle: si el gesto empieza con la lista arriba del todo y va hacia abajo, la retiene un momento para que
/// el cierre del sistema arranque sin competencia; en cualquier otro caso falla enseguida y la lista se
/// desplaza como siempre. Nunca reconoce nada: solo retiene.
final class TopPullGate: UIGestureRecognizer {
    /// La lista está arriba del todo y la página se puede cerrar tirando.
    var canHold: () -> Bool = { false }
    /// El cierre del sistema ha arrancado desde ese instante.
    var systemBegan: (CFTimeInterval) -> Bool = { _ in false }
    /// Se soltó mientras retenía: recorrido y velocidad hacia abajo, y si el sistema había arrancado.
    var onRelease: ((CGFloat, CGFloat, Bool) -> Void)?
    /// Diagnóstico: cada toque que ve la puerta (para anotar cómo cambian los gestos del sistema).
    var onEvent: ((String) -> Void)?
    /// Diagnóstico (`-demoNoGate YES`): no retiene ni decide nada, solo mira; la lista no la espera.
    var passive = false

    /// Lo que espera al sistema antes de devolverle el gesto a la lista.
    private static let patience: TimeInterval = 0.25
    private var origin = CGPoint.zero
    private var began: CFTimeInterval = 0
    private var tracking = false
    private var decided = false
    private var holding = false
    private var samples: [(point: CGPoint, time: CFTimeInterval)] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }
        let fingers = event.touches(for: self)?.count ?? touches.count
        guard fingers == 1, !tracking, canHold(), let touch = touches.first else {
            state = .failed
            return
        }
        tracking = true
        origin = touch.location(in: nil)
        began = CACurrentMediaTime()
        samples = [(origin, began)]
        onEvent?("toca x=\(Int(origin.x)) y=\(Int(origin.y))")
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, tracking, let touch = touches.first else { return }
        let point = touch.location(in: nil)
        let now = CACurrentMediaTime()
        samples.append((point, now))
        while samples.count > 2, now - samples[0].time > 0.1 { samples.removeFirst() }
        onEvent?("mueve \(Int(point.y - origin.y)) pt a los \(Int((now - began) * 1000)) ms")
        guard !decided, !passive else { return }
        let dx = point.x - origin.x, dy = point.y - origin.y
        guard hypot(dx, dy) >= 8 else { return }
        decided = true
        guard dy > 0, abs(dy) > abs(dx) else {
            state = .failed
            return
        }
        holding = true
        GestureLog.add("puerta retiene desde x=\(Int(origin.x)) y=\(Int(origin.y))")
        perform(#selector(expire), with: nil, afterDelay: Self.patience)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible else { return }
        onEvent?("suelta a los \(Int((CACurrentMediaTime() - began) * 1000)) ms")
        guard holding, let first = samples.first, let last = samples.last else {
            state = .failed
            return
        }
        let moved = last.point.y - origin.y
        let span = last.time - first.time
        let speed = span > 0.001 ? (last.point.y - first.point.y) / span : 0
        let system = systemBegan(began)
        state = .failed
        onRelease?(moved, speed, system)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    override func reset() {
        super.reset()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(expire), object: nil)
        tracking = false
        decided = false
        holding = false
        samples = []
    }

    /// El sistema no arrancó a tiempo: la lista recupera el gesto (y, al soltar, cierra la red de seguridad).
    @objc private func expire() {
        guard state == .possible, holding, !systemBegan(began) else { return }
        GestureLog.add("puerta suelta la lista: el sistema no arrancó en \(Int(Self.patience * 1000)) ms")
        state = .failed
    }
}

/// Diagnóstico (`-demoGestureSpy YES`): se pone de delegado del gesto de cierre del sistema, le pasa todo
/// al delegado de verdad y anota lo que este contesta, para saber quién dice que no cuando el cierre con el
/// dedo no arranca. Nunca cambia una respuesta.
final class DismissSpy: NSObject, UIGestureRecognizerDelegate {
    /// El delegado de verdad, alcanzable también desde los métodos de `NSObject` (sin aislamiento).
    final class Box: @unchecked Sendable {
        weak var object: NSObject?
    }

    let box = Box()
    weak var real: UIGestureRecognizerDelegate?
    private var told = Set<String>()

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return box.object?.responds(to: aSelector) ?? false
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        box.object
    }

    private func name(_ recognizer: UIGestureRecognizer) -> String {
        String(NSStringFromClass(type(of: recognizer)).suffix(40))
    }

    private func once(_ text: String) {
        guard told.insert(text).inserted else { return }
        GestureLog.add("espía: \(text)")
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let answer = real?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
        var extra = ""
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: nil), t = pan.translation(in: nil)
            extra = " recorrido=\(Int(t.x)),\(Int(t.y)) v=\(Int(v.x)),\(Int(v.y))"
        }
        GestureLog.add("espía: ¿empieza? \(answer)\(extra)")
        return answer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let answer = real?.gestureRecognizer?(gestureRecognizer, shouldReceive: touch) ?? true
        if !answer { GestureLog.add("espía: no recibe el toque") }
        return answer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let answer = real?.gestureRecognizer?(gestureRecognizer, shouldRecognizeSimultaneouslyWith: other) ?? false
        once("a la vez que \(name(other)) = \(answer)")
        return answer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        let answer = real?.gestureRecognizer?(gestureRecognizer, shouldRequireFailureOf: other) ?? false
        if answer { once("espera a que falle \(name(other))") }
        return answer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        let answer = real?.gestureRecognizer?(gestureRecognizer, shouldBeRequiredToFailBy: other) ?? false
        if answer { once("\(name(other)) espera a que falle este") }
        return answer
    }
}

/// EXPERIMENTO (pedido del usuario, 2026-12-03): desenfocar la página de atrás durante el zoom del sistema,
/// como hace la app de Android. Apple Music no lo hace y SwiftUI no lo ofrece: `navigationTransition(.zoom)`
/// no tiene opciones. UIKit sí (`UIViewController.Transition.ZoomOptions.dimmingVisualEffect`), así que esta
/// pieza, colocada dentro de la página de destino, sube por sus controladores hasta el que lleva la
/// transición que puso SwiftUI y le busca las opciones por dentro (no hay acceso público a ellas).
/// Si no las encuentra no cambia nada y deja en el registro la forma de la clase para saber por qué.
struct ZoomBlur: UIViewControllerRepresentable {
    /// Cierra la página. Con él, deslizar hacia abajo estando arriba del todo siempre la cierra (álbumes,
    /// playlists y artistas); sin él no se toca ese gesto (en las listas, tirar hacia abajo las actualiza).
    var onPull: (() -> Void)? = nil

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.onPull = onPull
        return probe
    }

    func updateUIViewController(_ controller: Probe, context: Context) {
        controller.onPull = onPull
        controller.apply()
    }

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        var onPull: (() -> Void)?
        /// La transición ya tratada: SwiftUI puede cambiarla por otra y entonces hay que repetir.
        private weak var patched: AnyObject?
        private var reported = false
        /// El controlador de la página (el que lleva la transición) y su lista.
        private weak var page: UIViewController?
        private weak var scroll: UIScrollView?
        private var pullFromTop = false
        /// Retiene el arrastre de la lista para que el cierre con el dedo del sistema arranque (`TopPullGate`).
        private lazy var gate: TopPullGate = {
            let gate = TopPullGate(target: nil, action: nil)
            gate.delegate = self
            gate.canHold = { [weak self, weak gate] in
                guard let self, self.onPull != nil, let scroll = gate?.view as? UIScrollView else { return false }
                return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1 && scroll.refreshControl == nil
            }
            gate.systemBegan = { since in ZoomBlurPatch.lastBegin > since }
            gate.onRelease = { [weak self] moved, speed, system in self?.released(moved: moved, speed: speed, system: system) }
            gate.onEvent = { [weak self] what in self?.snapshot(what) }
            gate.passive = Probe.noGate
            return gate
        }()
        /// Diagnóstico: sin puerta (como antes de ella) y con el espía en el gesto de cierre del sistema.
        private static let noGate = UserDefaults.standard.bool(forKey: "demoNoGate")
        private static let spyOn = UserDefaults.standard.bool(forKey: "demoGestureSpy")
        /// Los gestos cuyo estado se anota mientras dura un toque.
        private struct Watched {
            let name: String
            weak var recognizer: UIGestureRecognizer?
        }
        private var watched: [Watched] = []
        private var lastStates = ""
        private var spies: [DismissSpy] = []
        /// Cuándo cerró la puerta por última vez: el arrastre de la lista, que llega después, no repite.
        private var gateClosed: CFTimeInterval = 0
        private var dumped = false

        override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
            report()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(pulled(_:)))
            scroll?.bouncesVertically = true
            scroll = nil
        }

        /// Red de seguridad del cierre deslizando: el sistema solo empieza su cierre con el dedo algunas veces
        /// (con gestos rápidos, o justo después de abrir la página, gana el desplazamiento y la portada bajaba
        /// con el rebote). Se mira el arrastre de la lista: si empieza arriba del todo, ese gesto no rebota
        /// (la página se queda quieta) y, si al soltar ha bajado lo bastante, la página se cierra.
        private func watchPull() {
            guard onPull != nil, scroll == nil,
                  let root = page?.viewIfLoaded, let found = ZoomBlurPatch.mainScroll(in: root) else { return }
            scroll = found
            found.panGestureRecognizer.addTarget(self, action: #selector(pulled(_:)))
            if gate.view !== found {
                gate.view?.removeGestureRecognizer(gate)
                found.addGestureRecognizer(gate)
                if !Self.noGate { found.panGestureRecognizer.require(toFail: gate) }
            }
            listRecognizers(found)
        }

        private static func stateName(_ state: UIGestureRecognizer.State) -> String {
            switch state {
            case .possible: return "posible"
            case .began: return "empieza"
            case .changed: return "sigue"
            case .ended: return "acaba"
            case .cancelled: return "cancelado"
            case .failed: return "falla"
            default: return "?"
            }
        }

        /// Anota el estado de los gestos vigilados si cambió desde la última vez.
        private func snapshot(_ what: String) {
            if what.hasPrefix("toca") {
                lastStates = ""
                GestureLog.add("puerta \(what)")
            }
            let text = watched.map { item in "\(item.name)=\(item.recognizer.map { Self.stateName($0.state) } ?? "-")" }
                .joined(separator: " ")
            if text != lastStates {
                lastStates = text
                GestureLog.add("estados (\(what)): \(text)")
            }
            if what.hasPrefix("suelta") {
                DispatchQueue.main.async { [weak self] in self?.snapshot("después") }
            }
        }

        /// La puerta no reconoce nada, así que no estorba a ningún otro gesto ni ellos a ella.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// Se soltó el dedo con la lista retenida: si el cierre del sistema no arrancó, cierra la página aquí
        /// (un gesto corto y rápido acaba antes de que el sistema pueda seguirlo).
        private func released(moved: CGFloat, speed: CGFloat, system: Bool) {
            let coordinator = page?.transitionCoordinator
            let busy = system || coordinator?.isInteractive == true || coordinator?.initiallyInteractive == true
            let close = !busy && (moved > 60 || (moved > 20 && speed > 500))
            GestureLog.add("puerta suelta recorrido=\(Int(moved)) v=\(Int(speed)) sistema=\(system) transición=\(busy) cierra=\(close)")
            guard close else { return }
            gateClosed = CACurrentMediaTime()
            onPull?()
        }

        /// Una vez por página: los gestos que hay desde la lista hacia arriba, para saber cuál es el del sistema.
        private func listRecognizers(_ scroll: UIScrollView) {
            guard !dumped else { return }
            dumped = true
            GestureLog.add("página nueva: puerta=\(!Self.noGate) espía=\(Self.spyOn)")
            watched = [Watched(name: "lista", recognizer: scroll.panGestureRecognizer)]
            var view: UIView? = scroll
            var depth = 0
            while let current = view, depth < 16 {
                for recognizer in current.gestureRecognizers ?? [] where recognizer !== gate {
                    let owner = String(NSStringFromClass(type(of: current)).suffix(34))
                    let kind = String(NSStringFromClass(type(of: recognizer)).suffix(46))
                    let delegate = recognizer.delegate.map { " d=" + String(String(describing: type(of: $0 as AnyObject)).suffix(30)) } ?? ""
                    let pan = recognizer is UIPanGestureRecognizer ? " (pan)" : ""
                    GestureLog.add("gesto[\(depth)] \(owner) · \(kind)\(pan)\(recognizer.isEnabled ? "" : " (apagado)")\(delegate)")
                    // Los del cierre de la página: deslizar el contenido, pellizcar y el borde.
                    let label: String? = kind.contains("ContentSwipeDismiss") ? "cierre"
                        : delegate.contains("PinchDismiss") ? "pellizco"
                        : delegate.contains("EdgePanDismiss") ? "borde" : nil
                    guard let label else { continue }
                    watched.append(Watched(name: label, recognizer: recognizer))
                    if Self.spyOn, label == "cierre", let real = recognizer.delegate, !(real is DismissSpy) {
                        let spy = DismissSpy()
                        spy.real = real
                        spy.box.object = real as? NSObject
                        spies.append(spy)
                        recognizer.delegate = spy
                    }
                }
                view = current.superview
                depth += 1
            }
        }

        @objc private func pulled(_ pan: UIPanGestureRecognizer) {
            guard let scroll = pan.view as? UIScrollView else { return }
            let rest = -scroll.adjustedContentInset.top
            let offset = scroll.contentOffset.y
            switch pan.state {
            case .began:
                snapshot("lista empieza")
                pullFromTop = offset <= rest + 1 && scroll.refreshControl == nil
                if pullFromTop { scroll.bouncesVertically = false }
                GestureLog.add("lista empieza en y=\(Int(pan.location(in: nil).y)) desplazada=\(Int(offset - rest)) arriba=\(pullFromTop)")
            case .ended:
                guard pullFromTop else { return }
                pullFromTop = false
                scroll.bouncesVertically = true
                let moved = pan.translation(in: scroll).y
                let speed = pan.velocity(in: scroll).y
                // Si el cierre del sistema sí arrancó (transición con el dedo), no se toca.
                let coordinator = page?.transitionCoordinator
                let busy = coordinator?.isInteractive == true || coordinator?.initiallyInteractive == true
                let again = CACurrentMediaTime() - gateClosed < 0.6
                let close = !busy && !again && offset <= rest + 1 && (moved > 60 || (moved > 20 && speed > 500))
                GestureLog.add("lista suelta recorrido=\(Int(moved)) v=\(Int(speed)) transición=\(busy) cierra=\(close)")
                if close { onPull?() }
            case .cancelled, .failed:
                if pullFromTop { scroll.bouncesVertically = true }
                pullFromTop = false
            default:
                break
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            apply()
        }

        func apply() {
            var node = parent
            var hops = 0
            while let controller = node, hops < 12 {
                if let transition = controller.preferredTransition {
                    page = controller
                    watchPull()
                    if patched !== transition {
                        patched = transition
                        let found = ZoomBlurPatch.patch(transition, page: controller, force: onPull != nil)
                        GestureLog.add("transición en \(String(describing: type(of: controller))) salto=\(hops) clase=\(NSStringFromClass(type(of: transition))) opciones=\(found)")
                        if !found { ZoomBlurPatch.describe(transition) }
                    }
                    return
                }
                node = controller.parent
                hops += 1
            }
        }

        /// Una vez por página, si no apareció ninguna transición: la cadena de controladores, para ver dónde mirar.
        private func report() {
            guard !reported, patched == nil else { return }
            reported = true
            var chain: [String] = []
            var node = parent
            while let controller = node, chain.count < 12 {
                chain.append(String(String(describing: type(of: controller)).prefix(60)) + (controller.preferredTransition == nil ? "" : "*"))
                node = controller.parent
            }
            GestureLog.add("sin transición; cadena=\(chain.joined(separator: " < "))")
        }
    }
}

@MainActor
enum ZoomBlurPatch {
    private typealias Options = UIViewController.Transition.ZoomOptions

    /// Desenfoque puro (sin el tinte de los materiales) si UIKit lo tiene; si no, el material más fino.
    private static let effect: UIBlurEffect = {
        let selector = NSSelectorFromString("effectWithBlurRadius:")
        let cls: AnyClass = UIBlurEffect.self
        if let method = class_getClassMethod(cls, selector) {
            typealias Make = @convention(c) (AnyClass, Selector, CGFloat) -> AnyObject?
            let make = unsafeBitCast(method_getImplementation(method), to: Make.self)
            if let effect = make(cls, selector, 20) as? UIBlurEffect {
                zoomLog.notice("ZOOM efecto=radio 20")
                return effect
            }
        }
        zoomLog.notice("ZOOM efecto=material")
        return UIBlurEffect(style: .systemUltraThinMaterial)
    }()

    /// Pone el desenfoque en las opciones de zoom que haya dentro de `transition`. `false` si no hay.
    static func patch(_ transition: AnyObject, page: UIViewController, force: Bool) -> Bool {
        var seen = Set<ObjectIdentifier>()
        return patch(transition, page: page, force: force, depth: 0, seen: &seen)
    }

    private static var dismissKey: UInt8 = 0
    private static var lastLog: CFTimeInterval = 0
    /// Última vez que se aceptó empezar el cierre con el dedo (lo mira `TopPullGate`).
    private(set) static var lastBegin: CFTimeInterval = 0

    /// El desenfoque y, una sola vez por objeto de opciones, la regla de cuándo empieza el cierre con el dedo.
    private static func configure(_ options: Options, page: UIViewController, force: Bool) {
        options.dimmingVisualEffect = effect
        guard objc_getAssociatedObject(options, &dismissKey) == nil else { return }
        objc_setAssociatedObject(options, &dismissKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        // Cerrar deslizando hacia abajo: el sistema solo lo empieza algunas veces (el usuario lo notó en
        // álbumes y playlists). Con `force` se acepta siempre que el gesto vaya hacia abajo y la página esté
        // arriba del todo; lo demás se deja como lo decida el sistema.
        let original = options.interactiveDismissShouldBegin
        options.interactiveDismissShouldBegin = { [weak page] context in
            let system = original?(context) ?? context.willBegin
            let v = context.velocity
            var begin = system
            var top: Bool?
            if force, !system, v.dy > 0, abs(v.dy) > abs(v.dx), let view = page?.viewIfLoaded {
                top = atTop(view)
                begin = top == true
            }
            let now = CACurrentMediaTime()
            if begin { lastBegin = now }
            if begin || now - lastLog > 0.1 {
                lastLog = now
                let x = Int(context.location.x), y = Int(context.location.y), vx = Int(v.dx), vy = Int(v.dy)
                let where_ = top.map { $0 ? "sí" : "no" } ?? "-"
                GestureLog.add("cierre del sistema x=\(x) y=\(y) v=\(vx),\(vy) sistema=\(system) arriba=\(where_) empieza=\(begin)")
            }
            return begin
        }
    }

    /// La lista principal de la página: la primera a casi todo el ancho y más de media pantalla de alto.
    static func mainScroll(in root: UIView) -> UIScrollView? {
        var queue = [root]
        var index = 0
        while index < queue.count, index < 400 {
            let view = queue[index]
            index += 1
            if let scroll = view as? UIScrollView, scroll.bounds.width >= root.bounds.width * 0.9,
               scroll.bounds.height >= root.bounds.height * 0.5 {
                return scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// La lista principal está arriba del todo (o no hay lista).
    private static func atTop(_ root: UIView) -> Bool {
        guard let scroll = mainScroll(in: root) else { return true }
        return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
    }

    private static func patch(_ object: AnyObject, page: UIViewController, force: Bool, depth: Int, seen: inout Set<ObjectIdentifier>) -> Bool {
        guard seen.insert(ObjectIdentifier(object)).inserted else { return false }
        if let options = object as? Options {
            configure(options, page: page, force: force)
            return true
        }
        var found = false
        var cls: AnyClass? = object_getClass(object)
        while let current = cls, current != NSObject.self {
            var count: UInt32 = 0
            if let ivars = class_copyIvarList(current, &count) {
                for index in 0..<Int(count) {
                    let ivar = ivars[index]
                    // Solo ivars de objeto con su clase declarada (`@"Clase"`): ni bloques (`@?`) ni escalares.
                    guard let raw = ivar_getTypeEncoding(ivar) else { continue }
                    let encoding = String(cString: raw)
                    guard encoding.hasPrefix("@\"") else { continue }
                    let value: AnyObject? = object_getIvar(object, ivar).map { $0 as AnyObject }
                    if let options = value as? Options {
                        configure(options, page: page, force: force)
                        found = true
                    } else if value == nil, encoding.contains("ZoomTransitionOptions") {
                        // SwiftUI no pasó opciones: se le ponen unas nuevas.
                        let options = Options()
                        configure(options, page: page, force: force)
                        object_setIvarWithStrongDefault(object, ivar, options)
                        found = true
                    } else if let value, depth < 2, encoding.contains("Transition") || encoding.contains("Zoom") {
                        if patch(value, page: page, force: force, depth: depth + 1, seen: &seen) { found = true }
                    }
                }
                free(ivars)
            }
            cls = class_getSuperclass(current)
        }
        return found
    }

    /// La forma de la clase (ivars y métodos), al registro: para saber dónde guarda UIKit las opciones.
    static func describe(_ object: AnyObject) {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls, current != NSObject.self {
            var names: [String] = []
            var count: UInt32 = 0
            if let ivars = class_copyIvarList(current, &count) {
                for index in 0..<Int(count) {
                    let name = ivar_getName(ivars[index]).map { String(cString: $0) } ?? "?"
                    let encoding = ivar_getTypeEncoding(ivars[index]).map { String(cString: $0) } ?? ""
                    names.append("\(name):\(encoding)")
                }
                free(ivars)
            }
            emit("ivars", NSStringFromClass(current), names)
            names = []
            if let methods = class_copyMethodList(current, &count) {
                for index in 0..<Int(count) { names.append(NSStringFromSelector(method_getName(methods[index]))) }
                free(methods)
            }
            emit("métodos", NSStringFromClass(current), names)
            cls = class_getSuperclass(current)
        }
    }

    /// En trozos: el registro corta los mensajes largos.
    private static func emit(_ kind: String, _ cls: String, _ names: [String]) {
        var start = 0
        repeat {
            let part = names[start..<min(start + 8, names.count)].joined(separator: " ")
            zoomLog.notice("ZOOM \(kind, privacy: .public) \(cls, privacy: .public): \(part, privacy: .public)")
            start += 8
        } while start < names.count
    }
}
