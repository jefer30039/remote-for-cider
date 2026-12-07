import SwiftUI

/// Cómo se presenta el **modo AirPlay** en la hoja de reproducción (pedido del usuario, 2026-12-06):
///
/// 1. `AirPlayHint`: una cápsula de vidrio pequeña, con el formato del aviso de actualización, que sale **una sola
///    vez** arriba de la hoja preguntando si se quiere probar el modo (aún experimental). Tocarla abre la tarjeta.
/// 2. `AirPlayIntroCard`: una tarjeta de vidrio grande que explica qué hace el modo, que necesita el puente nuevo
///    de Linux y si este iPhone ya ve el receptor; «Activar» lo enciende y abre el selector de AirPlay.
/// 3. Con el modo encendido, el botón de la computadora de la fila de abajo pasa a ser una cápsula con dos
///    iconos (como la de SharePlay de Apple Music: `ComputerAirPlayCapsule`): la computadora abre su menú y
///    AirPlay abre el selector; el icono de AirPlay va apagado si la salida no es el receptor y blanco si lo es.
///
/// El interruptor sigue en el menú de la computadora (ahí está siempre el modo, se haya visto o no el aviso).
struct AirPlayPromptLayer: View {
    @Environment(RemoteStore.self) private var store
    @Environment(PlayerSheet.self) private var sheet
    @Bindable private var mode = AirPlayMode.shared
    @State private var hint = false
    @State private var drag: CGFloat = 0
    /// Aviso de reiniciar (solo si la app se instaló o renovó después del último encendido): una vez por conexión
    /// al receptor.
    @State private var restartHint = false
    @State private var restartShown = false

    /// Arranque de CI (`-ciderHost …`): el aviso no sale solo (taparía la hoja en las capturas);
    /// `-demoAirPlayHint YES` y `-demoAirPlayIntro YES` lo enseñan a propósito.
    private static var demo: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["ciderHost"] != nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                if restartHint {
                    AirPlayHint(
                        symbol: "arrow.clockwise",
                        title: "Restart the iPhone",
                        subtitle: "So the volume buttons reach Cider",
                        identifier: "airplayRestartHint"
                    ) { hideRestart() }
                        .offset(y: min(drag, 0))
                        .gesture(
                            DragGesture()
                                .onChanged { drag = $0.translation.height }
                                .onEnded { value in
                                    if value.translation.height < -12 || value.predictedEndTranslation.height < -40 { hideRestart() } else {
                                        withAnimation(Motion.noticeSettle) { drag = 0 }
                                    }
                                }
                        )
                        .padding(.top, geo.safeAreaInsets.top + 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if hint {
                    AirPlayHint(
                        symbol: "airplay.audio",
                        title: "Volume Buttons for Cider",
                        subtitle: "Try AirPlay Mode (Experimental)",
                        identifier: "airplayHint"
                    ) { open() }
                        .offset(y: min(drag, 0))
                        .gesture(
                            DragGesture()
                                .onChanged { drag = $0.translation.height }
                                .onEnded { value in
                                    if value.translation.height < -12 || value.predictedEndTranslation.height < -40 { hide() } else {
                                        withAnimation(Motion.noticeSettle) { drag = 0 }
                                    }
                                }
                        )
                        .padding(.top, geo.safeAreaInsets.top + 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if mode.introOpen {
                    ZStack {
                        Color.black.opacity(0.35)
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                        AirPlayIntroCard(close: close)
                            .frame(maxWidth: 380)
                            .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
        }
        .task(id: sheet.settled && store.link == .online) {
            if UserDefaults.standard.bool(forKey: "demoAirPlayIntro") {
                withAnimation(Motion.noticeIn) { mode.introOpen = true }
                return
            }
            let forced = UserDefaults.standard.bool(forKey: "demoAirPlayHint")
            guard sheet.settled, store.link == .online, !mode.enabled, forced || (!mode.promptSeen && !Self.demo) else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, sheet.settled else { return }
            mode.promptSeen = true
            drag = 0
            withAnimation(Motion.noticeIn) { hint = true }
            // Como el de actualización: como mucho 6 s a la vista contando la entrada.
            try? await Task.sleep(for: .seconds(forced ? 60 : 5.6))
            hide()
        }
        .task(id: sheet.settled && mode.enabled && mode.onReceiver) {
            let forced = UserDefaults.standard.bool(forKey: "demoAirPlayRestart")
            guard AirPlayMode.needsRestart, sheet.settled, mode.enabled, forced || mode.onReceiver, !restartShown, !hint, !mode.introOpen else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, sheet.settled else { return }
            restartShown = true
            drag = 0
            withAnimation(Motion.noticeIn) { restartHint = true }
            try? await Task.sleep(for: .seconds(forced ? 60 : 5.6))
            hideRestart()
        }
        .onChange(of: mode.onReceiver) { _, on in
            if !on { restartShown = false }
        }
        .onChange(of: sheet.settled) { _, settled in
            if !settled {
                hint = false
                restartHint = false
                mode.introOpen = false
            }
        }
    }

    private func hide() {
        guard hint else { return }
        withAnimation(Motion.noticeOut) { hint = false }
    }

    private func hideRestart() {
        guard restartHint else { return }
        withAnimation(Motion.noticeOut) { restartHint = false }
    }

    private func open() {
        hide()
        Task { await mode.checkReceiver() }
        withAnimation(Motion.noticeIn) { mode.introOpen = true }
    }

    private func close() {
        withAnimation(Motion.noticeOut) { mode.introOpen = false }
    }
}

/// La cápsula del aviso: mismas medidas que la de actualización (mín. 54 de alto, 18/26 a los lados).
private struct AirPlayHint: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let symbol: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.appAccent)
                    .frame(width: 26, height: 26)
                VStack(spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(minWidth: 156)
                .padding(.leading, 10)
            }
            .padding(.leading, 18)
            .padding(.trailing, 26)
            .padding(.vertical, 7)
            .frame(minHeight: 54)
            .fixedSize()
            .background {
                if reduceTransparency { Capsule().fill(Color(.secondarySystemBackground)) }
            }
            .glassEffect(reduceTransparency ? .identity : .regular.interactive(), in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 22, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// La tarjeta que explica el modo. Va sobre la hoja (siempre oscura).
private struct AirPlayIntroCard: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let mode = AirPlayMode.shared
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "airplay.audio")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(Circle().fill(Color.appAccent))
                .padding(.top, 28)
            Text("AirPlay Mode")
                .font(.title2.weight(.bold))
                .padding(.top, 14)
            Text("Experimental")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.12)))
                .padding(.top, 6)
            Text("Use the iPhone volume buttons and the lock screen slider to change Cider's volume.")
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 16) {
                point("airplay.audio", "The bridge adds an AirPlay speaker called “Cider” that plays nothing. Pick it as the iPhone's output with the AirPlay button next to the computer.")
                point("arrow.uturn.backward", "When you close the app, or leave Cider paused for 10 minutes, the sound goes back to the iPhone on its own.")
                point("desktopcomputer", "Needs the new bridge for Linux, installed with --with-airplay. Not yet on Windows or macOS.")
                point("arrow.clockwise", "After installing the app, or when SideStore renews it, restart the iPhone once or the volume buttons won't reach Cider.")
            }
            .padding(.top, 22)
            .padding(.horizontal, 24)

            status
                .padding(.top, 18)
                .padding(.horizontal, 24)

            VStack(spacing: 10) {
                Button {
                    mode.enabled = true
                    close()
                    // Con el receptor a la vista, el selector enseguida (un toque menos).
                    if mode.receiver != nil {
                        Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            mode.presentPicker()
                        }
                    }
                } label: {
                    Text("Turn On")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.appAccent)
                .accessibilityIdentifier("airplayTurnOn")
                Button { close() } label: {
                    Text("Not Now")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.top, 22)
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .foregroundStyle(.white)
        .background {
            if reduceTransparency { RoundedRectangle(cornerRadius: 36, style: .continuous).fill(Color(white: 0.12)) }
        }
        .glassEffect(reduceTransparency ? .identity : .regular, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 30, y: 10)
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("airplayIntro")
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.appAccent)
                .frame(width: 26)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Si este iPhone ya ve el receptor del puente.
    @ViewBuilder private var status: some View {
        HStack(spacing: 8) {
            if !mode.receiverChecked {
                ProgressView().controlSize(.small)
                Text("Looking for the receiver…")
            } else if let r = mode.receiver {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(r.paired ? LocalizedStringKey("Your computer has the receiver.") : LocalizedStringKey("Receiver found: approve it in Cider on your computer."))
            } else {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                Text("Receiver not found on your computer yet.")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white.opacity(0.75))
        .frame(maxWidth: .infinity)
    }
}

/// Con el modo encendido: computadora | AirPlay en una cápsula, como la de SharePlay de Apple Music.
/// La computadora abre su menú; AirPlay abre el selector del sistema. AirPlay apagado (35 %) mientras la salida
/// no es el receptor; blanco cuando lo es.
struct ComputerAirPlayCapsule: View {
    @Bindable private var mode = AirPlayMode.shared
    let act: (() -> Void) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ComputerButton(label: AnyView(
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .blendMode(.plusLighter)
                    .frame(width: 46, height: 34)
                    .contentShape(Rectangle())
            ))
            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(width: 1, height: 34)
                .blendMode(.plusLighter)
            Button { act { mode.presentPicker() } } label: {
                Image(systemName: "airplay.audio")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(mode.onReceiver ? 1 : 0.35))
                    .blendMode(.plusLighter)
                    .frame(width: 46, height: 34)
                    .contentShape(Rectangle())
                    .animation(.easeInOut(duration: 0.25), value: mode.onReceiver)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mode.onReceiver ? Text("AirPlay: Cider") : Text("AirPlay"))
            .accessibilityIdentifier("airplayButton")
        }
        .background(Capsule().fill(.white.opacity(0.14)).blendMode(.plusLighter))
        .clipShape(Capsule())
        .frame(height: 44)
        .onAppear { mode.refresh() }
    }
}
