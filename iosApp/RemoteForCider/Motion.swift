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
    ///
    /// Segunda medida (2026-12-05, vídeo del usuario con Apple Music y la nuestra seguidas, miniplayer ancho
    /// con la barra sin minimizar): tras soltar, el borde de arriba sigue con la velocidad del dedo
    /// (~6000 pt/s) y llega al miniplayer sin pasarse apenas (370 → 470, 530, 596, 640, 680, 710, 734, 744,
    /// 758, 762, 770 pt a 60 fps): encaja con respuesta 0,35 y amortiguamiento 0,9 conservando la velocidad
    /// (error 4 pt; con 0,3/0,8 se pasaba 10 pt). El tamaño (ancho del vídeo dentro de la tarjeta) baja
    /// 0,88 · 0,85 · 0,81 · 0,70 · 0,58 · 0,51 · 0,43 · 0,39 · 0,29: muelle crítico de respuesta 0,4 desde
    /// quieto.
    static let sheetOpenSpring = Spring(response: 0.31, dampingRatio: 1)
    ///
    /// Tercera medida (mismo vídeo, a resolución completa y con los tiempos reales de cada fotograma, siguiendo
    /// el texto del miniplayer): el borde de arriba **sí se pasa** ~9 pt del miniplayer y vuelve despacio en
    /// ~0,2 s. Encaja con respuesta 0,36 y amortiguamiento 0,82 conservando la velocidad del dedo (error 1,2 pt;
    /// con 0,9 casi no se pasaba y el usuario lo notaba «muy rígido»). El tamaño llega con un muelle crítico de
    /// ~0,32 (la cápsula aterriza aún alta y acaba de encogerse mientras rebota).
    ///
    /// **Lo que se usa (copiado de Android, 2026-12-05, aprobado allí por el usuario «ya lo veo bien»):**
    /// posición amortiguamiento 0,8 y rigidez 439 (respuesta 0,30: se pasa el 1,5 % del recorrido y el pico
    /// llega a los 0,25 s); tamaño crítico de rigidez 400 (respuesta 0,314) desde quieto. Lo medido en Apple
    /// (0,36/0,82) se pasaba menos y era más lento: el usuario lo notaba rígido.
    ///
    /// **2026-12-06** (vídeo del usuario con Apple Music y la nuestra; «el rebote es un poco menos pronunciado»
    /// y «el vidrio no se deforma tanto»): amortiguamiento 0,8 → 0,75 (se pasa ~2,8 % del recorrido en vez de
    /// 1,5 %) y el tamaño algo más tarde (rigidez 400 → 324): la tarjeta llega más alta al miniplayer y se
    /// aplasta mientras rebota, como en Apple.
    static let sheetCloseResponse = 2 * Double.pi / 439.0.squareRoot()
    static let sheetCloseDamping = 0.75
    static let sheetCloseSizeResponse = 2 * Double.pi / 18.0
    /// Velocidad del dedo al soltar, en recorridos por segundo: como mucho 4 (Android).
    static let sheetCloseMaxVelocity = 4.0
    static let sheetSettleSpring = Spring(response: 0.4, dampingRatio: 0.86)

    /// Avisos flotantes (biblioteca/favoritos, actualización): entran con un muelle corto de poco rebote
    /// (rigidez 300, amortiguación 0,8: el del aviso de actualización) y salen fundidos.
    static let noticeIn = Animation.interpolatingSpring(stiffness: 300, damping: 2 * 0.8 * (300.0).squareRoot())
    static let noticeOut = Animation.smooth(duration: 0.3)
    /// Un aviso que se arrastra y vuelve a su sitio.
    static let noticeSettle = Animation.spring(duration: 0.3)
}
