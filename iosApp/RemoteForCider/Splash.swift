import SwiftUI

/// Estado compartido entre la pantalla de arranque y la bienvenida: dónde está el icono de 80 pt de la
/// bienvenida (para que la nota vuele hasta él) y si ese icono debe esperar oculto.
@MainActor
@Observable
final class Splash {
    static let shared = Splash()

    /// Mientras sea true, la capa de arranque está encima de todo.
    var visible = true
    /// El icono de la bienvenida espera oculto hasta que la nota llega a él.
    var hideWelcomeIcon = true
    /// Marco del icono de la bienvenida en coordenadas de pantalla.
    var welcomeIconFrame: CGRect?
}

/// Continuación en SwiftUI de la launch screen (`UILaunchScreen`: color `LaunchBackground` e imagen
/// `LaunchNote`, centrada a su tamaño de 247 pt, el lienzo del icono completo), idéntica para que no haya
/// salto, que se quita en cuanto la app tiene contenido (nunca se alarga a propósito), como Android:
/// - Bienvenida: la nota se encoge y vuela hasta el icono de 80 pt (escala = ancho del icono / lienzo)
///   en 480 ms con curva (0.32, 0, 0.12, 1) mientras el fondo se desvanece en 380 ms; el icono aparece
///   debajo desde los 280 ms (220 ms, con su sombra) y la nota se funde al llegar.
/// - Ya emparejada: la nota crece a 1,12 y todo se desvanece en 300 ms.
/// Con "Reducir movimiento", solo el fundido.
struct SplashOverlay: View {
    let welcome: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let splash = Splash.shared

    static let canvas: CGFloat = 247

    @State private var center: CGPoint?
    @State private var scale: CGFloat = 1
    @State private var noteOpacity: Double = 1
    @State private var backgroundOpacity: Double = 1

    var body: some View {
        GeometryReader { geo in
            let start = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Color("LaunchBackground").opacity(backgroundOpacity)
                Image("LaunchNote")
                    .resizable()
                    .frame(width: Self.canvas, height: Self.canvas)
                    .scaleEffect(scale)
                    .position(center ?? start)
                    .opacity(noteOpacity)
            }
            .task { await run(start: start) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func run(start: CGPoint) async {
        // Un fotograma para que el contenido de debajo se coloque (y la bienvenida diga dónde está su icono).
        try? await Task.sleep(for: .milliseconds(16))
        if welcome, !reduceMotion {
            var waited = 0
            while splash.welcomeIconFrame == nil, waited < 30 {
                try? await Task.sleep(for: .milliseconds(16))
                waited += 1
            }
            if let target = splash.welcomeIconFrame {
                withAnimation(.timingCurve(0.32, 0, 0.12, 1, duration: 0.48)) {
                    center = CGPoint(x: target.midX, y: target.midY)
                    scale = target.width / Self.canvas
                }
                withAnimation(.easeOut(duration: 0.38)) { backgroundOpacity = 0 }
                // El recuadro del icono (con su sombra) empieza a aparecer debajo a mitad del vuelo: si
                // espera a que la nota llegue, se ve brusco (medido en Android).
                try? await Task.sleep(for: .milliseconds(280))
                withAnimation(.easeInOut(duration: 0.22)) { splash.hideWelcomeIcon = false }
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(.easeOut(duration: 0.18)) { noteOpacity = 0 }
                try? await Task.sleep(for: .milliseconds(200))
                splash.visible = false
                return
            }
        }
        splash.hideWelcomeIcon = false
        withAnimation(.easeOut(duration: 0.3)) {
            if !reduceMotion { scale = 1.12 }
            noteOpacity = 0
            backgroundOpacity = 0
        }
        try? await Task.sleep(for: .milliseconds(320))
        splash.visible = false
    }
}
