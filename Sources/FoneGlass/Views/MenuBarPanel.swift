import SwiftUI
import AppKit
import CoreAudio

struct MenuBarPanel: View {
    @Environment(BluetoothStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("BTPhone Info").font(.headline)
                Spacer()
                if store.isProbing { ProgressView().controlSize(.small) }
            }

            OutputPicker()

            // Só o dispositivo por onde o som está saindo; os outros ficam na janela principal.
            if let output = store.currentOutputHeadphone {
                MenuDeviceSection(device: output)
            } else if store.connectedAudio.isEmpty {
                Label(L("Nenhum fone conectado"), systemImage: "headphones")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 50)
            } else {
                let system = AudioSystem.currentOutputDevice()
                VStack(alignment: .leading, spacing: 4) {
                    Label(system?.name ?? L("Saída de som"), systemImage: system?.symbol ?? "speaker.wave.2.fill")
                        .font(.callout.weight(.semibold))
                    Text(L("Nenhum fone é a saída de som agora."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }

            if Updater.shared.updateAvailable, let latest = Updater.shared.latest {
                Button {
                    AppSettings.shared.settingsTab = .updates
                    openSettings()
                    NSApp.activate()
                } label: {
                    Label(L("Versão %@ disponível", latest.label), systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
            }

            HStack {
                Button(L("Abrir BTPhone Info")) {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Button {
                    openSettings()
                    NSApp.activate()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help(L("Ajustes do BTPhone Info"))
                Spacer()
                Button(L("Sair")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.glass)
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 370)
        .appGlass(in: .rect(cornerRadius: 26))
        .padding(10)
        .containerBackground(.clear, for: .window)
        .background(TransparentWindow())
    }
}

/// Menu em lista para escolher por onde o som do Mac sai. Abre dentro do próprio painel,
/// com o mesmo vidro, em vez do menu do sistema (que não segue a transparência do app).
private struct OutputPicker: View {
    @Environment(BluetoothStore.self) private var store
    private var ui = MenuPanelState.shared
    private var expanded: Bool {
        get { ui.outputListOpen }
        nonmutating set { ui.outputListOpen = newValue }
    }

    var body: some View {
        let choices = AudioSystem.outputChoices()
        let current = store.outputDeviceID
        let currentName = choices.first { $0.id == current }?.device.name
            ?? AudioSystem.currentOutputDevice()?.name ?? "—"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Label(L("Saída"), systemImage: "speaker.wave.2.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button {
                    withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(currentName).lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .appGlass(in: .capsule)
                .help(L("Escolha por onde o som do Mac sai"))
            }
            if expanded {
                VStack(spacing: 2) {
                    ForEach(choices, id: \.id) { choice in
                        OutputRow(name: choice.device.name, symbol: symbol(for: choice),
                                  selected: choice.id == current) {
                            store.selectOutput(choice.id)
                            withAnimation(.snappy(duration: 0.25)) { expanded = false }
                        }
                    }
                }
                .padding(6)
                .appGlass(in: .rect(cornerRadius: 16))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// Ícone do fone (AirPods, Beats…) quando o app o conhece; senão, o do tipo de saída.
    private func symbol(for choice: (id: AudioDeviceID, device: AudioSystem.OutputDevice)) -> String {
        store.connectedAudio.first { $0.audio?.outputID == choice.id }?.kind.symbol ?? choice.device.symbol
    }
}

/// Estado da interface do painel (o @State não existe nesta toolchain).
@MainActor @Observable
final class MenuPanelState {
    static let shared = MenuPanelState()
    var outputListOpen = false
    var hoveredOutput: String?
}

private struct OutputRow: View {
    let name: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    init(name: String, symbol: String, selected: Bool, action: @escaping () -> Void) {
        self.name = name; self.symbol = symbol; self.selected = selected; self.action = action
    }
    private var ui = MenuPanelState.shared
    private var hovering: Bool { ui.hoveredOutput == name }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 20)
                    .foregroundStyle(.secondary)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark").font(.callout.weight(.semibold))
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.primary.opacity(hovering ? 0.1 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { ui.hoveredOutput = name } else if ui.hoveredOutput == name { ui.hoveredOutput = nil }
        }
    }
}

private struct MenuDeviceSection: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: device.kind.symbol)
                    .font(.title2)
                    .foregroundStyle(device.kind.accent)
                VStack(alignment: .leading, spacing: 1) {
                    // Bateria ao lado do nome quando couber; se o nome for longo,
                    // as baterias descem para a linha de baixo em vez de cortar o nome.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            nameText.fixedSize()
                            batteries
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            nameText
                            batteries
                        }
                    }
                    Text((device.isWired
                          ? [device.connection.label, device.audio?.sampleRate.map { "\(Fmt.kHz($0)) kHz" }]
                          : [device.displayCodec, device.link?.bitrateKbps.map { "\($0) kbps" },
                             device.rssi.map { "\($0) dBm" }]).compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }

            if device.supportsListeningModes {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(device.availableModes) { mode in
                            let selected = device.listeningMode == mode
                            Button {
                                withAnimation(.bouncy) { store.setListeningMode(mode, for: device.id) }
                            } label: {
                                Image(systemName: mode.symbol)
                                    .frame(maxWidth: .infinity, minHeight: 30)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(selected ? .white : .primary)
                            .glassEffect(selected ? .clear.tint(mode.tint.opacity(0.8)).interactive() : .clear.interactive(),
                                         in: .capsule)
                            .glassEffectID(mode.id, in: ns)
                            .help(mode.title)
                        }
                    }
                }
            }

            if device.supportsListeningModes && !store.accessibilityTrusted {
                AccessibilityNotice(compact: true)
            }

            if let audio = device.audio, audio.outputID != nil {
                HStack(spacing: 8) {
                    Image(systemName: audio.muted == true ? "speaker.slash.fill" : "speaker.fill")
                        .foregroundStyle(.secondary)
                        .onTapGesture { store.toggleMute(for: device.id) }
                    Slider(value: Binding(get: { Double(audio.volume ?? 0) },
                                          set: { store.setVolume(Float($0), for: device.id) }),
                           in: 0...1)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var nameText: some View {
        HStack(spacing: 6) {
            Text(device.name)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            if device.isConnected, device.audio?.isDefaultOutput == true { OutputDot() }
        }
    }

    @ViewBuilder private var batteries: some View {
        let b = device.battery
        if !b.isEmpty {
            let pro = device.kind == .airpodsPro
            HStack(spacing: 8) {
                if let l = b.left { miniBattery(pro ? "airpodpro.left" : "airpod.left", l, help: L("Esquerdo")) }
                if let r = b.right { miniBattery(pro ? "airpodpro.right" : "airpod.right", r, help: L("Direito")) }
                if let c = b.caseLevel {
                    miniBattery(pro ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill", c, help: L("Estojo"))
                }
                if let s = b.single { miniBattery(s <= 20 ? "battery.25percent" : "battery.75percent", s, help: L("Bateria")) }
            }
            .fixedSize()
        }
    }

    /// Ícone da peça (colorido pelo nível) + porcentagem.
    private func miniBattery(_ symbol: String, _ level: Int, help: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .foregroundStyle(level <= 20 ? .orange : .green)
            Text("\(level)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .help("\(help): \(level)%")
    }
}

/// Deixa a janela do MenuBarExtra sem fundo nem sombra, para que só o
/// cartão de vidro apareça flutuando sob a barra de menus.
private struct TransparentWindow: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            MenuWindowStyler.style(window)
            DispatchQueue.main.async { MenuWindowStyler.style(self.window) }
        }
    }

    func makeNSView(context: Context) -> NSView { Probe() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { MenuWindowStyler.style(view.window) }
    }
}

enum MenuWindowStyler {
    /// Reaplica o estilo sempre que a janela do menu se atualiza, porque o
    /// SwiftUI pode recriar a camada de fundo.
    static func install() {
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.isVisible,
                  String(describing: type(of: window)).hasPrefix("MenuBarExtraWindow") else { return }
            MainActor.assumeIsolated { style(window) }
        }
    }

    @MainActor
    static func style(_ window: NSWindow?) {
        guard let window, String(describing: type(of: window)).hasPrefix("MenuBarExtraWindow") else { return }
        if window.isOpaque { window.isOpaque = false }
        if window.backgroundColor != .clear { window.backgroundColor = .clear }
        if window.hasShadow { window.hasShadow = false }
        guard let host = window.contentView, let background = outermostGlass(in: host) else { return }
        // A subcamada de vidro do fundo tem: desfoque (CABackdropLayer), o portal que
        // desenha o nosso conteúdo (SDFPortalLayer) e a forma/realce do vidro (CASDFLayer).
        // Escondemos só o desfoque e a forma; o portal continua visível.
        for glass in background.sublayers ?? [] where containsBackdrop(glass) {
            for part in glass.sublayers ?? [] {
                let name = String(describing: type(of: part))
                let isGlassPart = name.contains("Backdrop") || name == "CASDFLayer"
                if isGlassPart && !part.isHidden { part.isHidden = true }
            }
        }
    }

    /// Primeira camada SDF (vidro) em largura, que é o fundo da janela inteira.
    private static func outermostGlass(in root: NSView) -> CALayer? {
        var queue = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let layer = view.layer, String(describing: type(of: layer)).contains("SDFLayer") { return layer }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    private static func containsBackdrop(_ layer: CALayer) -> Bool {
        layer.sublayers?.contains { String(describing: type(of: $0)).contains("Backdrop") } ?? false
    }
}
