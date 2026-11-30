import Foundation
import Observation
import Shared

/// Conexión guardada con un Cider (o el puente, puerto 10768).
struct Connection: Equatable {
    var host: String
    var port: Int
    var token: String

    static let defaultPort = 10768

    /// Desde UserDefaults; los argumentos de lanzamiento (`-ciderHost 127.0.0.1 -ciderToken demo`)
    /// entran en el mismo dominio, así el simulador de CI arranca ya conectado al Cider de demostración.
    static func saved() -> Connection? {
        let d = UserDefaults.standard
        guard let host = d.string(forKey: "ciderHost"), !host.isEmpty,
              let token = d.string(forKey: "ciderToken"), !token.isEmpty else { return nil }
        let port = d.integer(forKey: "ciderPort")
        return Connection(host: host, port: port == 0 ? defaultPort : port, token: token)
    }

    func save() {
        let d = UserDefaults.standard
        d.set(host, forKey: "ciderHost")
        d.set(port, forKey: "ciderPort")
        d.set(token, forKey: "ciderToken")
    }

    static func forget() {
        let d = UserDefaults.standard
        for key in ["ciderHost", "ciderPort", "ciderToken"] { d.removeObject(forKey: key) }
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
    private(set) var player: PlayerState?
    private(set) var link: LinkStatus = .connecting
    /// Sube con cada aviso de cola o de canción nueva de Cider: la cola y las listas lo vigilan.
    private(set) var queueRevision = 0
    /// Buscando el PC en la red (tras perder la conexión o a mano).
    private(set) var searching = false
    @ObservationIgnored private var finder: Task<Void, Never>?
    /// Portada animada de la canción actual (se consulta al cambiar de canción).
    let covers = AnimatedCovers()
    /// Temporizador de apagado (pausa Cider).
    let sleep = SleepTimer()
    /// Tras perder la conexión el silencio sigue un rato (si no, en segundo plano iOS suspendería la
    /// app y no volvería a conectar); si Cider se cerró de verdad, se corta y no gasta batería.
    @ObservationIgnored private var lockScreenGrace: Task<Void, Never>?
    private static let lockScreenGraceSeconds: UInt64 = 60

    @ObservationIgnored private var session: CiderSession?
    @ObservationIgnored private var observer: Task<Void, Never>?
    @ObservationIgnored private var signalObserver: Task<Void, Never>?
    @ObservationIgnored private lazy var lockScreen = LockScreenPlayer(commands: .init(
        togglePlay: { [weak self] in self?.togglePlay() },
        play: { [weak self] in if self?.player?.isPlaying == false { self?.togglePlay() } },
        pause: { [weak self] in self?.remote?.pause() },
        next: { [weak self] in self?.next() },
        previous: { [weak self] in self?.previous() },
        seek: { [weak self] in self?.seek(to: $0) }
    ))

    var api: CiderApi? { session?.api }
    var remote: CiderRemote? { session?.remote }

    init() {
        covers.onChange = { [weak self] hero in self?.lockScreen.setAnimated(hero) }
        if let saved = Connection.saved() { connect(saved) }
    }

    func connect(_ connection: Connection) {
        disconnect()
        self.connection = connection
        Account.shared.reset()
        let session = CiderSession(host: connection.host, port: Int32(connection.port), token: connection.token)
        self.session = session
        session.start()
        observer = Task { [weak self] in
            for await state in session.remote.state {
                self?.apply(state)
            }
        }
        signalObserver = Task { [weak self] in
            for await signal in session.remote.signals {
                switch onEnum(of: signal) {
                case .queueChanged, .trackChanged: self?.queueRevision += 1
                case .unauthorized: break
                }
            }
        }
    }

    func disconnect() {
        observer?.cancel()
        observer = nil
        signalObserver?.cancel()
        signalObserver = nil
        session?.close()
        session = nil
        player = nil
        link = .connecting
        lockScreenGrace?.cancel()
        lockScreenGrace = nil
        lockScreen.setActive(false)
        finder?.cancel()
        finder = nil
        searching = false
    }

    func forget() {
        disconnect()
        connection = nil
        Connection.forget()
        Account.shared.reset()
    }

    private func apply(_ state: PlayerState) {
        player = state
        switch onEnum(of: state.link) {
        case .connecting: link = .connecting
        case .online: link = .online
        case .offline(let offline): link = .offline(offline.reason)
        }
        // Favoritos y biblioteca: se comprueba el permiso `account` en cuanto Cider responde.
        if link == .online, Account.shared.access == .unknown {
            Account.shared.refreshOnce(api: api)
        }
        // Silencio y reproductor del sistema mientras hay conexión (también con Cider en pausa).
        if link == .online {
            finder?.cancel()
            finder = nil
            searching = false
        } else if case .offline = link, finder == nil {
            // Como Android: 1 s después de perderla se busca el PC en la red y luego cada 10 s.
            finder = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled {
                    guard let self, await self.findPc() == false else { return }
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
        lockScreen.update(state)
    }

    // MARK: - Búsqueda del PC

    /// "Buscar el PC en la red" del menú.
    func searchNow() {
        Task { _ = await findPc() }
    }

    /// Busca el Cider emparejado (mismo token) en la red local y, si cambió de IP, se reconecta.
    /// Verdadero si lo encontró.
    @discardableResult
    func findPc() async -> Bool {
        guard let current = connection, !searching else { return false }
        searching = true
        defer { searching = false }
        guard let ip = await PcFinder.find(port: current.port, token: current.token, preferred: current.host) else { return false }
        if ip != current.host || link != .online {
            let moved = Connection(host: ip, port: current.port, token: current.token)
            moved.save()
            connect(moved)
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
        Task { try? await api.queueAddNext(type: type, id: id) }
    }

    func playLast(type: String, id: String) {
        guard let api else { return }
        Task { try? await api.queueAddLater(type: type, id: id) }
    }
}
