import AVFoundation
import AVKit
import OSLog
import SwiftUI

private let airLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "airplay")

/// **Modo AirPlay (experimental).** El puente anuncia en la computadora un receptor AirPlay que no suena: si el
/// silencio de la app sale por él, la barra de volumen del bloqueo y las teclas del iPhone mueven el volumen de
/// Cider (probado el 2026-12-05; notas en `~/cider-remote-encargos/ios-volumen-remoto/LEEME.md`).
///
/// Lo que se prueba aquí es **quitar fricción al elegir esa salida**, que iOS solo deja elegir al usuario:
/// 1. `pickPrivately`: la clase interna `MPAVRoutingController` (descubre las rutas y elige una por nombre).
///    Puede no existir o no hacer nada según la versión de iOS; todo va con comprobaciones para no cerrar la app.
/// 2. Si no sirve, abrir el selector del sistema (`AVRoutePickerView`) sin que el usuario busque el botón.
/// Cada paso queda en `log`, que se ve y se copia en la hoja del equipo (no hay consola en el iPhone).
@MainActor
@Observable
final class AirPlayMode {
    static let shared = AirPlayMode()

    private static let enabledKey = "airplayMode"
    /// Lo lee también la cola de audio (`LockScreenPlayer`), fuera del hilo principal.
    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            note(enabled ? "modo activado" : "modo desactivado")
            if enabled { refresh() }
        }
    }
    var auto: Bool { didSet { UserDefaults.standard.set(auto, forKey: "airplayAuto") } }
    /// Volver sola a la salida del iPhone al cerrar la app o si Cider deja de responder.
    var autoReturn: Bool { didSet { UserDefaults.standard.set(autoReturn, forKey: "airplayAutoReturn") } }
    /// Texto que debe llevar el nombre del receptor (por defecto «Cider»).
    var receiverName: String { didSet { UserDefaults.standard.set(receiverName, forKey: "airplayReceiver") } }

    /// La salida actual, para enseñarla.
    private(set) var output = "—"
    private(set) var onReceiver = false
    private(set) var busy = false
    private(set) var log: [String] = []
    /// Resultado de «Explorar» (lista de funciones internas), para copiarlo con el diagnóstico.
    private(set) var probe = ""
    /// Nombres de dos atajos de la app Atajos que ponen la salida en el receptor y en el iPhone. Si están, los
    /// botones y lo automático los lanzan (la app salta a Atajos un momento y vuelve).
    var connectShortcut: String { didSet { UserDefaults.standard.set(connectShortcut, forKey: "airplayShortcutOn") } }
    var returnShortcut: String { didSet { UserDefaults.standard.set(returnShortcut, forKey: "airplayShortcutOff") } }
    /// Cómo se conecta: con el selector de AirPlay del sistema (un toque, sin salir de la app) o con los atajos
    /// (sin tocar, pero la app salta a Atajos un momento).
    var useShortcuts: Bool { didSet { UserDefaults.standard.set(useShortcuts, forKey: "airplayUseShortcuts") } }

    /// El selector del sistema que hay en pantalla (lo registra `RoutePickerHost`).
    @ObservationIgnored weak var picker: AVRoutePickerView?
    @ObservationIgnored private var routing: NSObject?
    @ObservationIgnored private var discovery: NSObject?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// Una sola apertura automática del selector por cada vez que la app pasa a primer plano.
    @ObservationIgnored private var pickerShownThisSession = false
    @ObservationIgnored private var offlineTask: Task<Void, Never>?
    @ObservationIgnored private var lastAutoAttempt: Date?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: Self.enabledKey)
        auto = d.object(forKey: "airplayAuto") as? Bool ?? true
        autoReturn = d.object(forKey: "airplayAutoReturn") as? Bool ?? true
        receiverName = d.string(forKey: "airplayReceiver") ?? "Cider"
        connectShortcut = d.string(forKey: "airplayShortcutOn") ?? ""
        returnShortcut = d.string(forKey: "airplayShortcutOff") ?? ""
        useShortcuts = d.bool(forKey: "airplayUseShortcuts")
        terminateObserver = NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appWillTerminate() }
        }
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.refresh()
                self.note("cambio de ruta (motivo \(reason)) → \(self.output)")
            }
        }
        refresh()
    }

    private func note(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("\(f.string(from: Date())) \(text)")
        if log.count > 60 { log.removeFirst(log.count - 60) }
        airLog.notice("\(text, privacy: .public)")
    }

    /// Lee la salida actual de la sesión de audio.
    func refresh() {
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        output = outs.isEmpty ? "—" : outs.map { $0.portName }.joined(separator: ", ")
        onReceiver = outs.contains { $0.portType == .airPlay && matches($0.portName) }
    }

    /// iOS a veces da «AirPlay» a secas como nombre de la salida: también cuenta.
    private func matches(_ name: String) -> Bool {
        let want = receiverName.trimmingCharacters(in: .whitespaces)
        return want.isEmpty || name.localizedCaseInsensitiveContains(want) || name.caseInsensitiveCompare("AirPlay") == .orderedSame
    }

    private func describeRoute() -> String {
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outs.map { "\($0.portType.rawValue) «\($0.portName)» \($0.uid)" }.joined(separator: " | ")
    }

    /// La app pasa a primer plano o acaba de conectar con Cider: si el modo y lo automático están puestos y la
    /// salida no es el receptor, intenta ponerla.
    func appBecameReady(foreground: Bool) {
        guard enabled else { return }
        refresh()
        guard auto, !onReceiver, !busy else { return }
        // Cerrar el selector o volver de Atajos devuelve la app a primer plano: sin este freno el intento
        // automático se repetía en bucle (visto en la prueba del 2026-12-06).
        if let last = lastAutoAttempt, Date().timeIntervalSince(last) < 60 { return }
        lastAutoAttempt = Date()
        pickerShownThisSession = false
        connect(userAsked: false)
    }

    /// Botón «Conectar»: primero sin selector; si no se puede, lo abre.
    func connect(userAsked: Bool = true) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            note("conectar (\(userAsked ? "botón" : "automático")); ruta: \(describeRoute())")
            if useShortcuts, runShortcut(connectShortcut) {
                await waitRoute(wantReceiver: true, seconds: 8, label: "tras el atajo")
                if onReceiver { return }
            }
            // Con el selector del sistema no se prueba la API interna (no cambia la salida y solo retrasa 7 s).
            if !useShortcuts {
                presentPicker()
                return
            }
            if await pickPrivately() {
                // AirPlay tarda en conectar (emparejar y abrir el flujo): en la primera prueba la ruta cambió 3 s
                // después de elegir. Se espera hasta 7 s mirando la ruta antes de dar la elección por fallida.
                var waited = 0.0
                while waited < 7 {
                    try? await Task.sleep(for: .milliseconds(500))
                    waited += 0.5
                    refresh()
                    if onReceiver { break }
                }
                note("tras elegir sin selector (\(waited) s) → \(output) (\(onReceiver ? "en el receptor" : "NO en el receptor"))")
                if onReceiver { return }
            }
            if userAsked || !pickerShownThisSession {
                pickerShownThisSession = true
                presentPicker()
            }
        }
    }

    /// Abre el selector de AirPlay del sistema pulsando por código el botón de `AVRoutePickerView`.
    func presentPicker() {
        guard let picker else { return note("selector: no hay AVRoutePickerView en pantalla") }
        func button(in view: UIView) -> UIButton? {
            if let b = view as? UIButton { return b }
            for sub in view.subviews { if let b = button(in: sub) { return b } }
            return nil
        }
        if let b = button(in: picker) {
            b.sendActions(for: .touchUpInside)
            note("selector: abierto por código")
        } else {
            note("selector: AVRoutePickerView sin botón interno")
        }
    }

    // MARK: Elegir sin selector (API interna)

    private enum Target { case receiver, local }

    /// Rutas de la última búsqueda, para elegir al instante (al cerrar la app no hay tiempo de buscar).
    @ObservationIgnored private var cachedLocal: NSObject?

    private func flag(_ object: NSObject, _ selector: String) -> Bool? {
        let sel = NSSelectorFromString(selector)
        guard object.responds(to: sel) else { return nil }
        typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: sel), to: BoolFn.self)(object, sel)
    }

    private func routeName(_ route: NSObject) -> String {
        let sel = NSSelectorFromString("routeName")
        return route.responds(to: sel) ? ((route.perform(sel)?.takeUnretainedValue() as? String) ?? "?") : "?"
    }

    private func pick(_ route: NSObject, on rc: NSObject) -> Bool {
        let pick = NSSelectorFromString("pickRoute:")
        guard rc.responds(to: pick) else {
            note("interna: sin pickRoute:")
            return false
        }
        typealias PickFn = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let ok = unsafeBitCast(rc.method(for: pick), to: PickFn.self)(rc, pick, route)
        note("interna: pickRoute(«\(routeName(route))») = \(ok)")
        return ok
    }

    /// Busca las rutas con `MPAVRoutingController` y elige la del receptor (por nombre) o la del propio iPhone.
    /// Devuelve si la llamada de elegir dijo que sí (hay que comprobar después la ruta real).
    private func pickPrivately(_ target: Target = .receiver) async -> Bool {
        guard let cls = NSClassFromString("MPAVRoutingController") as? NSObject.Type else {
            note("interna: no existe MPAVRoutingController")
            return false
        }
        let rc = routing ?? cls.init()
        routing = rc

        // Descubrimiento detallado (3), como hace el selector.
        let setMode = NSSelectorFromString("setDiscoveryMode:")
        if rc.responds(to: setMode) {
            typealias SetFn = @convention(c) (AnyObject, Selector, Int) -> Void
            unsafeBitCast(rc.method(for: setMode), to: SetFn.self)(rc, setMode, 3)
        } else {
            note("interna: sin setDiscoveryMode:")
        }
        try? await Task.sleep(for: .milliseconds(target == .local ? 600 : 2500))

        var routes: [NSObject] = []
        let fetch = NSSelectorFromString("fetchAvailableRoutesWithCompletionHandler:")
        let available = NSSelectorFromString("availableRoutes")
        if rc.responds(to: fetch) {
            let boxes = await withCheckedContinuation { (cont: CheckedContinuation<RouteList, Never>) in
                let once = Once(cont)
                let block: @convention(block) (NSArray?) -> Void = { array in
                    once.finish(RouteList(items: (array as? [NSObject]) ?? []))
                }
                _ = rc.perform(fetch, with: block)
                // Si iOS no contesta, no se queda esperando.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { once.finish(RouteList(items: [])) }
            }
            routes = boxes.items
        } else if rc.responds(to: available) {
            routes = (rc.perform(available)?.takeUnretainedValue() as? [NSObject]) ?? []
        } else {
            note("interna: sin lista de rutas")
        }

        func describe(_ r: NSObject) -> String {
            var marks: [String] = []
            if flag(r, "isPicked") == true { marks.append("elegida") }
            if flag(r, "isDeviceRoute") == true { marks.append("propia") }
            if flag(r, "isDeviceSpeakerRoute") == true { marks.append("altavoz") }
            return routeName(r) + (marks.isEmpty ? "" : " [\(marks.joined(separator: ","))]")
        }
        note("interna: \(routes.count) rutas: \(routes.map(describe).joined(separator: ", "))")

        let want = receiverName.trimmingCharacters(in: .whitespaces)
        let isReceiver: (NSObject) -> Bool = { !want.isEmpty && self.routeName($0).localizedCaseInsensitiveContains(want) }
        // La del iPhone: la que iOS marca como altavoz propio; si no lo dice, la primera que no es el receptor.
        let local = routes.first(where: { self.flag($0, "isDeviceSpeakerRoute") == true })
            ?? routes.first(where: { self.flag($0, "isDeviceRoute") == true && !isReceiver($0) })
            ?? routes.first(where: { !isReceiver($0) })
        if let local { cachedLocal = local }

        let chosen = target == .receiver ? routes.first(where: isReceiver) : local
        guard let chosen else {
            note(target == .receiver ? "interna: ninguna ruta con «\(want)»" : "interna: no encuentro la ruta del iPhone")
            stopDiscovery(rc)
            return false
        }
        let ok = pick(chosen, on: rc)
        stopDiscovery(rc)
        return ok
    }

    // MARK: Atajos

    /// Lanza un atajo por su nombre (`shortcuts://x-callback-url/run-shortcut`) y vuelve a la app al acabar
    /// (`x-success` con el esquema propio). Solo con la app en primer plano.
    private func runShortcut(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, UIApplication.shared.applicationState == .active else { return false }
        var c = URLComponents()
        c.scheme = "shortcuts"
        c.host = "x-callback-url"
        c.path = "/run-shortcut"
        c.queryItems = [URLQueryItem(name: "name", value: name),
                        URLQueryItem(name: "x-success", value: "remoteforcider://airplay"),
                        URLQueryItem(name: "x-cancel", value: "remoteforcider://airplay"),
                        URLQueryItem(name: "x-error", value: "remoteforcider://airplay-error")]
        guard let url = c.url else { return false }
        note("atajo «\(name)»: lanzado")
        UIApplication.shared.open(url) { [weak self] ok in
            Task { @MainActor in if !ok { self?.note("atajo: iOS no abrió Atajos") } }
        }
        return true
    }

    /// La app vuelve de Atajos (`remoteforcider://…`).
    func handle(url: URL) {
        guard url.scheme == "remoteforcider" else { return }
        note("vuelta de Atajos: \(url.host ?? "")")
        refresh()
    }

    private func waitRoute(wantReceiver: Bool, seconds: Double, label: String) async {
        var waited = 0.0
        while waited < seconds {
            try? await Task.sleep(for: .milliseconds(500))
            waited += 0.5
            refresh()
            if onReceiver == wantReceiver { break }
        }
        note("\(label) (\(waited) s) → \(output) (\(onReceiver ? "en el receptor" : "fuera del receptor"))")
    }

    // MARK: Explorar (qué ofrece este iOS)

    /// Lista las funciones internas relacionadas con rutas de varias clases, para saber qué probar.
    func explore() {
        let words = ["route", "outputdevice", "pick", "context", "discovery", "airplay"]
        func methods(_ cls: AnyClass, classMethods: Bool) -> [String] {
            var count: UInt32 = 0
            guard let target: AnyClass = classMethods ? object_getClass(cls) : cls,
                  let list = class_copyMethodList(target, &count) else { return [] }
            defer { free(list) }
            var out: [String] = []
            for i in 0..<Int(count) {
                let name = String(cString: sel_getName(method_getName(list[i])))
                let lower = name.lowercased()
                if words.contains(where: { lower.contains($0) }) { out.append((classMethods ? "+" : "-") + name) }
            }
            return out.sorted()
        }
        var text = "iOS \(UIDevice.current.systemVersion)\n"
        for name in ["MPAVRoutingController", "MPAVRoute", "MPAVOutputDeviceRoutingDataSource", "AVOutputContext",
                     "AVOutputDeviceDiscoverySession", "AVOutputDevice", "AVAudioSession", "MRAVOutputContext"] {
            guard let cls: AnyClass = NSClassFromString(name) else {
                text += "\n\(name): no existe\n"
                continue
            }
            let all = methods(cls, classMethods: true) + methods(cls, classMethods: false)
            text += "\n\(name) (\(all.count)):\n" + all.prefix(140).joined(separator: " ") + "\n"
        }
        probe = text
        note("explorar: \(text.count) caracteres (se copian con el diagnóstico)")
    }

    /// Segunda vía interna: `AVOutputContext` (el contexto de salida del sistema) con un dispositivo de
    /// `AVOutputDeviceDiscoverySession`. Aquí iOS contesta con un resultado, que dice por qué no (si no).
    func tryOutputContext(toReceiver: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            note("vía 2 (\(toReceiver ? "al receptor" : "al iPhone")); ruta: \(describeRoute())")
            guard let ctxCls = NSClassFromString("AVOutputContext"),
                  let dsCls = NSClassFromString("AVOutputDeviceDiscoverySession") as? NSObject.Type else {
                return note("vía 2: faltan AVOutputContext / AVOutputDeviceDiscoverySession")
            }
            // Contexto de salida.
            let ctxObject = ctxCls as AnyObject
            var context: NSObject?
            for name in ["sharedSystemAudioContext", "sharedAudioPresentationOutputContext", "auxiliaryOutputContext"] {
                let sel = NSSelectorFromString(name)
                if ctxObject.responds(to: sel), let c = ctxObject.perform(sel)?.takeUnretainedValue() as? NSObject {
                    context = c
                    note("vía 2: contexto \(name)")
                    break
                }
            }
            guard let context else { return note("vía 2: sin contexto de salida") }

            // Dispositivos.
            var device: NSObject?
            if toReceiver {
                let initSel = NSSelectorFromString("initWithDeviceFeatures:")
                let allocSel = NSSelectorFromString("alloc")
                guard dsCls.instancesRespond(to: initSel),
                      let raw = (dsCls as AnyObject).perform(allocSel)?.takeUnretainedValue() as? NSObject else {
                    return note("vía 2: sin initWithDeviceFeatures:")
                }
                typealias InitFn = @convention(c) (AnyObject, Selector, UInt) -> Unmanaged<AnyObject>?
                guard let session = unsafeBitCast(raw.method(for: initSel), to: InitFn.self)(raw, initSel, 1)?.takeUnretainedValue() as? NSObject else {
                    return note("vía 2: no se creó la búsqueda")
                }
                discovery = session
                let setMode = NSSelectorFromString("setDiscoveryMode:")
                if session.responds(to: setMode) {
                    typealias SetFn = @convention(c) (AnyObject, Selector, Int) -> Void
                    unsafeBitCast(session.method(for: setMode), to: SetFn.self)(session, setMode, 2)
                }
                try? await Task.sleep(for: .milliseconds(3000))
                let listSel = NSSelectorFromString("availableOutputDevices")
                let devices = session.responds(to: listSel) ? ((session.perform(listSel)?.takeUnretainedValue() as? [NSObject]) ?? []) : []
                let nameSel = NSSelectorFromString("name")
                func name(_ d: NSObject) -> String { d.responds(to: nameSel) ? ((d.perform(nameSel)?.takeUnretainedValue() as? String) ?? "?") : "?" }
                note("vía 2: \(devices.count) dispositivos: \(devices.map(name).joined(separator: ", "))")
                let want = receiverName.trimmingCharacters(in: .whitespaces)
                device = devices.first(where: { !want.isEmpty && name($0).localizedCaseInsensitiveContains(want) })
                if session.responds(to: setMode) {
                    typealias SetFn = @convention(c) (AnyObject, Selector, Int) -> Void
                    unsafeBitCast(session.method(for: setMode), to: SetFn.self)(session, setMode, 0)
                }
                guard device != nil else { return note("vía 2: no aparece «\(want)»") }
            } else {
                let local = NSSelectorFromString("sharedLocalDevice")
                if let devCls = NSClassFromString("AVOutputDevice"), (devCls as AnyObject).responds(to: local) {
                    device = (devCls as AnyObject).perform(local)?.takeUnretainedValue() as? NSObject
                }
                guard device != nil else { return note("vía 2: sin AVOutputDevice.sharedLocalDevice") }
            }

            // Elegir.
            let setSel = NSSelectorFromString("setOutputDevice:options:completionHandler:")
            guard context.responds(to: setSel), let device else { return note("vía 2: sin setOutputDevice:options:completionHandler:") }
            let done: @convention(block) (AnyObject?) -> Void = { [weak self] result in
                let text = result.map { String(describing: $0) } ?? "nil"
                Task { @MainActor in self?.note("vía 2: respuesta de iOS: \(text)") }
            }
            typealias SetDeviceFn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?, AnyObject) -> Void
            unsafeBitCast(context.method(for: setSel), to: SetDeviceFn.self)(context, setSel, device, nil, done as AnyObject)
            note("vía 2: setOutputDevice enviado")
            await waitRoute(wantReceiver: toReceiver, seconds: 7, label: "tras la vía 2")
        }
    }

    // MARK: Órdenes internas que contestan (para saber por qué iOS no cambia la salida)

    /// Describe lo que llega a un bloque de respuesta sin saber su tipo: 0/1 son booleanos; lo demás, un objeto
    /// (normalmente un NSError con el motivo).
    private nonisolated static func describe(_ raw: UnsafeRawPointer?) -> String {
        guard let raw else { return "nil" }
        let value = UInt(bitPattern: raw)
        if value <= 1 { return value == 1 ? "YES" : "NO" }
        let object = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
        if let error = object as? NSError {
            return "error \(error.domain) \(error.code): \(error.localizedDescription) \(error.userInfo)"
        }
        return String(describing: object)
    }

    /// Prueba las órdenes con respuesta de `MPAVRoutingController` hacia el receptor o el iPhone.
    func tryAnswered(toReceiver: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            note("órdenes con respuesta (\(toReceiver ? "al receptor" : "al iPhone")); ruta: \(describeRoute())")
            guard let cls = NSClassFromString("MPAVRoutingController") as? NSObject.Type else { return note("sin MPAVRoutingController") }
            let rc = routing ?? cls.init()
            routing = rc
            let setMode = NSSelectorFromString("setDiscoveryMode:")
            typealias SetFn = @convention(c) (AnyObject, Selector, Int) -> Void
            if rc.responds(to: setMode) { unsafeBitCast(rc.method(for: setMode), to: SetFn.self)(rc, setMode, 3) }
            try? await Task.sleep(for: .milliseconds(2500))
            let available = NSSelectorFromString("availableRoutes")
            let routes = (rc.perform(available)?.takeUnretainedValue() as? [NSObject]) ?? []
            let want = receiverName.trimmingCharacters(in: .whitespaces)
            let target = toReceiver
                ? routes.first(where: { !want.isEmpty && routeName($0).localizedCaseInsensitiveContains(want) })
                : routes.first(where: { flag($0, "isDeviceSpeakerRoute") == true })
            guard let target else { return note("no encuentro la ruta (\(routes.count) rutas)") }
            note("ruta elegida: \(routeName(target))")

            typealias Answer = @convention(block) (UnsafeRawPointer?) -> Void
            func answer(_ label: String) -> Answer {
                { [weak self] raw in
                    let text = AirPlayMode.describe(raw)
                    Task { @MainActor in self?.note("\(label): respuesta \(text)") }
                }
            }

            // 1. pickRoute:withPassword:completion:
            let a = NSSelectorFromString("pickRoute:withPassword:completion:")
            if rc.responds(to: a) {
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?, AnyObject) -> Void
                unsafeBitCast(rc.method(for: a), to: Fn.self)(rc, a, target, nil, answer("pickRoute:withPassword:completion:") as AnyObject)
                note("pickRoute:withPassword:completion: enviado")
                await waitRoute(wantReceiver: toReceiver, seconds: 5, label: "tras pickRoute+completion")
                if onReceiver == toReceiver { return stopDiscovery(rc) }
            }
            // 2. selectRoute:operation:completion: (0, 1 y 2: no se sabe cuál es «elegir»)
            let b = NSSelectorFromString("selectRoute:operation:completion:")
            if rc.responds(to: b) {
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, Int, AnyObject) -> Void
                for op in 0...2 {
                    unsafeBitCast(rc.method(for: b), to: Fn.self)(rc, b, target, op, answer("selectRoute op \(op)") as AnyObject)
                    note("selectRoute:operation:\(op) enviado")
                    await waitRoute(wantReceiver: toReceiver, seconds: 4, label: "tras selectRoute op \(op)")
                    if onReceiver == toReceiver { return stopDiscovery(rc) }
                }
            }
            // 3. +setActiveRoute:reason:completion: (de clase)
            let c = NSSelectorFromString("setActiveRoute:reason:completion:")
            if (cls as AnyObject).responds(to: c) {
                typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject, AnyObject) -> Void
                let method = (cls as AnyObject).method(for: c)
                unsafeBitCast(method, to: Fn.self)(cls, c, target, "Remote for Cider" as NSString, answer("+setActiveRoute:reason:completion:") as AnyObject)
                note("+setActiveRoute:reason:completion: enviado")
                await waitRoute(wantReceiver: toReceiver, seconds: 5, label: "tras setActiveRoute")
            }
            stopDiscovery(rc)
        }
    }

    // MARK: Volver al iPhone

    /// Botón «Volver al iPhone» y los casos automáticos (Cider desconectado un rato).
    func disconnect(reason: String) {
        guard !busy else { return }
        refresh()
        guard onReceiver else { return note("volver al iPhone (\(reason)): la salida ya no es el receptor") }
        busy = true
        Task {
            defer { busy = false }
            note("volver al iPhone (\(reason)); ruta: \(describeRoute())")
            if useShortcuts, runShortcut(returnShortcut) {
                await waitRoute(wantReceiver: false, seconds: 8, label: "tras el atajo")
                if !onReceiver { return }
            }
            guard await pickPrivately(.local) else { return }
            var waited = 0.0
            while waited < 5 {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 0.5
                refresh()
                if !onReceiver { break }
            }
            note("tras volver al iPhone (\(waited) s) → \(output) (\(onReceiver ? "SIGUE en el receptor" : "fuera del receptor"))")
        }
    }

    /// La computadora del puente (la pone `MainTabs` al conectar con Cider).
    @ObservationIgnored var bridgeHost: String?

    /// La app se cierra (deslizada en el selector de apps; iOS solo avisa si no estaba congelada, o sea con
    /// Cider sonando): se le pide al receptor que cuelgue, y el iPhone vuelve a su altavoz al instante. Prueba:
    /// el receptor escucha en el puerto 7012; en el puente irá por su API.
    func appWillTerminate() {
        guard enabled, autoReturn else { return }
        refresh()
        guard onReceiver, let host = bridgeHost else { return }
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(h):7012/colgar") else { return }
        var request = URLRequest(url: url, timeoutInterval: 1.5)
        request.httpMethod = "POST"
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.signal() }.resume()
        // iOS da unos segundos al cerrar: se espera la respuesta como mucho 1,5 s.
        _ = done.wait(timeout: .now() + 1.5)
    }

    /// Cider deja de responder: si sigue así 20 s, se vuelve al iPhone. `online` lo cancela.
    func ciderLink(online: Bool) {
        offlineTask?.cancel()
        offlineTask = nil
        guard enabled, autoReturn, !online else { return }
        offlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.disconnect(reason: "Cider no responde")
        }
    }

    private func stopDiscovery(_ rc: NSObject) {
        let setMode = NSSelectorFromString("setDiscoveryMode:")
        guard rc.responds(to: setMode) else { return }
        typealias SetFn = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(rc.method(for: setMode), to: SetFn.self)(rc, setMode, 0)
    }
}

/// Las rutas que devuelve la API interna (objetos de Objective-C, solo se usan en el hilo principal).
private struct RouteList: @unchecked Sendable {
    let items: [NSObject]
}

/// Reanuda una continuación una sola vez, llegue antes la respuesta o el tiempo límite.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<RouteList, Never>?

    init(_ cont: CheckedContinuation<RouteList, Never>) { self.cont = cont }

    func finish(_ value: RouteList) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

/// El selector de AirPlay del sistema. `hidden`: en la raíz de la app, casi invisible, para poder abrirlo por
/// código desde cualquier pantalla (necesita estar en la ventana y con tamaño).
struct RoutePickerHost: UIViewRepresentable {
    var register = true

    func makeUIView(context _: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .label
        view.activeTintColor = UIColor(Color.appAccent)
        if register { AirPlayMode.shared.picker = view }
        return view
    }

    func updateUIView(_: AVRoutePickerView, context _: Context) {}
}

/// Sección de la hoja del equipo.
struct AirPlayModeSection: View {
    @Bindable private var mode = AirPlayMode.shared

    var body: some View {
        Section {
            Toggle("AirPlay Mode (Experimental)", isOn: $mode.enabled)
            if mode.enabled {
                LabeledContent("Output") {
                    HStack(spacing: 6) {
                        Text(verbatim: mode.output)
                        Image(systemName: mode.onReceiver ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(mode.onReceiver ? Color.green : Color.secondary)
                    }
                }
                HStack {
                    Button {
                        mode.connect()
                    } label: {
                        HStack {
                            Text("Connect Volume to Cider")
                            if mode.busy { ProgressView().padding(.leading, 4) }
                        }
                    }
                    .disabled(mode.busy)
                    Spacer()
                    RoutePickerHost(register: false)
                        .frame(width: 30, height: 30)
                }
                Button("Back to iPhone") { mode.disconnect(reason: "botón") }
                    .disabled(mode.busy || !mode.onReceiver)
                Toggle("Connect Automatically", isOn: $mode.auto)
                Toggle("Return to iPhone Automatically", isOn: $mode.autoReturn)
                Picker("Connect With", selection: $mode.useShortcuts) {
                    Text("AirPlay Menu").tag(false)
                    Text("Shortcuts").tag(true)
                }
                LabeledContent("Shortcut to Connect") {
                    TextField("—", text: $mode.connectShortcut)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }
                LabeledContent("Shortcut to Return") {
                    TextField("—", text: $mode.returnShortcut)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }
                LabeledContent("Receiver Name") {
                    TextField("Cider", text: $mode.receiverName)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
        } footer: {
            Text("Sends the app's silent audio to the AirPlay receiver the bridge runs on your computer, so the iPhone volume buttons and the lock screen slider change Cider's volume.")
        }
        if mode.enabled {
            Section("Diagnostics") {
                Text(verbatim: mode.log.suffix(14).joined(separator: "\n"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Copy") { UIPasteboard.general.string = mode.log.joined(separator: "\n") + (mode.probe.isEmpty ? "" : "\n\n" + mode.probe) }
                Button(String("Explorar")) { mode.explore() }
                Button(String("Vía 2 → Cider")) { mode.tryOutputContext(toReceiver: true) }.disabled(mode.busy)
                Button(String("Vía 2 → iPhone")) { mode.tryOutputContext(toReceiver: false) }.disabled(mode.busy)
                Button(String("Con respuesta → Cider")) { mode.tryAnswered(toReceiver: true) }.disabled(mode.busy)
                Button(String("Con respuesta → iPhone")) { mode.tryAnswered(toReceiver: false) }.disabled(mode.busy)
            }
        }
    }
}
