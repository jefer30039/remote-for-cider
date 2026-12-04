import ObjectiveC
import os
import SwiftUI
import UIKit

private let topBlurLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "borde")

/// Desenfoque progresivo de lo que hay detrás: fuerte arriba y nada abajo, sin tinte. Es lo que hace el
/// borde de desplazamiento del sistema bajo la barra; se usa en `PageTopShade` porque el del sistema aparece
/// de golpe al acabar la apertura de la página (el usuario pidió conservar el desenfoque, 2026-12-03).
///
/// UIKit no ofrece un desenfoque de radio variable: se pone el filtro `variableBlur` de Core Animation
/// (no público, con una imagen de máscara) en la capa de fondo de un `UIVisualEffectView`, como hace el
/// paquete VariableBlur de nikstar (MIT). Si algo de eso no existe en esta versión de iOS, la vista se queda
/// sin efecto (transparente) y la sombra solo tiñe.
struct TopBlur: UIViewRepresentable {
    var radius: CGFloat = 14

    func makeUIView(context: Context) -> BlurView { BlurView(radius: radius) }
    func updateUIView(_ view: BlurView, context: Context) {}

    final class BlurView: UIVisualEffectView {
        /// El filtro de radio variable; `nil` si esta versión de iOS no lo tiene.
        private var filter: NSObject?

        init(radius: CGFloat) {
            super.init(effect: UIBlurEffect(style: .regular))
            isUserInteractionEnabled = false
            guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
                  class_getClassMethod(filterClass, NSSelectorFromString("filterWithType:")) != nil,
                  let filter = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "variableBlur")?
                      .takeUnretainedValue() as? NSObject,
                  subviews.first != nil,
                  let mask = Self.mask() else {
                topBlurLog.notice("BORDE sin desenfoque variable: solo tinte")
                effect = nil
                return
            }
            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(mask, forKey: "inputMaskImage")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            self.filter = filter
            restore()
            topBlurLog.notice("BORDE desenfoque variable puesto, capas=\(self.subviews.count, privacy: .public)")
            // iOS rehace el efecto por su cuenta cuando cambia el aspecto claro/oscuro, y lo cambia dos veces
            // cada vez que la app pasa a segundo plano (para sus capturas): volvía el material entero, un
            // bloque gris oscuro desenfocado por igual y cortado en recto (lo vio el usuario, 2026-12-04).
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: BlurView, _: UITraitCollection) in
                view.restoreSoon()
            }
            NotificationCenter.default.addObserver(self, selector: #selector(restoreSoon),
                                                   name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("no se usa") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            restore()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            restore()
        }

        /// Sin llamar a `super`, como el paquete VariableBlur: ahí es donde el efecto se rehacía.
        override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
            restoreSoon()
        }

        /// Después de que iOS termine lo suyo (y otra vez un poco más tarde, por si lo rehace al volver).
        @objc private func restoreSoon() {
            restore()
            DispatchQueue.main.async { [weak self] in self?.restore() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.restore() }
        }

        /// Deja la vista como hace falta: solo la capa de fondo, con el filtro de radio variable y a la
        /// escala de la pantalla (sin eso se pinta a escala 1 y sale pixelada); el tinte y la saturación
        /// del material, ocultos. No hace nada si ya está así.
        private func restore() {
            guard let filter, let backdrop = subviews.first?.layer else { return }
            let current = backdrop.filters ?? []
            let kind = (current.first as? NSObject).flatMap { item -> String? in
                item.responds(to: NSSelectorFromString("type")) ? item.value(forKey: "type") as? String : nil
            }
            if current.count != 1 || kind != "variableBlur" {
                backdrop.filters = [filter]
                topBlurLog.notice("BORDE filtro repuesto (había \(current.count, privacy: .public): \(kind ?? "-", privacy: .public))")
            }
            for view in subviews.dropFirst() where view.alpha != 0 { view.alpha = 0 }
            if let window { backdrop.setValue(window.screen.scale, forKey: "scale") }
        }

        /// Máscara del filtro: opaca arriba (radio completo) y transparente abajo (sin desenfoque), con
        /// curva suave para que no se vea dónde acaba.
        private static func mask() -> CGImage? {
            let size = CGSize(width: 8, height: 128)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let steps = 16
                var colors: [CGColor] = []
                var locations: [CGFloat] = []
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    let s = t * t * (3 - 2 * t)
                    colors.append(UIColor.black.withAlphaComponent(1 - s).cgColor)
                    locations.append(t)
                }
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return }
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            return image.cgImage
        }
    }
}
