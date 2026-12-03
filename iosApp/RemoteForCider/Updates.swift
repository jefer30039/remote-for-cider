import Foundation
import Observation
import UIKit

/// Versión publicada en GitHub más nueva que la instalada (con su `.ipa`).
struct AppUpdate: Equatable, Codable {
    let version: String
    let pageUrl: URL
    let ipaUrl: URL
}

/// Actualizaciones de la app de iOS, como el comprobador de Android: cada vez que se abre la app (como
/// mucho una vez por minuto) pregunta a GitHub por las releases y, si hay una con `.ipa` y versión mayor que la
/// instalada, la anuncia en el menú ⋮ y en "Acerca de". Se puede desactivar.
/// iOS no deja instalar desde la app: "Actualizar" abre SideStore con el enlace del `.ipa`
/// (`sidestore://install?url=…`) y, si SideStore no está, la página de la release.
/// Hasta la 2.0 las releases de iOS son pre-releases `ios-vX.Y.Z[-alpha.N]` (la "latest" es la de
/// Android), así que se recorre la lista y vale cualquier release con `.ipa`; desde la 2.0 las dos
/// apps comparten `vX.Y.Z` y la regla sigue valiendo: solo cuenta si trae `.ipa`.
@MainActor
@Observable
final class Updates {
    static let shared = Updates()

    private static let releasesUrl = URL(string: "https://api.github.com/repos/jefer30039/remote-for-cider/releases?per_page=30")!
    static let repoUrl = URL(string: "https://github.com/jefer30039/remote-for-cider")!
    /// Se comprueba cada vez que se abre la app (también al volver de segundo plano); solo se salta si
    /// la última fue hace menos de un minuto (GitHub da 60 consultas por hora sin sesión).
    private static let interval: TimeInterval = 60
    private let defaults = UserDefaults.standard

    private(set) var update: AppUpdate?
    /// La cápsula del aviso está esperando para salir o a la vista (entonces el punto del ⋮ no sale).
    var bannerActive = false
    /// Última versión anunciada con la cápsula (una sola vez por versión).
    var announced: String? = UserDefaults.standard.string(forKey: "updates.announced") {
        didSet { defaults.set(announced, forKey: "updates.announced") }
    }
    private(set) var checking = false
    /// Resultado de la última comprobación pedida a mano (para "Acerca de").
    private(set) var lastResult: Result?

    enum Result: Equatable { case upToDate, failed, found }

    /// Guardado en UserDefaults; propiedad almacenada para que la vista se entere del cambio.
    var enabled: Bool = UserDefaults.standard.object(forKey: "updates.enabled") as? Bool ?? true {
        didSet {
            defaults.set(enabled, forKey: "updates.enabled")
            if !enabled { update = nil; defaults.removeObject(forKey: "updates.latest") }
        }
    }

    /// Versión instalada con su etiqueta de alfa (`AppVersionTag` del Info.plist, p. ej. `0.1.0-alpha.2`).
    /// `-demoAppVersion 0.0.1` la cambia para probar el aviso en el simulador.
    let installed: String = UserDefaults.standard.string(forKey: "demoAppVersion")
        ?? Bundle.main.object(forInfoDictionaryKey: "AppVersionTag") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? "0"

    private init() {
        if let data = defaults.data(forKey: "updates.latest"),
           let saved = try? JSONDecoder().decode(AppUpdate.self, from: data),
           Self.compare(saved.version, installed) > 0 {
            update = saved
        }
    }

    /// Al abrir la app o volver a ella: comprueba si está activado y la última vez fue hace más de un minuto.
    func checkIfDue() {
        guard enabled else { return }
        let last = defaults.double(forKey: "updates.lastCheck")
        guard Date().timeIntervalSince1970 - last > Self.interval || UserDefaults.standard.string(forKey: "demoAppVersion") != nil else { return }
        Task { await check() }
    }

    /// Consulta GitHub ahora.
    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            var request = URLRequest(url: Self.releasesUrl)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { lastResult = .failed; return }
            let releases = try JSONDecoder().decode([Release].self, from: data)
            defaults.set(Date().timeIntervalSince1970, forKey: "updates.lastCheck")
            let newest = releases
                .filter { !$0.draft }
                .compactMap { r -> AppUpdate? in
                    // SideStore instala desde un enlace solo si el archivo se llama como el identificador de la
                    // app (`io.github.jefer30039.remoteforcider.ipa`): con otro nombre falla con "The bundle ID …
                    // does not match the one specified by the source" (visto en un iPhone 11, 2026-12-03). Cada
                    // release lleva ese archivo; si faltara, cualquier `.ipa`.
                    let bundleIpa = (Bundle.main.bundleIdentifier ?? "io.github.jefer30039.remoteforcider") + ".ipa"
                    guard let ipa = r.assets.first(where: { $0.name == bundleIpa }) ?? r.assets.first(where: { $0.name.hasSuffix(".ipa") }),
                          let ipaUrl = URL(string: ipa.browser_download_url),
                          let page = URL(string: r.html_url) else { return nil }
                    return AppUpdate(version: Self.version(fromTag: r.tag_name), pageUrl: page, ipaUrl: ipaUrl)
                }
                .max { Self.compare($0.version, $1.version) < 0 }
            if let newest, Self.compare(newest.version, installed) > 0 {
                update = newest
                defaults.set(try? JSONEncoder().encode(newest), forKey: "updates.latest")
                lastResult = .found
            } else {
                update = nil
                defaults.removeObject(forKey: "updates.latest")
                lastResult = .upToDate
            }
        } catch {
            lastResult = .failed
        }
    }

    /// Abre SideStore para instalar el `.ipa`; si no está, la página de la release.
    func install(_ update: AppUpdate) {
        var components = URLComponents()
        components.scheme = "sidestore"
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: update.ipaUrl.absoluteString)]
        if let sidestore = components.url, UIApplication.shared.canOpenURL(sidestore) {
            UIApplication.shared.open(sidestore)
        } else {
            UIApplication.shared.open(update.pageUrl)
        }
    }

    // MARK: Versiones

    /// `ios-v0.1.0-alpha.1` → `0.1.0-alpha.1`; `v2.0.0` → `2.0.0`.
    static func version(fromTag tag: String) -> String {
        var t = tag
        if t.hasPrefix("ios-") { t.removeFirst(4) }
        if t.hasPrefix("v") { t.removeFirst() }
        return t
    }

    /// Orden de SemVer: `0.1.0-alpha.1` < `0.1.0-alpha.2` < `0.1.0-beta.1` < `0.1.0` < `0.1.1`.
    static func compare(_ a: String, _ b: String) -> Int {
        func split(_ v: String) -> ([Int], [String]) {
            let parts = v.split(separator: "-", maxSplits: 1).map(String.init)
            // Una etiqueta vacía (`ios-v` a secas) no deja partes: sin esto, índice fuera de rango.
            guard let first = parts.first else { return ([0], []) }
            let core = first.split(separator: ".").map { Int($0) ?? 0 }
            let pre = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
            return (core, pre)
        }
        let (ca, pa) = split(a), (cb, pb) = split(b)
        for i in 0..<max(ca.count, cb.count, 3) {
            let x = i < ca.count ? ca[i] : 0, y = i < cb.count ? cb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        // Sin etiqueta (versión final) es mayor que cualquier alfa o beta.
        if pa.isEmpty || pb.isEmpty { return pa.isEmpty == pb.isEmpty ? 0 : (pa.isEmpty ? 1 : -1) }
        for i in 0..<max(pa.count, pb.count) {
            guard i < pa.count else { return -1 }
            guard i < pb.count else { return 1 }
            let x = pa[i], y = pb[i]
            if let nx = Int(x), let ny = Int(y) {
                if nx != ny { return nx < ny ? -1 : 1 }
            } else if x != y {
                return x < y ? -1 : 1
            }
        }
        return 0
    }

    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }
}
