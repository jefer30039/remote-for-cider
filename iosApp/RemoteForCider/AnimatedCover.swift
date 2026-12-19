import AVFoundation
import Shared
import SwiftUI
import UIKit

/// Portada animada de la canción que suena (`editorialVideo.motionTallVideo3x4`, HLS público de Apple)
/// y su fotograma fijo (`previewFrame`: coincide con el primer fotograma, así que sirve de espera sin
/// salto). Se consulta al cambiar de canción, no al abrir la hoja, para que al abrirla ya esté.
@MainActor
@Observable
final class AnimatedCovers {
    struct Hero: Equatable {
        let video: URL
        let preview: URL?
        /// Vídeo cuadrado (1:1) y su fotograma fijo, para la pantalla de bloqueo.
        var squareVideo: URL?
        var squarePreview: URL?
        /// Fotograma fijo descargado (mientras no está, la hoja usa la tarjeta de siempre).
        var image: UIImage?
        /// Altura (fracción del ancho, desde arriba) del cuadrado del vídeo que coincide con la carátula fija.
        var squareTop: Double?
        /// La franja de abajo del fotograma es clara (luminancia > 0,5): la hoja lleva un velo extra.
        var lightBottom = false
    }

    /// Lo que hay para la canción actual (`nil`: no tiene o aún no se sabe).
    private(set) var current: Hero? {
        didSet { if current != oldValue { onChange?(current) } }
    }
    /// Avisa al reproductor del sistema (pantalla de bloqueo) cuando cambia la portada animada.
    @ObservationIgnored var onChange: ((Hero?) -> Void)?
    @ObservationIgnored private var currentId: String?
    @ObservationIgnored private var currentArtwork: String?
    /// Lo sabido de cada canción, **sin la imagen** (URLs y medidas): pesa poco y puede crecer.
    @ObservationIgnored private var known: [String: Hero?] = [:]
    /// Los fotogramas fijos (1200 × 1600, varios MB decodificados), solo los últimos y por URL: las
    /// canciones de un álbum comparten el suyo. Antes se guardaba uno por canción y sin límite, y la app
    /// vive horas en segundo plano.
    @ObservationIgnored private let frames: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 3
        return cache
    }()
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Ancho con que se pide el fotograma fijo (3:4).
    private static let previewPx: Int32 = 1200

    func track(_ catalogId: String?, artwork: Shared.Artwork?, api: CiderApi?) {
        #if DEBUG
        // `-demoNoAnimatedCover YES`: la hoja con la carátula fija (la canción de demostración tiene portada animada).
        if UserDefaults.standard.bool(forKey: "demoNoAnimatedCover") { current = nil; return }
        #endif
        guard catalogId != currentId else { return }
        // Misma carátula que la canción anterior (el mismo álbum): casi siempre es el mismo vídeo. Se deja
        // el que hay hasta saberlo, en vez de fundir a la tarjeta y volver (y de reiniciar el vídeo).
        let sameArtwork = artwork?.url != nil && artwork?.url == currentArtwork
        currentId = catalogId
        currentArtwork = artwork?.url
        task?.cancel()
        guard let catalogId, let api else { current = nil; return }
        let cached: Hero?? = known[catalogId]
        if let cached {
            guard let meta = cached else { current = nil; return }
            if let url = meta.preview, let image = frames.object(forKey: url as NSURL) {
                show(meta, image)
                return
            }
        }
        if !sameArtwork { current = nil }
        let meta: Hero? = cached ?? nil
        task = Task { [weak self] in
            var hero: Hero
            if let meta {
                hero = meta
            } else {
                // Un fallo de red no se recuerda: se reintenta la próxima vez.
                let cover: AnimatedCover?
                do { cover = try await api.animatedCoverForSong(catalogSongId: catalogId) } catch { return }
                guard let tall = cover?.tall, let video = URL(string: tall) else {
                    self?.remember(catalogId, nil, nil)
                    return
                }
                hero = Hero(video: video, preview: cover?.tallPreview?.sized(w: Self.previewPx, h: Self.previewPx * 4 / 3).flatMap { URL(string: $0) })
                hero.squareVideo = cover?.square.flatMap { URL(string: $0) }
                hero.squarePreview = cover?.squarePreview?.sized(px: 1000).flatMap { URL(string: $0) }
            }
            guard let self else { return }
            guard let url = hero.preview else { self.remember(catalogId, hero, nil); return }
            var image = self.frames.object(forKey: url as NSURL)
            if image == nil {
                // Sin fotograma (red caída, o cancelada porque ya suena otra) no se recuerda nada: antes
                // quedaba guardada sin imagen y esa canción ya no enseñaba su portada animada.
                guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
                      let decoded = await UIImage(data: data)?.byPreparingForDisplay() else { return }
                self.frames.setObject(decoded, forKey: url as NSURL)
                image = decoded
            }
            guard let image else { return }
            if hero.squareTop == nil {
                var artData: Data?
                if let small = artwork?.sized(px: 48).flatMap({ URL(string: $0) }) {
                    artData = try? await URLSession.shared.data(from: small).0
                }
                let art = artData.flatMap { UIImage(data: $0) }
                let measured = await Task.detached(priority: .utility) {
                    (Self.squareTop(preview: image, artwork: art), Self.bottomLuminance(image))
                }.value
                // Sin carátula con que comparar (falló su descarga) no se guarda la medida: se repetirá.
                if art != nil { hero.squareTop = measured.0 }
                hero.lightBottom = measured.1 > 0.5
            }
            self.remember(catalogId, hero, image)
        }
    }

    private func remember(_ id: String, _ hero: Hero?, _ image: UIImage?) {
        var meta = hero
        meta?.image = nil
        known[id] = .some(meta)
        guard id == currentId else { return }
        if let hero { show(hero, image) } else if current != nil { current = nil }
    }

    private func show(_ meta: Hero, _ image: UIImage?) {
        var hero = meta
        hero.image = image
        if current != hero { current = hero }
    }

    // MARK: - Medidas sobre el fotograma fijo

    /// Píxeles RGB de una imagen reducida a `w × h`.
    nonisolated private static func pixels(_ image: UIImage, _ w: Int, _ h: Int) -> [Double]? {
        guard let cg = image.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var out = [Double]()
        out.reserveCapacity(w * h * 3)
        for i in 0..<(w * h) {
            out.append(Double(px[i * 4]))
            out.append(Double(px[i * 4 + 1]))
            out.append(Double(px[i * 4 + 2]))
        }
        return out
    }

    /// Dónde cae la carátula fija dentro del vídeo vertical: arriba del todo en unos álbumes ("Un Verano
    /// Sin Ti"), centrada en otros ("Short n' Sweet"). Se compara la carátula a 48 × 48 con cada
    /// desplazamiento vertical del fotograma a 48 × 64 y se queda el de menor error (como en Android).
    nonisolated private static func squareTop(preview: UIImage, artwork: UIImage?) -> Double? {
        let n = 48
        guard let artwork, let a = pixels(artwork, n, n), let v = pixels(preview, n, n * 4 / 3) else { return nil }
        var best = (offset: (n * 4 / 3 - n) / 2, error: Double.greatestFiniteMagnitude)
        for offset in 0...(n * 4 / 3 - n) {
            var e = 0.0
            for i in 0..<(n * n * 3) {
                let d = a[i] - v[offset * n * 3 + i]
                e += d * d
            }
            if e < best.error { best = (offset, e) }
        }
        return Double(best.offset) / Double(n)
    }

    /// Luminancia (0–1) del 30 % inferior del fotograma.
    nonisolated private static func bottomLuminance(_ image: UIImage) -> Double {
        let w = 16, h = 20
        guard let p = pixels(image, w, h) else { return 0 }
        var sum = 0.0, count = 0.0
        for y in 14..<h {
            for x in 0..<w {
                let i = (y * w + x) * 3
                sum += (0.2126 * p[i] + 0.7152 * p[i + 1] + 0.0722 * p[i + 2]) / 255
                count += 1
            }
        }
        return sum / count
    }
}

/// Reproductor de la portada animada: sin sonido, en bucle. Un solo `AVPlayer` alimenta varias capas
/// (el vídeo nítido y sus dos reflejos desenfocados).
@MainActor
final class CoverVideo {
    let url: URL
    let player = AVPlayer()
    private var observers: [NSObjectProtocol] = []

    /// Resolución tope de las portadas a pantalla completa; las tarjetas piden menos.
    static let fullSize = CGSize(width: 1440, height: 1920)

    /// Lo quiere en marcha quien lo enseña (a la vista y sin la hoja de reproducción encima).
    var wanted = true {
        didSet {
            guard wanted != oldValue else { return }
            if wanted { player.play() } else { player.pause() }
        }
    }

    init(url: URL, maxSize: CGSize = CoverVideo.fullSize) {
        self.url = url
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        let item = AVPlayerItem(url: url)
        // Basta con la resolución a la que se ve; el reflejo va aún más pequeño.
        item.preferredMaximumResolution = maxSize
        player.replaceCurrentItem(with: item)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [player] _ in
            player.seek(to: .zero)
            player.play()
        })
        // Al dejar de estar activa la app (se baja el centro de notificaciones o de control, se bloquea…)
        // el vídeo se pausa ya. Mientras un `AVPlayer` reproduce, aunque sea sin sonido, iOS da la app por
        // "sonando" y el reproductor del sistema pintaba el botón de pausa con Cider en pausa durante un
        // par de segundos, hasta que el propio iOS paraba el vídeo (lo grabó un probador, 2026-12-03).
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [player] _ in
            player.pause()
        })
        // iOS pausa los vídeos al ir a segundo plano o bloquear y no los reanuda: sin esto la portada
        // se quedaba en un fotograma al volver.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.wanted { self.player.play() }
            }
        })
        player.play()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// Una capa de vídeo (`AVPlayerLayer`, relleno) que aparece fundiéndose cuando tiene el primer fotograma.
struct VideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class View: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var ready: NSKeyValueObservation?

        func attach(_ player: AVPlayer) {
            guard playerLayer.player !== player else { return }
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            alpha = playerLayer.isReadyForDisplay ? 1 : 0
            ready = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
                DispatchQueue.main.async {
                    guard let self, layer.isReadyForDisplay, self.alpha == 0 else { return }
                    UIView.animate(withDuration: 0.3) { self.alpha = 1 }
                }
            }
        }
    }

    func makeUIView(context: Context) -> View {
        let v = View()
        v.isUserInteractionEnabled = false
        v.attach(player)
        return v
    }

    func updateUIView(_ uiView: View, context: Context) { uiView.attach(player) }
}

/// Portada animada a pantalla completa, como Apple Music en iOS 26: el vídeo 3:4 arriba a todo el ancho
/// y, debajo, **su parte baja reflejada en el borde inferior, estirada × 1,8, con desenfoque
/// progresivo**: una capa suave (σ = 0,035 × ancho) que entre el 85 % y el 120 % del alto del vídeo se
/// funde con otra muy ancha (σ = 0,22 × ancho). El vídeo nítido se funde del 76 % al 92 % de su alto en
/// arco (degradados radiales centrados en el eje al 20 % del alto), y el velo negro va solo por debajo
/// del vídeo (0 en su borde → 0,37 abajo). Valores medidos en la app de Android contra una captura real
/// de iPhone con "Mercury" de Steve Lacy (ver CLAUDE.md, "Réplica de iOS 26 en la hoja").
struct HeroArtwork: View {
    let hero: AnimatedCovers.Hero
    let size: CGSize
    /// Hasta dónde puede llegar el vídeo nítido (y de la pantalla): su fundido acaba ahí si eso queda por
    /// encima del 92 % del alto del vídeo. En un iPhone SE el título cae a media altura del vídeo 3:4 y,
    /// sin esto, quedaba escrito encima de la imagen nítida.
    var fadeEnd: CGFloat = .infinity

    @State private var video: CoverVideo?

    /// Los reflejos se dibujan a 1/4 y se amplían: son muy borrosos (no se nota) y cuesta 16 veces menos.
    private static let reduce: CGFloat = 4

    var body: some View {
        let w = size.width, h = size.height
        let vh = w * 4 / 3
        // Radio (desde el centro del arco, al 20 % del vídeo) donde acaba el fundido: el 92 % del alto del
        // vídeo o, si queda más arriba, `fadeEnd`. El fundido mide siempre el 16 % del alto.
        let sharpTo = max(min(0.72 * vh, fadeEnd - 0.2 * vh), 0.3 * vh)
        // Lo que sube el fundido respecto a su sitio de siempre (0 salvo en pantallas cortas): el paso a la
        // capa muy borrosa y los velos suben lo mismo, para que el título quede sobre lo que queda en las demás.
        let lift = 0.72 * vh - sharpTo
        ZStack(alignment: .topLeading) {
            Color.black
            reflection(blur: 0.22 * w)
            reflection(blur: 0.035 * w)
                .mask(alignment: .topLeading) { arc(center: 0.2 * vh, from: 0.65 * vh - lift, to: 1.0 * vh - lift) }
            frame
                .frame(width: w, height: vh)
                .mask(alignment: .topLeading) { arc(center: 0.2 * vh, from: sharpTo - 0.16 * vh, to: sharpTo) }
            // Velo solo por debajo del vídeo: Apple no oscurece el vídeo.
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.37)], startPoint: .top, endPoint: .bottom)
                .frame(width: w, height: max(h - vh + lift, 1))
                .offset(y: vh - lift)
            if hero.lightBottom {
                // Portadas claras: velo extra desde el 60 % del vídeo (0,45 a la altura del título, 0,6 abajo).
                LinearGradient(stops: [.init(color: .black.opacity(0), location: 0),
                                       .init(color: .black.opacity(0.45), location: 0.6),
                                       .init(color: .black.opacity(0.6), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: w, height: max(h - 0.6 * vh + lift, 1))
                    .offset(y: 0.6 * vh - lift)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .clipped()
        // `.task` vuelve a correr si la vista reaparece: el reproductor solo se crea si el vídeo es otro.
        .task(id: hero.video) { if video?.url != hero.video { video = CoverVideo(url: hero.video) } }
    }

    /// El fotograma fijo y, encima, el vídeo en cuanto tiene imagen.
    private var frame: some View {
        ZStack {
            if let image = hero.image {
                Image(uiImage: image).resizable().scaledToFill()
            }
            if let video {
                VideoLayer(player: video.player)
            }
        }
        .clipped()
    }

    /// Vídeo y su reflejo, a 1/4 de tamaño, desenfocados y ampliados a pantalla completa. El reflejo
    /// también lleva el color de Apple: saturación × 1,3 y brillo × 0,82.
    private func reflection(blur sigma: CGFloat) -> some View {
        let k = Self.reduce
        let w = size.width / k, h = size.height / k
        let vh = w * 4 / 3
        return ZStack(alignment: .topLeading) {
            frame.frame(width: w, height: vh)
            frame.frame(width: w, height: vh)
                .scaleEffect(x: 1, y: -1)
                .scaleEffect(x: 1, y: 1.8, anchor: .top)
                .offset(y: vh)
            Color.black.opacity(0.18)
                .frame(width: w, height: max(h - vh, 1))
                .offset(y: vh)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .clipped()
        .saturation(1.3)
        .blur(radius: sigma / k, opaque: true)
        .scaleEffect(k, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Máscara opaca hasta `from` y transparente desde `to`, en círculos con centro en el eje a la
    /// altura `center`: la nitidez cae antes en los bordes que en el centro, como en Apple Music.
    private func arc(center: CGFloat, from: CGFloat, to: CGFloat) -> some View {
        RadialGradient(colors: [.white, .white.opacity(0)],
                       center: UnitPoint(x: 0.5, y: center / size.height),
                       startRadius: from, endRadius: to)
            .frame(width: size.width, height: size.height)
    }
}

/// Portada animada en la hoja horizontal del iPhone (captura de Apple Music con "Really Hard" de Cobrah en un
/// iPhone 11): el vídeo **cuadrado** ocupa el alto entero pegado a la izquierda y hacia la derecha sigue su reflejo,
/// estirado y desenfocado, como el de debajo del vídeo en vertical pero girado. Medido en la captura: nítido hasta
/// el ~89 % del ancho del vídeo y borroso del todo hacia el 94 %. Sin vídeo cuadrado, el vertical recortado al centro.
struct HeroLandscape: View {
    let hero: AnimatedCovers.Hero
    let size: CGSize
    /// Con letra o cola: borde izquierdo de la columna, bajo la que va una franja oscura.
    var column: CGFloat? = nil

    @State private var video: CoverVideo?
    @State private var still: UIImage?

    /// Los reflejos se dibujan a 1/4 y se amplían, como en vertical.
    private static let reduce: CGFloat = 4

    private var url: URL { hero.squareVideo ?? hero.video }

    var body: some View {
        let w = size.width, side = size.height
        ZStack(alignment: .topLeading) {
            // Igual que Android (rama `hoja-horizontal`, medido en la captura 01 de Apple con «Really Hard»): la capa
            // suave sigue entera hasta 0,85 del vídeo y se va en 1,2 (el hombro aún se reconoce borroso a ~1,1).
            Color.black
            reflection(blur: 0.22 * side)
            reflection(blur: 0.035 * side)
                .mask(alignment: .topLeading) { band(from: 0.85 * side, to: 1.2 * side) }
            frame
                .frame(width: side, height: side)
                .mask(alignment: .topLeading) { band(from: 0.86 * side, to: 0.95 * side) }
            // Velo desde donde el vídeo empieza a fundirse hasta el borde derecho (Apple no oscurece el vídeo).
            LinearGradient(stops: Self.ramp(to: 0.3), startPoint: .leading, endPoint: .trailing)
                .frame(width: max(w - 0.86 * side, 1), height: side)
                .offset(x: 0.86 * side)
            if let column {
                // Con letra o cola, franja bajo la columna: de transparente a 0,3 en el primer 12 % y luego 0,3.
                let start = column - 24, width = max(w - start, 1)
                LinearGradient(stops: Self.ramp(to: 0.3, over: 0.12), startPoint: .leading, endPoint: .trailing)
                    .frame(width: width, height: side)
                    .offset(x: start)
            }
        }
        .frame(width: w, height: side, alignment: .topLeading)
        .clipped()
        .task(id: url) { if video?.url != url { video = CoverVideo(url: url) } }
        .task(id: hero.squarePreview) {
            guard let preview = hero.squarePreview else { still = nil; return }
            if let (data, _) = try? await URLSession.shared.data(from: preview), let image = UIImage(data: data) {
                still = await image.byPreparingForDisplay() ?? image
            }
        }
    }

    /// El fotograma fijo y, encima, el vídeo en cuanto tiene imagen.
    private var frame: some View {
        ZStack {
            if hero.squareVideo == nil, let image = hero.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let still {
                Image(uiImage: still).resizable().scaledToFill()
            }
            if let video {
                VideoLayer(player: video.player)
            }
        }
        .clipped()
    }

    /// Vídeo y su reflejo hacia la derecha (estirado × 1,8), a 1/4 de tamaño, desenfocados y ampliados.
    private func reflection(blur sigma: CGFloat) -> some View {
        let k = Self.reduce
        let w = size.width / k, side = size.height / k
        return ZStack(alignment: .topLeading) {
            frame.frame(width: side, height: side)
            frame.frame(width: side, height: side)
                .scaleEffect(x: -1, y: 1)
                .scaleEffect(x: 1.8, y: 1, anchor: .leading)
                .offset(x: side)
        }
        .frame(width: w, height: side, alignment: .topLeading)
        .clipped()
        // `MirrorColor` de Android: saturación × 1,3 y luego RGB × 0,82, en toda la capa.
        .saturation(1.3)
        .colorMultiply(Color(white: 0.82))
        .blur(radius: sigma / k, opaque: true)
        .scaleEffect(k, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Opaco hasta `from` y transparente desde `to`, de izquierda a derecha, con smoothstep (en recta se ve una línea).
    private func band(from: CGFloat, to: CGFloat) -> some View {
        let a = from / size.width, b = to / size.width
        let stops = (0...16).map { i -> Gradient.Stop in
            let t = CGFloat(i) / 16
            return .init(color: .white.opacity(1 - t * t * (3 - 2 * t)), location: a + (b - a) * t)
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            .frame(width: size.width, height: size.height)
    }

    /// Negro de 0 a `alpha` con smoothstep en la fracción `over` del ancho; después, `alpha`.
    private static func ramp(to alpha: Double, over: CGFloat = 1) -> [Gradient.Stop] {
        (0...12).map { i in
            let t = Double(i) / 12
            return .init(color: .black.opacity(alpha * t * t * (3 - 2 * t)), location: over * t)
        } + (over < 1 ? [.init(color: .black.opacity(alpha), location: 1)] : [])
    }
}
