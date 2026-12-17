import SwiftUI
import AppKit

/// Pop-up "Tocando agora", no mesmo estilo e lugar do aviso de conexão:
/// aparece ao trocar de música e ao pausar ou voltar a tocar (só apps de música).
@MainActor
final class MediaPopupController {
    private var panel: NSPanel?
    private let model = MediaPopupModel()
    private var hideTask: Task<Void, Never>?
    private var meterTimer: Timer?
    private var fakePhase = 0.0

    init() {
        NowPlayingWatcher.shared.onChange = { [weak self] track, artwork, event in
            guard AppSettings.shared.showMediaPopup else { return }
            self?.show(track, artwork: artwork, event: event)
        }
        NowPlayingWatcher.shared.setEnabled(AppSettings.shared.showMediaPopup)
    }

    func show(_ track: NowPlayingWatcher.Track, artwork: NSImage?, event: NowPlayingWatcher.Event) {
        if event == .artwork {
            // Capa que chegou depois: só atualiza o pop-up se ele ainda mostra a mesma música.
            guard panel?.isVisible == true, model.title == track.title else { return }
            withAnimation(.easeOut(duration: 0.2)) { model.artwork = artwork }
            return
        }
        hideTask?.cancel()
        model.title = track.title
        model.artist = track.artist
        model.album = track.album
        model.playing = track.playing
        model.app = NowPlayingWatcher.appName(track.bundle)
        model.artwork = artwork

        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        if !panel.isVisible {
            model.visible = false
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 1
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { model.visible = true }

        startMeter()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(event == .newTrack ? 3.5 : 2.2))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// Barrinhas: nível real do som (com a permissão de gravação de áudio do sistema)
    /// ou, sem ela, um movimento simulado. Pausado, ficam baixas e paradas.
    private func startMeter() {
        guard meterTimer == nil else { return }
        let real = AudioLevelMeter.shared.start()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let count = AudioLevelMeter.centers.count
                if !self.model.playing {
                    self.model.levels = Array(repeating: 0, count: count)
                } else if real {
                    self.model.levels = AudioLevelMeter.shared.levels()
                } else {
                    self.fakePhase += 1.0 / 30
                    self.model.levels = (0..<count).map { i in
                        let t = self.fakePhase * (2.2 + Double(i) * 0.7) + Double(i) * 1.3
                        return Float(0.45 + 0.35 * sin(t) * cos(t * 0.37 + Double(i)))
                    }
                }
            }
        }
    }

    private func stopMeter() {
        meterTimer?.invalidate()
        meterTimer = nil
        AudioLevelMeter.shared.stop()
    }

    func hide() {
        hideTask?.cancel()
        guard let panel, panel.isVisible else { return }
        withAnimation(.easeIn(duration: 0.2)) { model.visible = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                if !self.model.visible {
                    panel.orderOut(nil)
                    self.stopMeter()
                }
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = GlassPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true

        let host = NSHostingView(rootView: MediaPopupView(model: model, onTap: { [weak self] in self?.hide() }))
        host.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = host
        return panel
    }

    /// Mesmo lugar do aviso de conexão: centro da tela onde está o cursor, perto do topo.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let x = area.midX - Self.size.width / 2
        // A janela começa acima do cartão (folga da sombra): sobe essa folga para o cartão ficar no lugar.
        let y = area.maxY - Self.size.height - max(24, area.height * 0.08) + PopupShadow.topRoom - 20
        panel.setFrame(NSRect(x: x, y: y, width: Self.size.width, height: Self.size.height), display: true)
    }

    /// A altura inclui folga embaixo do cartão para a sombra não ser cortada pela borda da janela.
    static let size = CGSize(width: 460, height: 284)
}

@MainActor @Observable
final class MediaPopupModel {
    var title = ""
    var artist = ""
    var album = ""
    var app = ""
    var playing = true
    var artwork: NSImage?
    var visible = false
    var levels: [Float] = Array(repeating: 0, count: AudioLevelMeter.centers.count)
}

private struct MediaPopupView: View {
    let model: MediaPopupModel
    let onTap: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 16) {
            cover
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    // Estado em destaque: pílula monocromática (mais apagada quando pausado).
                    HStack(spacing: 4) {
                        Image(systemName: model.playing ? "play.fill" : "pause.fill")
                            .font(.system(size: 10, weight: .black))
                            .contentTransition(.symbolEffect(.replace))
                        Text(model.playing ? L("Tocando") : L("Pausado"))
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(stateColor, in: .capsule)
                    if !model.app.isEmpty {
                        Text(model.app)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.bottom, 3)

                Text(model.title)
                    .font(.headline)
                    .lineLimit(1)
                if !model.artist.isEmpty {
                    Text(model.artist)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                if !model.album.isEmpty {
                    Text(model.album)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            LevelBars(levels: model.levels, color: stateColor)
        }
        .padding(14)
        .padding(.trailing, 6)
        .frame(width: 380)
        .appGlass(in: .rect(cornerRadius: 26), floating: true)
        .scaleEffect(model.visible ? 1 : 0.85, anchor: .top)
        .offset(y: model.visible ? 0 : -14)
        .opacity(model.visible ? 1 : 0)
        .padding(.top, PopupShadow.topRoom)
        .contentShape(.rect(cornerRadius: 26))
        .onTapGesture(perform: onTap)
        .frame(width: MediaPopupController.size.width, height: MediaPopupController.size.height, alignment: .top)
    }

    private var cover: some View {
        ZStack {
            if let art = model.artwork {
                Image(nsImage: art)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            // Pausado: a capa escurece, para o símbolo de pausa se destacar.
            if !model.playing {
                RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.45))
            }
        }
        .overlay {
            // Símbolo grande no centro da capa, num círculo escuro com borda clara.
            Image(systemName: model.playing ? "play.fill" : "pause.fill")
                .font(.system(size: 22, weight: .black))
                .foregroundStyle(.white)
                .offset(x: model.playing ? 2 : 0)   // o triângulo do play parece deslocado sem isso
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.55), in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 2))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        }
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }

    /// Monocromático: branco no modo escuro, preto no claro; pausado fica mais apagado.
    private var stateColor: Color {
        let base: Color = scheme == .dark ? .white : .black
        return model.playing ? base : base.opacity(0.5)
    }
}

/// Barrinhas de equalizador que sobem e descem com o som.
private struct LevelBars: View {
    let levels: [Float]
    let color: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 4, height: 4 + 30 * CGFloat(levels[i]))
            }
        }
        .frame(height: 34, alignment: .bottom)
        .animation(.linear(duration: 1.0 / 30), value: levels)
        .accessibilityHidden(true)
    }
}
