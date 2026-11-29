import SwiftUI

/// Aviso de actualización como el de Android (UpdateBanner.kt): una sola vez por versión, a los
/// 1,5 s de abrir la app baja una cápsula pequeña de vidrio bajo la fila de botones, con un círculo
/// de acento y "Actualización disponible: X". Muelle al entrar con fundido; se va sola a los 6 s o
/// deslizándola hacia arriba; tocarla hace lo mismo que la fila del menú (abre SideStore). No
/// bloquea ni oscurece nada. Con "Reducir transparencia", superficie lisa en vez de vidrio.
struct UpdateBanner: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var shown: AppUpdate?
    @State private var drag: CGFloat = 0
    private let updates = Updates.shared
    private static let announcedKey = "updates.announced"

    var body: some View {
        ZStack(alignment: .top) {
            if let update = shown {
                Button { updates.install(update); hide() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.appAccent))
                        Text("Update Available: \(update.version)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 14)
                    .frame(height: 38)
                    .modifier(BannerSurface(plain: reduceTransparency))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("updateBanner")
                .offset(y: min(drag, 0))
                .gesture(
                    DragGesture()
                        .onChanged { drag = $0.translation.height }
                        .onEnded { value in
                            if value.translation.height < -12 || value.predictedEndTranslation.height < -40 { hide() } else {
                                withAnimation(.spring(duration: 0.3)) { drag = 0 }
                            }
                        }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 58)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .task(id: updates.update?.version) {
            guard let update = updates.update,
                  UserDefaults.standard.string(forKey: Self.announcedKey) != update.version else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(update.version, forKey: Self.announcedKey)
            drag = 0
            // ζ 0,8 y rigidez 300, como en Android.
            withAnimation(.interpolatingSpring(stiffness: 300, damping: 2 * 0.8 * (300).squareRoot())) { shown = update }
            try? await Task.sleep(for: .seconds(6))
            hide()
        }
    }

    private func hide() {
        withAnimation(.smooth(duration: 0.3)) { shown = nil }
    }
}

private struct BannerSurface: ViewModifier {
    let plain: Bool

    func body(content: Content) -> some View {
        if plain {
            content
                .background(Capsule().fill(Color(.secondarySystemBackground)))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        } else {
            content.glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}

/// Punto rojo de insignia (#FF3B30, 11 pt con borde blanco de 1,5 pt) arriba a la derecha del ⋮
/// mientras haya una versión nueva.
struct UpdateDot: View {
    var body: some View {
        if Updates.shared.update != nil {
            Circle()
                .fill(Color(red: 1, green: 59 / 255, blue: 48 / 255))
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .accessibilityHidden(true)
        }
    }
}
