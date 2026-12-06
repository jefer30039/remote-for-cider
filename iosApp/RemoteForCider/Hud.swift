import SwiftUI

/// Aviso breve tras una acción (encolar una canción, añadirla a la biblioteca…), como el de Apple Music en iOS 27:
/// un rectángulo redondeado con icono y texto, justo encima del miniplayer, que se va solo. **No es de vidrio**: es
/// el desenfoque esmerilado clásico de iOS (material), lo pidió el usuario con una captura de Apple Music
/// (`~/cider-remote-encargos/aviso-acciones-cola/`).
@Observable
final class Hud {
    static let shared = Hud()

    struct Message: Equatable {
        let id = UUID()
        let text: LocalizedStringKey
        let systemImage: String?

        static func == (a: Message, b: Message) -> Bool { a.id == b.id }
    }

    private(set) var message: Message?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func show(_ text: LocalizedStringKey, systemImage: String? = nil) {
        hideTask?.cancel()
        withAnimation(Motion.noticeIn) { message = Message(text: text, systemImage: systemImage) }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.noticeOut) { self.message = nil }
        }
    }

    /// Las dos acciones de cola, con el icono de la cola de Apple.
    func playingNext() { show("Playing Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
    func playingLast() { show("Playing Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
}

/// El aviso, colocado 26 pt por encima del miniplayer (medido en la captura de Apple Music: iPhone 11, 2 px/pt).
/// Medidas de la captura: 52,5 pt de alto, esquinas de ~22 pt, icono a 16 pt del borde y texto 11 pt después,
/// 17 pt seminegrita.
struct HudOverlay: View {
    @Environment(PlayerSheet.self) private var sheet
    private let hud = Hud.shared

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let miniTop = sheet.miniFrame == .zero ? full - 110 : sheet.miniFrame.minY
            ZStack(alignment: .bottom) {
                if let m = hud.message {
                    HudCard(message: m)
                        .id(m.id)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, max(full - miniTop + 26, 0))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct HudCard: View {
    let message: Hud.Message

    var body: some View {
        HStack(spacing: 11) {
            if let image = message.systemImage {
                Image(systemName: image)
                    .font(.system(size: 19, weight: .regular))
            }
            Text(message.text)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.leading, message.systemImage == nil ? 20 : 16)
        .padding(.trailing, 20)
        .frame(height: 52.5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hud")
    }
}
