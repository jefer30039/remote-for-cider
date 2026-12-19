import CFNetwork
import Darwin
import Foundation
import Network

/// Cabecera `Host` de las sondas a Cider (la misma que `CiderEndpoint.LOOPBACK_HOST` de shared): Cider 4.1
/// responde 403 `FORBIDDEN_HOST` a lo que le llega por el puente con otra `Host`.
let ciderLoopbackHost = "127.0.0.1:10767"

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
    /// API apagada), si iOS **denegó** la red local, o si no había red donde buscar. Cada dirección se
    /// prueba con `probe`, atada a su interfaz (ver `HostProbe`).
    static func scan(port: Int, budget: Double = 8) async -> ScanResult {
        let all = candidates(preferred: nil)
        guard hasLocalNetwork(), !all.isEmpty else { return ScanResult(cider: nil, bridgeOnly: nil, localNetwork: false, denied: false) }
        let subnets = localSubnets()
        let interfaces = await localInterfaces()
        return await withTaskGroup(of: Probe.self) { group in
            let deadline = Date().addingTimeInterval(budget)
            var next = 0
            var bridge: String?
            var denied = false
            func launch() {
                guard next < all.count else { return }
                let ip = all[next]
                next += 1
                let interface = owner(of: ip, in: subnets).flatMap { interfaces[$0] }
                group.addTask {
                    switch await probe(ip, port: port, interface: interface) {
                    case .cider: return .cider(ip)
                    case .bridge: return .bridge(ip)
                    case .denied: return .denied
                    case .other, .refused, .silent: return .nothing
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
        // Atada a la Wi‑Fi solo si la dirección es de su subred: una IP de Tailscale (100.x) sigue por la
        // VPN, para que conectar por ella funcione.
        let interfaces = await localInterfaces()
        let interface = owner(of: ip, in: localSubnets()).flatMap { interfaces[$0] }
        switch await probe(ip, port: port, interface: interface, timeout: 2) {
        case .cider: return .cider
        case .bridge: return .ciderClosed
        case .refused: return .bridgeStopped
        case .other, .silent: return .silent
        case .denied: return .denied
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
        request.setValue(ciderLoopbackHost, forHTTPHeaderField: "Host") // Cider 4.1
        request.setValue(token, forHTTPHeaderField: "apptoken")
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if status == 200 { return true }
        // FORBIDDEN_HOST (Cider 4.1 por el puente) no dice nada del token: no es «Cider no acepta esta app».
        if String(decoding: data, as: UTF8.self).contains("FORBIDDEN_HOST") { return nil }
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

    /// Lo que se vio en una dirección al probar el puerto del puente.
    fileprivate enum Seen {
        /// Contestó Cider (pide el token, o da sus datos si no lo exige).
        case cider
        /// Aceptó la conexión y la cerró sin mandar nada: el puente, sin Cider detrás.
        case bridge
        /// Contestó otra cosa o aceptó y se quedó callado: otro servicio en ese puerto.
        case other
        /// "Connection refused": la máquina existe y nadie escucha en el puerto.
        case refused
        /// Sin conexión en el plazo (dirección sin nadie, otra red, firewall).
        case silent
        /// iOS no deja a la app usar la red local (permiso denegado en Ajustes).
        case denied
    }

    private static let probeQueue = DispatchQueue(label: "pcfinder.probe")

    /// Una conexión TCP y un `GET /api/v2/client/info` sin token (como Android desde la 1.6.6). Con
    /// Network.framework: no bloquea hilos, dice si iOS denegó la red local y deja atar la conexión a una
    /// interfaz.
    private static func probe(_ ip: String, port: Int, interface: NWInterface?, timeout: Double = 0.6) async -> Seen {
        guard let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return .silent }
        let parameters = NWParameters.tcp
        // Atada a la interfaz de la red local: con una VPN activa las conexiones saldrían por ella, y
        // Tailscale acepta y cierra las que van a direcciones que no existen, igual que el puente con
        // Cider cerrado (en Android salían puentes falsos).
        if let interface { parameters.requiredInterface = interface }
        let request = Data("GET /api/v2/client/info HTTP/1.0\r\nHost: \(ciderLoopbackHost)\r\nConnection: close\r\n\r\n".utf8)
        let probe = HostProbe(NWConnection(host: NWEndpoint.Host(ip), port: p, using: parameters), request: request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                probe.start(timeout: timeout, queue: probeQueue, continuation)
            }
        } onCancel: {
            probe.finish(.silent)
        }
    }

    /// Las interfaces del sistema por nombre (`en0`…), para atar las sondas a la de la red local.
    private static func localInterfaces() async -> [String: NWInterface] {
        #if targetEnvironment(simulator)
        return [:]
        #else
        return await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let first = FirstCall()
            monitor.pathUpdateHandler = { path in
                guard first.take() else { return }
                monitor.cancel()
                continuation.resume(returning: Dictionary(path.availableInterfaces.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }))
            }
            monitor.start(queue: probeQueue)
        }
        #endif
    }

    private final class FirstCall: @unchecked Sendable {
        private let lock = NSLock()
        private var taken = false
        func take() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if taken { return false }
            taken = true
            return true
        }
    }

    /// La interfaz local en cuya subred cae `ip`, si la hay.
    private static func owner(of ip: String, in subnets: [(UInt32, Int, String)]) -> String? {
        let parts = ip.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 < 256 }) else { return nil }
        let address = parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3]
        return subnets.first { own, prefix, _ in
            let mask: UInt32 = prefix == 0 ? 0 : ~UInt32(0) << (32 - UInt32(prefix))
            return address & mask == own & mask
        }?.2
    }

    /// Una sonda: acaba una sola vez, con lo primero que se sepa. Hasta conectar vale el plazo de quien
    /// llama; ya conectada, 1,5 s para leer la respuesta (hasta 8 KB o el cierre).
    private final class HostProbe: @unchecked Sendable {
        private let connection: NWConnection
        private let request: Data
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Seen, Never>?
        private var result: Seen?
        private var started = false
        // Solo se tocan en la cola de la conexión.
        private var ready = false
        private var received = Data()

        init(_ connection: NWConnection, request: Data) {
            self.connection = connection
            self.request = request
        }

        private var denied: Bool { connection.currentPath?.unsatisfiedReason == .localNetworkDenied }

        private static func refused(_ error: NWError) -> Bool {
            if case .posix(let code) = error { return code == .ECONNREFUSED }
            return false
        }

        /// Con lo leído: Cider, otra cosa o, si no llegó ni un byte y cerró, el puente.
        private func verdict(closed: Bool) -> Seen {
            let text = String(decoding: received, as: UTF8.self)
            if text.contains("UNAUTHORIZED_APP_TOKEN") || text.contains("FORBIDDEN_HOST") || text.contains("\"framework\"") { return .cider }
            return received.isEmpty && closed ? .bridge : .other
        }

        func start(timeout: Double, queue: DispatchQueue, _ continuation: CheckedContinuation<Seen, Never>) {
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
                    guard !self.ready else { return }
                    self.ready = true
                    self.connection.send(content: self.request, completion: .contentProcessed { _ in })
                    self.receive()
                    // Aceptó y se quedó callado (o contesta a medias): otro servicio.
                    queue.asyncAfter(deadline: .now() + 1.5) { self.finish(self.verdict(closed: false)) }
                case .waiting(let error):
                    // Rechazada o denegada se sabe ya; lo demás (sin ruta, sin respuesta) espera al plazo.
                    if self.denied { self.finish(.denied) } else if HostProbe.refused(error) { self.finish(.refused) }
                case .failed(let error):
                    if self.ready {
                        self.finish(self.verdict(closed: true))
                    } else {
                        self.finish(self.denied ? .denied : HostProbe.refused(error) ? .refused : .silent)
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if !self.ready { self.finish(self.denied ? .denied : .silent) }
            }
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
                guard let self else { return }
                if let data { self.received.append(data) }
                let closed = complete || error != nil
                let seen = self.verdict(closed: closed)
                if seen == .cider || closed || self.received.count >= 8192 {
                    self.finish(seen)
                } else {
                    self.receive()
                }
            }
        }

        func finish(_ value: Seen) {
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
        request.setValue(ciderLoopbackHost, forHTTPHeaderField: "Host") // Cider 4.1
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
        for (own, prefix, _) in localSubnets() {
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

    /// (dirección propia, prefijo, nombre) de las interfaces IPv4 privadas que valen.
    private static func localSubnets() -> [(UInt32, Int, String)] {
        var list: [(UInt32, Int, String)] = []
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
            list.append((ip, mask.nonzeroBitCount, name))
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
