import Darwin
import Foundation
import Shared
import SwiftUI
import UIKit

/// Informe de cierres sin servicios externos (como Android, `CrashReports.kt`): si la app se cierra por un
/// error, deja un texto en `Application Support/ultimo-cierre.txt`; al volver a abrirla, `CrashPrompt`
/// pregunta si enviarlo (se abre un issue nuevo de GitHub con el texto ya escrito, que la persona revisa
/// antes de publicar), copiarlo o descartarlo. Nada sale del iPhone sin que lo envíe ella.
///
/// Tres caminos llevan a un cierre en iOS y cada uno se recoge por su lado:
/// - **Kotlin** (`shared`): `CrashHook` entrega el error y la traza de Kotlin antes de que el runtime aborte.
/// - **Objective-C** (UIKit, Foundation): `NSSetUncaughtExceptionHandler`, con nombre, motivo y pila.
/// - **Swift y lo demás** (`fatalError`, índice fuera de rango, opcional vacío, acceso inválido): no hay
///   excepción, llega una señal. El manejador solo usa llamadas válidas dentro de una señal (`open`,
///   `write`, `backtrace`): escribe la señal y la pila con los símbolos, sin mensaje.
///
/// Los dos primeros acaban en `abort()`, que también dispara la señal: `crashWritten` evita que el
/// manejador de señales pise el informe bueno.
@Observable
final class CrashReports {
    static let shared = CrashReports()

    /// El informe del último cierre, si lo hay y no se ha contestado aún.
    private(set) var report: String?

    private static let maxChars = 5_000
    /// GitHub rechaza las direcciones de más de ~8 KB: el informe que va en el enlace se recorta a esto
    /// (ya codificado); "Copiar el informe" lleva el texto entero.
    private static let maxUrlBytes = 7_000

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("ultimo-cierre.txt")
    }

    private init() {
        // `-demoCrash YES` (CI): un informe de ejemplo para ver el aviso sin provocar un cierre.
        if UserDefaults.standard.bool(forKey: "demoCrash") {
            report = Self.readable("Error: kotlin.IllegalStateException: demo\n\(Self.header())Thread: main\n\nkotlin.IllegalStateException: demo\n    at 0   RemoteForCider   0x0000000104f2c1a4 kfun:cider.remote.CrashHook#crashForTesting(){} + 96\n", date: Date())
        } else {
            report = Self.load()
        }
        #if DEBUG
        // Para revisarlo en CI: el informe tal como se enseñaría y el enlace del issue.
        if let report {
            let url = Self.issueUrl(report)?.absoluteString ?? "(sin enlace)"
            try? "\(report)\n\n--- enlace (\(url.utf8.count) bytes) ---\n\(url)\n".write(to: Self.file.deletingLastPathComponent().appendingPathComponent("ultimo-cierre-revisado.txt"), atomically: true, encoding: .utf8)
        }
        #endif
    }

    func clear() {
        try? FileManager.default.removeItem(at: Self.file)
        report = nil
    }

    // MARK: Instalación

    /// Al arrancar, antes que nada. Lee primero el informe pendiente (`shared`) y luego pone los manejadores.
    static func install() {
        _ = shared
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        crashPath = strdup(file.path)
        let head = header()
        crashHeader = strdup(head)
        crashHeaderLength = head.utf8.count
        crashFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(crashMaxFrames))

        CrashHook.shared.install { error, trace in
            CrashReports.save(error: error, trace: trace)
        }
        NSSetUncaughtExceptionHandler { exception in
            CrashReports.save(error: "\(exception.name.rawValue): \(exception.reason ?? "")",
                               trace: exception.callStackSymbols.joined(separator: "\n"))
        }
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
            signal(sig, crashSignalHandler)
        }

        #if DEBUG
        // `-demoCrashNow swift|objc|kotlin` (CI): provoca un cierre de cada tipo a los 2 s, para comprobar
        // en el simulador que el informe se escribe.
        if let kind = UserDefaults.standard.string(forKey: "demoCrashNow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                switch kind {
                case "kotlin": CrashHook.shared.crashForTesting()
                case "objc": NSException(name: .internalInconsistencyException, reason: "demoCrashNow 192.168.0.110", userInfo: nil).raise()
                default: fatalError("demoCrashNow")
                }
            }
        }
        #endif
    }

    /// "App: versión (compilación)" y "Device: modelo, iOS X": se prepara al arrancar porque dentro de una
    /// señal no se puede componer texto.
    private static func header() -> String {
        let info = Bundle.main.infoDictionary
        let tag = info?["AppVersionTag"] as? String ?? info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "App: \(tag) (\(build))\nDevice: Apple \(model), iOS \(UIDevice.current.systemVersion)\n"
    }

    /// Excepciones de Kotlin y de Objective-C: aquí sí se puede usar Foundation.
    private static func save(error: String, trace: String) {
        guard crashWritten == 0 else { return }
        crashWritten = 1
        let thread = Thread.isMainThread ? "main" : (Thread.current.name.flatMap { $0.isEmpty ? nil : $0 } ?? "background")
        let text = "Error: \(error)\n\(header())Thread: \(thread)\n\n\(trace)\n"
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Lectura

    private static func load() -> String? {
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        let date = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
        return readable(String(decoding: data, as: UTF8.self), date: date ?? Date())
    }

    /// El informe como se enseña y se envía: con la hora (la del archivo: en una señal no se puede dar
    /// formato a una fecha), sin direcciones IP, con los espacios de relleno de la pila quitados y la traza
    /// recortada.
    private static func readable(_ raw: String, date: Date) -> String {
        let parts = raw.components(separatedBy: "\n\n")
        var head = parts[0].components(separatedBy: "\n").map { scrub($0) }
        if let first = head.first, first.count > 207 { head[0] = String(first.prefix(207)) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        head.append("Time: \(format.string(from: date))")
        var trace = scrub(parts.dropFirst().joined(separator: "\n\n"))
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trace.count > maxChars { trace = String(trace.prefix(maxChars)) + "\n…" }
        return head.joined(separator: "\n") + "\n\n" + trace
    }

    /// Sin direcciones de la red de quien lo envía (los errores de conexión las llevan en el mensaje).
    private static func scrub(_ text: String) -> String {
        text.replacingOccurrences(of: #"\b\d{1,3}(\.\d{1,3}){3}\b"#, with: "<ip>", options: .regularExpression)
    }

    /// Página de "nuevo issue" de GitHub con el título y el informe rellenos.
    static func issueUrl(_ report: String) -> URL? {
        let first = report.components(separatedBy: "\n").first { $0.hasPrefix("Error: ") }
        let title = "Crash (iOS): " + (first.map { String($0.dropFirst(7).prefix(80)) } ?? "app closed")
        var lines = report.components(separatedBy: "\n")
        var cut = false
        while true {
            let text = lines.joined(separator: "\n") + (cut ? "\n…" : "")
            let body = "<!-- Describe qué estabas haciendo / what were you doing? -->\n\n\n```\n\(text)\n```\n"
            var components = URLComponents(url: Updates.repoUrl.appending(path: "issues/new"), resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body)]
            // `URLComponents` deja el "+" tal cual y GitHub lo leería como un espacio.
            let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            components?.percentEncodedQuery = query
            guard let url = components?.url else { return nil }
            if url.absoluteString.utf8.count <= maxUrlBytes || lines.count <= 8 { return url }
            lines.removeLast(max(1, lines.count / 10))
            cut = true
        }
    }
}

// MARK: Manejador de señales

// Variables globales con valor inicial constante: el manejador las lee sin reservar memoria ni pasar por
// inicializaciones perezosas.
private var crashPath: UnsafeMutablePointer<CChar>?
private var crashHeader: UnsafeMutablePointer<CChar>?
private var crashHeaderLength = 0
private var crashFrames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
private let crashMaxFrames: Int32 = 64
private var crashWritten: Int32 = 0

private func crashPut(_ fd: Int32, _ text: StaticString) {
    _ = write(fd, text.utf8Start, text.utf8CodeUnitCount)
}

/// Dentro de una señal: solo `open`/`write`/`close` y `backtrace`. Después se repone el manejador del
/// sistema y se repite la señal para que la app se cierre como siempre (y iOS deje su propio informe).
private func crashSignalHandler(_ sig: Int32) {
    signal(sig, SIG_DFL)
    if crashWritten == 0, let path = crashPath {
        crashWritten = 1
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd >= 0 {
            crashPut(fd, "Error: Signal ")
            switch sig {
            case SIGABRT: crashPut(fd, "SIGABRT")
            case SIGSEGV: crashPut(fd, "SIGSEGV")
            case SIGBUS: crashPut(fd, "SIGBUS")
            case SIGILL: crashPut(fd, "SIGILL")
            case SIGTRAP: crashPut(fd, "SIGTRAP")
            case SIGFPE: crashPut(fd, "SIGFPE")
            default: crashPut(fd, "?")
            }
            crashPut(fd, "\n")
            if let header = crashHeader { _ = write(fd, header, crashHeaderLength) }
            crashPut(fd, "Thread: ")
            if pthread_main_np() != 0 { crashPut(fd, "main") } else { crashPut(fd, "background") }
            crashPut(fd, "\n\n")
            if let frames = crashFrames {
                let count = backtrace(frames, crashMaxFrames)
                backtrace_symbols_fd(frames, count, fd)
            }
            close(fd)
        }
    }
    raise(sig)
}

// MARK: Aviso

/// Si la app se cerró la última vez, pregunta si enviar el informe: Enviar (issue de GitHub relleno),
/// copiarlo o Ahora no. Es la alerta del sistema (de vidrio en iOS 26+), como el resto de confirmaciones
/// de la app. Sale un momento después de abrir, con la app ya detrás; cualquiera de las tres respuestas
/// borra el informe.
struct CrashPrompt: ViewModifier {
    @Environment(\.openURL) private var openURL
    @State private var showing = false
    private let reports = CrashReports.shared

    func body(content: Content) -> some View {
        content
            .alert("Remote for Cider Closed Unexpectedly", isPresented: $showing) {
                Button("Send") {
                    if let report = reports.report, let url = CrashReports.issueUrl(report) { openURL(url) }
                    reports.clear()
                }
                .keyboardShortcut(.defaultAction)
                Button("Copy the Report") {
                    UIPasteboard.general.string = reports.report
                    reports.clear()
                    Account.shared.show("Report Copied")
                }
                Button("Not Now", role: .cancel) { reports.clear() }
            } message: {
                Text("Do you want to send a report? GitHub will open with the error already written, and you can review it before posting. It doesn't include addresses or account details.")
            }
            .task {
                guard reports.report != nil else { return }
                while Splash.shared.visible { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .milliseconds(700))
                showing = true
            }
    }
}
