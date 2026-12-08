import Foundation
import Observation
import Security
import Shared

/// El token de emparejamiento, en el llavero (en Android va cifrado con Keystore): con el permiso de
/// cuenta da acceso a las credenciales de Apple Music, así que no va en claro a las preferencias ni a
/// las copias de seguridad. Si el llavero falla (compilaciones sin firmar del simulador), `Connection`
/// lo guarda en UserDefaults como antes.
enum TokenStore {
    private static let base: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "io.github.jefer30039.remoteforcider.cider-token",
    ]

    static func save(_ token: String) -> Bool {
        SecItemDelete(base as CFDictionary)
        var query = base
        query[kSecValueData] = Data(token.utf8)
        // Tras el primer desbloqueo: la app sigue viva en segundo plano con el iPhone bloqueado.
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        var query = base
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear() { SecItemDelete(base as CFDictionary) }
}

/// Conexión guardada con un Cider (o el puente, puerto 10768).
struct Connection: Equatable {
    var host: String
    var port: Int
    var token: String

    static let defaultPort = 10768

    /// Desde UserDefaults; los argumentos de lanzamiento (`-ciderHost 127.0.0.1 -ciderToken demo`)
    /// entran en el mismo dominio, así el simulador de CI arranca ya conectado al Cider de demostración.
    /// El token sale del llavero; el de los argumentos de lanzamiento (CI) manda, y el que versiones
    /// anteriores dejaron en UserDefaults se pasa al llavero la primera vez.
    static func saved() -> Connection? {
        let d = UserDefaults.standard
        guard let host = d.string(forKey: "ciderHost"), !host.isEmpty else { return nil }
        let fromArguments = d.volatileDomain(forName: UserDefaults.argumentDomain)["ciderToken"] as? String
        var token = fromArguments ?? TokenStore.load()
        if token == nil, let legacy = d.string(forKey: "ciderToken"), !legacy.isEmpty {
            token = legacy
            if TokenStore.save(legacy) { d.removeObject(forKey: "ciderToken") }
        }
        guard let token, !token.isEmpty else { return nil }
        let port = d.integer(forKey: "ciderPort")
        return Connection(host: host, port: port == 0 ? defaultPort : port, token: token)
    }

    func save() {
        let d = UserDefaults.standard
        d.set(host.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "ciderHost")
        d.set(port, forKey: "ciderPort")
        if TokenStore.save(token) { d.removeObject(forKey: "ciderToken") } else { d.set(token, forKey: "ciderToken") }
    }

    static func forget() {
        let d = UserDefaults.standard
        for key in ["ciderHost", "ciderPort", "ciderToken"] { d.removeObject(forKey: key) }
        TokenStore.clear()
    }
}

/// Estado de la app para SwiftUI: envuelve el `CiderRemote` de shared y publica su `PlayerState`.
@MainActor
@Observable
final class RemoteStore {
    enum LinkStatus: Equatable {
        case connecting
        case online
        case offline(String?)
    }

    private(set) var connection: Connection?
    /// Estado de Cider. **Solo se publica cuando cambia algo que no sea la posición o el volumen** (esos
    /// llegan cada segundo o con cada movimiento del dedo, y reevaluarían la hoja entera): de su
    /// `progress` valen `playing` y la duración; la posición está en `progress` y el volumen en `volume`.
    private(set) var player: PlayerState?
    /// Posición de reproducción, publicada con cada tic: solo la lee quien la pinta (la barra).
    private(set) var progress: Shared.Progress?
    /// La misma, sin observación: para lo que dibuja a cada fotograma o sondea (barrido de la letra).
    @ObservationIgnored private(set) var liveProgress: Shared.Progress?
    private(set) var volume = 0.0
    private(set) var link: LinkStatus = .connecting
    /// Sube con cada aviso de cola o de canción nueva de Cider: la cola y las listas lo vigilan.
    private(set) var queueRevision = 0
    /// Hay algo en la cola detrás de la canción actual que no sea de la reproducción automática. Sin nada,
    /// una canción solo ofrece «a continuación» al deslizarla o en su menú, como Apple Music (ahí «al
    /// final» sería lo mismo).
    private(set) var hasUpNext = false
    @ObservationIgnored private var upNextTask: Task<Void, Never>?
    /// Buscando el PC en la red (tras perder la conexión o a mano).
    private(set) var searching = false
    /// Sube cada vez que se recupera la conexión: las páginas que se quedaron en "No se pudo cargar"
    /// lo usan en el id de su `.task` para reintentar solas.
    private(set) var onlineEpoch = 0
    /// Cider dejó de aceptar el token (emparejamiento revocado): se olvidó el PC y la bienvenida lo explica.
    private(set) var revoked = false
    /// Más de 3 s seguidos sin conexión. El enlace alterna "conectando" y "sin conexión" con cada
    /// reintento (cada ~2 s): el miniplayer usa esto para no bailar entre los dos textos (como Android).
    private(set) var unreachable = false
    @ObservationIgnored private var unreachableTimer: Task<Void, Never>?
    @ObservationIgnored private var finder: Task<Void, Never>?
    /// Hay una búsqueda del PC en marcha (visible o no; `searching` es solo la que se enseña).
    @ObservationIgnored private var finding = false
    /// Portada animada de la canción actual (se consulta al cambiar de canción).
    let covers = AnimatedCovers()
    /// Temporizador de apagado (pausa Cider).
    let sleep = SleepTimer()
    /// Tras perder la conexión el silencio sigue un rato (si no, en segundo plano iOS suspendería la
    /// app y no volvería a conectar); si Cider se cerró de verdad, se corta y no gasta batería.
    @ObservationIgnored private var lockScreenGrace: Task<Void, Never>?
    private static let lockScreenGraceSeconds: UInt64 = 60

    @ObservationIgnored private var session: CiderSession?
    @ObservationIgnored private var resuming = false
    @ObservationIgnored private var prefetchedArtwork: String?
    @ObservationIgnored private var observer: Task<Void, Never>?
    @ObservationIgnored private var signalObserver: Task<Void, Never>?
    @ObservationIgnored private lazy var lockScreen = LockScreenPlayer(commands: .init(
        togglePlay: { [weak self] in self?.togglePlay() },
        play: { [weak self] in if self?.player?.isPlaying == false { self?.togglePlay() } },
        pause: { [weak self] in self?.remote?.pause() },
        next: { [weak self] in self?.next() },
        previous: { [weak self] in self?.previous() },
        seek: { [weak self] in self?.seek(to: $0) },
        toggleFavorite: { [weak self] in self?.toggleLove() }
    ))

    /// Id para el `.task` de las páginas: cambia con el PC y cada vez que se recupera la conexión.
    /// Suena una radio en directo: sin progreso ni anterior/siguiente, solo detener (como Apple Music).
    /// `-demoLive YES` (CI) lo fuerza con la canción de demostración.
    var isLive: Bool { player?.track?.isLive == true || player?.liveGap == true || Self.demoLive }
    private static let demoLive = UserDefaults.standard.bool(forKey: "demoLive")

    /// "Reintentar" de una pantalla que no cargó: las páginas recargan con el mismo contador con el que
    /// lo hacen al volver la conexión.
    func retryLoads() { onlineEpoch += 1 }

    var loadKey: String { "\(connection?.host ?? "")|\(connection?.port ?? 0)|\(connection?.token.hashValue ?? 0)|\(onlineEpoch)" }

    var api: CiderApi? { session?.api }
    var remote: CiderRemote? { session?.remote }

    init() {
        covers.onChange = { [weak self] hero in self?.lockScreen.setAnimated(hero) }
        if let saved = Connection.saved() { connect(saved) }
    }

    func connect(_ connection: Connection) { open(connection, resuming: false) }

    /// `resuming`: la misma conexión (mismo PC, quizá en otra IP) con una sesión nueva tras una caída.
    /// No se vacía el reproductor ni se corta el silencio: el miniplayer no parpadea a "Conectando…" y
    /// la pantalla de bloqueo y la espera de 60 s siguen como estaban.
    private func open(_ connection: Connection, resuming: Bool) {
        let sameToken = connection.token == self.connection?.token
        closeSession()
        if !resuming { clearPlayback() }
        self.resuming = resuming
        self.connection = connection
        revoked = false
        if !sameToken { Account.shared.reset() }
        let session = CiderSession(host: connection.host, port: Int32(connection.port), token: connection.token)
        self.session = session
        session.start()
        observer = Task { [weak self] in
            for await state in session.remote.state {
                // Tras cancelar puede llegar un último estado de la sesión anterior: no se aplica.
                guard let self, self.session === session else { break }
                self.apply(state)
            }
        }
        signalObserver = Task { [weak self] in
            for await signal in session.remote.signals {
                guard let self, self.session === session else { break }
                switch onEnum(of: signal) {
                case .queueChanged, .trackChanged:
                    self.queueRevision += 1
                    self.refreshUpNext()
                // Como Android: si Cider ya no acepta el token, ningún mando funciona; se vuelve a emparejar.
                case .unauthorized:
                    self.forget()
                    self.revoked = true
                }
            }
        }
    }

    private func closeSession() {
        observer?.cancel()
        observer = nil
        signalObserver?.cancel()
        signalObserver = nil
        session?.close()
        session = nil
        finder?.cancel()
        finder = nil
        if searching { searching = false }
    }

    private func clearPlayback() {
        unreachableTimer?.cancel()
        unreachableTimer = nil
        unreachable = false
        player = nil
        progress = nil
        liveProgress = nil
        if link != .connecting { link = .connecting }
        lockScreenGrace?.cancel()
        lockScreenGrace = nil
        lockScreen.setActive(false)
    }

    func disconnect() {
        closeSession()
        clearPlayback()
    }

    func forget() {
        disconnect()
        connection = nil
        Connection.forget()
        Account.shared.reset()
    }

    private func apply(_ state: PlayerState) {
        let newLink: LinkStatus
        switch onEnum(of: state.link) {
        case .connecting: newLink = .connecting
        case .online: newLink = .online
        case .offline(let offline): newLink = .offline(offline.reason)
        }
        // Sesión nueva tras una caída: mientras conecta se conserva lo que había en pantalla.
        if resuming {
            if newLink == .connecting { return }
            resuming = false
        }
        liveProgress = state.progress
        progress = state.progress
        if volume != state.volume { volume = state.volume }
        if let old = player, old.sameBesidesPositionAndVolume(other: state) {} else { player = state }
        // Solo se asigna lo que cambia: el estado llega cada segundo y cada asignación avisa a las vistas.
        if link != newLink {
            // Solo al volver de una caída (no en la primera conexión: las páginas ya están cargando).
            if newLink == .online, case .offline = link { onlineEpoch += 1 }
            link = newLink
            // Al conectar (una vez, no con cada estado): si hay cola propia.
            if newLink == .online { refreshUpNext() }
        }
        if link == .online {
            unreachableTimer?.cancel()
            unreachableTimer = nil
            if unreachable { unreachable = false }
        } else if unreachableTimer == nil, !unreachable {
            unreachableTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.unreachableTimer = nil
                if self.link != .online { self.unreachable = true }
            }
        }
        // Favoritos y biblioteca: se comprueba el permiso `account` en cuanto Cider responde.
        if link == .online, Account.shared.access == .unknown {
            Account.shared.refreshOnce(api: api)
        }
        // Silencio y reproductor del sistema mientras hay conexión (también con Cider en pausa).
        if link == .online {
            finder?.cancel()
            finder = nil
            if searching { searching = false }
        } else if case .offline = link, finder == nil {
            // Como Android: 1 s después de perderla se busca el PC en la red y luego cada 10 s.
            finder = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                // Solo la primera se enseña ("Buscando el PC…"): con las de cada 10 s el miniplayer
                // alternaba ese texto y "No se puede conectar" sin parar (visto en Android).
                var first = true
                while !Task.isCancelled {
                    guard let self, await self.findPc(quiet: !first) == false else { return }
                    first = false
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
        if link == .online {
            lockScreenGrace?.cancel()
            lockScreenGrace = nil
            lockScreen.setActive(true)
        } else if lockScreenGrace == nil {
            lockScreenGrace = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.lockScreenGraceSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.lockScreenGrace = nil
                if self.link != .online { self.lockScreen.setActive(false) }
            }
        }
        // Primero la portada animada: al cambiar de canción se quita la de la anterior antes de
        // publicar la nueva en la pantalla de bloqueo.
        covers.track(state.track?.catalogId, artwork: state.track?.artwork, api: api)
        // Las carátulas de la canción que empieza (miniplayer y hoja), listas antes de abrir la hoja.
        if let url = state.track?.artwork?.url, url != prefetchedArtwork {
            prefetchedArtwork = url
            ImageCache.prefetch(state.track?.artwork, pixels: [120, 1200])
        }
        lockScreen.update(state)
    }

    // MARK: - Búsqueda del PC

    /// "Buscar el PC en la red" del menú.
    func searchNow() {
        Task { _ = await findPc() }
    }

    /// Busca el Cider emparejado (mismo token) en la red local y, si cambió de IP, se reconecta.
    /// Verdadero si lo encontró. Con `quiet` no se enseña (`searching` no cambia).
    @discardableResult
    func findPc(quiet: Bool = false) async -> Bool {
        guard let current = connection else { return false }
        if finding {
            // Ya hay una en marcha: si esta la pide el usuario, que se vea hasta que acabe.
            if !quiet { searching = true }
            return false
        }
        finding = true
        if !quiet { searching = true }
        defer {
            finding = false
            if searching { searching = false }
        }
        guard let ip = await PcFinder.find(port: current.port, token: current.token, preferred: current.host) else { return false }
        // La búsqueda tarda hasta 8 s: si entretanto se olvidó el PC o cambió el token, no se toca nada.
        guard connection == current else { return false }
        if ip != current.host {
            let moved = Connection(host: ip, port: current.port, token: current.token)
            moved.save()
            open(moved, resuming: true)
        } else if link != .online {
            // Responde en la misma dirección pero el socket sigue caído (su reintento puede estar
            // colgado contra el PC que no contestaba): sesión nueva, sin desmontar nada más.
            open(current, resuming: true)
        }
        return true
    }

    /// "Cambiar dirección…": misma conexión (puerto y token) en otra IP.
    func changeHost(_ host: String) {
        guard let current = connection, !host.isEmpty else { return }
        let moved = Connection(host: host, port: current.port, token: current.token)
        moved.save()
        connect(moved)
    }

    /// Al volver a la app: si Cider no responde en la dirección guardada, se busca enseguida.
    func onForeground() {
        remote?.refresh()
        lockScreen.resumeIfNeeded()
        guard let current = connection else { return }
        Task {
            if !(await PcFinder.answers(current.host, port: current.port, token: current.token)) { await findPc() }
        }
    }

    // MARK: - Comandos (optimistas en shared; el socket corrige)

    func togglePlay() { remote?.togglePlay() }
    func next() { remote?.next() }
    func previous() { remote?.previous() }
    func seek(to seconds: Double) { remote?.seek(seconds: seconds) }
    func setVolume(_ volume: Double) { remote?.setVolume(volume: volume) }
    func toggleShuffle() { remote?.toggleShuffle() }
    func setShuffle(_ on: Bool) { if player?.shuffle != on { remote?.toggleShuffle() } }
    func cycleRepeat() { remote?.cycleRepeat() }
    func toggleLove() { remote?.toggleLove() }
    func toggleInLibrary() { remote?.toggleInLibrary() }

    /// Reproduce un elemento suelto (canción, álbum, playlist, emisora…).
    func play(type: String, id: String) {
        guard let api else { return }
        Task { try? await api.playItem(type: type, id: id) }
    }

    /// Reproduce la canción `start` de una lista y encola detrás las siguientes, en orden.
    func play(_ items: [PlayRequest], from start: Int) {
        remote?.playFrom(items: items, start: Int32(start))
    }

    func playNext(type: String, id: String) {
        guard let api else { return }
        Hud.shared.playingNext()
        Task { [weak self] in
            try? await api.queueAddNext(type: type, id: id)
            self?.refreshUpNext()
        }
    }

    func playLast(type: String, id: String) {
        guard let api else { return }
        Hud.shared.playingLast()
        Task { [weak self] in
            try? await api.queueAddLater(type: type, id: id)
            self?.refreshUpNext()
        }
    }

    /// Relee si hay cola propia (`hasUpNext`): al conectar, con cada aviso de cola o de canción y tras
    /// añadir algo desde aquí. Mira las 30 siguientes; las de la reproducción automática no cuentan.
    private func refreshUpNext() {
        guard let api else { return }
        upNextTask?.cancel()
        upNextTask = Task { [weak self] in
            guard let start = try? await api.queuePosition().position + 1,
                  let page = try? await api.queue(offset: start, limit: 30).first else { return }
            let has = page.items.contains { $0.source != "radio" }
            guard !Task.isCancelled, let self else { return }
            if self.hasUpNext != has { self.hasUpNext = has }
        }
    }
}
