import SwiftUI
import UIKit

/// En el iPhone la app va siempre en vertical; solo la hoja de reproducción gira a horizontal, como Apple Music.
/// El Info.plist declara las tres orientaciones y este delegado las restringe a vertical salvo con la hoja abierta.
/// En el iPad, todas (como hasta ahora).
@MainActor
enum OrientationGate {
    /// La hoja está abierta del todo: el iPhone puede girar a horizontal.
    static var landscapeAllowed = false {
        didSet { if landscapeAllowed != oldValue { refresh() } }
    }

    static var mask: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return landscapeAllowed ? .allButUpsideDown : .portrait
    }

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// La pantalla está ahora en horizontal (en el iPhone solo puede pasar con la hoja abierta).
    static var isLandscape: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        return scene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false
    }

    /// Avisa a los controladores de que la máscara cambió: al quitar el horizontal, el sistema vuelve a vertical.
    private static func refresh() {
        guard let scene else { return }
        for window in scene.windows {
            var vc = window.rootViewController
            while let current = vc {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                vc = current.presentedViewController
            }
        }
    }

    /// Pasa a vertical y llama a `done` cuando la pantalla ya ha girado (o al cabo de 1 s, pase lo que pase).
    static func toPortrait(then done: @escaping @MainActor () -> Void) {
        landscapeAllowed = false
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                if !isLandscape { break }
            }
            // La orientación cambia al EMPEZAR el giro del sistema (~0,3–0,4 s): si la hoja se recoge ya,
            // lo que se ve girar es la página de debajo. Se espera a que el giro termine (aviso de Android).
            try? await Task.sleep(for: .milliseconds(420))
            done()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { OrientationGate.mask }
    }
}
