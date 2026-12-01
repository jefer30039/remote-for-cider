import SwiftUI

/// Las curvas de las animaciones propias, en un solo sitio: lo mismo se mueve siempre igual.
enum Motion {
    /// Contenido que llega o cambia de alto dentro de una página (portada animada, enlace de compartir,
    /// "ver más").
    static let content = Animation.smooth(duration: 0.3)

    /// La hoja de reproducción: abrir, cerrar (botón, título, deslizar) y volver arriba tras un arrastre
    /// que no llega a cerrar.
    static let sheetOpen = Animation.smooth(duration: 0.45)
    static let sheetClose = Animation.smooth(duration: 0.35)
    static let sheetSettle = Animation.spring(response: 0.4, dampingFraction: 0.86)

    /// Avisos flotantes (biblioteca/favoritos, actualización): entran con un muelle corto de poco rebote
    /// (rigidez 300, amortiguación 0,8: el del aviso de actualización) y salen fundidos.
    static let noticeIn = Animation.interpolatingSpring(stiffness: 300, damping: 2 * 0.8 * (300.0).squareRoot())
    static let noticeOut = Animation.smooth(duration: 0.3)
    /// Un aviso que se arrastra y vuelve a su sitio.
    static let noticeSettle = Animation.spring(duration: 0.3)
}
