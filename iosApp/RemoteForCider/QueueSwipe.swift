import ObjectiveC
import os
import SwiftUI
import UIKit

/// Colores de las dos acciones de cola al deslizar una canción, medidos en Apple Music (iOS 27, vídeo del
/// usuario, 2026-12-04): «al final» naranja y «a continuación» morado.
extension Color {
    static let playLast = Color(red: 245 / 255, green: 126 / 255, blue: 45 / 255)
    static let playNext = Color(red: 100 / 255, green: 101 / 255, blue: 248 / 255)
}

/// La fila que está abierta: al empezar a deslizar otra, la anterior se cierra (como en una lista del sistema).
@MainActor
@Observable
final class QueueSwipeFocus {
    static let shared = QueueSwipeFocus()
    var open: UUID?
}

extension View {
    /// Deslizar una fila de canción a la derecha, fuera de un `List` (álbumes, playlists, artista, búsqueda),
    /// con el aspecto de Apple Music en iOS 27: ver `QueueSwipeRow`.
    @ViewBuilder
    func queueSwipeRow(type: String, id: String, enabled: Bool = true) -> some View {
        if enabled { modifier(QueueSwipeRow(type: type, id: id)) } else { self }
    }
}

/// Deslizar una canción a la derecha: «al final» (naranja) y «a continuación» (morado), como Apple Music.
///
/// Apple Music usa las acciones de deslizamiento de las listas del sistema, que SwiftUI solo da dentro de
/// `List`; las páginas de álbum, playlist, artista y búsqueda son `ScrollView`, así que aquí se rehace con
/// lo medido en un vídeo del usuario (iPhone 11, 414 pt de ancho):
///
/// - Pastillas de 58,5 × 43 pt (cápsulas), la primera a 10 pt del borde y 11,5 pt entre piezas; la fila en
///   reposo abierto queda desplazada 150 pt.
/// - La fila se vuelve una tarjeta (blanco al 6 %) con el lado izquierdo redondeado, de alto completo.
/// - Más allá del reposo la fila sigue al dedo con resistencia; pasada media pantalla la naranja lo ocupa
///   todo y, al soltar ahí, se ejecuta «al final». Soltar antes deja la fila abierta para tocar una acción.
/// - **Con la cola vacía solo sale la morada** («a continuación»), que pasa a ser la de deslizar del todo;
///   el reposo abierto queda en 80 pt (`RemoteStore.hasUpNext`).
///
/// El arrastre es un `UIPanGestureRecognizer` puesto en la lista (`RowSwipePan`) que solo empieza si el
/// movimiento es horizontal y sale de una de estas filas (`RowSwipeAnchor`).
struct QueueSwipeRow: ViewModifier {
    @Environment(RemoteStore.self) private var store
    let type: String
    let id: String

    @State private var me = UUID()
    /// Desplazamiento que se ve.
    @State private var offset: CGFloat = 0
    /// Desplazamiento en reposo al empezar el gesto (0 cerrada, `rest` abierta).
    @State private var base: CGFloat = 0
    /// Pasada la mitad: la naranja lo ocupa todo y al soltar se ejecuta.
    @State private var full = false
    @State private var width: CGFloat = 400
    private let focus = QueueSwipeFocus.shared

    private static let edge: CGFloat = 10
    private static let pill: CGFloat = 58.5
    private static let gap: CGFloat = 11.5
    private static let height: CGFloat = 43
    /// Con algo en la cola, las dos acciones; sin nada, solo «a continuación».
    private var both: Bool { store.hasUpNext }
    private var rest: CGFloat { Self.edge + (both ? 2 : 1) * (Self.pill + Self.gap) }

    func body(content: Content) -> some View {
        content
            // Abierta, un toque en la fila la cierra en vez de reproducir.
            .overlay {
                if offset > 0 { Color.clear.contentShape(Rectangle()).onTapGesture { close() } }
            }
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.06))
                    .opacity(Double(min(1, offset / 24)))
            }
            .offset(x: offset)
            .background(alignment: .leading) {
                if offset > 0 { pills }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(RowSwipeAnchor(isOpen: offset > 0, changed: drag, ended: release))
            .onChange(of: focus.open) { _, now in
                if now != me, offset > 0 { close() }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: full)
    }

    private var pills: some View {
        let room = max(0, offset - Self.edge - Self.gap)
        let each = both ? max(0, (room - Self.gap) / 2) : room
        let first = full ? room : each
        return ZStack(alignment: .leading) {
            pillButton(.playNext, "text.line.first.and.arrowtriangle.forward", "Play Next", width: each) {
                store.playNext(type: type, id: id)
                close()
            }
            .offset(x: both ? each + Self.gap : 0)
            .opacity(both && full ? 0 : 1)
            if both {
                pillButton(.playLast, "text.line.last.and.arrowtriangle.forward", "Play Last", width: first) {
                    store.playLast(type: type, id: id)
                    close()
                }
            }
        }
        .padding(.leading, Self.edge)
        .frame(maxHeight: .infinity)
    }

    /// Una pastilla: por debajo de su ancho normal se encoge entera (así aparece, pequeña, al empezar a
    /// deslizar); por encima se estira con el icono en el centro.
    private func pillButton(_ color: Color, _ symbol: String, _ label: LocalizedStringKey, width: CGFloat, action: @escaping () -> Void) -> some View {
        let scale = min(1, width / Self.pill)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: max(width, Self.pill), height: Self.height)
                .background(color, in: Capsule())
                .scaleEffect(scale)
                .frame(width: max(width, 0), height: Self.height)
                .opacity(Double(min(1, width / 24)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func drag(_ translation: CGFloat) {
        if focus.open != me { focus.open = me }
        let raw = base + translation
        let rest = self.rest
        let wantsFull = raw > max(rest + 40, width * 0.5)
        let target: CGFloat
        if raw <= rest {
            target = max(0, raw)
        } else if wantsFull {
            target = max(rest, raw - 24)
        } else {
            target = rest + (raw - rest) * 0.25
        }
        if wantsFull != full {
            withAnimation(.snappy(duration: 0.22)) {
                full = wantsFull
                offset = target
            }
        } else {
            offset = target
        }
    }

    private func release(_ translation: CGFloat, _ velocity: CGFloat) {
        if full {
            // La primera acción: «al final» si hay cola; si no, «a continuación».
            if both { store.playLast(type: type, id: id) } else { store.playNext(type: type, id: id) }
            close()
            return
        }
        let raw = base + translation
        let rest = self.rest
        let open = velocity > 250 ? true : velocity < -250 ? false : raw > rest * 0.5
        base = open ? rest : 0
        withAnimation(.snappy(duration: 0.3)) { offset = open ? rest : 0 }
        if !open, focus.open == me { focus.open = nil }
    }

    private func close() {
        base = 0
        withAnimation(.snappy(duration: 0.3)) {
            offset = 0
            full = false
        }
        if focus.open == me { focus.open = nil }
    }
}

/// Marca invisible de cada fila que se puede deslizar: ocupa su carril entero (también bajo las pastillas)
/// y, al entrar en pantalla, se apunta en el arrastre de su lista (`RowSwipePan`).
struct RowSwipeAnchor: UIViewRepresentable {
    var isOpen: Bool
    var changed: (CGFloat) -> Void
    var ended: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> RowSwipeProbe {
        let view = RowSwipeProbe()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: RowSwipeProbe, context: Context) {
        view.isOpen = isOpen
        view.changed = changed
        view.ended = ended
    }
}

final class RowSwipeProbe: UIView {
    var isOpen = false
    var changed: ((CGFloat) -> Void)?
    var ended: ((CGFloat, CGFloat) -> Void)?
    private weak var pan: RowSwipePan?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        pan?.remove(self)
        pan = nil
        guard window != nil else { return }
        var view = superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        guard let scroll = view as? UIScrollView else {
            swipeLog.notice("DESLIZA fila sin lista encima")
            return
        }
        let found = RowSwipePan.installed(on: scroll)
        found.add(self)
        pan = found
    }
}

let swipeLog = Logger(subsystem: "io.github.jefer30039.remoteforcider", category: "deslizar")

/// Arrastre horizontal de las filas de una lista: **un** `UIPanGestureRecognizer` puesto en la lista (el
/// `UIScrollView` que hay bajo el `ScrollView` de SwiftUI), como hacen las acciones de deslizamiento del
/// sistema. Solo empieza si el dedo va de lado, sale de una fila apuntada y no del borde izquierdo de la
/// pantalla (ese es del gesto de volver); los demás arrastres (el de la lista y los de cerrar la página)
/// esperan a que este falle, que es enseguida si el movimiento es vertical.
///
/// Antes fue un `UIGestureRecognizerRepresentable` en cada fila con `.gesture`: en el simulador no llegaba
/// a empezar y el deslizamiento a la derecha lo tomaba el sistema como «volver» (2026-12-04).
final class RowSwipePan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    private static var key: UInt8 = 0
    private let rows = NSHashTable<RowSwipeProbe>.weakObjects()
    private weak var active: RowSwipeProbe?

    static func installed(on scroll: UIScrollView) -> RowSwipePan {
        if let have = objc_getAssociatedObject(scroll, &key) as? RowSwipePan { return have }
        let pan = RowSwipePan(target: nil, action: nil)
        pan.addTarget(pan, action: #selector(moved))
        pan.maximumNumberOfTouches = 1
        pan.delegate = pan
        scroll.addGestureRecognizer(pan)
        if RowLab.variant == 6 { scroll.addInteraction(UIContextMenuInteraction(delegate: RowLabUIKitMenu.shared)) }
        objc_setAssociatedObject(scroll, &key, pan, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        swipeLog.notice("DESLIZA arrastre puesto en \(NSStringFromClass(type(of: scroll)), privacy: .public)")
        return pan
    }

    func add(_ row: RowSwipeProbe) { rows.add(row) }
    func remove(_ row: RowSwipeProbe) { rows.remove(row) }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let v = velocity(in: nil)
        let now = location(in: nil)
        let moved = translation(in: nil)
        let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
        var why = "vertical"
        var row: RowSwipeProbe?
        if abs(v.x) > abs(v.y) * 1.2 {
            why = "borde"
            if start.x > 30 {
                row = rows.allObjects.first { $0.window != nil && $0.convert($0.bounds, to: nil).contains(start) }
                why = row == nil ? "sin fila" : (v.x > 0 || row?.isOpen == true ? "sí" : "izquierda")
            }
        }
        let begins = why == "sí"
        active = begins ? row : nil
        swipeLog.notice("DESLIZA empieza=\(why, privacy: .public) v=\(Int(v.x), privacy: .public),\(Int(v.y), privacy: .public) desde=\(Int(start.x), privacy: .public),\(Int(start.y), privacy: .public) filas=\(self.rows.count, privacy: .public)")
        return begins
    }

    /// El arrastre de la lista y los de cerrar la página esperan a que este falle. Nada más: un gesto que no
    /// es de arrastre (el de mantener pulsado, los toques) no debe esperar, o no llegaría a empezar.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer || NSStringFromClass(type(of: other)).contains("Dismiss")
    }

    @objc private func moved() {
        guard let row = active else { return }
        let x = translation(in: nil).x
        switch state {
        case .began, .changed:
            row.changed?(x)
        case .ended:
            row.ended?(x, velocity(in: nil).x)
            active = nil
        case .cancelled, .failed:
            row.ended?(0, -1000)
            active = nil
        default:
            break
        }
    }
}


/// Temporal (variante 6 de `RowLab`): un menú contextual de UIKit puesto en la lista, para saber si en la
/// página de álbum funcionan los menús de mantener pulsado fuera de SwiftUI.
final class RowLabUIKitMenu: NSObject, UIContextMenuInteractionDelegate {
    static let shared = RowLabUIKitMenu()

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        swipeLog.notice("MENU-UIKIT pedido en \(Int(location.x)),\(Int(location.y))")
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: "Prueba Play Next") { _ in }])
        }
    }
}
