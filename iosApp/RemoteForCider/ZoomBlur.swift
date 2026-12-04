import ObjectiveC
import QuartzCore
import os
import SwiftUI
import UIKit

/// Registro del experimento (`log show --predicate 'category == "zoom"'`).
let zoomLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "zoom")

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

    final class Probe: UIViewController {
        var onPull: (() -> Void)?
        /// La transición ya tratada: SwiftUI puede cambiarla por otra y entonces hay que repetir.
        private weak var patched: AnyObject?
        private var reported = false
        /// El controlador de la página (el que lleva la transición) y su lista.
        private weak var page: UIViewController?
        private weak var scroll: UIScrollView?
        private var pullFromTop = false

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
        }

        @objc private func pulled(_ pan: UIPanGestureRecognizer) {
            guard let scroll = pan.view as? UIScrollView else { return }
            let rest = -scroll.adjustedContentInset.top
            let offset = scroll.contentOffset.y
            switch pan.state {
            case .began:
                pullFromTop = offset <= rest + 1 && scroll.refreshControl == nil
                if pullFromTop { scroll.bouncesVertically = false }
                let from = pullFromTop
                zoomLog.notice("ZOOM lista empieza y=\(Int(offset), privacy: .public) reposo=\(Int(rest), privacy: .public) arriba=\(from, privacy: .public)")
            case .ended:
                guard pullFromTop else { return }
                pullFromTop = false
                scroll.bouncesVertically = true
                let moved = pan.translation(in: scroll).y
                let speed = pan.velocity(in: scroll).y
                // Si el cierre del sistema sí arrancó (transición con el dedo), no se toca.
                let coordinator = page?.transitionCoordinator
                let busy = coordinator?.isInteractive == true || coordinator?.initiallyInteractive == true
                let close = !busy && offset <= rest + 1 && (moved > 60 || (moved > 20 && speed > 500))
                zoomLog.notice("ZOOM lista suelta y=\(Int(offset), privacy: .public) recorrido=\(Int(moved), privacy: .public) v=\(Int(speed), privacy: .public) transición=\(busy, privacy: .public) cierra=\(close, privacy: .public)")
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
                        zoomLog.notice("ZOOM transición en \(String(describing: type(of: controller)), privacy: .public) salto=\(hops, privacy: .public) clase=\(NSStringFromClass(type(of: transition)), privacy: .public) opciones=\(found, privacy: .public)")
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
            zoomLog.notice("ZOOM sin transición; cadena=\(chain.joined(separator: " < "), privacy: .public)")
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
            if begin || now - lastLog > 0.1 {
                lastLog = now
                let x = Int(context.location.x), y = Int(context.location.y), vx = Int(v.dx), vy = Int(v.dy)
                let decided = begin, where_ = top.map { $0 ? "sí" : "no" } ?? "-"
                zoomLog.notice("ZOOM cierre x=\(x, privacy: .public) y=\(y, privacy: .public) v=\(vx, privacy: .public),\(vy, privacy: .public) sistema=\(system, privacy: .public) arriba=\(where_, privacy: .public) empieza=\(decided, privacy: .public)")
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
