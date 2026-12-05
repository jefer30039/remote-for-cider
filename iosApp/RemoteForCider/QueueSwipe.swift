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
/// El arrastre es un `UIPanGestureRecognizer` (`RowPan`) que solo empieza si el movimiento es horizontal:
/// con un `DragGesture` de SwiftUI la lista se desplazaba a la vez.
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
            .gesture(RowPan(leftAllowed: offset > 0, changed: drag, ended: release))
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

/// Arrastre horizontal de una fila. Solo empieza si el dedo va de lado (hacia la derecha, o hacia cualquier
/// lado con la fila ya abierta) y no sale del borde izquierdo de la pantalla, que es del gesto de volver:
/// así la lista sigue desplazándose en vertical y el cierre de la página no se entera.
struct RowPan: UIGestureRecognizerRepresentable {
    var leftAllowed: Bool
    var changed: (CGFloat) -> Void
    var ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.leftAllowed = leftAllowed
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let x = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            changed(x)
        case .ended:
            ended(x, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed:
            ended(0, -1000)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var leftAllowed = false

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: nil)
            guard abs(v.x) > abs(v.y) * 1.2 else { return false }
            let start = pan.location(in: nil).x - pan.translation(in: nil).x
            guard start > 30 else { return false }
            return v.x > 0 || leftAllowed
        }
    }
}
