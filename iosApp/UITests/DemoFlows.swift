import XCTest

/// Recorridos para los vídeos del simulador en CI (iosApp/ci/demo.sh graba la pantalla mientras corren).
/// No comprueban casi nada: mueven la app como lo haría una persona, con pausas para ver las animaciones.
final class DemoFlows: XCTestCase {
    // MARK: - Grabación (iosApp/ci/demo.sh graba un vídeo por prueba)

    private var flowDir: URL? {
        ProcessInfo.processInfo.environment["DEMO_OUT"].map { URL(fileURLWithPath: $0).appendingPathComponent(".flow") }
    }
    private var recording = false

    /// Pide a demo.sh que reinicie el Cider de demostración y empiece a grabar `<nombre>.mp4`; espera a
    /// que la grabación haya empezado. Sin DEMO_OUT (fuera del CI) no hace nada.
    private func record(_ name: String) {
        guard let dir = flowDir, FileManager.default.fileExists(atPath: dir.path) else { return }
        try? name.write(to: dir.appendingPathComponent("start"), atomically: true, encoding: .utf8)
        let started = dir.appendingPathComponent("recording")
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: started.path) { usleep(200_000) }
        recording = true
    }

    override func tearDown() {
        if recording, let dir = flowDir {
            try? "".write(to: dir.appendingPathComponent("stop"), atomically: true, encoding: .utf8)
            let started = dir.appendingPathComponent("recording")
            for _ in 0..<50 where FileManager.default.fileExists(atPath: started.path) { usleep(200_000) }
            recording = false
        }
        super.tearDown()
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ciderHost", "127.0.0.1", "-ciderPort", "10767", "-ciderToken", "demo",
                               "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"] + extra
        app.launch()
        return app
    }

    // MARK: - Menús de vidrio instrumentados (docs/menus-vidrio-ios.md, sección 11, en la rama dev)

    /// El banco con la sonda de menús encendida (registro, categoría `menu`) y las opciones dadas.
    private func lab(_ tag: String, _ extra: [String] = []) -> XCUIApplication {
        launch(["-glassLab", "YES", "-glassLabProbe", "YES", "-glassLabTag", tag] + extra)
    }

    private func outside(_ app: XCUIApplication) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.88))
    }

    /// (1) El "…" de la barra a cámara lenta (×10): 3 veces en la raíz y 2 en la página empujada.
    func testGlassMenuSlow() {
        record("40-menu-camara-lenta")
        let app = lab("lento", ["-glassLabSlow", "YES"])
        sleep(4)
        for _ in 0..<3 {
            labButton(app, "labMenuRoot").tap()
            sleep(9)
            outside(app).tap()
            sleep(9)
        }
        labButton(app, "labPush").tap()
        sleep(10)
        for _ in 0..<2 {
            labButton(app, "labMenuPushed").tap()
            sleep(9)
            outside(app).tap()
            sleep(9)
        }
    }

    /// (2) El menú sobre un tablero fino en claro y en oscuro (refracción y desenfoque de la lente).
    func testGlassMenuChecker() {
        record("41-menu-tablero")
        for dark in [false, true] {
            let app = lab(dark ? "tablero-oscuro" : "tablero-claro", ["-glassLabBackground", "checker", "-glassLabDark", dark ? "YES" : "NO"])
            sleep(4)
            save(dark ? "41b-tablero-oscuro" : "41a-tablero-claro")
            for _ in 0..<2 {
                labButton(app, "labMenuRoot").tap()
                sleep(2)
                save(dark ? "41b-tablero-oscuro-abierto" : "41a-tablero-claro-abierto")
                outside(app).tap()
                sleep(2)
            }
        }
    }

    /// (3) Menús en botones del contenido: centro, abajo a la izquierda (abre hacia arriba) y arriba.
    func testGlassMenuContent() {
        record("42-menu-botones-contenido")
        let app = lab("contenido", ["-glassLabContentMenus", "YES"])
        sleep(4)
        for id in ["labMenuCenter", "labMenuBottom", "labMenuTop"] {
            for _ in 0..<2 {
                labButton(app, id).tap()
                sleep(2)
                outside(app).tap()
                sleep(2)
            }
        }
    }

    /// (4) Pulsación larga en un Menu con acción principal; (5) tocar y arrastrar hasta la 3.ª fila y
    /// soltar; tocar una fila frente a tocar fuera.
    func testGlassMenuPressAndDrag() {
        record("43-menu-pulsar-y-arrastrar")
        let app = lab("pulsar-arrastrar", ["-glassLabPrimary", "YES"])
        sleep(4)
        labButton(app, "labMenuPrimary").press(forDuration: 0.8)
        sleep(3)
        outside(app).tap()
        sleep(2)
        let more = labButton(app, "labMenuRoot")
        let third = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.25))
        for _ in 0..<2 {
            more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: third, withVelocity: .slow, thenHoldForDuration: 0.5)
            sleep(3)
        }
        // Tocar una fila (cierra por selección) frente a tocar fuera.
        more.tap()
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.19)).tap()
        sleep(3)
        more.tap()
        sleep(2)
        outside(app).tap()
        sleep(2)
    }

    /// (6) Submenú "Ordenar por ›"; (8) menú de 2 y de 10 filas en el mismo botón.
    func testGlassMenuSubmenuAndRows() {
        record("44-menu-submenu-y-filas")
        var app = lab("submenu", ["-glassLabSubmenu", "YES"])
        sleep(4)
        labButton(app, "labMenuRoot").tap()
        sleep(2)
        let sort = app.buttons["Ordenar por"]
        if sort.waitForExistence(timeout: 3) {
            sort.tap()
            sleep(2)
            save("44a-submenu")
            if sort.exists { sort.tap(); sleep(2) }
        }
        outside(app).tap()
        sleep(2)
        for rows in [2, 10] {
            app = lab("filas-\(rows)", ["-glassLabRows", "\(rows)"])
            sleep(4)
            for _ in 0..<2 {
                labButton(app, "labMenuRoot").tap()
                sleep(2)
                save("44b-filas-\(rows)")
                outside(app).tap()
                sleep(2)
            }
        }
    }

    /// (9) Interrupción: volver a tocar el botón y tocar fuera durante la apertura; (10) menú
    /// contextual de una fila con vista previa.
    func testGlassMenuInterruptAndContext() {
        record("45-menu-interrumpir-y-contextual")
        let app = lab("interrumpir", ["-glassLabContextRow", "YES"])
        sleep(4)
        // Por coordenadas (el "…" de la barra, a 398 × 84 pt de 440 × 956): sin buscar el elemento entre
        // toques, para que el segundo llegue durante la apertura (y aquí su identificador no se encontraba).
        let button = app.coordinate(withNormalizedOffset: CGVector(dx: 0.905, dy: 0.088))
        for _ in 0..<2 {
            button.tap()
            button.tap()
            sleep(3)
            outside(app).tap()
            sleep(2)
        }
        for _ in 0..<2 {
            button.tap()
            outside(app).tap()
            sleep(3)
        }
        let row = app.descendants(matching: .any).matching(identifier: "labContextRow").firstMatch
        if row.waitForExistence(timeout: 3) {
            for _ in 0..<2 {
                row.press(forDuration: 1.0)
                sleep(3)
                save("45-contextual")
                outside(app).tap()
                sleep(2)
            }
        }
    }

    // MARK: - Banco de vidrio (para copiar animaciones de iOS 27 en Android)

    private func labButton(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let b = app.buttons[id]
        _ = b.waitForExistence(timeout: 8)
        return b
    }

    private func edgeSwipeBack(_ app: XCUIApplication, velocity: XCUIGestureVelocity) {
        let w = app.windows.firstMatch
        let start = w.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)),
                    withVelocity: velocity, thenHoldForDuration: 0.1)
    }

    /// (1a) Empujar una página con compartir + "…" en la barra y volver (botón y gesto desde el borde).
    func testGlassLabPush() {
        record("30-vidrio-empujar-y-volver")
        let app = launch(["-glassLab", "YES"])
        sleep(3)
        for _ in 0..<2 {
            labButton(app, "labPush").tap()
            sleep(2)
            app.navigationBars.buttons.firstMatch.tap()
            sleep(2)
        }
        labButton(app, "labPush").tap()
        sleep(2)
        edgeSwipeBack(app, velocity: .slow)
        sleep(2)
        labButton(app, "labPush").tap()
        sleep(2)
        edgeSwipeBack(app, velocity: .fast)
        sleep(2)
    }

    /// (1b) Añadir y quitar compartir junto al "…" con `withAnimation`: en la barra y en un
    /// `GlassEffectContainer` con `glassEffectID`.
    func testGlassLabToggle() {
        record("31-vidrio-anadir-boton")
        let app = launch(["-glassLab", "YES"])
        sleep(3)
        for _ in 0..<4 {
            labButton(app, "labToggleBar").tap()
            sleep(2)
        }
        for _ in 0..<4 {
            labButton(app, "labToggleContainer").tap()
            sleep(2)
        }
    }

    /// (2) El "…" de la barra que se abre en menú y se cierra, en la raíz y en la página empujada.
    func testGlassLabMenu() {
        record("32-vidrio-menu-de-barra")
        let app = launch(["-glassLab", "YES"])
        sleep(3)
        let outside = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.88))
        for _ in 0..<3 {
            labButton(app, "labMenuRoot").tap()
            sleep(2)
            outside.tap()
            sleep(2)
        }
        labButton(app, "labPush").tap()
        sleep(2)
        for _ in 0..<2 {
            labButton(app, "labMenuPushed").tap()
            sleep(2)
            outside.tap()
            sleep(2)
        }
    }

    /// Bienvenida de verdad: busca el PC (el Cider de demostración), emparejar, esperar la aprobación
    /// (3 s) y entrar en la app. Va la última (alfabético): deja guardada la conexión.
    func testWelcome() {
        record("33-bienvenida-emparejar")
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        sleep(4)
        let pair = app.buttons["pairButton"]
        if pair.waitForExistence(timeout: 8) {
            pair.tap()
            sleep(7)
        }
        save("33-bienvenida-dentro")
    }

    /// Página de artista con vídeo y logo (Zara Larsson): arriba y bajando. Sin consultas al árbol de
    /// accesibilidad (con el vídeo en marcha tardan minutos): arrastres por coordenadas.
    func testArtistZara() {
        record("34-artista-zara-larsson")
        // Con la cuenta de demostración: el tercer botón es la ★ de favorito (sin ella, aleatorio).
        let app = launch(["-demoTab", "search", "-demoArtist", "570372593", "-demoAccount", "YES"])
        sleep(12)
        save("12a-artista-zara")
        for (i, name) in ["12b-artista-zara-top", "12c-artista-zara-estanterias", "12d-artista-zara-acerca"].enumerated() {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: i == 2 ? 0.05 : 0.25))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 700, thenHoldForDuration: 0.2)
            if i == 2 {
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 1500, thenHoldForDuration: 0.1)
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 1500, thenHoldForDuration: 0.1)
            }
            sleep(3)
            save(name)
        }
        // "…" de la barra: favorito, aleatorio y compartir.
        let more = app.descendants(matching: .any).matching(identifier: "artistMore").firstMatch
        if more.waitForExistence(timeout: 5) {
            more.tap()
            sleep(2)
            save("12e-artista-menu")
        }
    }

    /// "Acerca de" desde el menú ⋮ de la biblioteca.
    func testAbout() {
        // Se hace pasar por la 0.0.1: consulta GitHub de verdad y debería encontrar la alfa publicada.
        let app = launch(["-demoTab", "library", "-demoAppVersion", "0.0.1"])
        let menu = app.buttons["connectionMenu"]
        guard menu.waitForExistence(timeout: 10) else { return }
        // El aviso baja ~1,5 s después de encontrar la versión y se va a los 6 s.
        sleep(3)
        save("79b-aviso-actualizacion")
        sleep(6)
        save("79c-punto-actualizacion")
        menu.tap()
        sleep(1)
        save("79a-menu-actualizacion")
        let about = app.buttons["Acerca de Remote for Cider"]
        if about.waitForExistence(timeout: 3) {
            about.tap()
            sleep(2)
            save("79-acerca-de")
        }
    }

    /// Biblioteca: desplazar hacia abajo (la barra se minimiza con el miniplayer dentro) y volver arriba.
    func testScrollMinimizesTabBar() {
        record("20-recorrido-desplazar-minimiza-barra")
        let app = launch(["-demoTab", "library"])
        sleep(4)
        let scroll = app.scrollViews.firstMatch
        scroll.swipeUp(velocity: .slow)
        sleep(2)
        scroll.swipeUp(velocity: .slow)
        sleep(2)
        scroll.swipeDown(velocity: .slow)
        sleep(2)
    }

    /// Abrir la hoja de reproducción tocando el miniplayer, pausar, reanudar y cerrarla deslizando.
    func testOpenAndClosePlayer() {
        record("21-recorrido-abrir-y-cerrar-hoja")
        let app = launch(["-demoTab", "library", "-demoLogFrames", "YES"])
        let mini = app.otherElements["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        sleep(3)
        mini.tap()
        sleep(3)
        let play = app.buttons["playPause"]
        if play.waitForExistence(timeout: 3) {
            play.tap()
            sleep(2)
            play.tap()
            sleep(2)
        }
        app.windows.firstMatch.swipeDown(velocity: .fast)
        sleep(3)
        // Otra vez, cerrando despacio: la hoja sigue al dedo.
        mini.tap()
        sleep(3)
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 500)), withVelocity: 600, thenHoldForDuration: 0.3)
        sleep(3)
        // Abrirla deslizando el miniplayer hacia arriba, despacio: la hoja sigue al dedo.
        let grip = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -420)), withVelocity: 400, thenHoldForDuration: 0.5)
        sleep(3)
        save("21b-hoja-abierta-deslizando")
        app.windows.firstMatch.swipeDown(velocity: .fast)
        sleep(3)
        // Y con un gesto corto y rápido.
        mini.swipeUp(velocity: .fast)
        sleep(3)
        save("21c-hoja-abierta-gesto-corto")
        // Cerrarla deslizando hacia abajo desde sitios con gesto propio: el botón de reproducir, la barra
        // de progreso (87 pt más arriba) y la de volumen (87 pt más abajo). Antes desde ahí no cerraba.
        var lines: [String] = []
        for (name, dy) in [("reproducir", CGFloat(0)), ("progreso", CGFloat(-87)), ("volumen", CGFloat(87)), ("caratula", CGFloat(-380))] {
            if !play.exists {
                mini.tap()
                sleep(3)
            }
            guard play.waitForExistence(timeout: 3) else { lines.append("\(name): la hoja no abrió"); continue }
            let from = play.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: dy))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 420)), withVelocity: 900, thenHoldForDuration: 0.1)
            sleep(3)
            lines.append("\(name): \(play.exists ? "NO cerró" : "cerró")")
        }
        write("21-cerrar-hoja.txt", lines.joined(separator: "\n"))
    }

    /// Hoja en horizontal (iPhone): abrirla, girar el teléfono, pasar a la letra y a la cola y cerrarla deslizando
    /// (vuelve a vertical y la tarjeta se recoge en el miniplayer). Con portada animada y con la carátula fija.
    func testLandscapePlayer() {
        record("29-recorrido-horizontal")
        defer { XCUIDevice.shared.orientation = .portrait }
        for (tag, extra) in [("video", [String]()), ("fija", ["-demoNoAnimatedCover", "YES"])] {
            XCUIDevice.shared.orientation = .portrait
            let app = launch(["-demoTab", "library"] + extra)
            let mini = app.otherElements["miniPlayer"]
            XCTAssertTrue(mini.waitForExistence(timeout: 10))
            sleep(3)
            // Con la app en la biblioteca no gira (solo la hoja puede).
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
            save("60-horizontal-\(tag)-biblioteca-sigue-vertical")
            XCUIDevice.shared.orientation = .portrait
            sleep(1)
            mini.tap()
            sleep(3)
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(4)
            save("61-horizontal-\(tag)")
            let lyrics = app.buttons["lyricsButton"]
            if lyrics.waitForExistence(timeout: 3) {
                lyrics.tap()
                sleep(5)
                save("62-horizontal-\(tag)-letra")
            }
            let queue = app.buttons["queueButton"]
            if queue.waitForExistence(timeout: 3) {
                queue.tap()
                sleep(3)
                save("63-horizontal-\(tag)-cola")
                queue.tap()
                sleep(2)
            }
            // Cerrar deslizando hacia abajo: vuelve a vertical y se recoge en el miniplayer.
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 300)), withVelocity: 1500, thenHoldForDuration: 0)
            sleep(4)
            save("64-horizontal-\(tag)-cerrada")
            app.terminate()
        }
    }

    /// Letra: abrir la hoja, pasar a la letra y dejarla correr (barrido por sílaba, cambio de línea),
    /// arrastrarla, esperar a que vuelva sola, tocar una línea y volver a la carátula.
    func testLyrics() {
        record("23-recorrido-letra")
        let app = launch(["-demoTab", "library"])
        let mini = app.otherElements["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        sleep(3)
        mini.tap()
        sleep(2)
        let lyrics = app.buttons["lyricsButton"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
        lyrics.tap()
        sleep(14)   // los controles se repliegan a los 4 s
        save("50-letra")
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -250)))
        sleep(1)
        save("51-letra-arrastrada")
        sleep(5)    // vuelve a seguir la canción
        save("52-letra-vuelve")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        sleep(1)
        if lyrics.waitForExistence(timeout: 3) { lyrics.tap() }
        sleep(3)
    }

    /// Cola: abrir la hoja, pasar a la cola, cambiar aleatorio, quitar una canción deslizando,
    /// moverla arrastrando y saltar a otra tocándola.
    func testQueue() {
        record("25-recorrido-cola")
        let app = launch(["-demoTab", "library"])
        let mini = app.otherElements["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        sleep(3)
        mini.tap()
        sleep(2)
        let queue = app.buttons["queueButton"]
        XCTAssertTrue(queue.waitForExistence(timeout: 5))
        queue.tap()
        sleep(3)
        save("70-cola")
        write("70-cola-arbol.txt", app.debugDescription)
        let shuffle = app.buttons["queueShuffle"]
        if shuffle.waitForExistence(timeout: 3) {
            shuffle.tap()
            sleep(2)
            save("71-cola-aleatorio")
            shuffle.tap()
            sleep(1)
        }
        let rows = app.descendants(matching: .any).matching(identifier: "queueRow")
        if rows.count > 1 {
            rows.element(boundBy: 0).swipeLeft(velocity: .fast)
            sleep(2)
            save("72-cola-quitar")
        }
        if rows.count > 3 {
            let row = rows.element(boundBy: 0)
            let target = rows.element(boundBy: 2)
            row.press(forDuration: 0.8, thenDragTo: target)
            sleep(2)
            save("73-cola-mover")
            rows.element(boundBy: 1).tap()
            sleep(3)
            save("74-cola-saltar")
        }
        queue.tap()
        sleep(3)
    }

    /// Biblioteca: Álbumes → un álbum (zoom), tocar una canción, volver; Playlists → una playlist;
    /// Artistas → un artista; Canciones.
    func testLibraryPages() {
        record("26-recorrido-biblioteca")
        let app = launch(["-demoTab", "library"])
        sleep(4)
        save("80-biblioteca")
        func back() {
            let button = app.navigationBars.buttons.firstMatch
            if button.exists { button.tap() } else { app.swipeRight() }
            sleep(2)
        }
        let albums = app.buttons["library-albums"]
        if albums.waitForExistence(timeout: 5) {
            albums.tap()
            sleep(3)
            save("81-albumes")
            let tile = app.buttons.matching(identifier: "coverTile").firstMatch
            if tile.waitForExistence(timeout: 5) {
                tile.tap()
                sleep(4)
                save("82-album")
                write("82-album-arbol.txt", app.debugDescription)
                app.swipeUp(velocity: .slow)
                sleep(2)
                save("83-album-abajo")
                let more = app.buttons.matching(identifier: "songMore").element(boundBy: 2)
                if more.exists {
                    more.tap()
                    sleep(2)
                    save("83b-menu-fila")
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.08)).tap()
                    sleep(1)
                }
                let track = app.descendants(matching: .any).matching(identifier: "trackRow").element(boundBy: 1)
                if track.exists { track.tap(); sleep(2) }
                // El pie (Apple Digital Master, fecha, canciones, copyright) y las estanterías de debajo.
                let footer = app.descendants(matching: .any).matching(identifier: "albumFooter").firstMatch
                for _ in 0..<10 where !(footer.exists && footer.isHittable) {
                    app.swipeUp(velocity: .fast)
                    usleep(600_000)
                }
                // Lo sube hasta el 40 % de la pantalla, lejos del borde difuminado de arriba.
                if footer.exists {
                    footer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                        .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
                }
                sleep(2)
                save("83c-album-pie")
                // Vuelta a medias desde el borde, sostenida: para ver en el vídeo la página de atrás durante el zoom.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)),
                           withVelocity: .slow, thenHoldForDuration: 2)
                sleep(2)
                if footer.exists && footer.isHittable { back() }
            }
            back()
        }
        let playlists = app.buttons["library-playlists"]
        if playlists.waitForExistence(timeout: 5) {
            playlists.tap()
            sleep(3)
            save("84-playlists")
            let row = app.descendants(matching: .any).matching(identifier: "playlistRow").firstMatch
            if row.waitForExistence(timeout: 5) {
                row.tap()
                sleep(4)
                save("85-playlist")
                back()
            }
            back()
        }
        let artists = app.buttons["library-artists"]
        if artists.waitForExistence(timeout: 5) {
            artists.tap()
            sleep(3)
            save("86-artistas")
            let row = app.descendants(matching: .any).matching(identifier: "artistRow").firstMatch
            if row.waitForExistence(timeout: 5) {
                row.tap()
                sleep(5)
                save("87-artista")
                app.swipeUp(velocity: .slow)
                sleep(2)
                save("88-artista-abajo")
                back()
            }
            back()
        }
        let songs = app.buttons["library-songs"]
        if songs.waitForExistence(timeout: 5) {
            songs.tap()
            sleep(3)
            save("89-canciones")
            let row = app.descendants(matching: .any).matching(identifier: "songRow").firstMatch
            if row.waitForExistence(timeout: 3) {
                row.press(forDuration: 1.2)
                sleep(2)
                save("89b-menu-cancion")
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
                sleep(1)
            }
        }
    }

    /// Cerrar un álbum deslizando hacia abajo desde distintos puntos de la página: anota desde cuáles se
    /// cierra (el usuario notó en su iPhone que dependía de dónde empezaba el gesto).
    func testSwipeDownAlbum() {
        record("27-recorrido-cerrar-album-deslizando")
        // Los últimos, con gestos cada vez más rápidos: ahí el cierre con el dedo del sistema no arranca y
        // la lista rebota (es lo esperado: se deja el gesto del sistema tal cual).
        swipeDownAlbum([], "27-cerrar-album.txt", [
            ("portada", 0.5, 0.25, 900), ("titulo", 0.5, 0.5, 900), ("botones", 0.5, 0.62, 900), ("fila", 0.4, 0.8, 900),
            ("fila-derecha", 0.92, 0.8, 900), ("borde-izquierdo", 0.06, 0.4, 900), ("arriba", 0.5, 0.12, 900),
            ("portada-1500", 0.5, 0.25, 1500), ("portada-2200", 0.5, 0.25, 2200),
            ("portada-rapido", 0.5, 0.25, 3000), ("titulo-rapido", 0.5, 0.5, 3000), ("fila-rapido", 0.4, 0.7, 3000),
        ])
    }

    /// Los dos gestos de una canción en un álbum: deslizar a la derecha (pastillas «al final» y «a
    /// continuación», fila abierta) y mantener pulsado (tarjeta de la canción y menú).
    func testSongGestures() {
        record("30-recorrido-gestos-cancion")
        let app = launch(["-demoTab", "library"])
        let albums = app.buttons["library-albums"]
        guard albums.waitForExistence(timeout: 10) else { return }
        albums.tap()
        sleep(3)
        let tile = app.buttons.matching(identifier: "coverTile").firstMatch
        guard tile.waitForExistence(timeout: 5) else { return }
        tile.tap()
        sleep(3)
        let row = app.descendants(matching: .any).matching(identifier: "trackRow").firstMatch
        guard row.waitForExistence(timeout: 5) else { return }
        save("30a-album-antes")
        // Deslizamiento corto y lento: la fila se queda abierta con las dos pastillas.
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 120, dy: 0)), withVelocity: XCUIGestureVelocity(rawValue: 300), thenHoldForDuration: 0.4)
        sleep(1)
        save("30b-fila-abierta")
        // Tocar «a continuación» (la segunda pastilla): se ejecuta y la fila se cierra.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 110, dy: row.frame.midY)).tap()
        sleep(2)
        save("30c-tras-a-continuacion")
        // Deslizamiento largo: la naranja lo ocupa todo y al soltar se añade al final.
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 260, dy: 0)), withVelocity: XCUIGestureVelocity(rawValue: 500), thenHoldForDuration: 0.2)
        sleep(2)
        save("30d-tras-deslizar-del-todo")
        // Si el deslizamiento lo tomó el sistema como «volver», la página ya no está: se anota y se reabre.
        if !row.waitForExistence(timeout: 2) {
            write("30-gestos.txt", "deslizar del todo cerró la página (lo tomó el gesto de volver)")
            tile.tap()
            sleep(3)
        } else {
            write("30-gestos.txt", "la página sigue abierta tras deslizar del todo")
        }
        guard row.waitForExistence(timeout: 5) else { return }
        // Mantener pulsado: tarjeta de la canción y menú.
        row.press(forDuration: 1.3)
        sleep(2)
        save("30e-mantener-pulsado")
        let menu = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'continuaci' OR label CONTAINS[c] 'Play Next'")).firstMatch.exists
        write("30-menu.txt", menu ? "mantener pulsado: sale el menú" : "mantener pulsado: NO sale el menú")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        sleep(2)
        // La lista se sigue desplazando empezando sobre una fila.
        let low = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        low.press(forDuration: 0.05, thenDragTo: low.withOffset(CGVector(dx: 0, dy: -240)), withVelocity: XCUIGestureVelocity(rawValue: 600), thenHoldForDuration: 0.3)
        sleep(2)
        save("30f-desplazada-desde-una-fila")
    }

    /// Mantener pulsado el miniplayer saca la tarjeta de la canción que suena con su menú, como Apple Music
    /// en iOS 27 (grabación del usuario del 2026-12-07), con la barra desplegada y minimizada; un toque
    /// sigue abriendo la hoja.
    func testMiniPlayerMenu() {
        record("32-recorrido-menu-miniplayer")
        let app = launch(["-demoTab", "library"])
        let mini = app.otherElements["miniPlayer"]
        guard mini.waitForExistence(timeout: 10) else { return }
        sleep(3)
        var lines: [String] = []
        func probe(_ name: String, _ shot: String) {
            mini.press(forDuration: 1.3)
            sleep(2)
            save(shot)
            // Exacto: «Álbumes» de la biblioteca también contiene «álbum».
            let album = app.buttons.matching(NSPredicate(format: "label ==[c] 'Go to Album' OR label ==[c] 'Ir al álbum'")).firstMatch.exists
            let queue = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Play Next' OR label CONTAINS[c] 'continuaci'")).firstMatch.exists
            let sheetOpen = app.buttons["lyricsButton"].exists
            lines.append("\(name): menú \(album ? "sí" : "NO") · acciones de cola \(queue ? "SÍ (no deberían)" : "no") · hoja \(sheetOpen ? "ABIERTA" : "cerrada")")
            // Cerrar tocando fuera (en la franja de la barra de estado el menú de UIKit no se cerraba y el
            // deslizamiento siguiente eligió «Ir al álbum»).
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            sleep(2)
        }
        probe("barra desplegada", "32a-miniplayer-mantener-pulsado")
        // Minimizar la barra desplazando la biblioteca hacia abajo.
        // (Un arrastre de 300 pt desde el 70 % no la minimizaba: se desliza la lista entera.)
        let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
        list.swipeUp(velocity: .slow)
        sleep(2)
        probe("barra minimizada", "32b-miniplayer-minimizado-mantener-pulsado")
        mini.tap()
        sleep(2)
        save("32c-toque-abre-la-hoja")
        lines.append("toque: hoja \(app.buttons["lyricsButton"].exists ? "abierta" : "NO abierta")")
        write("32-menu-miniplayer.txt", lines.joined(separator: "\n"))
    }

    /// La sombra de arriba de un álbum desplazado, antes y después de pasar por segundo plano y de cambiar
    /// de aspecto claro/oscuro: iOS rehacía el desenfoque y quedaba un bloque gris cortado en recto.
    func testShadeAfterBackground() {
        let app = launch(["-demoTab", "library"])
        let albums = app.buttons["library-albums"]
        guard albums.waitForExistence(timeout: 10) else { return }
        albums.tap()
        sleep(3)
        let tile = app.buttons.matching(identifier: "coverTile").firstMatch
        guard tile.waitForExistence(timeout: 5) else { return }
        tile.tap()
        sleep(3)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)), withVelocity: XCUIGestureVelocity(rawValue: 600), thenHoldForDuration: 0.3)
        sleep(2)
        save("28a-sombra-antes")
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        sleep(3)
        save("28b-sombra-tras-segundo-plano")
        let was = XCUIDevice.shared.appearance
        XCUIDevice.shared.appearance = was == .dark ? .light : .dark
        sleep(3)
        save("28c-sombra-otro-aspecto")
        XCUIDevice.shared.appearance = was
        sleep(3)
        save("28d-sombra-aspecto-de-vuelta")
    }

    private func swipeDownAlbum(_ extra: [String], _ file: String, _ starts: [(String, CGFloat, CGFloat, CGFloat)]) {
        let app = launch(["-demoTab", "library"] + extra)
        let albums = app.buttons["library-albums"]
        guard albums.waitForExistence(timeout: 10) else { return }
        albums.tap()
        sleep(3)
        let tile = app.buttons.matching(identifier: "coverTile").firstMatch
        guard tile.waitForExistence(timeout: 5) else { return }
        let row = app.descendants(matching: .any).matching(identifier: "trackRow").firstMatch
        var lines: [String] = []
        for (name, x, y, velocity) in starts {
            tile.tap()
            sleep(3)
            guard row.waitForExistence(timeout: 5) else { lines.append("\(name): el álbum no abrió"); continue }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 320)), withVelocity: XCUIGestureVelocity(rawValue: velocity), thenHoldForDuration: 0.1)
            sleep(3)
            let closed = !row.exists
            lines.append("\(name) (\(x), \(y)): \(closed ? "cerró" : "NO cerró")")
            if !closed {
                app.navigationBars.buttons.firstMatch.tap()
                sleep(2)
            }
        }
        write(file, lines.joined(separator: "\n"))
    }

    /// Buscar: categorías, escribir, resultados y abrir uno.
    /// Favoritos y biblioteca con la cuenta de demostración (`-demoAccount YES`, sin llamar a Apple): "✓" de un
    /// álbum de la biblioteca y su confirmación, el menú "…" con favorito y sugerir menos, el aviso, el menú de
    /// una canción y, al final, tocar Buscar dos veces (enfoca el campo).
    func testAccount() {
        record("29-recorrido-cuenta")
        let app = launch(["-demoTab", "library", "-demoAccount", "YES"])
        sleep(4)
        let albums = app.buttons["library-albums"]
        guard albums.waitForExistence(timeout: 5) else { return }
        albums.tap()
        sleep(3)
        let tile = app.buttons.matching(identifier: "coverTile").firstMatch
        guard tile.waitForExistence(timeout: 5) else { return }
        tile.tap()
        sleep(4)
        save("84-cuenta-album")
        let toggle = app.buttons["libraryToggle"]
        if toggle.waitForExistence(timeout: 5) {
            toggle.tap()
            sleep(2)
            save("84b-cuenta-quitar-confirmacion")
            let remove = app.buttons["Quitar"]
            if remove.exists { remove.tap() }
            sleep(1)
            save("84c-cuenta-quitado-aviso")
            sleep(2)
        }
        let menu = app.buttons["collectionMenu"]
        if menu.exists {
            menu.tap()
            sleep(2)
            save("84d-cuenta-menu-album")
            let fav = app.buttons["Favorito"]
            if fav.exists { fav.tap(); sleep(1); save("84e-cuenta-favorito-aviso") }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap() }
            sleep(2)
        }
        let more = app.buttons.matching(identifier: "songMore").element(boundBy: 1)
        if more.exists {
            more.tap()
            sleep(2)
            save("84f-cuenta-menu-cancion")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.08)).tap()
            sleep(1)
        }
        let search = app.buttons["Buscar"].firstMatch
        if search.exists {
            search.tap()
            sleep(2)
            search.tap()
            sleep(2)
            save("84g-buscar-segundo-toque")
        }
        // Emparejado sin el permiso de cuenta: el ⋮ ofrece "Activar favoritos y biblioteca".
        app.terminate()
        let old = launch(["-demoTab", "library", "-demoAccount", "needs"])
        sleep(4)
        let connection = old.buttons["connectionMenu"]
        if connection.waitForExistence(timeout: 5) {
            connection.tap()
            sleep(2)
            save("84h-activar-cuenta")
        }
    }

    func testSearch() {
        record("27-recorrido-buscar")
        let app = launch(["-demoTab", "search"])
        sleep(4)
        save("90-buscar")
        // La categoría va antes de escribir: con resultados a la vista ya no hay mosaicos que tocar.
        let category = app.descendants(matching: .any).matching(identifier: "categoryTile").firstMatch
        if category.waitForExistence(timeout: 5) {
            category.tap()
            sleep(3)
            save("93-categoria")
            app.navigationBars.buttons.firstMatch.tap()
            sleep(2)
        }
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            sleep(1)
            field.typeText("SZA")
            sleep(4)
            save("91-buscar-resultados")
            write("91-buscar-arbol.txt", app.debugDescription)
            let result = app.descendants(matching: .any).matching(identifier: "searchResult").firstMatch
            if result.exists {
                result.tap()
                sleep(4)
                save("92-buscar-abierto")
            }
        }
    }

    /// Inicio, Nuevo y Radio: desplazar cada una y abrir una tarjeta grande desde Inicio.
    func testShelves() {
        record("28-recorrido-inicio-nuevo-radio")
        // Sin consultas al árbol de accesibilidad: con las portadas animadas de Inicio cada una tardaba
        // minutos. Se arrastra por coordenadas y la tarjeta la abre la app (-demoOpenHero).
        func drag(_ app: XCUIApplication, up: Bool) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 : 0.3))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.75))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 800, thenHoldForDuration: 0.1)
        }
        var app = launch(["-demoTab", "home"])
        sleep(6)
        save("95-inicio")
        drag(app, up: true)
        sleep(2)
        save("96-inicio-abajo")
        app = launch(["-demoTab", "home", "-demoOpenHero", "YES"])
        sleep(12)
        save("97-inicio-tarjeta-abierta")
        app = launch(["-demoTab", "new"])
        sleep(6)
        save("98-nuevo")
        drag(app, up: true)
        sleep(2)
        save("98b-nuevo-abajo")
        app = launch(["-demoTab", "radio"])
        sleep(6)
        save("99-radio")
    }

    /// Liquid Glass teñido (Ajustes › Pantalla y brillo › Liquid Glass › Teñido, iOS 26.1+): se activa en
    /// los Ajustes del simulador y se repiten las capturas de la barra, el miniplayer y la hoja para
    /// compararlas con las de siempre (transparente). Va el último: deja el ajuste cambiado.
    func testTintedGlass() {
        record("24-recorrido-vidrio-tenido")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        sleep(2)
        save("60-ajustes")
        func open(_ labels: [String], in app: XCUIApplication) -> Bool {
            for label in labels {
                let candidates = [app.cells.staticTexts[label], app.buttons[label], app.staticTexts[label]]
                for element in candidates {
                    var tries = 0
                    while !element.exists && tries < 6 { app.swipeUp(velocity: .slow); tries += 1 }
                    if element.exists {
                        element.tap()
                        sleep(2)
                        return true
                    }
                    // Volver arriba antes de probar el siguiente nombre.
                    for _ in 0..<6 { app.swipeDown(velocity: .fast) }
                }
            }
            return false
        }
        // iOS 27: Ajustes › Appearance › Liquid Glass tiene una barra "Tint Amount" de Clear (izquierda) a
        // Tinted (derecha), por defecto en el medio (las capturas de siempre). Se lleva al máximo de tinte.
        let display = open(["Appearance", "Apariencia", "Display & Brightness", "Pantalla y brillo"], in: settings)
        save("61-ajustes-pantalla")
        let glass = display && open(["Liquid Glass"], in: settings)
        save("62-ajustes-liquid-glass")
        write("64-ajustes-arbol-liquid-glass.txt", settings.debugDescription)
        var tinted = false
        let slider = settings.sliders.firstMatch
        if glass, slider.waitForExistence(timeout: 3) {
            slider.adjust(toNormalizedSliderPosition: 1)
            sleep(2)
            tinted = true
        } else if glass {
            tinted = open(["Tinted", "Teñido"], in: settings)
        }
        save("63-ajustes-tenido")
        guard tinted else {
            XCTFail("No se encontró el ajuste de Liquid Glass (pantalla: \(display), liquid glass: \(glass))")
            return
        }
        settings.terminate()

        var app = launch(["-demoTab", "home"])
        sleep(8)
        save("65-tenido-inicio")
        app = launch(["-demoTab", "library"])
        sleep(10)
        save("66-tenido-biblioteca")
        app = launch(["-demoOpenPlayer", "YES"])
        sleep(12)
        save("67-tenido-hoja")
        _ = app
    }

    /// Pantalla de bloqueo: con la app conectada (suena el silencio), bloquear y despertar el simulador
    /// para ver el reproductor del sistema con la canción de Cider. Guarda capturas en `DEMO_OUT`
    /// (`TEST_RUNNER_DEMO_OUT` en xcodebuild) además de adjuntarlas a la prueba.
    func testLockScreen() {
        record("22-recorrido-pantalla-bloqueo")
        let app = launch(["-demoTab", "library"])
        XCTAssertTrue(app.otherElements["miniPlayer"].waitForExistence(timeout: 10))
        sleep(6)
        let device = XCUIDevice.shared
        let lock = NSSelectorFromString("pressLockButton")
        guard device.responds(to: lock) else {
            XCTFail("XCUIDevice no tiene pressLockButton en esta versión")
            return
        }
        device.perform(lock)   // bloquear (pantalla apagada)
        sleep(2)
        device.perform(lock)   // despertar: pantalla de bloqueo
        // Una captura por segundo: ¿cuándo se oscurece? (si es la pantalla siempre activa, a los ~8–10 s)
        for second in 1...12 {
            sleep(1)
            save(String(format: "39-bloqueo-%02ds", second))
        }
        save("40-pantalla-bloqueo")
        sleep(2)
        save("41-pantalla-bloqueo-despues")
        // La portada animada: iOS pide el vídeo al enseñar la carátula grande y la app lo baja (~5 MB).
        sleep(10)
        save("44-pantalla-bloqueo-animada")
        // ¿Están los botones del reproductor aunque no se vean? Árbol de accesibilidad de SpringBoard.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        write("42-pantalla-bloqueo-accesibilidad.txt", springboard.debugDescription)
        // Si hay botón de pausa, tocarlo: la orden debe llegar al Cider de demostración (fake-cider.log).
        // Un toque en una zona vacía (encima del indicador de inicio): si estaba en la pantalla
        // siempre activa, se despierta y la captura sale más clara.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        sleep(1)
        save("45-bloqueo-tras-tocar")
        let pause = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Pause", "Pausa", "Pausar"])).firstMatch
        if pause.waitForExistence(timeout: 3) {
            pause.tap()
            sleep(3)
            save("43-pantalla-bloqueo-tras-pausa")
        }
        // Desbloquear (sin código): las pruebas siguientes van en la misma tanda.
        device.press(.home)
        sleep(2)
    }

    private func write(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["DEMO_OUT"] {
            try? text.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["DEMO_OUT"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
