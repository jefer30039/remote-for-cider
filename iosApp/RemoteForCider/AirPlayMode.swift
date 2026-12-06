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

    /// El selector del sistema que hay en pantalla (lo registra `RoutePickerHost`).
    @ObservationIgnored weak var picker: AVRoutePickerView?
    @ObservationIgnored private var routing: NSObject?
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// Una sola apertura automática del selector por cada vez que la app pasa a primer plano.
    @ObservationIgnored private var pickerShownThisSession = false
    @ObservationIgnored private var offlineTask: Task<Void, Never>?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: Self.enabledKey)
        auto = d.object(forKey: "airplayAuto") as? Bool ?? true
        autoReturn = d.object(forKey: "airplayAutoReturn") as? Bool ?? true
        receiverName = d.string(forKey: "airplayReceiver") ?? "Cider"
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
        if foreground { pickerShownThisSession = false }
        refresh()
        guard auto, !onReceiver, !busy else { return }
        connect(userAsked: false)
    }

    /// Botón «Conectar»: primero sin selector; si no se puede, lo abre.
    func connect(userAsked: Bool = true) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            note("conectar (\(userAsked ? "botón" : "automático")); ruta: \(describeRoute())")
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

    /// La app se cierra (deslizada en el selector de apps): se elige la ruta del iPhone con lo que haya en
    /// caché, sin esperas (iOS deja muy poco tiempo).
    func appWillTerminate() {
        guard enabled, autoReturn, let rc = routing, let local = cachedLocal else { return }
        refresh()
        guard onReceiver else { return }
        _ = pick(local, on: rc)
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
                Button("Copy") { UIPasteboard.general.string = mode.log.joined(separator: "\n") }
            }
        }
    }
}
