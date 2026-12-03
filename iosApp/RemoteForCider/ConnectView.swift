import Shared
import SwiftUI

/// Bienvenida y emparejamiento, como presentación (igual que Android): fondo agrupado, luces de colores
/// que se mueven arriba, icono y nombre en el centro y, abajo, el estado de la búsqueda, "Emparejar con
/// Cider" y un enlace que abre una hoja para escribir la dirección a mano. Al abrir busca solo el Cider
/// de la red (el puente responde que falta el token) y rellena la dirección; "Emparejar" pide permiso a
/// Cider, que muestra un diálogo en el PC. Si no se llega a Cider, una fila encima del estado dice la causa
/// (`Trouble`: sin red, permiso de red local, puente, dirección o Cider cerrado) y abre la hoja con las
/// comprobaciones y qué hacer.
struct ConnectView: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var host = ""
    /// En el simulador, el puerto del Cider de demostración (sin puente).
    #if targetEnvironment(simulator)
    @State private var port = "10767"
    #else
    @State private var port = String(Connection.defaultPort)
    #endif
    @State private var token = ""
    @State private var pairing = false
    @State private var searching = false
    /// Sin PC a la vista (búsqueda sin resultado o conexión fallida): qué falla, comprobado paso a paso.
    @State private var trouble: Trouble?
    @State private var troubleOpen = false
    @State private var vpn = false
    /// La dirección se escribió a mano: la búsqueda automática no la pisa.
    @State private var hostEdited = false
    @State private var message: String?
    @State private var manual = false
    /// Cuándo deja Cider de esperar la respuesta del emparejamiento (responde 408 a los 2 min).
    @State private var pairingEnds = Date.distantPast
    /// En las capturas, la cuenta atrás fija.
    @State private var demoLeft: Int?
    private static let pairingTimeout: TimeInterval = 120

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            ZStack(alignment: .top) {
                Color(.systemGroupedBackground)
                WelcomeGlow()
                    .frame(height: full * 0.62)
                VStack(spacing: 0) {
                    // La cabecera va siempre a la misma altura (centro del icono al 40 % de la pantalla, donde
                    // caía con el bloque de abajo más corto). Antes iba centrada en lo que dejaba ese bloque y
                    // saltaba al aparecer la fila de `Trouble` o un mensaje. Solo sube si no cabe.
                    Color.clear
                        .frame(minHeight: 0, maxHeight: max(0, full * 0.4 - 40 - geo.safeAreaInsets.top))
                        .layoutPriority(1)
                    // Con su alto entero como mínimo: si no cabe todo, cede el hueco de arriba y no los textos.
                    header
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 24)
                    bottom
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, geo.safeAreaInsets.top)
                .padding(.bottom, geo.safeAreaInsets.bottom + 8)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $manual) { manualSheet }
        .sheet(isPresented: $troubleOpen) {
            if let trouble {
                TroubleSheet(trouble: trouble, port: Int(port) ?? Connection.defaultPort, vpn: vpn, onSearch: {
                    message = nil
                    // Cuando la hoja ya bajó: buscar borra la causa y la hoja se quedaría en blanco al cerrarse.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        await search()
                    }
                })
            }
        }
        // "Informe copiado" del aviso de cierre (dentro de la app lo pinta MainTabs).
        .overlay(alignment: .top) { AccountToast().padding(.top, 8).allowsHitTesting(false) }
        .task {
            if let state = UserDefaults.standard.string(forKey: "demoWelcome") { demo(state); return }
            // La búsqueda dispara el aviso de red local de iOS: que salga cuando la nota de arranque ya llegó
            // al icono, no encima de la animación.
            while Splash.shared.visible { try? await Task.sleep(for: .milliseconds(50)) }
            if store.revoked { message = String(localized: "Cider no longer accepts this pairing. Pair again.") }
            await search(force: false)
        }
        // El aviso de red local de iOS sale con la primera búsqueda y, mientras está en pantalla, las
        // peticiones fallan: al cerrarlo (la escena vuelve a estar activa) se busca otra vez. También al
        // volver de Ajustes, de instalar el puente o de abrir Cider.
        .onChange(of: phase) { _, new in
            if new == .active, host.isEmpty || trouble != nil, !troubleOpen, !manual, !searching, !pairing, !Splash.shared.visible,
               UserDefaults.standard.string(forKey: "demoWelcome") == nil {
                Task { await search() }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image("AboutIcon")
                .resizable()
                .frame(width: 80, height: 80)
                .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
                // La nota de la pantalla de arranque vuela hasta aquí; el icono espera oculto (Splash.swift).
                .opacity(Splash.shared.hideWelcomeIcon ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    Splash.shared.welcomeIconFrame = $0
                }
                .padding(.bottom, 10)
            Text(verbatim: "Remote for Cider")
                .font(.title2.bold())
            Text("Control Cider on your computer from your iPhone.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var bottom: some View {
        VStack(spacing: 16) {
            if let trouble, !searching, !pairing {
                TroubleRow(trouble: trouble) { troubleOpen = true }
            }
            statusLine
            if let message {
                VStack(spacing: 4) {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    // Esperando la respuesta en Cider: cuánto queda de los 2 minutos que da (AUTH_REQUEST_TIMEOUT).
                    if pairing { timeLeft }
                }
            } else if trouble == nil, !host.isEmpty, !searching, !pairing {
                // Antes de emparejar: que no pille por sorpresa el diálogo de permisos que sale en la computadora.
                Text("When you pair, Cider will ask for permission on your computer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            pairButton
            Button("Enter the Address Manually") { manual = true }
                .font(.body)
                .tint(.appAccent)
                .padding(.vertical, 6)
                .accessibilityIdentifier("manualButton")
        }
    }

    /// "Quedan m:ss" mientras Cider espera la respuesta en la computadora.
    private var timeLeft: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = demoLeft ?? max(0, Int(pairingEnds.timeIntervalSince(context.date).rounded(.up)))
            Text("\(String(format: "%d:%02d", left / 60, left % 60)) left")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
    }

    /// `-demoWelcome searching|found|waiting|denied|notFound|manual` (CI): cada estado fijo, sin red,
    /// para las capturas (la app de Android copia esta pantalla). Las causas de `Trouble`: `noNetwork`,
    /// `noPermission`, `notFound` (no aparece el puente), `stopped`, `silent` y `ciderClosed`; con
    /// `-demoTrouble YES` se abre su hoja y con `-demoVpn YES` sale la nota de la VPN.
    private func demo(_ state: String) {
        port = "10768"
        vpn = UserDefaults.standard.bool(forKey: "demoVpn")
        troubleOpen = UserDefaults.standard.bool(forKey: "demoTrouble")
        switch state {
        case "searching":
            searching = true
        case "waiting":
            host = "192.168.0.110"
            pairing = true
            demoLeft = 107
            message = String(localized: "Allow Remote for Cider in the dialog on your computer.")
        case "denied":
            host = "192.168.0.110"
            message = String(localized: "Cider denied the request.")
        case "notFound":
            trouble = .noBridge
        case "noNetwork":
            trouble = .noNetwork
        case "noPermission":
            trouble = .noPermission
        case "stopped":
            host = "192.168.0.110"
            trouble = .bridgeStopped(host)
        case "silent":
            host = "192.168.0.110"
            trouble = .silent(host)
        case "ciderClosed":
            host = "192.168.0.110"
            trouble = .ciderClosed(host)
        case "manual":
            trouble = .noBridge
            manual = true
            host = "192.168.0.110"
        default:
            host = "192.168.0.110"
        }
    }

    /// Estado de la búsqueda en una línea: indicador o icono, texto y recargar. El icono va centrado
    /// bajo el de la fila de `Trouble` y el botón de recargar acaba donde su flecha (margen de 14 pt).
    private var statusLine: some View {
        HStack(spacing: 12) {
            Group {
                if searching {
                    ProgressView()
                } else if !host.isEmpty, trouble == nil {
                    Image(systemName: "desktopcomputer").foregroundStyle(Color.appAccent)
                } else {
                    Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                }
            }
            .frame(width: 36)
            Group {
                if searching {
                    Text("Looking for your computer…")
                } else if !host.isEmpty, trouble != nil {
                    // Corto: con "Cider no respondió en …" la dirección se cortaba en un iPhone SE.
                    Text("No answer at \(host + ":" + port)")
                } else if !host.isEmpty {
                    Text("Cider found") + Text(verbatim: " · \(host):\(port)").foregroundStyle(.secondary)
                } else {
                    Text("Couldn't find Cider on this network.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            // Que quepa la dirección entera: en 393 pt de ancho (iPhone 16) hace falta 0,89 y en 375 (SE) 0,74.
            .minimumScaleFactor(0.7)
            .allowsTightening(true)
            Spacer(minLength: 0)
            if !searching {
                Button { Task { await search() } } label: {
                    Image(systemName: "arrow.clockwise").font(.body.weight(.semibold))
                }
                .tint(.appAccent)
                .accessibilityLabel("Search Again")
            }
        }
        .padding(.horizontal, 14)
    }

    private var pairButton: some View {
        Button {
            Task { await pair() }
        } label: {
            HStack(spacing: 8) {
                if pairing { ProgressView().tint(.white) }
                Text(pairing ? LocalizedStringKey("Waiting for Cider…") : LocalizedStringKey("Pair with Cider"))
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .tint(.appAccent)
        .disabled(host.isEmpty || pairing)
        .accessibilityIdentifier("pairButton")
    }

    /// Hoja "Escribir la dirección a mano": dirección, puerto y token; emparejar o conectar con token.
    private var manualSheet: some View {
        VStack(spacing: 14) {
            Text("Enter the Address Manually")
                .font(.headline)
                .padding(.top, 24)
                .padding(.bottom, 6)
            field("Computer Address", text: Binding(get: { host }, set: { host = $0; hostEdited = true; trouble = nil }), keyboard: .numbersAndPunctuation)
            field("Port", text: $port, keyboard: .numberPad)
            SecureField("Token (optional)", text: $token)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button {
                manual = false
                Task { await pair() }
            } label: {
                Text("Pair with Cider")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(.appAccent)
            .disabled(host.isEmpty || pairing)
            .padding(.top, 10)
            Button("Connect with Token") { finish(token: token) }
                .tint(.appAccent)
                .disabled(host.isEmpty || token.isEmpty)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(Color(.systemGroupedBackground))
        // Media pantalla, pero nunca menos de lo que mide el contenido: en un iPhone SE (667 pt de alto) la
        // mitad cortaba "Conectar con el token". Con el teclado se puede subir entera.
        .presentationDetents([.custom(ManualSheetDetent.self), .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        TextField(title, text: text)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 16)
            .frame(height: 50)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Busca Cider en la red y, si no aparece, decide la causa con lo que se vio. Con `force` la dirección
    /// encontrada pisa la escrita a mano (botón de recargar); la búsqueda al abrir no.
    private func search(force: Bool = true) async {
        searching = true
        trouble = nil
        defer { searching = false }
        let result = await PcFinder.scan(port: Int(port) ?? Connection.defaultPort)
        vpn = PcFinder.vpnActive()
        // Con el puente a la vista pero Cider cerrado se rellena su dirección: al abrir Cider basta emparejar.
        if let ip = result.cider ?? result.bridgeOnly, force || !hostEdited { host = ip }
        if result.cider != nil {
            trouble = nil
        } else if !result.localNetwork {
            trouble = .noNetwork
        } else if result.denied {
            trouble = .noPermission
        } else if let ip = result.bridgeOnly {
            trouble = .ciderClosed(ip)
        } else if host.isEmpty || !hostEdited {
            trouble = .noBridge
        } else {
            // Una dirección escrita a mano que la búsqueda no encontró: se mira qué responde ella.
            trouble = await hostTrouble()
        }
    }

    /// Qué pasa en la dirección del campo; nil si Cider contesta ahí.
    private func hostTrouble() async -> Trouble? {
        switch await PcFinder.check(host, port: Int(port) ?? Connection.defaultPort) {
        case .cider: nil
        case .ciderClosed: .ciderClosed(host)
        case .bridgeStopped: .bridgeStopped(host)
        case .silent: .silent(host)
        case .denied: .noPermission
        }
    }

    private func pair() async {
        pairing = true
        trouble = nil
        pairingEnds = Date.now.addingTimeInterval(Self.pairingTimeout)
        message = String(localized: "Allow Remote for Cider in the dialog on your computer.")
        defer { pairing = false }
        // La petición queda abierta hasta 2 min mientras el usuario va al PC: que el iPhone no se
        // bloquee ni suspenda la app entretanto (se perdería la respuesta y el token concedido).
        UIApplication.shared.isIdleTimerDisabled = true
        let background = UIApplication.shared.beginBackgroundTask(withName: "pairing")
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(background)
        }
        let client = CiderPairingClient()
        defer { client.close() }
        do {
            let result = try await client.request(host: host, port: Int32(Int(port) ?? Connection.defaultPort), appName: "Remote for Cider (iOS)")
            switch onEnum(of: result) {
            case .approved(let approved):
                finish(token: approved.token)
            case .denied:
                message = String(localized: "Cider denied the request.")
            case .timedOut:
                message = String(localized: "Nobody answered in Cider within 2 minutes.")
            case .tryLater:
                message = String(localized: "Cider is busy. Try again in a few seconds.")
            case .failed(let failed):
                await diagnose(fallback: String(localized: "Couldn't reach Cider: \(failed.error.message ?? "")"))
            }
        } catch {
            await diagnose(fallback: error.localizedDescription)
        }
    }

    /// El emparejamiento no llegó a Cider: se mira qué responde en esa dirección para decir qué falla en
    /// vez de un error genérico (que solo queda si Cider sí contesta y el problema es otro).
    private func diagnose(fallback: String) async {
        message = nil
        vpn = PcFinder.vpnActive()
        trouble = PcFinder.hasLocalNetwork() ? await hostTrouble() : .noNetwork
        if trouble == nil { message = fallback }
    }

    private func finish(token: String) {
        let connection = Connection(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: Int(port) ?? Connection.defaultPort, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        connection.save()
        store.connect(connection)
    }
}

/// Alto de la hoja "Escribir la dirección a mano": media pantalla o lo que mide su contenido (410 pt).
private struct ManualSheetDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        // 0,54 del máximo ≈ la mitad de la pantalla (lo que medía con `.medium`).
        min(max(context.maxDetentValue * 0.54, 410), context.maxDetentValue)
    }
}

/// Luces de colores suaves que se mueven detrás del icono (los valores de Android): cuatro manchas
/// radiales, radio 0,62 ± 0,12 del ancho, centros x = 0,5 + 0,42·cos θ y y = 0,3 + 0,22·sin(1,3θ + fase)
/// del alto de la zona, periodos 17/23/13/19 s; alfa 0,32 en claro y 0,28 en oscuro, fundidas hacia abajo
/// (opacas hasta el 45 %, transparentes al 100 %). A 24 fps; con "Reducir movimiento", quietas.
struct WelcomeGlow: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Blob {
        let color: Color
        let period: Double
        let phase: Double
    }

    private static let blobs = [
        Blob(color: Color(red: 0x00 / 255, green: 0x90 / 255, blue: 0xFC / 255), period: 17, phase: 0),
        Blob(color: Color(red: 0x8A / 255, green: 0x5C / 255, blue: 0xFF / 255), period: 23, phase: 2.1),
        Blob(color: Color(red: 0xFF / 255, green: 0x4F / 255, blue: 0x8B / 255), period: 13, phase: 4.0),
        Blob(color: Color(red: 0x3F / 255, green: 0xD0 / 255, blue: 0xFF / 255), period: 19, phase: 5.3),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let alpha = scheme == .dark ? 0.28 : 0.32
                for blob in Self.blobs {
                    let theta = 2 * Double.pi * t / blob.period
                    let center = CGPoint(x: size.width * (0.5 + 0.42 * cos(theta)),
                                         y: size.height * (0.3 + 0.22 * sin(1.3 * theta + blob.phase)))
                    let radius = size.width * (0.62 + 0.12 * sin(theta + blob.phase))
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .radialGradient(
                        Gradient(colors: [blob.color.opacity(alpha), blob.color.opacity(0)]),
                        center: center, startRadius: 0, endRadius: radius))
                }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
