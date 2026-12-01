#if DEBUG
import SwiftUI

/// Banco de pruebas (solo CI, `-glassLab YES`): animaciones de Liquid Glass de iOS 27 que la versión
/// de Android quiere copiar. (1) Un botón de barra que aparece junto a otro: al empujar una página
/// con compartir + "…", al añadirlo con `withAnimation` en la barra y en un `GlassEffectContainer`
/// con `glassEffectID`. (2) El "…" de la barra que se convierte en menú. Fondo de colores detrás para
/// ver el vidrio.
/// Opciones para las grabaciones de menús (docs/menus-vidrio-ios.md, sección 11, en la rama dev):
/// `-glassLabProbe YES` (sonda por fotograma, MenuProbe), `-glassLabSlow YES` (cámara lenta ×10),
/// `-glassLabTag <nombre>` (marca en el registro), `-glassLabBackground checker` (tablero fino),
/// `-glassLabDark YES`, `-glassLabRows N` (filas del menú de la barra), `-glassLabSubmenu YES`,
/// `-glassLabPrimary YES` (Menu con acción principal a la izquierda de la barra),
/// `-glassLabContentMenus YES` (menús en botones del contenido) y `-glassLabContextRow YES`.
enum LabOptions {
    static let d = UserDefaults.standard
    static var probe: Bool { d.bool(forKey: "glassLabProbe") }
    static var slow: Bool { d.bool(forKey: "glassLabSlow") }
    static var tag: String { d.string(forKey: "glassLabTag") ?? "-" }
    static var checker: Bool { d.string(forKey: "glassLabBackground") == "checker" }
    static var dark: Bool { d.bool(forKey: "glassLabDark") }
    static var rows: Int { d.integer(forKey: "glassLabRows") }
    static var submenu: Bool { d.bool(forKey: "glassLabSubmenu") }
    static var primary: Bool { d.bool(forKey: "glassLabPrimary") }
    static var contentMenus: Bool { d.bool(forKey: "glassLabContentMenus") }
    static var contextRow: Bool { d.bool(forKey: "glassLabContextRow") }
}

struct GlassLab: View {
    @State private var path: [Int] = []
    @State private var shareInBar = false
    @State private var shareInContainer = false
    @Namespace private var glass

    var body: some View {
        NavigationStack(path: $path) {
            LabBackground {
                VStack(spacing: 18) {
                    Spacer().frame(height: 140)
                    labButton("Abrir página", id: "labPush") { path.append(1) }
                    labButton("Compartir en la barra", id: "labToggleBar") {
                        withAnimation { shareInBar.toggle() }
                    }
                    labButton("Compartir en el contenedor", id: "labToggleContainer") {
                        withAnimation { shareInContainer.toggle() }
                    }
                    // Variante sin barra: dos botones de vidrio en un contenedor (se funden al acercarse).
                    GlassEffectContainer(spacing: 40) {
                        HStack(spacing: 12) {
                            if shareInContainer {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 19, weight: .medium))
                                    .frame(width: 48, height: 48)
                                    .glassEffect(.regular.interactive(), in: .circle)
                                    .glassEffectID("share", in: glass)
                            }
                            Image(systemName: "ellipsis")
                                .font(.system(size: 19, weight: .medium))
                                .frame(width: 48, height: 48)
                                .glassEffect(.regular.interactive(), in: .circle)
                                .glassEffectID("more", in: glass)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 20)
                    .padding(.top, 30)
                    if LabOptions.contextRow {
                        // Fila con menú contextual y vista previa (los menús de fila de la app).
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 6).fill(.orange).frame(width: 48, height: 48)
                            VStack(alignment: .leading) {
                                Text("Canción de prueba").font(.headline)
                                Text("Artista").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal, 20)
                        .contextMenu {
                            LabMenuItems(rows: 4, submenu: false)
                        } preview: {
                            RoundedRectangle(cornerRadius: 12).fill(.orange).frame(width: 260, height: 260)
                        }
                        .accessibilityIdentifier("labContextRow")
                    }
                    Spacer()
                }
            }
            .overlay { if LabOptions.contentMenus { LabContentMenus() } }
            .toolbar {
                if LabOptions.primary {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            LabMenuItems(rows: 4, submenu: false)
                        } label: {
                            Image(systemName: "plus")
                        } primaryAction: {}
                        .accessibilityIdentifier("labMenuPrimary")
                    }
                }
                if shareInBar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Compartir", systemImage: "square.and.arrow.up") {}
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { LabMenu(id: "labMenuRoot") }
            }
            .navigationDestination(for: Int.self) { _ in
                LabBackground(shift: 0.35) {
                    VStack {
                        Spacer().frame(height: 160)
                        Text("Página empujada").font(.largeTitle.bold()).foregroundStyle(.white)
                        Spacer()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Compartir", systemImage: "square.and.arrow.up") {}
                    }
                    ToolbarItem(placement: .topBarTrailing) { LabMenu(id: "labMenuPushed") }
                }
            }
        }
        .preferredColorScheme(LabOptions.dark ? .dark : nil)
        .onAppear {
            if LabOptions.probe { MenuProbe.shared.start(tag: LabOptions.tag, slow: LabOptions.slow) }
        }
    }

    private func labButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.glass)
            .accessibilityIdentifier(id)
    }
}

/// "…" de la barra con menú (como el de la página de álbum).
private struct LabMenu: View {
    let id: String

    var body: some View {
        Menu {
            LabMenuItems(rows: LabOptions.rows, submenu: LabOptions.submenu)
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityIdentifier(id)
    }
}

/// Filas del menú: las cuatro de siempre (0 = por defecto), o N filas de prueba; con submenú
/// "Ordenar por ›".
private struct LabMenuItems: View {
    let rows: Int
    let submenu: Bool

    var body: some View {
        if rows > 0 {
            ForEach(0..<rows, id: \.self) { i in
                Button("Opción \(i + 1)", systemImage: "circle") {}
            }
        } else {
            Button("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward") {}
            Button("Reproducir al final", systemImage: "text.line.last.and.arrowtriangle.forward") {}
            Button("Añadir a una playlist…", systemImage: "text.badge.plus") {}
            Divider()
            Button("Compartir…", systemImage: "square.and.arrow.up") {}
        }
        if submenu {
            Menu("Ordenar por", systemImage: "arrow.up.arrow.down") {
                Button("Título") {}
                Button("Artista") {}
                Button("Agregado recientemente") {}
            }
        }
    }
}

/// Menús en botones de vidrio del contenido: centro, abajo a la izquierda (abre hacia arriba) y
/// arriba a la izquierda (crece hacia la derecha).
private struct LabContentMenus: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            ZStack(alignment: .topLeading) {
                menu("Centro", id: "labMenuCenter")
                    .position(x: geo.size.width / 2, y: h / 2)
                menu("Abajo", id: "labMenuBottom")
                    .position(x: 80, y: h - 120)
                menu("Arriba", id: "labMenuTop")
                    .position(x: 80, y: 150)
            }
            .frame(width: geo.size.width, height: h)
        }
        .ignoresSafeArea()
    }

    private func menu(_ title: String, id: String) -> some View {
        Menu {
            LabMenuItems(rows: LabOptions.rows, submenu: false)
        } label: {
            Label(title, systemImage: "ellipsis.circle")
                .padding(.horizontal, 6)
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier(id)
    }
}

/// Franjas de colores y texto que se desplazan: lo que hay detrás del vidrio.
private struct LabBackground<Content: View>: View {
    var shift: Double = 0
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                if LabOptions.checker {
                    // Tablero de 6 pt en blanco y negro: para medir la refracción y el desenfoque de la lente.
                    Canvas { ctx, size in
                        let s: CGFloat = 6
                        for row in 0..<Int(size.height / s) + 1 {
                            for col in 0..<Int(size.width / s) + 1 where (row + col) % 2 == 0 {
                                ctx.fill(Path(CGRect(x: CGFloat(col) * s, y: CGFloat(row) * s, width: s, height: s)), with: .color(.black))
                            }
                        }
                    }
                    .background(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24 * 70)
                } else {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { i in
                        let hue = (Double(i) / 12 + shift).truncatingRemainder(dividingBy: 1)
                        Color(hue: hue, saturation: 0.75, brightness: 0.95)
                            .frame(height: 70)
                            .overlay(alignment: .leading) {
                                Text(verbatim: "Franja \(i + 1) · Remote for Cider")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                    .padding(.leading, 20)
                            }
                    }
                }
                }
                content
            }
        }
        .ignoresSafeArea()
    }
}
#endif
