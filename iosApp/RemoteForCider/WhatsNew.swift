import SwiftUI

/// "Novedades" tras actualizar, como "What's New in Apple Music" (igual que Android, WhatsNew.kt): una
/// hoja con las novedades de las versiones que el usuario no ha visto (como mucho 5), una vez por
/// versión. No sale a quien empareja por primera vez. Las entradas se escriben a mano por versión.
enum WhatsNew {
    struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: LocalizedStringKey
        let text: LocalizedStringKey
    }

    /// Por versión (la etiqueta sin "ios-v"), de la más nueva a la más vieja.
    static let entries: [(version: String, items: [Item])] = [
        ("0.7.0-beta.1", [
            Item(symbol: "checkmark.circle", title: "Works with Cider 4.1",
                 text: "The app connects to the new version of Cider again. You'll need to pair it once more."),
            Item(symbol: "iphone.landscape", title: "Landscape Player",
                 text: "Turn your iPhone with the player open to see the cover large on one side and the controls on the other."),
        ]),
        ("0.6.2-beta.1", [
            Item(symbol: "hand.tap", title: "Mini Player Menu",
                 text: "Touch and hold the mini player to see the song that's playing and its options."),
            Item(symbol: "dot.radiowaves.left.and.right", title: "Clearer Live Radio",
                 text: "The player shows when you're listening to a station, even while it's starting."),
        ]),
        ("0.6.1-beta.1", [
            Item(symbol: "arrow.up.left.and.arrow.down.right", title: "Smoother Player",
                 text: "Opening and closing the player now looks just like Apple Music."),
            Item(symbol: "arrow.clockwise", title: "Restart Reminder",
                 text: "If the volume buttons need a restart to work, the app tells you."),
        ]),
        ("0.6.0-beta.1", [
            Item(symbol: "airplay.audio", title: "AirPlay Mode (Experimental)",
                 text: "Change Cider's volume with the iPhone volume buttons. Linux only for now; turn it on in the player's computer menu."),
        ]),
        ("0.5.3-beta.1", [
            Item(symbol: "arrow.up.left.and.arrow.down.right", title: "Player Grows from the Mini Player",
                 text: "Open the player and the whole mini player grows into it, like in Apple Music, with the artwork flying from its thumbnail."),
            Item(symbol: "hand.draw", title: "Bouncier Close",
                 text: "Swipe the player down and it keeps the speed of your finger, landing back in the mini player with a small bounce."),
            Item(symbol: "text.line.first.and.arrowtriangle.forward", title: "Queue Notices",
                 text: "Playing a song next or last shows a short notice above the mini player."),
            Item(symbol: "quote.bubble", title: "Lyrics with Animated Covers",
                 text: "With an animated cover, the artwork now flies into the lyrics and queue header instead of fading out."),
        ]),
        ("0.5.2-beta.1", [
            Item(symbol: "text.line.first.and.arrowtriangle.forward", title: "Swipe a Song",
                 text: "Swipe a song to the right in an album, a playlist, an artist or Search to play it next or add it to the end of the queue."),
            Item(symbol: "hand.tap", title: "Touch and Hold a Song",
                 text: "Hold a song to see its card and a menu like the one in Apple Music: favorite, add to a playlist, play next, and go to the album or the artist."),
            Item(symbol: "square.stack", title: "Complete Albums",
                 text: "An album you only have part of gets a Show Complete Album row under its songs."),
            Item(symbol: "lock", title: "Quieter Lock Screen",
                 text: "With nothing playing in Cider, the lock screen no longer shows an empty player."),
        ]),
        ("0.5.1-beta.1", [
            Item(symbol: "hand.draw", title: "Swipe the Player",
                 text: "Swipe the mini player up to open the player, and swipe down from anywhere on it to close it."),
            Item(symbol: "drop", title: "Blur Behind Albums",
                 text: "The page behind an album, a playlist or an artist is blurred while it opens and closes, and the cover melts into the page as you scroll."),
            Item(symbol: "lock", title: "Steadier Lock Screen",
                 text: "The favorite star is always there, and the Pause button no longer shows for a moment while Cider is paused."),
            Item(symbol: "arrow.down.circle", title: "Updates with SideStore",
                 text: "The update button now picks the file SideStore can install."),
        ]),
        ("0.5.0-beta.1", [
            Item(symbol: "lock", title: "Better Lock Screen",
                 text: "The lock screen player shows Play when Cider is paused, and the explicit badge next to the title."),
            Item(symbol: "music.microphone", title: "Go to Album and Artist",
                 text: "Now also in the player's ⋯ menu, besides tapping the song title or the artist."),
            Item(symbol: "music.note", title: "Artist in the Small Mini Player",
                 text: "When the tab bar shrinks as you scroll, the mini player keeps showing the artist."),
            Item(symbol: "paintbrush", title: "Icon for Dark Icon Styles",
                 text: "The app icon is now easy to see with the tinted and clear icon styles of iOS."),
        ]),
        ("0.4.1-alpha.1", [
            Item(symbol: "timer", title: "Easier Pairing",
                 text: "Before you pair, the app tells you Cider will ask for permission on your computer, and while it waits it shows how much time is left."),
            Item(symbol: "square.and.arrow.up", title: "Send the Bridge Link",
                 text: "If the bridge isn't installed yet, send its install link to your computer from the connection help."),
            Item(symbol: "pin", title: "Steadier Welcome Screen",
                 text: "The icon and title stay in place while the app searches, pairs or shows a problem."),
        ]),
        ("0.4.0-alpha.1", [
            Item(symbol: "stethoscope",
                 title: "Connection Help",
                 text: "If the app can't reach Cider, it tells you what's wrong and how to fix it. Tap the mini player when it's offline, or ⋯ › Check Connection."),
            Item(symbol: "dot.radiowaves.left.and.right",
                 title: "Live Radio",
                 text: "Live stations like Apple Music 1 show LIVE instead of the progress bar, and a stop button."),
            Item(symbol: "exclamationmark.bubble",
                 title: "Crash Reports",
                 text: "If the app ever closes unexpectedly, you can send a report with one tap. Nothing is sent unless you choose to."),
            Item(symbol: "arrow.clockwise",
                 title: "Clearer Errors",
                 text: "When a page can't load you get a short message and Try Again, instead of a technical error."),
        ]),
        ("0.3.0-alpha.1", [
            Item(symbol: "rectangle.stack",
                 title: "Closer to Apple Music",
                 text: "The player, albums, artists, Library and Search follow Apple Music on iOS 27: titles next to the buttons, search always in view and a player laid out for tall screens."),
            Item(symbol: "star",
                 title: "Favorite Artists",
                 text: "The ★ on an artist page adds them to your favorites. Share and more are in the top bar."),
            Item(symbol: "infinity",
                 title: "Autoplay in the Queue",
                 text: "The songs Autoplay adds are listed apart from the ones you queued."),
            Item(symbol: "checkmark.seal",
                 title: "Steadier",
                 text: "Lyrics follow pauses and seeks, the queue keeps up with quick changes, and reconnecting no longer resets the player."),
        ]),
        ("0.2.0-alpha.1", [
            Item(symbol: "star",
                 title: "Favorites and Library",
                 text: "Favorite songs, albums and playlists, suggest less, and add or remove them from your library. Older pairings turn it on from the ⋯ menu."),
            Item(symbol: "sparkles",
                 title: "New Welcome",
                 text: "A launch screen with the glass note, and pairing that opens with soft moving lights."),
        ]),
        ("0.1.0-alpha.2", [
            Item(symbol: "music.note",
                 title: "New Icon",
                 text: "A music note whose flag turns into a signal wave, made of Liquid Glass layers that follow the dark, clear and tinted Home Screen styles."),
            Item(symbol: "arrow.down.app.fill",
                 title: "Update Notices",
                 text: "The app tells you when a new version is out, and Update opens SideStore to install it."),
        ]),
    ]

    struct Batch: Identifiable {
        let id = UUID()
        let items: [Item]
    }

    private static let key = "whatsNew.lastSeen"
    static let maxItems = 5

    /// Al arrancar: la primera vez que esta versión de la app corre, decide desde dónde contar. Si ya había
    /// un PC guardado (venía de una versión anterior sin esta hoja) se cuenta desde la alfa 1; si no, el
    /// usuario es nuevo y no hay nada que enseñar.
    @MainActor static func prepare() {
        let d = UserDefaults.standard
        guard !launchedByDemo, d.string(forKey: key) == nil else { return }
        d.set(Connection.saved() != nil ? "0.1.0-alpha.1" : Updates.shared.installed, forKey: key)
    }

    /// Novedades de las versiones posteriores a la última vista y no más nuevas que la instalada.
    @MainActor static func pending() -> [Item] {
        // `-demoWhatsNew YES` (CI): como si viniera de la alfa 1, sin guardar nada. Los demás arranques
        // de demostración (conexión por argumentos) nunca la enseñan, para no tapar las capturas.
        let demo = UserDefaults.standard.bool(forKey: "demoWhatsNew")
        if launchedByDemo && !demo { return [] }
        guard let seen = demo ? "0.1.0-alpha.1" : UserDefaults.standard.string(forKey: key) else { return [] }
        let installed = Updates.shared.installed
        let items = entries
            .filter { Updates.compare($0.version, seen) > 0 && Updates.compare($0.version, installed) <= 0 }
            .flatMap(\.items)
        return Array(items.prefix(maxItems))
    }

    /// Arranque de CI: la conexión llega por argumentos de lanzamiento (`-ciderHost …`).
    private static var launchedByDemo: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["ciderHost"] != nil
            || UserDefaults.standard.bool(forKey: "demoWhatsNew")
    }

    /// Las de la versión instalada (o la más reciente anterior), para "Versión X ›" de Acerca de.
    @MainActor static func latest() -> [Item] {
        let installed = Updates.shared.installed
        let entry = entries.first { Updates.compare($0.version, installed) <= 0 } ?? entries.first
        return Array((entry?.items ?? []).prefix(maxItems))
    }

    @MainActor static func markSeen() {
        guard !launchedByDemo else { return }
        UserDefaults.standard.set(Updates.shared.installed, forKey: key)
    }
}

/// La hoja de novedades: título a la izquierda, filas con icono en el acento, enlace a las notas
/// completas y "Continuar" en cápsula.
struct WhatsNewSheet: View {
    let items: [WhatsNew.Item]
    @Environment(\.dismiss) private var dismiss

    private var notesUrl: URL {
        URL(string: "https://github.com/jefer30039/remote-for-cider/releases/tag/ios-v\(Updates.shared.installed)")!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    Text("What's New in Remote for Cider")
                        .font(.title2.bold())
                        .padding(.top, 56)
                        .padding(.bottom, 6)
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: 18) {
                            Image(systemName: item.symbol)
                                .symbolVariant(.fill)
                                .font(.system(size: 30))
                                .foregroundStyle(Color.appAccent)
                                .frame(width: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline)
                                Text(item.text)
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(alignment: .leading, spacing: 18) {
                SwiftUI.Link("See the full release notes on GitHub", destination: notesUrl)
                    .font(.subheadline)
                    .tint(.appAccent)
                Button {
                    dismiss()
                } label: {
                    Text("Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .tint(.appAccent)
                .accessibilityIdentifier("whatsNewContinue")
            }
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 32)
        .onDisappear { WhatsNew.markSeen() }
    }
}
