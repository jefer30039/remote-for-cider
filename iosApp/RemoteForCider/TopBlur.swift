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
        init(radius: CGFloat) {
            super.init(effect: UIBlurEffect(style: .regular))
            isUserInteractionEnabled = false
            guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
                  class_getClassMethod(filterClass, NSSelectorFromString("filterWithType:")) != nil,
                  let filter = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "variableBlur")?
                      .takeUnretainedValue() as? NSObject,
                  let backdrop = subviews.first?.layer,
                  let mask = Self.mask() else {
                topBlurLog.notice("BORDE sin desenfoque variable: solo tinte")
                effect = nil
                return
            }
            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(mask, forKey: "inputMaskImage")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            backdrop.filters = [filter]
            // Lo demás del efecto (tinte y saturación del material) no se quiere: solo el desenfoque.
            for view in subviews.dropFirst() { view.alpha = 0 }
            topBlurLog.notice("BORDE desenfoque variable puesto, capas=\(self.subviews.count, privacy: .public)")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("no se usa") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Sin esto la capa de fondo se pinta a escala 1 y el desenfoque sale pixelado.
            if let window, let backdrop = subviews.first?.layer {
                backdrop.setValue(window.screen.scale, forKey: "scale")
            }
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
