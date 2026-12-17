import SwiftUI
import AppKit
import CoreAudio

/// Pop-up de volume no mesmo estilo do aviso de conexão: aparece no alto da tela
/// quando o volume da saída atual muda ou quando o som é cortado/religado.
@MainActor
final class VolumePopupController {
    private let store: BluetoothStore
    private var panel: NSPanel?
    private let model = VolumePopupModel()
    private var hideTask: Task<Void, Never>?

    init(store: BluetoothStore) {
        self.store = store
        VolumeWatcher.shared.onChange = { [weak self] change in
            guard AppSettings.shared.showVolumePopup else { return }
            self?.show(change)
        }
        VolumeWatcher.shared.start()
        VolumeKeys.shared.update()
    }

    func show(_ change: VolumeWatcher.Change) {
        hideTask?.cancel()
        let output = AudioSystem.outputDevice(change.device)
        let headphone = store.devices.first { $0.audio?.outputID == change.device }
        model.name = headphone?.name ?? output?.name ?? L("Saída de som")
        model.symbol = headphone?.kind.symbol ?? output?.symbol ?? "speaker.wave.2.fill"
        model.accent = headphone?.kind.accent ?? .accentColor
        model.volume = change.volume
        model.muted = change.muted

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
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { model.visible = true }

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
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
                if !self.model.visible { panel.orderOut(nil) }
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
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true

        let host = NSHostingView(rootView: VolumePopupView(model: model, onTap: { [weak self] in self?.hide() }))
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

    /// Espaço da janela (o card é menor; a sobra é margem para sombra e animação).
    /// A altura inclui folga embaixo do cartão para a sombra não ser cortada pela borda da janela.
    static let size = CGSize(width: 400, height: 264)
}

@MainActor @Observable
final class VolumePopupModel {
    var name = ""
    var symbol = "headphones"
    var accent: Color = .accentColor
    var volume: Float?
    var muted = false
    var visible = false
}

private struct VolumePopupView: View {
    let model: VolumePopupModel
    let onTap: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var level: Double { Double(model.volume ?? 0) }

    private var speakerSymbol: String {
        if model.muted || level <= 0.001 { return "speaker.slash.fill" }
        return level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: model.symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(model.accent.gradient)
                Text(model.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                Image(systemName: speakerSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(model.muted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 30)
                if model.volume != nil {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.14))
                            Capsule()
                                .fill(model.muted ? AnyShapeStyle(.secondary.opacity(0.5))
                                              : AnyShapeStyle(scheme == .dark ? Color.white : Color.black))
                                .frame(width: max(8, geo.size.width * level))
                                .opacity(level > 0.001 ? 1 : 0)
                        }
                    }
                    .frame(height: 8)
                    .animation(.easeOut(duration: 0.15), value: level)
                }
                Text(model.muted ? L("Sem som") : model.volume.map { "\(Int(($0 * 100).rounded()))%" } ?? "")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(model.muted ? .secondary : .primary)
                    .frame(minWidth: 62, alignment: .trailing)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 320)
        .appGlass(in: .rect(cornerRadius: 28), floating: true)
        .scaleEffect(model.visible ? 1 : 0.85, anchor: .top)
        .offset(y: model.visible ? 0 : -14)
        .opacity(model.visible ? 1 : 0)
        .padding(.top, PopupShadow.topRoom)
        .contentShape(.rect(cornerRadius: 28))
        .onTapGesture(perform: onTap)
        .frame(width: VolumePopupController.size.width, height: VolumePopupController.size.height, alignment: .top)
    }
}
