import SwiftUI
import AppKit
import CoreAudio

struct MenuBarPanel: View {
    @Environment(BluetoothStore.self) private var store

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
                    AppWindows.openSettings(tab: .updates)
                } label: {
                    Label(L("Versão %@ disponível", latest.label), systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
            }

            HStack {
                Button(L("Abrir BTPhone Info")) {
                    AppWindows.openMain()
                }
                Button {
                    AppWindows.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help(L("Ajustes do BTPhone Info"))
                .accessibilityLabel(L("Ajustes do BTPhone Info"))
                Spacer()
                Button(L("Sair")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.glass)
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 370)
        .appGlass(in: .rect(cornerRadius: 26), floating: true)
        // Espaço para a sombra (mais embaixo, onde ela cai) não ser cortada pela borda da janela.
        .padding(.top, 12)
        .padding(.horizontal, 36)
        .padding(.bottom, 50)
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
        let _ = ui.outputsVersion
        let choices = AudioSystem.outputChoices()
        let current = AudioSystem.defaultDevice(output: true) ?? store.outputDeviceID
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
                    // Fones pareados que não estão conectados (ex.: AirPods no estojo ou no
                    // iPhone): escolher conecta e, quando o som aparecer, vira a saída.
                    ForEach(store.audioDevices.filter { !$0.isConnected && !$0.isWired }) { device in
                        OutputRow(name: device.name, symbol: device.kind.symbol, selected: false,
                                  detail: store.pendingConnection.contains(device.id) ? L("Conectando…") : L("Conectar")) {
                            store.connectAsOutput(device.id)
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
    /// Muda quando o macOS acrescenta, tira ou troca uma saída de som: a lista se redesenha.
    var outputsVersion = 0
}

private struct OutputRow: View {
    let name: String
    let symbol: String
    let selected: Bool
    var detail: String? = nil
    let action: () -> Void
    init(name: String, symbol: String, selected: Bool, detail: String? = nil, action: @escaping () -> Void) {
        self.name = name; self.symbol = symbol; self.selected = selected; self.detail = detail; self.action = action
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
                } else if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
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
