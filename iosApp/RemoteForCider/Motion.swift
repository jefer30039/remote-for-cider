import SwiftUI

/// Las curvas de las animaciones propias, en un solo sitio: lo mismo se mueve siempre igual.
enum Motion {
    /// Contenido que llega o cambia de alto dentro de una página (portada animada, enlace de compartir,
    /// "ver más").
    static let content = Animation.smooth(duration: 0.3)

    /// La hoja de reproducción, con las curvas medidas en Apple Music para iOS 27 (vídeo del usuario,
    /// `~/cider-remote-encargos/animacion-reproductor-apple-music-ios/`). Abrir: muelle con amortiguamiento
    /// crítico de ω ≈ 20 rad/s (sin rebote, 98 % en ~0,29 s). Cerrar: algo más vivo y con un rebote
    /// pequeño (se pasa unos 12 pt del miniplayer y vuelve). `sheetSettle`: volver arriba tras un
    /// arrastre que no llega a cerrar.
    static let sheetOpen = Animation.spring(response: 0.31, dampingFraction: 1)
    /// Al cerrar, la posición (borde de arriba) y el tamaño van con muelles distintos (medido fotograma a
    /// fotograma por la sesión de Android en el vídeo del usuario): el borde de arriba se pasa ~8 pt del
    /// miniplayer y vuelve; el tamaño baja sin rebote y más tarde, así la cápsula llega aún grande y se
    /// encoge mientras rebota. Con una sola curva quedaba rígido.
    static let sheetClose = Animation.spring(response: 0.3, dampingFraction: 0.8)
    static let sheetCloseSize = Animation.spring(response: 0.31, dampingFraction: 1)
    static let sheetSettle = Animation.spring(response: 0.4, dampingFraction: 0.86)

    /// Avisos flotantes (biblioteca/favoritos, actualización): entran con un muelle corto de poco rebote
    /// (rigidez 300, amortiguación 0,8: el del aviso de actualización) y salen fundidos.
    static let noticeIn = Animation.interpolatingSpring(stiffness: 300, damping: 2 * 0.8 * (300.0).squareRoot())
    static let noticeOut = Animation.smooth(duration: 0.3)
    /// Un aviso que se arrastra y vuelve a su sitio.
    static let noticeSettle = Animation.spring(duration: 0.3)
}
