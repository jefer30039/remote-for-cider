import AVFoundation
import AVKit
import OSLog
import SwiftUI

private let airLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "airplay")

/// **Modo AirPlay (experimental).** El puente de Linux instalado con `--with-airplay` anuncia en la computadora un
/// receptor AirPlay («Cider») que no suena: con el silencio de la app saliendo por él, las teclas de volumen del
/// iPhone y la barra del bloqueo mueven el volumen de Cider. Pruebas y decisiones en
/// `~/cider-remote-encargos/ios-volumen-remoto/LEEME.md`.
///
/// - **Conectar** solo lo puede hacer el usuario: con el selector de AirPlay del sistema (se abre por código, un
///   toque) o con dos atajos de la app Atajos (sin tocar; la app salta a Atajos un momento). Las funciones internas
///   de iOS para elegir la salida no sirven (iOS las rechaza por permisos, probado en iOS 27.2.1).
/// - **Volver al iPhone** lo hace el receptor colgando la conexión AirPlay: solo, si la app deja de estar conectada
///   al puente con Cider sonando (4 s) o en pausa (10 min) o si se cierra Cider; o cuando lo pide la app
///   (`POST :7012/hang-up`). El aviso de la app al cerrarse no llegaba, por eso lo decide la computadora.
@MainActor
@Observable
final class AirPlayMode {
    static let shared = AirPlayMode()

    private static let enabledKey = "airplayMode"
    /// Lo lee también la cola de audio (`LockScreenPlayer`), fuera del hilo principal.
    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Puertos del receptor del puente: AirPlay en 7010 y su API (estado y colgar) en 7012.
    private static let controlPort = 7012

    // MARK: Teclas que no llegan tras instalar o renovar

    /// **Fallo de iOS sin arreglo** (probado en iOS 27.2.1): si la app se instala —o SideStore la renueva, que vuelve
    /// a firmarla e instalarla (comprobado el 2026-12-07 con «Refresh»)— después del último encendido del iPhone, las
    /// teclas de volumen no llegan al receptor hasta reiniciarlo; la barra del bloqueo sí. Por eso el aviso solo sale
    /// en ese caso: instalación (o renovación) posterior al arranque.
    nonisolated static let installDate: Date? = {
        var dates: [Date] = []
        // La firma que deja SideStore dentro de la app: su fecha es la de la última instalación o renovación.
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url),
           let start = data.range(of: Data("<?xml".utf8)),
           let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
           let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
           let created = plist["CreationDate"] as? Date {
            dates.append(created)
        }
        // La carpeta de la app se crea de nuevo en cada instalación.
        if let created = try? Bundle.main.bundleURL.resourceValues(forKeys: [.creationDateKey]).creationDate {
            dates.append(created)
        }
        return dates.max()
    }()

    nonisolated static let bootDate: Date? = {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0, tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }()

    /// Verdadero si la app se instaló o renovó después del último encendido: las teclas no llegarán a Cider hasta
    /// reiniciar. En el simulador nunca (salvo `-demoAirPlayRestart YES`, para las capturas).
    nonisolated static let needsRestart: Bool = {
        if UserDefaults.standard.bool(forKey: "demoAirPlayRestart") { return true }
        #if targetEnvironment(simulator)
        return false
        #else
        guard let installed = installDate, let booted = bootDate else { return false }
        return installed > booted
        #endif
    }()

    /// Se avisa al encender o apagar el modo (`LockScreenPlayer` vuelve a poner el silencio con la otra política).
    nonisolated static let changedNotification = Notification.Name("AirPlayModeChanged")

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled != oldValue { NotificationCenter.default.post(name: Self.changedNotification, object: nil) }
            note(enabled ? "modo activado" : "modo desactivado")
            if enabled {
                refresh()
                Task { await checkReceiver() }
            }
        }
    }
    /// Abrir el selector (o lanzar el atajo) al abrir la app si la salida no es el receptor.
    var auto: Bool { didSet { UserDefaults.standard.set(auto, forKey: "airplayAuto") } }
    /// Nombres de dos atajos de la app Atajos que ponen la salida en el receptor y en el iPhone.
    var connectShortcut: String { didSet { UserDefaults.standard.set(connectShortcut, forKey: "airplayShortcutOn") } }
    var returnShortcut: String { didSet { UserDefaults.standard.set(returnShortcut, forKey: "airplayShortcutOff") } }
    /// Cómo se conecta: con el selector de AirPlay del sistema (por defecto, el que prefiere el usuario) o con los atajos.
    var useShortcuts: Bool { didSet { UserDefaults.standard.set(useShortcuts, forKey: "airplayUseShortcuts") } }
    /// Ya salió el aviso que invita a probar el modo (sale una sola vez, en la hoja de reproducción).
    var promptSeen: Bool { didSet { UserDefaults.standard.set(promptSeen, forKey: "airplayPromptSeen") } }
    /// La tarjeta que explica el modo está abierta (`AirPlayPromptLayer`).
    var introOpen = false

    /// Lo que contesta el receptor del puente (`GET :7012/status`).
    struct ReceiverStatus: Decodable, Equatable {
        let name: String
        let version: String?
        let connected: Bool
        let paired: Bool
        let pairing: Bool?
        let cider: Bool
    }

    /// `nil`: el receptor no contesta (no está instalado, la computadora no es Linux o un cortafuegos lo tapa).
    private(set) var receiver: ReceiverStatus?
    /// Ya se le preguntó al receptor al menos una vez.
    private(set) var receiverChecked = false
    /// La salida actual, para enseñarla.
    private(set) var output = "—"
    private(set) var onReceiver = false
    private(set) var busy = false
    private(set) var log: [String] = []

    /// La computadora del puente (la pone `MainTabs` al conectar con Cider).
    @ObservationIgnored var bridgeHost: String?
    /// El selector del sistema que hay en pantalla (lo registra `RoutePickerHost`).
    @ObservationIgnored weak var picker: AVRoutePickerView?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var lastAutoAttempt: Date?

    /// El nombre con el que el receptor se anuncia.
    var receiverName: String { receiver?.name ?? "Cider" }

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: Self.enabledKey)
        auto = d.object(forKey: "airplayAuto") as? Bool ?? true
        connectShortcut = d.string(forKey: "airplayShortcutOn") ?? ""
        returnShortcut = d.string(forKey: "airplayShortcutOff") ?? ""
        useShortcuts = d.bool(forKey: "airplayUseShortcuts")
        promptSeen = d.bool(forKey: "airplayPromptSeen")
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.refresh()
                self.note("cambio de ruta (motivo \(reason)) → \(self.output)")
            }
        }
        refresh()
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        let installed = Self.installDate.map { f.string(from: $0) } ?? "?"
        let booted = Self.bootDate.map { f.string(from: $0) } ?? "?"
        note("instalada \(installed), encendido \(booted)\(Self.needsRestart ? " → hace falta reiniciar" : "")")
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
        name.localizedCaseInsensitiveContains(receiverName) || name.caseInsensitiveCompare("AirPlay") == .orderedSame
    }

    // MARK: Receptor del puente

    private func controlURL(_ path: String) -> URL? {
        guard let host = bridgeHost, !host.isEmpty else { return nil }
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "http://\(h):\(Self.controlPort)\(path)")
    }

    /// Pregunta al receptor su estado (nombre, si Cider ya le dio permiso).
    func checkReceiver() async {
        guard let url = controlURL("/status") else {
            // Aún sin la dirección del puente: «no encontrado», no una rueda girando sin fin.
            receiver = nil
            receiverChecked = true
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let status: ReceiverStatus?
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            status = (response as? HTTPURLResponse)?.statusCode == 200 ? try? JSONDecoder().decode(ReceiverStatus.self, from: data) : nil
        } catch {
            status = nil
        }
        if status != receiver || !receiverChecked {
            note(status.map { "receptor «\($0.name)» \($0.version ?? "?"): \($0.paired ? "con permiso de Cider" : "sin permiso de Cider")" } ?? "receptor: no contesta en el puerto \(Self.controlPort)")
        }
        receiver = status
        receiverChecked = true
        refresh()
    }

    // MARK: Conectar

    /// La app pasa a primer plano o acaba de conectar con Cider: con el modo y lo automático puestos, si la salida
    /// no es el receptor, la pone (una vez por minuto como mucho: cerrar el selector o volver de Atajos devuelve la
    /// app a primer plano y sin este freno se repetía en bucle).
    func appBecameReady(foreground _: Bool) {
        guard enabled else { return }
        Task {
            await checkReceiver()
            guard auto, receiver != nil, !onReceiver, !busy else { return }
            if let last = lastAutoAttempt, Date().timeIntervalSince(last) < 60 { return }
            lastAutoAttempt = Date()
            connect(userAsked: false)
        }
    }

    /// Botón «Conectar el volumen a Cider».
    func connect(userAsked: Bool = true) {
        guard !busy else { return }
        note("conectar (\(userAsked ? "botón" : "automático"))")
        if useShortcuts, runShortcut(connectShortcut) {
            busy = true
            Task {
                defer { busy = false }
                await waitRoute(wantReceiver: true, seconds: 8, label: "tras el atajo")
                if !onReceiver, userAsked { presentPicker() }
            }
            return
        }
        presentPicker()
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
            note("selector: abierto")
        } else {
            note("selector: AVRoutePickerView sin botón interno")
        }
    }

    // MARK: Volver al iPhone

    /// Botón «Volver al iPhone»: el receptor cuelga y el iPhone vuelve a su altavoz al instante. Si el receptor no
    /// contesta, el atajo de volver o el selector.
    func disconnect() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            note("volver al iPhone")
            if let url = controlURL("/hang-up") {
                var request = URLRequest(url: url, timeoutInterval: 3)
                request.httpMethod = "POST"
                let code = (try? await URLSession.shared.data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
                note("receptor: colgar → \(code.map(String.init) ?? "sin respuesta")")
                if code == 200 {
                    await waitRoute(wantReceiver: false, seconds: 4, label: "tras colgar")
                    if !onReceiver { return }
                }
            }
            if useShortcuts, runShortcut(returnShortcut) {
                await waitRoute(wantReceiver: false, seconds: 8, label: "tras el atajo")
                if !onReceiver { return }
            }
            presentPicker()
        }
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
}

/// El selector de AirPlay del sistema. `register`: el de la raíz de la app, casi invisible, para poder abrirlo por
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
                LabeledContent("Receiver") {
                    if let r = mode.receiver {
                        HStack(spacing: 6) {
                            Text(verbatim: r.name)
                            if r.paired {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                            }
                        }
                    } else {
                        Text(mode.receiverChecked ? LocalizedStringKey("Not Found") : LocalizedStringKey("Checking…"))
                    }
                }
                if let r = mode.receiver, !r.paired {
                    Text(r.cider ? LocalizedStringKey("Approve “Remote for Cider (AirPlay)” in Cider on your computer.") : LocalizedStringKey("Open Cider on your computer: it will ask for permission once."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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
                    .disabled(mode.busy || mode.onReceiver)
                    Spacer()
                    RoutePickerHost(register: false)
                        .frame(width: 30, height: 30)
                }
                Button("Back to iPhone") { mode.disconnect() }
                    .disabled(mode.busy || !mode.onReceiver)
                if AirPlayMode.needsRestart {
                    Label {
                        Text("Restart the iPhone: the app was installed or renewed after it was turned on, and until you restart it the volume buttons won't reach Cider. The lock screen slider still works.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                    }
                }
                Toggle("Connect Automatically", isOn: $mode.auto)
                Picker("Connect With", selection: $mode.useShortcuts) {
                    Text("AirPlay Menu").tag(false)
                    Text("Shortcuts").tag(true)
                }
                if mode.useShortcuts {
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
                }
            }
        } footer: {
            Text("With the iPhone's audio output on the “Cider” AirPlay receiver, the volume buttons and the lock screen slider change Cider's volume. Needs the Linux bridge installed with --with-airplay. If you close the app, or leave Cider paused for 10 minutes, the sound goes back to the iPhone. After installing the app, or when SideStore renews it, restart the iPhone once or the volume buttons won't reach Cider.")
        }
        .task(id: mode.enabled) {
            if mode.enabled { await mode.checkReceiver() }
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
