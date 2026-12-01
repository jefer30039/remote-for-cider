import Shared
import SwiftUI

/// Favoritos y biblioteca de Apple Music con el permiso `account` (como Android): con las credenciales de
/// MusicKit que da Cider se escribe en la cuenta directamente (`CiderApi.account`, shared). Sin el permiso
/// (emparejado con una versión anterior) el ⋮ ofrece "Activar favoritos y biblioteca", que vuelve a pedir el
/// emparejamiento. Guarda en memoria lo leído (valoraciones e ids de biblioteca) y enseña avisos breves.
/// `-demoAccount YES` (CI): permiso concedido y todo en memoria, sin llamar a Apple.
@MainActor
@Observable
final class Account {
    static let shared = Account()

    enum Access { case unknown, granted, needsPermission, unsupported }
    enum Favorite: Equatable { case unrated, favorite, suggestLess }

    private(set) var access: Access = .unknown
    /// Valoración por "tipo:id"; sin clave = aún sin leer.
    private(set) var ratings: [String: Favorite] = [:]
    /// Id de biblioteca por "tipo:id" del catálogo (nil = no está); sin clave = aún sin leer.
    private(set) var libraryIds: [String: String?] = [:]
    /// Artistas (id de catálogo) en Favoritos; sin entrada = aún no se sabe.
    private(set) var artistFavorites: [String: Bool] = [:]
    /// Aviso breve ("Añadido a la biblioteca"…), lo pinta `AccountToast`.
    private(set) var toast: LocalizedStringKey?
    private var toastTask: Task<Void, Never>?

    private let demo = UserDefaults.standard.bool(forKey: "demoAccount")
    /// `-demoAccount needs` (CI): emparejado sin el permiso, para ver "Activar favoritos y biblioteca".
    private let demoNeeds = UserDefaults.standard.string(forKey: "demoAccount") == "needs"

    var granted: Bool { access == .granted }

    /// Al conectar (o cambiar de token): ¿hay permiso?
    func refresh(api: CiderApi?) async {
        ratings = [:]
        libraryIds = [:]
        if demo { access = .granted; return }
        if demoNeeds { access = .needsPermission; return }
        guard let api else { access = .unknown; return }
        let gen = generation
        do {
            let result = try await api.account.access()
            guard gen == generation else { return }
            switch result {
            case .granted: access = .granted
            case .needsPermission: access = .needsPermission
            default: access = .unsupported
            }
        } catch {
            if gen == generation { access = .unknown }
        }
    }

    private var refreshing = false
    private var lastAttempt = Date.distantPast
    /// Sube con cada `reset` (otro PC u otro token): una comprobación en vuelo del anterior no escribe.
    private var generation = 0

    /// Una sola comprobación a la vez y, si falla, como mucho cada 30 s (el estado de Cider llega varias
    /// veces por segundo).
    func refreshOnce(api: CiderApi?) {
        guard !refreshing, Date().timeIntervalSince(lastAttempt) > 30 else { return }
        refreshing = true
        lastAttempt = Date()
        let gen = generation
        Task {
            await refresh(api: api)
            if gen == generation { refreshing = false }
        }
    }

    func reset() {
        generation += 1
        refreshing = false
        lastAttempt = .distantPast
        access = .unknown
        ratings = [:]
        libraryIds = [:]
        artistFavorites = [:]
    }

    /// Solo se puede añadir a la biblioteca lo que es del catálogo (no `library-…` ni ids `i.`/`l.`/`p.`).
    static func isCatalog(type: String, id: String) -> Bool {
        !type.hasPrefix("library-") && !["i.", "l.", "p."].contains { id.hasPrefix($0) }
    }

    // MARK: Valoración

    func rating(type: String, id: String) -> Favorite? { ratings[key(type, id)] }

    /// Lee la valoración (al abrir el menú) si aún no se sabe.
    func loadRating(_ api: CiderApi?, type: String, id: String) {
        let k = key(type, id)
        guard granted, ratings[k] == nil else { return }
        if demo { ratings[k] = Favorite.unrated; return }
        guard let api else { return }
        Task {
            let r = try? await api.account.rating(type: type, id: id)
            ratings[k] = r == .favorite ? .favorite : r == .suggestLess ? .suggestLess : Favorite.unrated
        }
    }

    func setRating(_ api: CiderApi?, type: String, id: String, _ value: Favorite) {
        let k = key(type, id)
        let before = ratings[k]
        ratings[k] = value
        show(value == .favorite ? "Added to Favorites" : value == .suggestLess ? "You'll See Less Like This" : "Removed")
        if demo { return }
        guard let api else { return }
        Task {
            do {
                let wire: Rating? = value == .favorite ? .favorite : value == .suggestLess ? .suggestLess : nil
                try await api.account.setRating(type: type, id: id, rating: wire)
            } catch {
                ratings[k] = before
                show("Couldn't Update Your Library")
            }
        }
    }

    // MARK: Artistas favoritos

    /// Los artistas no se valoran: se añaden a Favoritos o se quitan (la ★ de su página).
    func loadArtistFavorite(_ api: CiderApi?, id: String) {
        guard granted, artistFavorites[id] == nil else { return }
        if demo { artistFavorites[id] = false; return }
        guard let api else { return }
        Task {
            if let on = try? await api.account.artistFavorite(id: id) { artistFavorites[id] = on.boolValue }
        }
    }

    func setArtistFavorite(_ api: CiderApi?, id: String, _ on: Bool) {
        let before = artistFavorites[id]
        artistFavorites[id] = on
        show(on ? "Added to Favorites" : "Removed")
        if demo { return }
        guard let api else { return }
        Task {
            do {
                try await api.account.setArtistFavorite(id: id, favorite: on)
            } catch {
                artistFavorites[id] = before
                show("Couldn't Update Your Library")
            }
        }
    }

    // MARK: Biblioteca

    /// ¿Está en la biblioteca? nil = aún no se sabe.
    func inLibrary(type: String, id: String) -> Bool? {
        guard let entry = libraryIds[key(type, id)] else { return nil }
        return entry != nil
    }

    func loadLibraryId(_ api: CiderApi?, type: String, id: String) {
        let k = key(type, id)
        guard granted, libraryIds[k] == nil else { return }
        if demo { libraryIds[k] = .some(type.hasPrefix("library-") ? id : nil); return }
        guard let api else { return }
        Task {
            if let found = try? await api.account.libraryId(type: type, id: id) {
                libraryIds[k] = .some(found)
            } else {
                libraryIds[k] = .some(nil)
            }
        }
    }

    func addToLibrary(_ api: CiderApi?, type: String, id: String) {
        let k = key(type, id)
        libraryIds[k] = .some("pending")
        show("Added to Library")
        if demo { return }
        guard let api else { return }
        Task {
            do {
                try await api.account.addToLibrary(type: type, id: id)
            } catch {
                libraryIds[k] = .some(nil)
                show("Couldn't Update Your Library")
            }
        }
    }

    func removeFromLibrary(_ api: CiderApi?, type: String, id: String) {
        let k = key(type, id)
        let before = libraryIds[k]
        libraryIds[k] = .some(nil)
        show("Removed from Library")
        if demo { return }
        guard let api else { return }
        Task {
            do {
                try await api.account.removeFromLibrary(type: type, id: id)
            } catch {
                libraryIds[k] = before
                show("Couldn't Update Your Library")
            }
        }
    }

    // MARK: Aviso

    func show(_ text: LocalizedStringKey) {
        toastTask?.cancel()
        withAnimation(Motion.noticeIn) { toast = text }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.noticeOut) { toast = nil }
        }
    }

    private func key(_ type: String, _ id: String) -> String { "\(type):\(id)" }
}

/// Aviso breve de vidrio abajo, sobre el miniplayer (añadido a la biblioteca, favorito…).
struct AccountToast: View {
    private let account = Account.shared

    var body: some View {
        if let text = account.toast {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("accountToast")
        }
    }
}

/// Favorito, sugerir menos y añadir a la biblioteca, en los menús de canción, álbum y playlist (solo con
/// el permiso de cuenta). Lee la valoración al abrir el menú.
struct AccountMenuItems: View {
    @Environment(RemoteStore.self) private var store
    let type: String
    let id: String
    /// En álbumes y playlists (su cabecera ya lleva "+"/"✓") no hace falta "Añadir a la biblioteca".
    var showAdd = true
    private let account = Account.shared

    var body: some View {
        if account.granted {
            Section {
                if showAdd, Account.isCatalog(type: type, id: id) {
                    Button("Add to Library", systemImage: "plus") { account.addToLibrary(store.api, type: type, id: id) }
                }
                let rating = account.rating(type: type, id: id)
                if rating == .favorite {
                    Button("Remove from Favorites", systemImage: "star.slash") { account.setRating(store.api, type: type, id: id, .unrated) }
                } else {
                    Button("Favorite", systemImage: "star") { account.setRating(store.api, type: type, id: id, .favorite) }
                }
                if rating == .suggestLess {
                    Button("Undo Suggest Less", systemImage: "hand.thumbsdown.fill") { account.setRating(store.api, type: type, id: id, .unrated) }
                } else {
                    Button("Suggest Less", systemImage: "hand.thumbsdown") { account.setRating(store.api, type: type, id: id, .suggestLess) }
                }
            }
            .onAppear { account.loadRating(store.api, type: type, id: id) }
        }
    }
}

/// "+" / "✓" de la cabecera de álbum o playlist: añadir a la biblioteca o, ya dentro, quitar con confirmación.
struct LibraryToggleButton: View {
    @Environment(RemoteStore.self) private var store
    let type: String
    let id: String
    @State private var confirming = false
    private let account = Account.shared

    var body: some View {
        // Mientras no se sabe, "+" desactivado (la página lo pide al abrirse).
        let inside = account.inLibrary(type: type, id: id)
        Button {
            if inside == true { confirming = true } else { account.addToLibrary(store.api, type: type, id: id) }
        } label: {
            Label(inside == true ? "In Library" : "Add to Library", systemImage: inside == true ? "checkmark" : "plus")
        }
        .disabled(inside == nil)
        .accessibilityIdentifier("libraryToggle")
        .confirmationDialog("Remove from Library?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { account.removeFromLibrary(store.api, type: type, id: id) }
            Button("Cancel", role: .cancel) {}
        }
    }
}
