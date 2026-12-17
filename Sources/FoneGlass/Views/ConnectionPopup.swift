import SwiftUI
import AppKit

/// Pop-up de conexão/desconexão de fone, no estilo do aviso dos AirPods:
/// um card de Liquid Glass centralizado na parte de cima da tela, que some sozinho.
@MainActor
final class ConnectionPopupController {
    private let store: BluetoothStore
    private var panel: NSPanel?
    private let model = PopupModel()
    private var hideTask: Task<Void, Never>?

    init(store: BluetoothStore) {
        self.store = store
        store.onConnectionChange = { [weak self] device, connected in
            guard AppSettings.shared.showConnectionPopup else { return }
            self?.show(device, connected: connected)
        }
    }

    func show(_ device: HeadphoneDevice, connected: Bool) {
        hideTask?.cancel()
        model.snapshot = device
        model.connected = connected

        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)

        if !panel.isVisible {
            model.visible = false
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 1
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { model.visible = true }

        // Na conexão a bateria chega um pouco depois, então o aviso fica mais tempo.
        let seconds: Double = connected ? 5 : 3
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        guard let panel, panel.isVisible else { return }
        withAnimation(.easeIn(duration: 0.25)) { model.visible = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                if !self.model.visible { panel.orderOut(nil) }
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = GlassPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size.width, height: Self.size.height),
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

        let root = ConnectionPopupView(model: model, onTap: { [weak self] in self?.hide() })
            .environment(store)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = host
        return panel
    }

    /// Centro horizontal da tela onde está o cursor, perto do topo.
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
    static let size = CGSize(width: 440, height: 404)
}

@MainActor @Observable
final class PopupModel {
    var snapshot: HeadphoneDevice?
    var connected = true
    var visible = false
}

private struct ConnectionPopupView: View {
    let model: PopupModel
    let onTap: () -> Void
    @Environment(BluetoothStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if let snapshot = model.snapshot {
                // Na conexão usa os dados ao vivo, para a bateria aparecer assim que chegar.
                let device = model.connected ? (store.device(snapshot.id) ?? snapshot) : snapshot
                card(device)
            }
        }
        .frame(width: ConnectionPopupController.size.width, height: ConnectionPopupController.size.height,
               alignment: .top)
    }

    private func card(_ device: HeadphoneDevice) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(device.kind.accent.opacity(model.connected ? 0.35 : 0.12))
                    .frame(width: 96, height: 96)
                    .blur(radius: 26)
                Image(systemName: device.kind.symbol)
                    .font(.system(size: 58, weight: .regular))
                    .foregroundStyle(model.connected ? AnyShapeStyle(device.kind.accent.gradient)
                                                     : AnyShapeStyle(.secondary))
                    .symbolEffect(.bounce, value: model.visible && model.connected)
            }
            .frame(height: 78)

            VStack(spacing: 6) {
                Text(device.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 6) {
                    Image(systemName: model.connected ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(model.connected ? .green : .secondary)
                    Text(model.connected
                         ? (device.isWired ? L("Conectado por %@", device.connection.label) : L("Conectado"))
                         : L("Desconectado"))
                        .foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
            }

            if model.connected {
                batteries(device)
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .frame(width: 340)
        .appGlass(in: .rect(cornerRadius: 34), floating: true)
        .scaleEffect(model.visible ? 1 : 0.82, anchor: .top)
        .offset(y: model.visible ? 0 : -18)
        .opacity(model.visible ? 1 : 0)
        .padding(.top, PopupShadow.topRoom)
        .contentShape(.rect(cornerRadius: 34))
        .onTapGesture(perform: onTap)
    }

    @ViewBuilder private func batteries(_ device: HeadphoneDevice) -> some View {
        let b = device.battery
        let pro = device.kind == .airpodsPro
        let items: [(String, Int, String)] = [
            b.left.map { (pro ? "airpodpro.left" : "airpod.left", $0, L("Esquerdo")) },
            b.right.map { (pro ? "airpodpro.right" : "airpod.right", $0, L("Direito")) },
            b.caseLevel.map { (pro ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill", $0, L("Estojo")) },
            b.single.map { ("battery.100percent", $0, L("Bateria")) },
        ].compactMap { $0 }

        if items.isEmpty {
            Text(L("Lendo bateria…"))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(height: 74)
        } else {
            HStack(spacing: 22) {
                ForEach(items, id: \.2) { item in
                    PopupRing(symbol: item.0, level: item.1, label: item.2)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

private struct PopupRing: View {
    let symbol: String
    let level: Int
    let label: String

    private var color: Color { level <= 10 ? .red : level <= 25 ? .orange : .green }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.primary.opacity(0.12), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: CGFloat(level) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(.primary)
            }
            .frame(width: 50, height: 50)
            Text("\(level)%")
                .font(.callout.weight(.semibold).monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .help("\(label): \(level)%")
    }
}
