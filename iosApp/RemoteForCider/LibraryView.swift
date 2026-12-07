import Shared
import SwiftUI
import UIKit

/// Biblioteca de Apple Music en iOS 26: fijados arriba (de 3 en 3), las categorías (Playlists,
/// Artistas, Álbumes, Canciones) y "Agregado recientemente" en dos columnas. Apple da hasta 150
/// agregados, de 10 en 10: las páginas siguientes se piden al acercarse al final.
struct LibraryView: View {
    @Environment(RemoteStore.self) private var store
    @State private var pins: [AmItem] = []
    @State private var recent: [AmItem]?
    @State private var recentEnd = false
    @State private var loadingMore = false
    @State private var failure: LoadFailure?

    private static let page: Int32 = 10
    private let columns = [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !pins.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 16) {
                        ForEach(pins, id: \.id) { pin in
                            PinTile(item: pin)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }

                VStack(spacing: 0) {
                    CategoryRow(title: "Playlists", symbol: "music.note.list", route: .playlists, id: "playlists")
                    CategoryRow(title: "Artists", symbol: "music.microphone", route: .artists, id: "artists")
                    CategoryRow(title: "Albums", symbol: "square.stack", route: .albums, id: "albums")
                    CategoryRow(title: "Songs", symbol: "music.note", route: .songs, id: "songs")
                }

                Text("Recently Added")
                    .font(.title3.bold())
                    .padding(.horizontal, 20)
                    .padding(.top, 30)
                    .padding(.bottom, 12)

                if let failure, recent == nil {
                    LoadErrorView(title: "Couldn't load", failure: failure)
                } else if let recent {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { i, item in
                            CoverTile(title: item.name, subtitle: item.attributes?.artistName ?? item.attributes?.curatorName,
                                      artwork: item.artwork, route: item.route)
                                .onAppear { if i >= recent.count - 4 { Task { await loadMore() } } }
                        }
                    }
                    .padding(.horizontal, 20)
                    if loadingMore { LoadingView() }
                } else {
                    LoadingView()
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("Library")
        // El título grande va en la fila de los botones, como en Apple Music.
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionMenuButton() } }
        .task(id: store.loadKey) { await load() }
        .refreshable { await load(reset: true) }
    }

    /// `.task` vuelve a correr cada vez que la página reaparece (al volver de un álbum o cambiar de
    /// pestaña): ahí solo se refresca la cabeza, sin tirar las páginas ya cargadas (la cuadrícula se
    /// encogía a 10 y el desplazamiento saltaba arriba). Deslizar para actualizar sí empieza de cero.
    private func load(reset: Bool = false) async {
        guard let api = store.api else { return }
        do {
            let first = try await api.recentlyAdded(limit: Self.page, offset: 0)
            if !reset, let current = recent, current.count > first.count {
                let head = Set(first.map { $0.type + $0.id })
                recent = first + current.filter { !head.contains($0.type + $0.id) }
            } else {
                recent = first
                recentEnd = first.count < Self.page
            }
            failure = nil
        } catch {
            if !Task.isCancelled { failure = LoadFailure(error) }
        }
        if let fresh = try? await api.libraryPins() { pins = fresh }
    }

    private func loadMore() async {
        guard let api = store.api, let current = recent, !recentEnd, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await api.recentlyAdded(limit: Self.page, offset: Int32(current.count))
            // La lista pudo cambiar mientras tanto (refresco de la cabeza): se parte de la de ahora.
            let now = recent ?? current
            let known = Set(now.map { $0.type + $0.id })
            recent = now + next.filter { !known.contains($0.type + $0.id) }
            if next.count < Self.page { recentEnd = true }
        } catch {
            // Un fallo de red no es el final de la lista: se reintenta al volver a acercarse al final.
        }
    }
}

/// Fila de categoría: icono rojo a la izquierda, flecha a la derecha y separador desde el texto.
private struct CategoryRow: View {
    let title: LocalizedStringKey
    let symbol: String
    let route: Route
    let id: String
    var divider = true

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: 0) {
                // Como Apple Music en iOS 27: icono del color del texto, centrado a 32 pt del borde (su
                // columna empieza en el margen de la página), y el texto del tamaño de una fila normal.
                Image(systemName: symbol)
                    .font(.system(size: 21))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                    .padding(.trailing, 17)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(height: 53)
            .overlay(alignment: .bottom) {
                if divider { Divider().padding(.leading, 41) }
            }
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library-\(id)")
    }
}

/// Fijado: carátula (círculo si es artista) con el nombre centrado debajo.
private struct PinTile: View {
    @Environment(RemoteStore.self) private var store
    let item: AmItem

    var body: some View {
        if let route = item.route?.slotted("pin") {
            NavigationLink(value: route) { content }.buttonStyle(.plain)
        } else {
            Button { store.play(type: item.type, id: item.id) } label: { content }.buttonStyle(.plain)
        }
    }

    private var content: some View {
        let artist = item.type.hasSuffix("artists")
        return VStack(spacing: 4) {
            Group {
                if artist && item.artwork == nil {
                    Monogram(name: item.name)
                } else if artist {
                    CoverImage(artwork: item.artwork, pixels: 300, corner: 0).clipShape(Circle())
                } else {
                    CoverImage(artwork: item.artwork, pixels: 300, corner: 6)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .zoomSource(artist ? nil : item.route?.slotted("pin"))
            Text(item.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .multilineTextAlignment(.center)
        }
    }
}

/// Celda de cuadrícula: carátula y textos debajo, esquinas de 6 pt (Apple Music).
struct CoverTile: View {
    let title: String
    let subtitle: String?
    let artwork: Shared.Artwork?
    let route: Route?
    var explicit = false
    var circle = false
    var centered = false
    /// Sin ruta (canciones, emisoras): tocar hace esto.
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) { content }.buttonStyle(.plain)
            } else if let action {
                Button(action: action) { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityIdentifier("coverTile")
    }

    private var content: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 0) {
            Group {
                if circle && artwork == nil {
                    Monogram(name: title)
                } else if circle {
                    CoverImage(artwork: artwork, pixels: 400, corner: 0).clipShape(Circle())
                } else {
                    CoverImage(artwork: artwork, pixels: 400, corner: 6)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .zoomSource(circle ? nil : route)
            HStack(spacing: 4) {
                // 13 pt los dos renglones, como Apple Music.
                Text(title)
                    .font(.footnote)
                    .lineLimit(1)
                if explicit { ExplicitBadge(size: 10) }
            }
            .padding(.top, 7)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        // Su alto natural, no el que le proponga la fila: en un carrusel la fila toma el alto de la primera
        // tarjeta y, si esa tenía un renglón menos (una emisora sin subtítulo), la carátula de las demás
        // (`aspectRatio(.fit)`) encogía para caber (lo vio el usuario en «Escuchado recientemente»).
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
    }
}

/// La "E" de explícito de Apple Music.
struct ExplicitBadge: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "e.square.fill")
            .font(.system(size: size))
            .foregroundStyle(.secondary)
            .accessibilityLabel("Explicit")
    }
}

/// "…" de las raíces: el equipo conectado, buscarlo en la red, cambiar la dirección y olvidarlo.
struct ConnectionMenuButton: View {
    @Environment(RemoteStore.self) private var store
    @State private var editing = false
    @State private var address = ""
    @State private var about = false
    @State private var accountMessage: String?

    private static let forgetIcon = UIImage(systemName: "xmark.circle")!
        .withTintColor(.systemRed, renderingMode: .alwaysOriginal)

    var body: some View {
        Menu {
            if let update = Updates.shared.update {
                Section {
                    Button { Updates.shared.install(update) } label: {
                        Label { Text("Update Available: \(update.version)") } icon: { Image(uiImage: UpdateIcon.image) }
                    }
                }
            }
            if let c = store.connection {
                Section("Connected to") {
                    Text(verbatim: "\(c.host):\(c.port)")
                }
            }
            // Emparejado antes del permiso de cuenta: volver a pedirlo para favoritos y biblioteca.
            if Account.shared.access == .needsPermission {
                Section {
                    Button("Enable Favorites and Library", systemImage: "star.circle") {
                        Task { await enableAccount() }
                    }
                }
            }
            Button("Find the Computer on the Network", systemImage: "wifi") { store.searchNow() }
            Button("Check Connection", systemImage: "stethoscope") { ConnectionDoctor.shared.open = true }
            Button("Change Address…", systemImage: "pencil") {
                address = store.connection?.host ?? ""
                editing = true
            }
            Button(role: .destructive) { store.forget() } label: {
                // El `.tint(.primary)` del menú pintaría el icono del color del texto; con el rojo fijado
                // en la imagen va rojo como el texto (como Android).
                Label { Text("Forget This Computer") } icon: { Image(uiImage: Self.forgetIcon) }
            }
            Section {
                Button("About Remote for Cider", systemImage: "info.circle") { about = true }
            }
        } label: {
            Image(systemName: "ellipsis")
                // Punto rojo mientras haya una versión nueva (como Android).
                // Pegado a la esquina superior derecha del botón de vidrio (círculo de ~44 pt alrededor del
                // icono), 1 pt hacia fuera, como en Android.
                .overlay(alignment: .center) { UpdateDot().offset(x: 16.5, y: -16.5) }
        }
        // Sin el color de acento (como Android): en el color del texto.
        .tint(.primary)
        .accessibilityIdentifier("connectionMenu")
        .alert("Computer Address", isPresented: $editing) {
            TextField("192.168.0.110", text: $address)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.changeHost(address.trimmingCharacters(in: .whitespaces)) }
        }
        .sheet(isPresented: $about) { AboutView() }
        .alert(accountMessage ?? "", isPresented: Binding(get: { accountMessage != nil }, set: { if !$0 { accountMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        // `-demoAbout YES` (CI): abre "Acerca de" nada más aparecer, para las capturas.
        .onAppear { if UserDefaults.standard.bool(forKey: "demoAbout") { about = true } }
    }

    /// Vuelve a pedir el emparejamiento con el permiso de cuenta y cambia el token (como Android).
    private func enableAccount() async {
        guard let c = store.connection else { return }
        accountMessage = String(localized: "Allow Remote for Cider in the dialog on your computer.")
        let client = CiderPairingClient()
        defer { client.close() }
        do {
            let result = try await client.request(host: c.host, port: Int32(c.port), appName: "Remote for Cider (iOS)")
            switch onEnum(of: result) {
            case .approved(let approved):
                // La espera dura hasta 2 min: si entretanto se olvidó el PC o cambió, no se toca nada.
                guard store.connection == c else { return }
                let updated = Connection(host: c.host, port: c.port, token: approved.token)
                updated.save()
                store.connect(updated)
                accountMessage = nil
                Account.shared.show("Favorites and Library Enabled")
            case .denied:
                accountMessage = String(localized: "Cider denied the request.")
            case .timedOut:
                accountMessage = String(localized: "Nobody answered in Cider within 2 minutes.")
            case .tryLater:
                accountMessage = String(localized: "Cider is busy. Try again in a few seconds.")
            case .failed(let failed):
                accountMessage = String(localized: "Couldn't reach Cider: \(failed.error.message ?? "")")
            }
        } catch {
            accountMessage = error.localizedDescription
        }
    }
}

/// "Acerca de": versión, repositorio y avisos de marcas (como en Android).
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var news: WhatsNew.Batch?
    private static let repo = URL(string: "https://github.com/jefer30039/remote-for-cider")!

    var body: some View {
        let version = Updates.shared.installed
        @Bindable var updates = Updates.shared
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 6) {
                        Image("AboutIcon")
                            .resizable()
                            .frame(width: 80, height: 80)
                            // Sombra suave como en Android (negro 22 %, desenfoque 14 pt, 5 pt abajo).
                            .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
                            .padding(.bottom, 6)
                        Text(verbatim: "Remote for Cider").font(.title2.bold())
                        // Tocar la versión abre sus novedades (como Android).
                        Button { news = WhatsNew.Batch(items: WhatsNew.latest()) } label: {
                            HStack(spacing: 3) {
                                Text("Version \(version)")
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("aboutVersion")
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    if let update = updates.update {
                        Button {
                            updates.install(update)
                        } label: {
                            Label { Text("Update to \(update.version)") } icon: { Image(uiImage: UpdateIcon.image) }
                        }
                        .accessibilityIdentifier("installUpdate")
                        SwiftUI.Link(destination: update.pageUrl) {
                            Label("What's New", systemImage: "doc.text")
                        }
                    }
                    Toggle("Check for updates on launch", isOn: $updates.enabled)
                    Button {
                        Task { await updates.check() }
                    } label: {
                        HStack {
                            Text("Check Now")
                            Spacer()
                            if updates.checking {
                                ProgressView()
                            } else if let result = updates.lastResult {
                                Text(result == .upToDate ? LocalizedStringKey("Up to date")
                                     : result == .failed ? LocalizedStringKey("Couldn't check") : LocalizedStringKey("Update found"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(updates.checking)
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Asks GitHub for the latest release each time you open the app. Nothing else is sent. Updates install with SideStore.")
                }
                Section {
                    SwiftUI.Link(destination: Self.repo) {
                        Label("Source Code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    SwiftUI.Link(destination: Self.repo.appending(path: "issues")) {
                        Label("Report a Problem", systemImage: "exclamationmark.bubble")
                    }
                } footer: {
                    Text("Unofficial remote for Cider. Not affiliated with Cider Collective or Apple. Apple Music, Apple Digital Master and Apple Lossless are trademarks of Apple Inc.; Dolby Atmos is a trademark of Dolby Laboratories. MIT License © Jeferson Marín.")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $news) { batch in WhatsNewSheet(items: batch.items) }
    }
}
