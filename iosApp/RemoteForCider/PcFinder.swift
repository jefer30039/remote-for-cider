import CFNetwork
import Darwin
import Foundation
import Network

/// Busca el PC con Cider en la red del iPhone probando el puerto del puente en cada dirección de la
/// subred (como Android): así la app sigue funcionando si cambia la IP del PC. Wi-Fi (`en0`),
/// hotspot del iPhone (`bridge*`) y Ethernet o USB (`en*`); nunca datos móviles (`pdp_ip*`) ni VPN
/// (`utun*`, `ipsec*`). iOS pide el permiso de red local la primera vez.
enum PcFinder {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.5
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: config)
    }()

    /// Con `token`, solo vale el Cider que lo acepte (el emparejado); sin token, cualquier Cider que
    /// responda que falta (para emparejar). La IP, o nil si no aparece en `budget` segundos.
    static func find(port: Int, token: String?, preferred: String? = nil, budget: Double = 8) async -> String? {
        let all = candidates(preferred: preferred)
        guard !all.isEmpty else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            let deadline = Date().addingTimeInterval(budget)
            var next = 0
            func launch() {
                guard next < all.count else { return }
                let ip = all[next]
                next += 1
                group.addTask { await answers(ip, port: port, token: token) ? ip : nil }
            }
            for _ in 0..<min(48, all.count) { launch() }
            while let result = await group.next() {
                if let result {
                    group.cancelAll()
                    return result
                }
                if Date() > deadline { group.cancelAll(); return nil }
                launch()
            }
            return nil
        }
    }

    // MARK: Diagnóstico (bienvenida)

    /// Como `find` sin token (para emparejar), pero si no aparece Cider dice además qué se vio: el
    /// **puente** sin Cider detrás (el puerto acepta la conexión y la cierra: Cider está cerrado o con la
    /// API apagada), si iOS **denegó** la red local, o si no había red donde buscar. Primero se prueba la
    /// conexión TCP y solo a las que aceptan se les pide `/client/info`.
    static func scan(port: Int, budget: Double = 8) async -> ScanResult {
        let all = candidates(preferred: nil)
        guard hasLocalNetwork(), !all.isEmpty else { return ScanResult(cider: nil, bridgeOnly: nil, localNetwork: false, denied: false) }
        return await withTaskGroup(of: Probe.self) { group in
            let deadline = Date().addingTimeInterval(budget)
            var next = 0
            var bridge: String?
            var denied = false
            func launch() {
                guard next < all.count else { return }
                let ip = all[next]
                next += 1
                group.addTask {
                    switch await tcp(ip, port: port) {
                    case .open: return await answers(ip, port: port, token: nil) ? .cider(ip) : .bridge(ip)
                    case .denied: return .denied
                    case .refused, .silent: return .nothing
                    }
                }
            }
            for _ in 0..<min(48, all.count) { launch() }
            while let result = await group.next() {
                switch result {
                case .cider(let ip):
                    group.cancelAll()
                    return ScanResult(cider: ip, bridgeOnly: nil, localNetwork: true, denied: false)
                case .bridge(let ip): if bridge == nil { bridge = ip }
                case .denied: denied = true
                case .nothing: break
                }
                // Denegado para una dirección es denegado para todas: no hace falta seguir.
                if denied || Date() > deadline { break }
                launch()
            }
            group.cancelAll()
            return ScanResult(cider: nil, bridgeOnly: bridge, localNetwork: true, denied: denied && bridge == nil)
        }
    }

    /// Qué pasa en una dirección concreta (la que falla al emparejar).
    static func check(_ ip: String, port: Int) async -> HostCheck {
        switch await tcp(ip, port: port, timeout: 2) {
        case .refused: return .bridgeStopped
        case .silent: return .silent
        case .denied: return .denied
        case .open: return await answers(ip, port: port, token: nil) ? .cider : .ciderClosed
        }
    }

    /// Diagnóstico con la app emparejada: la dirección guardada y, si no responde, la red (con el token: si
    /// Cider está en otra IP es `.moved`; si solo aparece el puente, Cider está cerrado ahí).
    static func diagnose(_ connection: Connection) async -> Trouble {
        let host = connection.host, port = connection.port
        guard hasLocalNetwork() else { return .noNetwork }
        switch await check(host, port: port) {
        case .cider:
            // "Rechazada" solo si Cider lo dice (lleva a emparejar de nuevo): una respuesta que no llega
            // se prueba otra vez y, si sigue sin llegar, es que no contesta.
            for _ in 0..<2 {
                if let accepted = await accepts(host, port: port, token: connection.token) {
                    return accepted ? .working(host) : .rejected(host)
                }
            }
            return .silent(host)
        case .ciderClosed: return .ciderClosed(host)
        case .bridgeStopped: return .bridgeStopped(host)
        case .denied: return .noPermission
        case .silent:
            if let ip = await find(port: port, token: connection.token) { return .moved(ip) }
            let seen = await scan(port: port)
            if seen.denied { return .noPermission }
            if let ip = seen.bridgeOnly { return .ciderClosed(ip) }
            return .notHere(host)
        }
    }

    /// Si Cider acepta `token` en `ip`: verdadero (200), falso (lo rechaza) o nil si no hubo respuesta.
    private static func accepts(_ ip: String, port: Int, token: String) async -> Bool? {
        guard let url = URL(string: "http://\(ip):\(port)/api/v2/client/info") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.2
        request.setValue(token, forHTTPHeaderField: "apptoken")
        guard let (_, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if status == 200 { return true }
        return status == 401 || status == 403 ? false : nil
    }

    /// Si el iPhone tiene alguna red local (Wi-Fi, Ethernet o su propio hotspot) donde buscar.
    static func hasLocalNetwork() -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return !localSubnets().isEmpty
        #endif
    }

    /// Si hay una VPN activa (Tailscale cuenta): muchas no dejan ver la red de casa. iOS no lo dice
    /// directamente; se mira si los ajustes de proxy del sistema nombran una interfaz de túnel.
    static func vpnActive() -> Bool {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scoped = settings["__SCOPED__"] as? [String: Any] else { return false }
        return scoped.keys.contains { name in ["tap", "tun", "ppp", "ipsec", "utun"].contains { name.hasPrefix($0) } }
    }

    private enum Probe {
        case cider(String), bridge(String), denied, nothing
    }

    fileprivate enum Tcp {
        /// El puerto acepta la conexión.
        case open
        /// "Connection refused": la máquina existe y nadie escucha en el puerto.
        case refused
        /// Sin respuesta en el plazo (dirección sin nadie, otra red, firewall).
        case silent
        /// iOS no deja a la app usar la red local (permiso denegado en Ajustes).
        case denied
    }

    private static let probeQueue = DispatchQueue(label: "pcfinder.tcp")

    /// Prueba de conexión TCP con Network.framework (no bloquea hilos y dice si iOS denegó la red local).
    private static func tcp(_ ip: String, port: Int, timeout: Double = 0.6) async -> Tcp {
        guard let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return .silent }
        let probe = TcpProbe(NWConnection(host: NWEndpoint.Host(ip), port: p, using: .tcp))
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                probe.start(timeout: timeout, queue: probeQueue, continuation)
            }
        } onCancel: {
            probe.finish(.silent)
        }
    }

    /// Una prueba TCP: acaba una sola vez, con el primer resultado (conectó, rechazada, denegada, plazo
    /// agotado o tarea cancelada).
    private final class TcpProbe: @unchecked Sendable {
        private let connection: NWConnection
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Tcp, Never>?
        private var result: Tcp?
        private var started = false

        init(_ connection: NWConnection) { self.connection = connection }

        private var denied: Bool { connection.currentPath?.unsatisfiedReason == .localNetworkDenied }

        private static func refused(_ error: NWError) -> Bool {
            if case .posix(let code) = error { return code == .ECONNREFUSED }
            return false
        }

        func start(timeout: Double, queue: DispatchQueue, _ continuation: CheckedContinuation<Tcp, Never>) {
            lock.lock()
            if let result {
                // Cancelada antes de empezar.
                lock.unlock()
                continuation.resume(returning: result)
                return
            }
            self.continuation = continuation
            started = true
            lock.unlock()
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.finish(.open)
                case .waiting(let error):
                    // Rechazada o denegada se sabe ya; lo demás (sin ruta, sin respuesta) espera al plazo.
                    if self.denied { self.finish(.denied) } else if TcpProbe.refused(error) { self.finish(.refused) }
                case .failed(let error):
                    self.finish(self.denied ? .denied : TcpProbe.refused(error) ? .refused : .silent)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { self.finish(self.denied ? .denied : .silent) }
        }

        func finish(_ value: Tcp) {
            lock.lock()
            guard result == nil else { lock.unlock(); return }
            result = value
            let waiting = continuation
            continuation = nil
            let cancel = started
            lock.unlock()
            if cancel { connection.cancel() }
            waiting?.resume(returning: value)
        }
    }

    /// Si Cider responde en `ip` (con `token`, o pidiéndolo si no hay).
    static func answers(_ ip: String, port: Int, token: String?) async -> Bool {
        guard let url = URL(string: "http://\(ip):\(port)/api/v2/client/info") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.2
        if let token { request.setValue(token, forHTTPHeaderField: "apptoken") }
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        let body = String(decoding: data, as: UTF8.self)
        return token != nil ? status == 200 && body.contains("framework") : status == 403 && body.contains("UNAUTHORIZED_APP_TOKEN")
    }

    /// Direcciones de las redes locales, primero `preferred` y luego las más cercanas a la propia.
    /// Subredes mayores que /22 se limitan a la /24 propia para no tardar demasiado.
    static func candidates(preferred: String?) -> [String] {
        #if targetEnvironment(simulator)
        // En el simulador (CI) el Cider de demostración está en el propio Mac: no se recorre la red del runner.
        return Array(Set([preferred, "127.0.0.1"].compactMap { $0 }))
        #endif
        var out: [String] = preferred.map { [$0] } ?? []
        var seen = Set(out)
        for (own, prefix) in localSubnets() {
            let p = min(max(prefix, 22), 30)
            let mask: UInt32 = p == 0 ? 0 : ~UInt32(0) << (32 - p)
            let net = own & mask
            let size = UInt32(1) << (32 - p)
            let hosts = (1..<(size - 1)).map { net + $0 }.filter { $0 != own }
                .sorted { abs(Int64($0) - Int64(own)) < abs(Int64($1) - Int64(own)) }
            for h in hosts {
                let ip = "\(h >> 24 & 0xFF).\(h >> 16 & 0xFF).\(h >> 8 & 0xFF).\(h & 0xFF)"
                if seen.insert(ip).inserted { out.append(ip) }
            }
        }
        return out
    }

    /// (dirección propia, prefijo) de las interfaces IPv4 privadas que valen.
    private static func localSubnets() -> [(UInt32, Int)] {
        var list: [(UInt32, Int)] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = Int32(ifa.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let maskPtr = ifa.pointee.ifa_netmask else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            guard isPrivate(ip) else { continue }
            list.append((ip, mask.nonzeroBitCount))
        }
        return list
    }

    private static func isPrivate(_ ip: UInt32) -> Bool {
        let a = ip >> 24, b = (ip >> 16) & 0xFF
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
    }
}

/// Resultado de `PcFinder.scan`: Cider, o solo el puente (Cider cerrado), o nada; si había red local donde
/// buscar y si iOS denegó el permiso de red local.
struct ScanResult {
    var cider: String?
    var bridgeOnly: String?
    var localNetwork: Bool
    var denied: Bool
}

/// Lo que responde una dirección en el puerto del puente.
enum HostCheck {
    /// Cider contesta: el problema es otro.
    case cider
    /// El puerto acepta y cierra: el puente funciona pero Cider no contesta.
    case ciderClosed
    /// La máquina rechaza la conexión: está encendida pero el puente no corre.
    case bridgeStopped
    /// Sin respuesta: dirección equivocada, PC apagado, otra red o un firewall.
    case silent
    /// iOS no deja a la app usar la red local.
    case denied
}
