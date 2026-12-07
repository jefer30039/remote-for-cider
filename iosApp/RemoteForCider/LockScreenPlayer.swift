import AVFoundation
import MediaPlayer
import OSLog
import Shared
import UIKit

let lockLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "bloqueo")

/// Reproductor del sistema (pantalla de bloqueo, Centro de Control, Dynamic Island).
///
/// iOS solo le da ese reproductor a la app que está sonando, así que mientras Cider suena se reproduce
/// **silencio en bucle** (categoría `.playback`, sin mezclar con otras apps). Eso además mantiene viva
/// la app en segundo plano y con ella el socket. Si otra app empieza a sonar en el iPhone, se queda con
/// el reproductor: es lo esperable. No va a la App Store (la revisión lo rechazaría).
///
/// **Con Cider en pausa el silencio también se pausa** (decisión del usuario, 2026-12-03): iOS pinta el
/// botón de reproducir o el de pausa según si la app suena de verdad, no según `playbackState`, y con el
/// silencio siempre en marcha el bloqueo enseñaba "pausa" con la música parada (lo vio un probador en un
/// iPhone 13). A cambio iOS suspende la app al rato de estar en pausa: si la música se reanuda desde la
/// computadora, el bloqueo no se entera hasta abrir la app o tocar reproducir (que la despierta).
///
/// **Sin canción en Cider («Nada sonando») no se enseña nada** (pedido del usuario, 2026-12-04): el
/// silencio arrancaba al conectar y nadie lo paraba si no llegaba ninguna canción, así que el bloqueo
/// enseñaba un reproductor vacío con el botón de pausa. Ahora el silencio solo arranca con una canción
/// y, si Cider se queda sin ninguna, se suelta el reproductor del sistema como al desconectar.
@MainActor
final class LockScreenPlayer {
    struct Commands {
        var togglePlay: () -> Void
        var play: () -> Void
        var pause: () -> Void
        var next: () -> Void
        var previous: () -> Void
        var seek: (Double) -> Void
        var toggleFavorite: () -> Void
    }

    private let commands: Commands
    private var silence: AVAudioPlayer?
    private var active = false
    private var shownKey: String?
    private var shownPlaying: Bool?
    private var shownPosition: Double = 0
    private var shownAt = Date.distantPast
    private var artworkURL: String?
    private var artwork: MPMediaItemArtwork?
    private var observers: [NSObjectProtocol] = []
    /// Favorita de la canción a la vista en el mando del sistema (`nil`: Cider aún no lo ha dicho).
    private var shownLoved: Bool??
    /// Pausa pendiente del silencio (se espera un poco: entre canciones Cider pasa un instante por pausa).
    private var pauseWork: Task<Void, Never>?
    /// Cuándo se pidió pausar desde el bloqueo o el Centro de Control: ahí el silencio se corta enseguida.
    private var localPauseAt = Date.distantPast
    /// El silencio debe sonar: conectado y con Cider sonando. Sin saber aún qué hace Cider, no: al volver
    /// a la app sin canción arrancaba el silencio y salía el reproductor vacío en el bloqueo.
    private var wantsSound: Bool { active && shownPlaying == true }
    /// Último encargo al silencio: sonar (true) o callar. `startSilence` tarda (activa la sesión de audio
    /// en otro hilo) y, si entretanto llegó una pausa, no debe ponerlo a sonar al terminar: pasó en el
    /// iPhone 11 del usuario, que tras un rato en pausa volvía a ver el botón de pausa en el bloqueo.
    private var soundWanted = false
    /// Borrado pendiente del "Now Playing" al quedarse sin canción.
    private var clearWork: Task<Void, Never>?
    /// Hay una pausa del silencio programada y aún no ejecutada.
    private var pausePending = false
    /// Cuándo se pidió reproducir desde el bloqueo: unos segundos sin corregir el silencio, mientras
    /// Cider confirma que suena.
    private var localPlayAt = Date.distantPast

    init(commands: Commands) {
        self.commands = commands
        registerCommands()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                // Al acabar la interrupción (llamada, Siri…) se vuelve a poner el silencio.
                if raw == AVAudioSession.InterruptionType.ended.rawValue, self?.wantsSound == true { self?.startSilence() }
            }
        })
        // Modo AirPlay encendido o apagado: la política de la sesión (`.longFormAudio`) solo se aplica al poner el
        // silencio. Sin volver a ponerlo, al activar el modo el silencio seguía por la ruta de antes y, aunque el
        // iPhone se conectaba al receptor, las teclas movían el volumen del iPhone (lo vio el usuario tras borrar
        // los datos de la app, 2026-12-06).
        observers.append(center.addObserver(forName: AirPlayMode.changedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wantsSound || self.silence?.isPlaying == true else { return }
                self.silence?.stop()
                // La política de la sesión no cambia con la sesión activa: se desactiva antes (la cola es en
                // serie, así que esto va antes de la activación de `startSilence`). Con solo volver a poner el
                // silencio, tras borrar los datos de la app las teclas seguían sin llegar al receptor.
                Self.audioQueue.async { try? AVAudioSession.sharedInstance().setActive(false) }
                self.startSilence()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.silence = nil
                if self?.wantsSound == true { self?.startSilence() }
            }
        })
    }

    /// Conectado a Cider: el silencio no arranca todavía, espera al primer estado con una canción
    /// (`update`). Al desconectar se suelta el reproductor del sistema.
    func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if !value { release() }
    }

    /// Suelta el reproductor del sistema: sin silencio, sin sesión de audio y sin "Now Playing". Al
    /// desconectar y cuando Cider se queda sin canción.
    private func release() {
        pauseWork?.cancel()
        pauseWork = nil
        clearWork?.cancel()
        clearWork = nil
        pausePending = false
        soundWanted = false
        showFavorite(nil)
        silence?.stop()
        Self.audioQueue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        shownKey = nil
        shownPlaying = nil
    }

    /// Al volver a la app: si otra app interrumpió el silencio y iOS no avisó del final de la interrupción
    /// (pasa a menudo), se vuelve a poner. No mientras la otra siga sonando: se le cortaría el audio.
    func resumeIfNeeded() {
        guard wantsSound, silence?.isPlaying != true, !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return }
        startSilence()
    }

    /// Calla el silencio y anula cualquier arranque que siga en camino.
    private func quiet() {
        soundWanted = false
        silence?.pause()
    }

    /// El silencio sigue a Cider: suena con la música y se pausa con ella.
    private func followPlayback(_ playing: Bool) {
        pauseWork?.cancel()
        pauseWork = nil
        pausePending = false
        if playing {
            if silence?.isPlaying != true { startSilence() }
            return
        }
        // Pausa pedida desde el bloqueo: enseguida, para que el botón no vuelva a "pausa". Si no, 1,5 s:
        // al cambiar de canción Cider informa un instante de pausa y no hay que soltar el reproductor.
        let delay = Date().timeIntervalSince(localPauseAt) < 3 ? 0.3 : 1.5
        // Sin sonido iOS suspende la app en segundo plano: unos segundos para que la orden llegue a Cider.
        let background = UIApplication.shared.beginBackgroundTask(withName: "pausa")
        pausePending = true
        pauseWork = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled, let self {
                self.pausePending = false
                if self.shownPlaying == false { self.quiet() }
            }
            try? await Task.sleep(for: .seconds(3))
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// Se llama con cada `PlayerState`; solo toca el centro de "Now Playing" si cambia algo visible
    /// (canción, pausa o un salto de posición), no con cada tic de un segundo.
    func update(_ state: PlayerState) {
        guard active, let track = state.track else {
            // Sin canción: se espera unos segundos antes de soltar el reproductor del sistema. Al reconectar
            // (por ejemplo cuando iOS despierta la app al tocar reproducir en el bloqueo) el primer estado
            // llega vacío y el título y la carátula desaparecían un momento (visto en el iPhone 11).
            // También si no se enseñaba nada pero el silencio suena (reproducir desde el bloqueo sin canción).
            if active, clearWork == nil, shownKey != nil || soundWanted || silence?.isPlaying == true {
                clearWork = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    self.clearWork = nil
                    lockLog.notice("sin canción: se suelta el reproductor del sistema")
                    self.release()
                }
            }
            return
        }
        clearWork?.cancel()
        clearWork = nil
        // Con canción la estrella está siempre, como la de la hoja: Cider no siempre dice si es favorita
        // (al cambiar de canción llega sin ese dato) y la estrella aparecía y desaparecía en el bloqueo.
        showFavorite(state.inFavorites?.boolValue ?? false)
        let key = track.playParams?.id ?? "\(track.name)|\(track.artistName)"
        let playing = state.isPlaying
        let position = state.progress.positionNow()
        let expected = shownPosition + (shownPlaying == true ? Date().timeIntervalSince(shownAt) : 0)
        // Por si el silencio quedó sonando con Cider en pausa (un arranque que llegó tarde): se corrige con
        // el siguiente estado, y en pausa `CiderRemote` relee el resumen cada 15 s.
        if !playing, shownPlaying == false, !pausePending, Date().timeIntervalSince(localPlayAt) > 3,
           silence?.isPlaying == true || soundWanted { quiet() }
        guard key != shownKey || playing != shownPlaying || abs(position - expected) > 2 else { return }

        if key != shownKey { loadArtwork(track.artwork?.sized(px: 1000)) }
        let playbackChanged = playing != shownPlaying
        // Primera noticia de una canción y está en pausa: el silencio suena un momento para hacerse con el
        // reproductor del sistema (así el bloqueo enseña la canción con el botón de reproducir) y
        // `followPlayback` lo pausa enseguida.
        if shownPlaying == nil, !playing { startSilence() }
        shownKey = key
        shownPlaying = playing
        if playbackChanged { followPlayback(playing) }
        shownPosition = position
        shownAt = Date()

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyAlbumTitle: track.albumName,
            MPMediaItemPropertyPlaybackDuration: state.progress.durationSec,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            // La "E" junto al título, como en Apple Music.
            MPMediaItemPropertyIsExplicit: track.isExplicit,
        ]
        // Radio en directo: iOS enseña "EN VIVO" en vez de la barra de progreso.
        if track.isLive {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
            info[MPMediaItemPropertyPlaybackDuration] = nil
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = nil
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        info.merge(animated) { _, new in new }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    // MARK: - Silencio

    /// La sesión de audio se activa fuera del hilo principal: `setActive` es síncrono y puede tardar
    /// (iOS lo marca como "AVAudioSession Hang Risk" si se hace en el principal).
    private static let audioQueue = DispatchQueue(label: "silencio", qos: .userInitiated)

    private func startSilence() {
        soundWanted = true
        Self.audioQueue.async { [weak self] in
            do {
                let session = AVAudioSession.sharedInstance()
                // Modo AirPlay (experimental): como las apps de música, para que el silencio salga por la ruta
                // AirPlay compartida (la del receptor del puente). Esa política no admite opciones.
                if AirPlayMode.isEnabled {
                    try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
                } else {
                    try session.setCategory(.playback, mode: .default, options: [])
                }
                try session.setActive(true)
            } catch {
                print("LockScreenPlayer: no se pudo activar la sesión de audio: \(error)")
                return
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Si mientras se activaba la sesión llegó una pausa, ya no debe sonar.
                    guard let self, self.active, self.soundWanted else { return }
                    do {
                        if self.silence == nil {
                            self.silence = try AVAudioPlayer(data: Self.silentWav(seconds: 2))
                            self.silence?.numberOfLoops = -1
                        }
                        self.silence?.play()
                    } catch {
                        print("LockScreenPlayer: no se pudo poner el silencio: \(error)")
                    }
                }
            }
        }
    }

    /// WAV PCM de 16 bits, mono, 22 050 Hz, todo ceros.
    private static func silentWav(seconds: Double) -> Data {
        let rate: UInt32 = 22_050
        let samples = UInt32(Double(rate) * seconds)
        let dataSize = samples * 2
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(16); put16(1); put16(1)
        put32(rate); put32(rate * 2); put16(2); put16(16)
        d.append(contentsOf: Array("data".utf8)); put32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }

    // MARK: - Portada animada (iOS 26+: `MPMediaItemAnimatedArtwork`)

    /// Claves de portada animada que van en el "Now Playing" de la canción actual.
    private var animated: [String: Any] = [:]

    /// La portada animada de la canción actual, o `nil`. iOS pide el vídeo como **archivo local**
    /// (no admite HLS ni URLs remotas) solo cuando lo va a enseñar; entonces se baja (ver
    /// `AnimatedArtworkFiles`). El fotograma fijo coincide con el primer fotograma del vídeo.
    func setAnimated(_ hero: AnimatedCovers.Hero?) {
        let supported = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
        lockLog.notice("portada animada: \(hero?.video.lastPathComponent ?? "ninguna", privacy: .public); claves admitidas \(supported.sorted().joined(separator: ","), privacy: .public)")
        var keys: [String: Any] = [:]
        if let hero {
            if supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork), let image = hero.image {
                let video = hero.video
                keys[MPNowPlayingInfoProperty3x4AnimatedArtwork] = MPMediaItemAnimatedArtwork(
                    artworkID: video.absoluteString,
                    previewImageRequestHandler: { _ in image },
                    videoAssetFileURLRequestHandler: { _ in await AnimatedArtworkFiles.localFile(hls: video) }
                )
            }
            if supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork), let video = hero.squareVideo, let preview = hero.squarePreview {
                keys[MPNowPlayingInfoProperty1x1AnimatedArtwork] = MPMediaItemAnimatedArtwork(
                    artworkID: video.absoluteString,
                    previewImageRequestHandler: { _ in await AnimatedArtworkFiles.image(preview) },
                    videoAssetFileURLRequestHandler: { _ in await AnimatedArtworkFiles.localFile(hls: video) }
                )
            }
        }
        animated = keys
        guard active, var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = nil
        info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = nil
        info.merge(keys) { _, new in new }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Carátula

    private func loadArtwork(_ url: String?) {
        guard url != artworkURL else { return }
        artworkURL = url
        artwork = nil
        guard let url, let u = URL(string: url) else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: u), let image = UIImage(data: data) else { return }
            guard let self, self.artworkURL == url else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.artwork = art
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = art
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    // MARK: - Favorita

    /// La estrella de favorita del reproductor del sistema: el mando "me gusta" (`likeCommand`), activo
    /// si la canción ya es favorita. Apple no lo documenta, pero iOS 27 lo dibuja como estrella a la
    /// izquierda de los controles del bloqueo, igual que en Apple Music (visto en un iPhone 11, 2026-12-03).
    /// `nil` = sin canción: mando desactivado y sin estrella.
    private func showFavorite(_ loved: Bool?) {
        guard shownLoved != .some(loved) else { return }
        shownLoved = .some(loved)
        let like = MPRemoteCommandCenter.shared().likeCommand
        like.isEnabled = loved != nil
        like.isActive = loved == true
        like.localizedTitle = loved == true ? String(localized: "Remove from Favorites") : String(localized: "Favorite")
        like.localizedShortTitle = String(localized: "Favorite")
    }

    // MARK: - Mandos del sistema → Cider

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        // Al reanudar, el silencio arranca ya (sin esperar al estado de Cider): iOS acaba de despertar la
        // app para esta orden y sin sonido la volvería a suspender antes de que llegue a Cider.
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.shownPlaying == true {
                    self?.localPauseAt = Date()
                } else if self?.active == true {
                    self?.localPlayAt = Date()
                    self?.startSilence()
                }
                self?.commands.togglePlay()
            }
            return .success
        }
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.active == true {
                    self?.localPlayAt = Date()
                    self?.startSilence()
                }
                self?.commands.play()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.localPauseAt = Date()
                self?.commands.pause()
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.commands.next(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.commands.previous(); return .success }
        center.likeCommand.isEnabled = false
        center.likeCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.commands.toggleFavorite() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.commands.seek(event.positionTime)
            return .success
        }
    }
}
