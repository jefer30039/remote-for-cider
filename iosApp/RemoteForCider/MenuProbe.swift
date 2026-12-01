#if DEBUG
import os
import QuartzCore
import UIKit

/// Sonda de menús (solo el banco de vidrio en CI, `-glassLabProbe YES`): en cada fotograma anota en el
/// registro (categoría `menu`) la geometría real de las vistas del menú del sistema —el `frame` de su
/// `layer.presentation()` en coordenadas de ventana, `cornerRadius`, escala y traslación del
/// `transform` y `opacity`— y cada toque con su fase. Así la app de Android puede copiar las curvas
/// sin depender de los pocos fotogramas del vídeo del simulador.
/// `-glassLabSlow YES`: `layer.speed = 0.1` en todas las ventanas (cámara lenta ×10).
@MainActor
final class MenuProbe: NSObject {
    static let shared = MenuProbe()
    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "menu")

    private var link: CADisplayLink?
    private var slow = false
    private var start = CACurrentMediaTime()
    private var wasVisible = false
    /// Nombres de clase de las piezas del menú (UIKit privado; varía entre versiones).
    private let markers = ["ContextMenu", "Morph", "Platter", "MenuView", "_UIMenu", "GlassMenu", "PopoverView"]
    /// Piezas fijas de la barra de navegación que también se llaman "Platter": ruido en cada fotograma.
    private let ignored = ["NavigationBarPlatter"]

    func start(tag: String, slow: Bool) {
        guard link == nil else { return }
        self.slow = slow
        start = CACurrentMediaTime()
        Self.log.notice("PROBE start tag=\(tag, privacy: .public) slow=\(slow, privacy: .public) t0=\(self.start, privacy: .public)")
        UIWindow.swizzleSendEvent()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime() - start
        if slow { for w in windows where w.layer.speed != 0.1 { w.layer.speed = 0.1 } }
        var lines: [String] = []
        for (wi, window) in windows.enumerated() {
            collect(window, window: wi, into: &lines)
        }
        if !lines.isEmpty {
            wasVisible = true
            Self.log.notice("F t=\(String(format: "%.4f", now), privacy: .public) n=\(lines.count, privacy: .public) \(lines.joined(separator: " | "), privacy: .public)")
        } else if wasVisible {
            wasVisible = false
            Self.log.notice("F t=\(String(format: "%.4f", now), privacy: .public) n=0 (menú fuera)")
        }
    }

    /// Las piezas del menú, sin bajar dentro de una ya anotada salvo un nivel (contenedor y panel).
    private func collect(_ view: UIView, window: Int, into lines: inout [String], depth: Int = 0, insideMatch: Int = 0) {
        guard lines.count < 24 else { return }
        let name = String(describing: type(of: view))
        if ignored.contains(where: { name.contains($0) }) { return }
        let match = markers.contains { name.contains($0) }
        if match {
            let layer = view.layer.presentation() ?? view.layer
            let r = layer.convert(layer.bounds, to: nil)
            let t = layer.transform
            lines.append(String(format: "w%d %@ x=%.1f y=%.1f w=%.1f h=%.1f r=%.1f sx=%.3f sy=%.3f tx=%.1f ty=%.1f a=%.3f",
                                window, name, r.minX, r.minY, r.width, r.height, layer.cornerRadius, t.m11, t.m22, t.m41, t.m42, layer.opacity))
        }
        let nextInside = match ? insideMatch + 1 : insideMatch
        guard nextInside < 3, depth < 40 else { return }
        for sub in view.subviews where !sub.isHidden {
            collect(sub, window: window, into: &lines, depth: depth + 1, insideMatch: nextInside)
        }
    }

    nonisolated static func touch(_ event: UIEvent) {
        guard let touches = event.allTouches, !touches.isEmpty else { return }
        let now = CACurrentMediaTime()
        MainActor.assumeIsolated {
            let t = now - shared.start
            for touch in touches {
                let p = touch.location(in: nil)
                let phase: String
                switch touch.phase {
                case .began: phase = "began"
                case .moved: phase = "moved"
                case .stationary: phase = "stationary"
                case .ended: phase = "ended"
                case .cancelled: phase = "cancelled"
                default: phase = "other"
                }
                log.notice("T t=\(String(format: "%.4f", t), privacy: .public) \(phase, privacy: .public) x=\(String(format: "%.1f", p.x), privacy: .public) y=\(String(format: "%.1f", p.y), privacy: .public)")
            }
        }
    }
}

extension UIWindow {
    private static var swizzled = false

    /// Registra cada evento de toque de todas las ventanas (también las de los menús) antes de entregarlo.
    static func swizzleSendEvent() {
        guard !swizzled,
              let original = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let probe = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.probe_sendEvent(_:))) else { return }
        method_exchangeImplementations(original, probe)
        swizzled = true
    }

    @objc func probe_sendEvent(_ event: UIEvent) {
        if event.type == .touches { MenuProbe.touch(event) }
        probe_sendEvent(event)  // tras el intercambio, es el sendEvent original
    }
}
#endif
