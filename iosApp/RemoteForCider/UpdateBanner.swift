import SwiftUI

/// Aviso de actualización como el de Android (UpdateBanner.kt): una sola vez por versión, a los
/// 1,5 s de abrir la app baja una cápsula pequeña de vidrio bajo la fila de botones, con el icono de
/// descarga en azul de acento y "Actualización disponible: X". Muelle al entrar con fundido; como
/// mucho 6 s en pantalla contando la entrada, o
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
                    HStack(spacing: 8) {
                        Image(uiImage: UpdateIcon.image)
                            .renderingMode(.template)
                            .resizable()
                            .frame(width: 20, height: 20)
                            .foregroundStyle(Color.appAccent)
                        Text("Update Available: \(update.version)")
                            .font(.system(size: 15))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    // Como Android: 40 de alto, 12 a la izquierda y 16 a la derecha, ancho según el texto.
                    .padding(.leading, 12)
                    .padding(.trailing, 16)
                    .frame(height: 40)
                    .fixedSize(horizontal: true, vertical: false)
                    .modifier(BannerSurface(plain: reduceTransparency))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 2)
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
            // Como mucho 6 s en pantalla contando la entrada: empieza a irse a los 5,6 s (0,3 s de salida).
            try? await Task.sleep(for: .seconds(5.6))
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
            content.background(Capsule().fill(Color(.secondarySystemBackground)))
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

/// Icono de actualizar de Android (UpdateBanner.kt): bandeja abierta con flecha hacia abajo, trazo fino
/// en una caja de 24 (flecha de 3 a 15, punta 7,10 → 12,15 → 17,10; bandeja M4 14 v3 a3 3 0 0 0 3 3
/// h10 a3 3 0 0 0 3 −3 v−3). Imagen de plantilla para la cápsula y para la fila del menú (los menús del
/// sistema solo aceptan imágenes).
enum UpdateIcon {
    static let image: UIImage = {
        let size: CGFloat = 24, scale: CGFloat = 3
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let image = renderer.image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 12, y: 3)); path.addLine(to: CGPoint(x: 12, y: 15))
            path.move(to: CGPoint(x: 7, y: 10)); path.addLine(to: CGPoint(x: 12, y: 15)); path.addLine(to: CGPoint(x: 17, y: 10))
            path.move(to: CGPoint(x: 4, y: 14)); path.addLine(to: CGPoint(x: 4, y: 17))
            path.addArc(withCenter: CGPoint(x: 7, y: 17), radius: 3, startAngle: .pi, endAngle: .pi / 2, clockwise: false)
            path.addLine(to: CGPoint(x: 17, y: 20))
            path.addArc(withCenter: CGPoint(x: 17, y: 17), radius: 3, startAngle: .pi / 2, endAngle: 0, clockwise: false)
            path.addLine(to: CGPoint(x: 20, y: 14))
            path.lineWidth = 1.6
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            UIColor.black.setStroke()
            path.stroke()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }()
}
