import Shared
import SwiftUI
import UIKit

/// Mantener pulsado el miniplayer: la tarjeta de la canción que suena y su menú, como Apple Music en iOS 27
/// (grabación del usuario del 2026-12-07, «TWELVE» de Shygirl).
///
/// En Apple lo que se levanta es **la cápsula entera** (vidrio y contenido): se hincha un poco bajo el dedo,
/// se convierte en la tarjeta y mientras el menú está abierto la barra se queda sin ella. Con el `contextMenu`
/// de SwiftUI (dfe7192) solo se levantaba el contenido del miniplayer y la cápsula de vidrio de iOS
/// (`tabViewBottomAccessory`) se quedaba vacía debajo del menú («la animación no está perfecta», el usuario).
/// Por eso el menú es un `UIContextMenuInteraction` puesto en el contenedor de la cápsula
/// (`_UITabAccessoryContainer`, el mismo que esconde `SystemCapsuleHider`), con la cápsula como vista
/// previa de origen: UIKit la levanta, la esconde mientras dura el menú y la devuelve a su sitio al cerrar.
///
/// Las opciones son las de `SongMenuItems` con `nowPlaying` (sin reproducir ni la cola), hechas con UIKit.
struct MiniContextMenu: UIViewRepresentable {
    struct Song {
        let type: String
        let id: String
        let name: String
        let artist: String?
        let album: String?
        let artwork: Shared.Artwork?
    }

    /// `nil`: sin menú (sin canción, sin conexión, una emisora o con la hoja puesta).
    var song: Song?
    var store: RemoteStore
    var addToPlaylist: () -> Void
    var openRoute: (Route) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Probe { Probe(coordinator: context.coordinator) }

    func updateUIView(_ view: Probe, context: Context) {
        let c = context.coordinator
        c.song = song
        c.store = store
        c.addToPlaylist = addToPlaylist
        c.openRoute = openRoute
        view.attach()
    }

    /// Marca para reconocer (y no duplicar) el menú de esta pieza en el contenedor de la cápsula.
    final class Interaction: UIContextMenuInteraction {}

    final class Probe: UIView {
        let coordinator: Coordinator
        private weak var host: UIView?
        private weak var interaction: Interaction?

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func attach() {
            guard window != nil, let target = Self.container(above: self) else { return }
            if target === host, let mine = interaction, target.interactions.contains(where: { $0 === mine }) { return }
            detach()
            // Si el miniplayer se rehízo (barra minimizada ↔ desplegada), el de antes deja de mandar.
            for old in target.interactions where old is Interaction { target.removeInteraction(old) }
            let i = Interaction(delegate: coordinator)
            target.addInteraction(i)
            host = target
            interaction = i
            sheetLog.notice("menú del miniplayer en \(NSStringFromClass(type(of: target)), privacy: .public) · \(Self.describe(target), privacy: .public)")
        }

        func detach() {
            if let interaction, let host { host.removeInteraction(interaction) }
            interaction = nil
            host = nil
        }

        /// El contenedor de la cápsula: el antecesor más alto con «Accessory» en el nombre de su clase, sin
        /// pasar de la barra de pestañas (igual que `SystemCapsuleHider`).
        static func container(above view: UIView) -> UIView? {
            var found: UIView?
            var v = view.superview
            while let cur = v, !(cur is UIWindow) {
                let name = NSStringFromClass(type(of: cur))
                if name.range(of: "accessory", options: .caseInsensitive) != nil {
                    found = cur
                } else if name.contains("UITabBar") || name.contains("TabBarController") {
                    break
                }
                v = cur.superview
            }
            return found
        }

        /// Para el registro: tamaño del contenedor y sus hijos (de ahí sale la forma de la cápsula).
        static func describe(_ v: UIView) -> String {
            let kids = v.subviews.map { "\(NSStringFromClass(type(of: $0))) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))×\(Int($0.frame.height))" }
            return "\(Int(v.bounds.width))×\(Int(v.bounds.height)) [\(kids.joined(separator: "; "))]"
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var song: Song?
        weak var store: RemoteStore?
        var addToPlaylist: () -> Void = {}
        var openRoute: (Route) -> Void = { _ in }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let song else { return nil }
            let account = Account.shared
            if account.granted { account.loadRating(store?.api, type: song.type, id: song.id) }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: {
                let card = UIHostingController(rootView: SongPreviewCard(name: song.name, artist: song.artist,
                                                                         album: song.album, artwork: song.artwork))
                card.view.backgroundColor = .clear
                card.preferredContentSize = card.sizeThatFits(in: CGSize(width: 420, height: 400))
                return card
            }, actionProvider: { [weak self] _ in
                self?.menu(for: song)
            })
        }

        /// Mientras el menú está abierto. La cápsula de vidrio la pinta iOS aparte (el grupo de vidrio de la barra):
        /// aunque UIKit esconda la vista de origen, quedaba una cápsula vacía en la barra (CI 48014754838). Apple
        /// la quita: aquí se funde con la transición al abrir y vuelve justo antes de cerrar, para que la tarjeta
        /// aterrice en ella. Es lo mismo que hace `SystemCapsuleHider` con la hoja.
        private var menuOpen = false

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) {
            guard let view = interaction.view else { return }
            menuOpen = true
            if let animator {
                animator.addAnimations { [weak self] in if self?.menuOpen == true { view.alpha = 0 } }
            } else {
                view.alpha = 0
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) {
            menuOpen = false
            interaction.view?.alpha = 1
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            capsule(interaction)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            capsule(interaction)
        }

        /// La cápsula entera como origen y destino del menú, recortada con su forma (sin fondo propio: el
        /// vidrio es el de iOS).
        private func capsule(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let view = interaction.view, view.window != nil else { return nil }
            let shape = Self.glassFrame(in: view)
            let p = UIPreviewParameters()
            p.backgroundColor = .clear
            p.visiblePath = UIBezierPath(roundedRect: shape, cornerRadius: shape.height / 2)
            p.shadowPath = p.visiblePath
            return UITargetedPreview(view: view, parameters: p)
        }

        /// El rectángulo de la cápsula de vidrio dentro del contenedor (si iOS deja margen alrededor); si no se
        /// encuentra, el contenedor entero.
        private static func glassFrame(in container: UIView) -> CGRect {
            for sub in container.subviews where !sub.isHidden && sub.bounds.height > 20 {
                let name = NSStringFromClass(type(of: sub))
                if sub is UIVisualEffectView || name.contains("Glass") || name.contains("Platter") || name.contains("Background") {
                    return sub.frame
                }
            }
            return container.bounds
        }

        private func menu(for s: Song) -> UIMenu {
            let account = Account.shared
            let api = store?.api
            // Iconos del color del texto según el aspecto del sistema, como el resto de menús de canción.
            let ink: UIColor = SongPreviewCard.systemScheme() == .dark ? .white : .black
            func icon(_ name: String) -> UIImage? {
                UIImage(systemName: name)?.withTintColor(ink, renderingMode: .alwaysOriginal)
            }
            func action(_ key: String.LocalizationValue, _ image: String, _ run: @escaping () -> Void) -> UIAction {
                UIAction(title: String(localized: key), image: icon(image)) { _ in run() }
            }

            var row: [UIMenuElement] = []
            if account.granted {
                if Account.isCatalog(type: s.type, id: s.id) {
                    row.append(action("Add to Library", "plus.circle.fill") { account.addToLibrary(api, type: s.type, id: s.id) })
                }
                if account.rating(type: s.type, id: s.id) == .favorite {
                    row.append(action("Remove from Favorites", "star.slash.fill") { account.setRating(api, type: s.type, id: s.id, .unrated) })
                } else {
                    row.append(action("Favorite", "star.fill") { account.setRating(api, type: s.type, id: s.id, .favorite) })
                }
            }
            row.append(action("Share", "square.and.arrow.up.fill") { [weak self] in
                Task { if let url = await self?.links(s)?.url.flatMap(URL.init(string:)) { share(url) } }
            })

            var sections: [UIMenuElement] = [
                UIMenu(title: "", options: .displayInline, preferredElementSize: .medium, children: row),
                UIMenu(title: "", options: .displayInline, children: [
                    action("Add to a Playlist…", "text.badge.plus") { [weak self] in self?.addToPlaylist() },
                ]),
                UIMenu(title: "", options: .displayInline, children: [
                    action("Go to Album", "square.stack") { [weak self] in
                        Task { if let r = await self?.links(s)?.album?.route { self?.openRoute(r) } }
                    },
                    action("Go to Artist", "music.microphone") { [weak self] in
                        Task { if let r = await self?.links(s)?.artist?.route { self?.openRoute(r) } }
                    },
                ]),
            ]
            if account.granted {
                let less = account.rating(type: s.type, id: s.id) == .suggestLess
                sections.append(UIMenu(title: "", options: .displayInline, children: [
                    less
                        ? action("Undo Suggest Less", "hand.thumbsdown.fill") { account.setRating(api, type: s.type, id: s.id, .unrated) }
                        : action("Suggest Less", "hand.thumbsdown") { account.setRating(api, type: s.type, id: s.id, .suggestLess) },
                ]))
            }
            return UIMenu(title: "", children: sections)
        }

        private func links(_ s: Song) async -> SongLinks? {
            guard let api = store?.api else { return nil }
            return await SongLinksCache.get(api, s.id)
        }
    }
}
