import SwiftUI
import UIKit

/// Por qué no se llega a Cider (como Android, `PairingScreen.kt`): se decide con lo que respondió la red
/// (`PcFinder.scan`/`check`). Sin red local, permiso de red local denegado (solo existe en iOS), nadie en
/// el puerto del puente, la máquina rechaza el puerto (puente parado), silencio (dirección, apagada o
/// firewall) o el puente acepta y cierra (Cider cerrado o con la API apagada). Con la app ya emparejada
/// (`PcFinder.diagnose`) además: Cider responde pero no acepta el token, la computadora no aparece en esta
/// red, cambió de dirección o todo funciona.
enum Trouble: Equatable {
    case noNetwork
    case noPermission
    case noBridge
    case bridgeStopped(String)
    case silent(String)
    case ciderClosed(String)
    /// Emparejada: no responde en la dirección guardada ni aparece en esta red (casi siempre: fuera de casa).
    case notHere(String)
    /// Emparejada: Cider responde pero ya no acepta el token (se quitó la app en Cider).
    case rejected(String)
    /// Emparejada: Cider apareció en otra dirección (la sesión se cambia a ella).
    case moved(String)
    /// Emparejada: todo responde.
    case working(String)

    /// Nada que arreglar: todo funciona o ya se está reconectando.
    var fine: Bool {
        switch self {
        case .moved, .working: true
        default: false
        }
    }

    /// SF Symbols; todos existen en iOS 27 (vistos en el simulador). Regla del usuario (2026-12-02): si
    /// algún día hace falta uno que SF no traiga, no se cambia por otro distinto: se dibuja con su estilo.
    var symbol: String {
        switch self {
        case .noNetwork: "wifi.slash"
        case .noPermission: "hand.raised.fill"
        case .noBridge, .bridgeStopped: "cable.connector"
        // El portátil del botón del equipo de la hoja de reproducción: la misma computadora.
        case .silent, .notHere: "laptopcomputer"
        case .ciderClosed: "music.note.slash"
        case .rejected: "key.fill"
        case .moved, .working: "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .ciderClosed: .appAccent
        case .moved, .working: Color(.systemGreen)
        default: .orange
        }
    }

    var title: String {
        switch self {
        case .noNetwork: String(localized: "Connect to Wi‑Fi")
        case .noPermission: String(localized: "Allow Local Network Access")
        case .noBridge: String(localized: "The bridge didn't show up")
        case .bridgeStopped: String(localized: "The bridge isn't running")
        case .silent: String(localized: "Computer not responding")
        case .ciderClosed: String(localized: "Open Cider")
        case .notHere: String(localized: "Your computer isn't on this network")
        case .rejected: String(localized: "Cider doesn't accept this app")
        case .moved: String(localized: "Cider has a new address")
        case .working: String(localized: "Everything works")
        }
    }

    func detail(port: String) -> String {
        switch self {
        case .noNetwork: String(localized: "This iPhone isn't on a local network.")
        case .noPermission: String(localized: "iOS isn't letting this app look for devices on your network.")
        case .noBridge: String(localized: "Nothing on this network answers on port \(port).")
        case .bridgeStopped(let ip): String(localized: "\(ip) is reachable, but nothing is listening on port \(port).")
        case .silent(let ip): String(localized: "No answer from \(ip) on port \(port).")
        case .ciderClosed(let ip): String(localized: "The bridge is running on \(ip), but Cider isn't answering.")
        case .notHere(let ip): String(localized: "It doesn't answer at \(ip) and it doesn't show up on this network.")
        case .rejected(let ip): String(localized: "Cider answers at \(ip), but it no longer recognizes this app.")
        case .moved(let ip): String(localized: "Found at \(ip). Reconnecting…")
        case .working(let ip): String(localized: "Cider answers at \(ip).")
        }
    }

    enum Step { case ok, failed, unknown }

    /// Las comprobaciones en orden: red local → (permiso, solo si es lo que falla) → puente → Cider.
    func checks(port: String) -> [(Step, String)] {
        let network = String(localized: "This iPhone is on a local network")
        let bridge = String(localized: "The bridge answers on port \(port)")
        let cider = String(localized: "Cider answers")
        switch self {
        case .noNetwork:
            return [(.failed, network), (.unknown, bridge), (.unknown, cider)]
        case .noPermission:
            return [(.ok, network), (.failed, String(localized: "This app can use the local network")), (.unknown, bridge), (.unknown, cider)]
        case .ciderClosed:
            return [(.ok, network), (.ok, bridge), (.failed, cider)]
        case .rejected:
            return [(.ok, network), (.ok, bridge), (.failed, String(localized: "Cider accepts this app"))]
        case .moved, .working:
            return [(.ok, network), (.ok, bridge), (.ok, cider)]
        case .noBridge, .bridgeStopped, .silent, .notHere:
            return [(.ok, network), (.failed, bridge), (.unknown, cider)]
        }
    }

    func steps(port: String) -> [String] {
        let install = String(localized: "Install the bridge on the computer running Cider.")
        let firewall = String(localized: "If you use a firewall, allow TCP on port \(port).")
        // En el iPhone, haber denegado la red local da el mismo silencio que un puente que no está: si iOS
        // no lo dijo, se recuerda como último paso.
        let permission = String(localized: "Also check that this app is allowed to use the local network.")
        switch self {
        case .noNetwork:
            return [String(localized: "Connect this iPhone to your Wi‑Fi."),
                    String(localized: "Use the same network as the computer running Cider.")]
        case .noPermission:
            return [String(localized: "Open this app's settings."),
                    String(localized: "Turn on Local Network."),
                    String(localized: "Come back and search again.")]
        case .noBridge:
            return [install, String(localized: "Use the same network as the computer running Cider."), firewall, permission]
        case .bridgeStopped:
            return [install, String(localized: "If it's already installed, restart the computer.")]
        case .silent(let ip):
            return [String(localized: "Check that \(ip) is your computer's address."),
                    String(localized: "Check that it's on and on this Wi‑Fi."), firewall, permission]
        case .ciderClosed:
            return [String(localized: "Open Cider on the computer."),
                    String(localized: "If it's open, turn on its API (WebSockets) in Cider's connectivity settings."),
                    String(localized: "Search again.")]
        case .notHere:
            return [String(localized: "Use the same network as the computer running Cider."),
                    String(localized: "Check that the computer is on and Cider is open."), firewall]
        case .rejected:
            return [String(localized: "Pair the app again: Cider will ask you to allow it.")]
        case .moved, .working:
            return []
        }
    }
}

/// El icono de la causa en un círculo con su color al 15 %.
private struct TroubleBadge: View {
    let trouble: Trouble
    let size: CGFloat

    var body: some View {
        Image(systemName: trouble.symbol)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(trouble.tint)
            .frame(width: size, height: size)
            .background(trouble.tint.opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Fila compacta en la bienvenida: icono, la causa (hasta dos líneas) y "Ver qué falla"; al tocarla se abre
/// `TroubleSheet`. Tarjeta blanca (gris elevado en oscuro) con esquinas de 22, como Android.
struct TroubleRow: View {
    let trouble: Trouble
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                TroubleBadge(trouble: trouble, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: trouble.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("See what's wrong")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("troubleRow")
    }
}

/// Qué falla, con el estilo de "Acerca de": icono grande en círculo, título y una frase; las
/// comprobaciones (✓ / ✗ / ○), "Qué hacer" en pasos numerados (con la nota de la VPN al pie) y las acciones.
/// Con `trouble` nil, comprobando.
struct TroubleSheet: View {
    let trouble: Trouble?
    let port: Int
    let vpn: Bool
    /// "Buscar de nuevo" comprueba otra vez sin cerrar la hoja (diagnóstico con la app emparejada).
    var keepOpenOnSearch = false
    /// "Volver a emparejar" (solo si Cider ya no acepta la app).
    var onRepair: (() -> Void)?
    /// "Buscar de nuevo": la hoja se cierra antes, salvo con `keepOpenOnSearch`.
    let onSearch: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private static let bridgeHelp = URL(string: "https://github.com/jefer30039/remote-for-cider#1-install-the-bridge-on-the-computer")!
    private static let bridgeHelpEs = URL(string: "https://github.com/jefer30039/remote-for-cider/blob/main/README.es.md#1-instalar-el-puente-en-la-computadora")!

    var body: some View {
        NavigationStack {
            Group {
                if let trouble {
                    content(trouble)
                } else {
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large)
                        Text("Checking the connection…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        // Como "Acerca de", que hereda el acento de las pestañas: sin él, "Listo" sale del color del texto.
        .tint(.appAccent)
    }

    /// Icono de 22 pt y 12 de separación: la línea entre filas empieza siempre donde el texto (sin esto,
    /// unas veces salía desde el icono y otras desde el borde).
    private static let textInset: CGFloat = 34

    private func content(_ trouble: Trouble) -> some View {
        // Como texto: un número en un texto localizado saldría con separador de millares ("10,768").
        let p = String(port)
        let steps = trouble.steps(port: p)
        return List {
            Section {
                VStack(spacing: 6) {
                    TroubleBadge(trouble: trouble, size: 80)
                        .padding(.bottom, 8)
                    Text(verbatim: trouble.title)
                        .font(.title2.bold())
                    Text(verbatim: trouble.detail(port: p))
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section("Checks") {
                ForEach(Array(trouble.checks(port: p).enumerated()), id: \.offset) { _, check in
                    checkRow(check.0, check.1)
                }
            }
            if !steps.isEmpty {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(spacing: 12) {
                            Text(verbatim: String(index + 1))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(Color.appAccent, in: Circle())
                            Text(verbatim: step)
                        }
                        .alignmentGuide(.listRowSeparatorLeading) { _ in Self.textInset }
                    }
                } header: {
                    Text("What to Do")
                } footer: {
                    if vpn {
                        Text("A VPN is on: it may hide your computer. Turn it off or allow local network access.")
                    }
                }
            }
            Section {
                actions(trouble)
                Button {
                    if !keepOpenOnSearch { dismiss() }
                    onSearch()
                } label: {
                    Label(trouble.fine ? LocalizedStringKey("Check Again") : LocalizedStringKey("Search Again"), systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("troubleSearch")
            }
        }
    }

    private func checkRow(_ step: Trouble.Step, _ label: String) -> some View {
        HStack(spacing: 12) {
            Group {
                switch step {
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(.systemGreen))
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(.systemRed))
                case .unknown: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            // El círculo del símbolo queda de 22 pt, como el del número de los pasos.
            .font(.system(size: 22.5))
            .frame(width: 22)
            Text(verbatim: label)
                .foregroundStyle(step == .unknown ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in Self.textInset }
        .accessibilityElement(children: .combine)
    }

    /// Lo que se puede hacer desde el iPhone según la causa.
    @ViewBuilder private func actions(_ trouble: Trouble) -> some View {
        switch trouble {
        case .noNetwork:
            Button { openWifi() } label: { Label("Open Wi‑Fi Settings", systemImage: "wifi") }
        case .noPermission:
            Button { Self.openSettings() } label: { Label("Open Settings", systemImage: "gear") }
        case .noBridge, .silent:
            bridgeLink
            Button { Self.openSettings() } label: { Label("Open Settings", systemImage: "gear") }
        case .bridgeStopped:
            bridgeLink
        case .rejected:
            if let onRepair {
                Button {
                    dismiss()
                    onRepair()
                } label: {
                    Label("Pair Again", systemImage: "key")
                }
            }
        case .ciderClosed, .notHere, .moved, .working:
            EmptyView()
        }
    }

    @ViewBuilder private var bridgeLink: some View {
        let url = Locale.current.language.languageCode?.identifier == "es" ? Self.bridgeHelpEs : Self.bridgeHelp
        Button {
            openURL(url)
        } label: {
            Label("How to install it", systemImage: Trouble.noBridge.symbol)
        }
        // El puente se instala en la computadora y quien lo lee está en el iPhone: mandarse el enlace
        // (AirDrop, correo, mensajes…) en vez de teclear la dirección del README.
        ShareLink(item: url, subject: Text(verbatim: "Remote for Cider"), message: Text("Install the bridge on your computer")) {
            Label("Send the Link to Your Computer", systemImage: "square.and.arrow.up")
        }
    }

    /// Los ajustes de esta app: ahí está el interruptor de "Red local".
    private static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// iOS no tiene una dirección pública para abrir la Wi‑Fi: se prueba la de Ajustes y, si el sistema
    /// no la admite, se abren los ajustes de la app.
    private func openWifi() {
        guard let wifi = URL(string: "App-prefs:WIFI") else { return Self.openSettings() }
        UIApplication.shared.open(wifi, options: [:]) { opened in
            if !opened { Self.openSettings() }
        }
    }
}

/// Abre el diagnóstico de la conexión emparejada desde cualquier sitio (miniplayer sin conexión, menú "…").
@Observable
final class ConnectionDoctor {
    static let shared = ConnectionDoctor()
    var open = false
}

/// La hoja de `ConnectionDoctor`: comprueba la conexión emparejada al abrirse y con "Buscar de nuevo".
struct ConnectionDoctorSheet: View {
    @Environment(RemoteStore.self) private var store
    @State private var trouble: Trouble?
    @State private var vpn = false
    @State private var round = 0

    var body: some View {
        TroubleSheet(trouble: trouble, port: store.connection?.port ?? Connection.defaultPort, vpn: vpn,
                     keepOpenOnSearch: true,
                     onRepair: {
                         // "Volver a emparejar" = olvidar: la app vuelve a la bienvenida.
                         ConnectionDoctor.shared.open = false
                         store.forget()
                     },
                     onSearch: { round += 1 })
            .task(id: round) {
                trouble = nil
                // `-demoDoctor checking|notHere|rejected|moved|working` (CI): cada resultado fijo; `real` comprueba.
                if let demo = UserDefaults.standard.string(forKey: "demoDoctor"), demo != "real" {
                    vpn = UserDefaults.standard.bool(forKey: "demoVpn")
                    switch demo {
                    case "notHere": trouble = .notHere("192.168.0.110")
                    case "rejected": trouble = .rejected("192.168.0.110")
                    case "moved": trouble = .moved("192.168.0.124")
                    case "working": trouble = .working("192.168.0.110")
                    default: break
                    }
                    return
                }
                guard let connection = store.connection else { return }
                let result = await PcFinder.diagnose(connection)
                guard !Task.isCancelled else { return }
                vpn = PcFinder.vpnActive()
                // Si apareció en otra dirección, la sesión se cambia a ella (la misma búsqueda de siempre).
                if case .moved = result { store.searchNow() }
                trouble = result
            }
    }
}
