import SwiftUI

/// Aviso de actualización como el de Android (UpdateBanner.kt), con el formato del aviso de los AirPods
/// de iOS: una sola vez por versión, a los 1,5 s de abrir la app baja una cápsula de vidrio pegada a la
/// barra de estado (top + 6), con el icono de bandeja en acento a la izquierda y dos líneas centradas:
/// "Actualización disponible" y "Versión X". Como mucho 6 s en pantalla contando la entrada (empieza a
/// irse a los 5,6 s); deslizarla hacia arriba la quita; tocarla hace lo mismo que la fila del menú
/// (abre SideStore). No bloquea ni oscurece nada. Con "Reducir transparencia", superficie lisa.
/// Mientras espera o está a la vista, el punto del ⋮ no sale (`Updates.bannerActive`).
struct UpdateBanner: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var shown: AppUpdate?
    @State private var drag: CGFloat = 0
    private let updates = Updates.shared

    var body: some View {
        ZStack(alignment: .top) {
            if let update = shown {
                Button { updates.install(update); hide() } label: {
                    HStack(spacing: 0) {
                        Image(uiImage: UpdateIcon.image)
                            .renderingMode(.template)
                            .resizable()
                            .frame(width: 26, height: 26)
                            .foregroundStyle(Color.appAccent)
                        VStack(spacing: 1) {
                            Text("Update available")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Version \(update.version)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        // Las líneas, centradas en lo que queda: con el icono y los márgenes, la cápsula
                        // mide como mínimo 236 de ancho (18 + 26 + 10 + 156 + 26) y crece con el texto.
                        .frame(minWidth: 156)
                        .padding(.leading, 10)
                    }
                    // Como Android: mín. 54 de alto, 18/26 a los lados y 7 arriba y abajo.
                    .padding(.leading, 18)
                    .padding(.trailing, 26)
                    .padding(.vertical, 7)
                    .frame(minHeight: 54)
                    .fixedSize()
                    .modifier(BannerSurface(plain: reduceTransparency))
                    .shadow(color: .black.opacity(0.18), radius: 22, y: 6)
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
                .modifier(BannerPlacement(regular: sizeClass == .regular))
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .task(id: updates.update?.version) {
            guard let update = updates.update, updates.announced != update.version else { return }
            updates.bannerActive = true
            defer { updates.bannerActive = false }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            updates.announced = update.version
            drag = 0
            // ζ 0,8 y rigidez 300, como en Android.
            withAnimation(.interpolatingSpring(stiffness: 300, damping: 2 * 0.8 * (300).squareRoot())) { shown = update }
            // Como mucho 6 s en pantalla contando la entrada: empieza a irse a los 5,6 s (0,3 s de salida).
            try? await Task.sleep(for: .seconds(5.6))
            hide()
            try? await Task.sleep(for: .seconds(0.3))
        }
        .onChange(of: shown) { _, now in
            // Quitada a mano (toque o deslizamiento): el punto puede salir ya.
            if now == nil { updates.bannerActive = false }
        }
    }

    private func hide() {
        withAnimation(.smooth(duration: 0.3)) { shown = nil }
    }
}

/// Dónde va la cápsula. iPhone: centrada, pegada a la barra de estado (top + 6). iPad (como la tablet
/// de Android): en horizontal, a la izquierda del ⋮ (borde derecho a 10 pt de él) y centrada en
/// vertical con él; si entre la barra de pestañas de arriba y el ⋮ no cabe (iPad en vertical), centrada
/// bajo la barra de pestañas. El ⋮ de la barra de navegación del iPad: 44 pt a 20 pt del borde, centro ~26 pt bajo el área segura.
private struct BannerPlacement: ViewModifier {
    let regular: Bool
    private static let buttonSize: CGFloat = 44
    private static let edge: CGFloat = 20
    private static let buttonCenter: CGFloat = 26
    private static let tabBarWidth: CGFloat = 560

    func body(content: Content) -> some View {
        if !regular {
            content.padding(.top, 6)
        } else {
            GeometryReader { geo in
                // Lo libre a la derecha de la barra de pestañas (centrada arriba) hasta el ⋮.
                let free = (geo.size.width - Self.tabBarWidth) / 2 - Self.edge - Self.buttonSize - 10
                if free >= 340 {
                    content
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, Self.edge + Self.buttonSize + 10)
                        .frame(height: Self.buttonCenter * 2, alignment: .center)
                } else {
                    // iPad en vertical: centrada bajo la barra de pestañas de arriba.
                    content
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, Self.buttonCenter + Self.buttonSize / 2 + 8)
                }
            }
        }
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

/// Punto azul de acento (#0090FC, 11 pt con borde blanco de 1,5 pt) en la esquina del ⋮ mientras haya
/// una versión nueva, solo cuando la cápsula ya se fue (ni mientras espera ni mientras está a la vista).
struct UpdateDot: View {
    private let updates = Updates.shared

    var body: some View {
        if updates.update != nil, !updates.bannerActive {
            Circle()
                .fill(Color.appAccent)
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
