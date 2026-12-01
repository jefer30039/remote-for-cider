import Shared
import SwiftUI

/// Bienvenida y emparejamiento, como presentación (igual que Android): fondo agrupado, luces de colores
/// que se mueven arriba, icono y nombre en el centro y, abajo, el estado de la búsqueda, "Emparejar con
/// Cider" y un enlace que abre una hoja para escribir la dirección a mano. Al abrir busca solo el Cider
/// de la red (el puente responde que falta el token) y rellena la dirección; "Emparejar" pide permiso a
/// Cider, que muestra un diálogo en el PC. Si no aparece, sugiere instalar el puente (tarjeta encima del
/// estado, con enlace al README).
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
    @State private var notFound = false
    @State private var message: String?
    @State private var manual = false

    private static let bridgeHelp = URL(string: "https://github.com/jefer30039/remote-for-cider#1-install-the-bridge-on-the-computer")!
    private static let bridgeHelpEs = URL(string: "https://github.com/jefer30039/remote-for-cider/blob/main/README.es.md#1-instalar-el-puente-en-la-computadora")!

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            ZStack(alignment: .top) {
                Color(.systemGroupedBackground)
                WelcomeGlow()
                    .frame(height: full * 0.62)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    header
                    Spacer(minLength: 24)
                    bottom
                }
                .padding(.horizontal, 24)
                .padding(.top, geo.safeAreaInsets.top)
                .padding(.bottom, geo.safeAreaInsets.bottom + 8)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $manual) { manualSheet }
        .task {
            if let state = UserDefaults.standard.string(forKey: "demoWelcome") { demo(state); return }
            // La búsqueda dispara el aviso de red local de iOS: que salga cuando la nota de arranque ya llegó
            // al icono, no encima de la animación.
            while Splash.shared.visible { try? await Task.sleep(for: .milliseconds(50)) }
            if store.revoked { message = String(localized: "Cider no longer accepts this pairing. Pair again.") }
            await search()
        }
        // El aviso de red local de iOS sale con la primera búsqueda y, mientras está en pantalla, las
        // peticiones fallan: al cerrarlo (la escena vuelve a estar activa) se busca otra vez. También al
        // volver de Ajustes o de instalar el puente.
        .onChange(of: phase) { _, new in
            if new == .active, host.isEmpty, !searching, !pairing, !Splash.shared.visible,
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
            if notFound { bridgeCard }
            statusLine
            if let message {
                Text(message)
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

    /// `-demoWelcome searching|found|waiting|denied|notFound|manual` (CI): cada estado fijo, sin red,
    /// para las capturas (la app de Android copia esta pantalla).
    private func demo(_ state: String) {
        port = "10768"
        switch state {
        case "searching":
            searching = true
        case "waiting":
            host = "192.168.0.110"
            pairing = true
            message = String(localized: "Allow Remote for Cider in the dialog on your computer.")
        case "denied":
            host = "192.168.0.110"
            message = String(localized: "Cider denied the request.")
        case "notFound":
            notFound = true
        case "manual":
            notFound = true
            manual = true
            host = "192.168.0.110"
        default:
            host = "192.168.0.110"
        }
    }

    /// Estado de la búsqueda en una línea: indicador o icono, texto y recargar.
    private var statusLine: some View {
        HStack(spacing: 10) {
            Group {
                if searching {
                    ProgressView()
                } else if !host.isEmpty {
                    Image(systemName: "desktopcomputer").foregroundStyle(Color.appAccent)
                } else {
                    Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                }
            }
            .frame(width: 24)
            Group {
                if searching {
                    Text("Looking for your computer…")
                } else if !host.isEmpty {
                    Text("Cider found") + Text(verbatim: " · \(host):\(port)").foregroundStyle(.secondary)
                } else {
                    Text("Couldn't find Cider on this network.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if !searching {
                Button { Task { await search() } } label: {
                    Image(systemName: "arrow.clockwise").font(.body.weight(.semibold))
                }
                .tint(.appAccent)
                .accessibilityLabel("Search Again")
            }
        }
        .padding(.horizontal, 8)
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

    /// Tarjeta del puente: blanca en claro, gris elevado en oscuro, esquinas de 22 (como Android).
    private var bridgeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Did you install the bridge?").font(.headline)
            Text("Cider only listens on the computer itself. The bridge lets your iPhone reach it on port 10768.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            SwiftUI.Link("How to install it", destination: Locale.current.language.languageCode?.identifier == "es" ? Self.bridgeHelpEs : Self.bridgeHelp)
                .font(.subheadline.weight(.semibold))
                .tint(.appAccent)
                .padding(.top, 2)
            // La otra causa habitual en el iPhone: haber denegado el permiso de red local.
            Text("Also check that this app is allowed to use the local network.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(.subheadline.weight(.semibold))
            .tint(.appAccent)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Hoja "Escribir la dirección a mano": dirección, puerto y token; emparejar o conectar con token.
    private var manualSheet: some View {
        VStack(spacing: 14) {
            Text("Enter the Address Manually")
                .font(.headline)
                .padding(.top, 24)
                .padding(.bottom, 6)
            field("Computer Address", text: $host, keyboard: .numbersAndPunctuation)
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
        .presentationDetents([.medium])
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

    private func search() async {
        searching = true
        defer { searching = false }
        let p = Int(port) ?? Connection.defaultPort
        if let ip = await PcFinder.find(port: p, token: nil, preferred: host.isEmpty ? nil : host) {
            host = ip
            notFound = false
        } else {
            notFound = host.isEmpty
        }
    }

    private func pair() async {
        pairing = true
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
                message = String(localized: "Couldn't reach Cider: \(failed.error.message ?? "")")
                notFound = true
            }
        } catch {
            message = error.localizedDescription
            notFound = true
        }
    }

    private func finish(token: String) {
        let connection = Connection(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: Int(port) ?? Connection.defaultPort, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        connection.save()
        store.connect(connection)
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
