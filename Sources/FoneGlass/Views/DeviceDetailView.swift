import SwiftUI
import Charts

struct DeviceDetailView: View {
    let device: HeadphoneDevice

    private let columns = [GridItem(.adaptive(minimum: 330), spacing: 18, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HeroCard(device: device)
                if device.isWired {
                    // Fone com fio: só áudio e volume; nada de bateria, ruído, sinal ou Bluetooth.
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        WiredAudioCard(device: device)
                        ControlsCard(device: device)
                    }
                    WiredDetailsCard(device: device)
                } else if device.isConnected || !device.battery.isEmpty {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        BatteryCard(device: device)
                        if device.kind.isAudio && device.isConnected {
                            NoiseControlCard(device: device)
                            AudioCard(device: device)
                            ConnectionCard(device: device)
                            ControlsCard(device: device)
                            LiveSignalCard(device: device)
                        }
                    }
                }
                if !device.isWired { DetailsCard(device: device) }
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

// MARK: - Destaque

struct HeroCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            ZStack {
                Circle()
                    .fill(device.kind.accent.gradient.opacity(device.isConnected ? 0.35 : 0.12))
                    .frame(width: 128, height: 128)
                    .blur(radius: 18)
                Image(systemName: device.kind.symbol)
                    .font(.system(size: 72, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(device.isConnected ? device.kind.accent : .secondary)
                    .symbolEffect(.breathe, isActive: device.audio?.isPlaying == true)
            }
            .frame(width: 128, height: 128)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(statusLine)
                        .foregroundStyle(.secondary)
                }

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        if device.isWired {
                            Chip(text: device.connection.label, symbol: device.connection.symbol, tint: device.kind.accent)
                        }
                        if let codec = device.displayCodec {
                            Chip(text: codec, symbol: "waveform", tint: device.kind.accent)
                        }
                        if let level = device.battery.summary {
                            Chip(text: "\(level)%", symbol: batterySymbol(level))
                        }
                        if device.isConnected, device.rssi != nil {
                            Chip(text: SignalBars.label(device.rssi), symbol: "dot.radiowaves.left.and.right")
                        }
                        if device.audio?.isPlaying == true {
                            Chip(text: L("Tocando"), symbol: "play.fill", tint: .green)
                        }
                    }
                }

                HStack(spacing: 10) {
                    if device.isConnected {
                        if let audio = device.audio, audio.outputID != nil, !audio.isDefaultOutput {
                            Button {
                                store.makeDefaultOutput(device.id)
                            } label: {
                                Label(L("Usar como saída"), systemImage: "speaker.wave.2.fill")
                            }
                            .buttonStyle(.glassProminent)
                            .tint(device.kind.accent)
                        }
                        if !device.isWired {
                            Button {
                                store.disconnect(device.id)
                            } label: {
                                Label(L("Desconectar"), systemImage: "xmark")
                            }
                            .buttonStyle(.glass)
                        }
                    } else {
                        Button {
                            store.connect(device.id)
                        } label: {
                            if store.pendingConnection.contains(device.id) {
                                Label(L("Conectando…"), systemImage: "ellipsis")
                            } else {
                                Label(L("Conectar"), systemImage: "link")
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .tint(device.kind.accent)
                        .disabled(store.pendingConnection.contains(device.id))
                    }
                }
                .controlSize(.large)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appGlass(.card, in: .rect(cornerRadius: 32))
    }

    private var statusLine: String {
        var parts = [device.kind.label]
        if device.isConnected {
            parts.append(device.isWired ? L("Conectado por %@", device.connection.label) : L("Conectado"))
            if device.audio?.isDefaultOutput == true { parts.append(L("saída de áudio atual")) }
        } else {
            parts.append(L("Desconectado"))
        }
        return parts.joined(separator: " · ")
    }

    private func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

// MARK: - Bateria

struct BatteryCard: View {
    let device: HeadphoneDevice

    var body: some View {
        GlassCard(title: L("Bateria"), symbol: "battery.100percent.bolt", tint: .green) {
            let b = device.battery
            if b.isEmpty {
                Text(L("Este fone não informa a bateria ao macOS. Muitos modelos de terceiros só enviam esse dado pelo app do fabricante ou quando o perfil de chamada (HFP) está ativo."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 22) {
                    let stale = !device.batteryIsLive
                    if let l = b.left { BatteryRing(level: l, label: L("Esquerdo"), symbol: leftSymbol, stale: stale) }
                    if let r = b.right { BatteryRing(level: r, label: L("Direito"), symbol: rightSymbol, stale: stale) }
                    if let c = b.caseLevel { BatteryRing(level: c, label: L("Estojo"), symbol: caseSymbol, stale: stale) }
                    if let s = b.single { BatteryRing(level: s, label: L("Fone"), symbol: device.kind.symbol, stale: stale) }
                }
                .frame(maxWidth: .infinity)
                if !device.batteryIsLive {
                    Label(L("Último valor conhecido"), systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if device.primaryInEar != nil || device.secondaryInEar != nil {
                HStack(spacing: 14) {
                    inEarLabel(L("Principal"), device.primaryInEar)
                    inEarLabel(L("Secundário"), device.secondaryInEar)
                }
                .font(.caption)
            }
        }
    }

    private func inEarLabel(_ title: String, _ value: Bool?) -> some View {
        Label(value == true ? L("%@: no ouvido", title) : L("%@: fora", title),
              systemImage: value == true ? "ear.fill" : "ear")
            .foregroundStyle(value == true ? .primary : .secondary)
    }

    private var leftSymbol: String { device.kind == .airpodsPro ? "airpodpro.left" : "airpod.left" }
    private var rightSymbol: String { device.kind == .airpodsPro ? "airpodpro.right" : "airpod.right" }
    private var caseSymbol: String { device.kind == .airpodsPro ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill" }
}

// MARK: - Cancelamento de ruído

struct NoiseControlCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store
    @Namespace private var glassNS

    var body: some View {
        GlassCard(title: L("Controle de ruído"), symbol: "waveform.badge.mic", tint: .indigo) {
            if device.supportsListeningModes {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(device.availableModes) { mode in
                            let selected = device.listeningMode == mode
                            Button {
                                withAnimation(.bouncy) { store.setListeningMode(mode, for: device.id) }
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: mode.symbol).font(.system(size: 20))
                                    Text(mode.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                                }
                                .frame(maxWidth: .infinity, minHeight: 66)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(selected ? .white : .primary)
                            .glassEffect(selected ? .regular.tint(mode.tint.opacity(0.85)).interactive()
                                                  : .regular.interactive(),
                                         in: .rect(cornerRadius: 18))
                            .glassEffectID(mode.id, in: glassNS)
                        }
                    }
                }
                HStack(spacing: 6) {
                    if store.switchingMode { ProgressView().controlSize(.mini) }
                    Text(device.listeningMode.map { L("Modo atual: %@", $0.title) } ?? L("Modo atual desconhecido"))
                }
                .font(.caption).foregroundStyle(.secondary)
                if !store.accessibilityTrusted {
                    AccessibilityNotice()
                }
            } else {
                Label(L("Não disponível para este fone"), systemImage: "info.circle")
                    .font(.callout.weight(.medium))
                Text(L("O macOS só controla cancelamento de ruído em AirPods e Beats. Sony, Bose, JBL e outros usam protocolos proprietários que só os apps deles conhecem — use os botões do próprio fone."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Áudio

struct AudioCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        GlassCard(title: L("Áudio"), symbol: "waveform", tint: .pink) {
            let a = device.audio
            let link = device.link
            StatTile(label: "Codec", value: device.displayCodec ?? L("Aguardando áudio…"), emphasis: true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    StatTile(label: L("Bitrate real"), value: link?.bitrateKbps.map(String.init) ?? "—", unit: "kbps")
                    StatTile(label: L("Amostragem"), value: Fmt.kHz(a?.sampleRate), unit: "kHz")
                }
                GridRow {
                    StatTile(label: L("Formato"), value: formatText(a))
                    StatTile(label: L("Perfil"), value: a?.profileName ?? "—")
                }
                GridRow {
                    StatTile(label: L("Latência de saída"), value: Fmt.ms(a?.latencyMs), unit: "ms", extra: Fmt.latencyWithEQ(a))
                    StatTile(label: L("Buffer de jitter"), value: link?.jitterBufferMs.map(String.init) ?? "—", unit: "ms")
                }
                GridRow {
                    StatTile(label: L("Versão do Bluetooth"), value: device.bluetoothVersion ?? "—")
                        .help(device.bluetoothVersion == nil
                              ? L("A versão é lida quando o fone conecta com o BTPhone Info aberto. Desconecte e conecte de novo para ver.")
                              : "")
                }
            }
            if a?.isCallProfile == true || a?.micInUse == true {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("O microfone do fone está em uso, então o Bluetooth caiu para o perfil de chamada (qualidade baixa, mono)."))
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        if a?.isDefaultInput == true {
                            Button(L("Usar o microfone do Mac")) { store.releaseMicrophone() }
                                .buttonStyle(.glass)
                        }
                    }
                }
            }
            if link == nil {
                Text(L("Bitrate, codec e jitter vêm do diagnóstico do bluetoothd e aparecem enquanto há áudio tocando."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func formatText(_ a: AudioRouteInfo?) -> String {
        guard let a, let bits = a.bitDepth, bits > 0 else { return "—" }
        let ch = a.channels.map { $0 == 1 ? L("mono") : $0 == 2 ? L("estéreo") : "\($0) ch" } ?? ""
        return "\(bits)-bit\(a.isFloat ? " float" : "") \(ch)"
    }
}

// MARK: - Fones com fio

struct WiredAudioCard: View {
    let device: HeadphoneDevice

    var body: some View {
        GlassCard(title: L("Áudio"), symbol: "waveform", tint: .pink) {
            let a = device.audio
            StatTile(label: L("Conexão"), value: device.connection.label, emphasis: true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    StatTile(label: L("Amostragem"), value: Fmt.kHz(a?.sampleRate), unit: "kHz")
                    StatTile(label: L("Formato"), value: Self.formatText(a))
                }
                GridRow {
                    StatTile(label: L("Latência de saída"), value: Fmt.ms(a?.latencyMs), unit: "ms", extra: Fmt.latencyWithEQ(a))
                    StatTile(label: L("Microfone"), value: a?.inputID != nil ? L("Sim") : L("Não"))
                }
                if a?.inputID != nil {
                    GridRow {
                        StatTile(label: L("Amostragem do microfone"), value: Fmt.kHz(a?.inputSampleRate), unit: "kHz")
                        StatTile(label: L("Microfone em uso"), value: a?.micInUse == true ? L("Sim") : L("Não"))
                    }
                }
            }
            Label(a?.isPlaying == true ? L("Tocando agora") : L("Sem áudio tocando no momento"),
                  systemImage: a?.isPlaying == true ? "play.circle.fill" : "pause.circle")
                .font(.callout)
                .foregroundStyle(a?.isPlaying == true ? .green : .secondary)
        }
    }

    static func formatText(_ a: AudioRouteInfo?) -> String {
        guard let a, let bits = a.bitDepth, bits > 0 else { return "—" }
        let ch = a.channels.map { $0 == 1 ? L("mono") : $0 == 2 ? L("estéreo") : "\($0) ch" } ?? ""
        return "\(bits)-bit\(a.isFloat ? " float" : "") \(ch)"
    }
}

struct WiredDetailsCard: View {
    let device: HeadphoneDevice

    var body: some View {
        GlassCard(title: L("Informações técnicas"), symbol: "info.circle", tint: .secondary) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                InfoRow(label: L("Nome"), value: device.name)
                InfoRow(label: L("Fabricante"), value: device.manufacturer)
                InfoRow(label: L("Tipo"), value: device.kind.label)
                InfoRow(label: L("Conexão"), value: device.connection.label)
                InfoRow(label: L("Saída de áudio do Mac"), value: device.audio?.isDefaultOutput == true ? L("Sim") : L("Não"))
            }
            Text(device.connection == .jack
                 ? L("Fones no P2 não mandam dados ao Mac: o macOS só sabe que há algo na saída de fone. Bateria, codec e sinal são coisas do Bluetooth.")
                 : L("Fones USB aparecem para o macOS como uma placa de som. Bateria, codec e sinal são coisas do Bluetooth."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Conexão

struct ConnectionCard: View {
    let device: HeadphoneDevice

    var body: some View {
        GlassCard(title: L("Conexão"), symbol: "antenna.radiowaves.left.and.right", tint: .blue) {
            HStack(alignment: .center) {
                StatTile(label: L("Sinal (RSSI)"), value: device.rssi.map(String.init) ?? "—", unit: "dBm", emphasis: true)
                VStack(alignment: .trailing, spacing: 6) {
                    SignalBars(rssi: device.rssi)
                    Text(SignalBars.label(device.rssi)).font(.caption).foregroundStyle(.secondary)
                }
            }
            let l = device.link
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    StatTile(label: L("Relação sinal/ruído"), value: l?.snr.map(String.init) ?? "—", unit: "dB")
                    StatTile(label: L("Piso de ruído"), value: l?.noiseFloor.map(String.init) ?? "—", unit: "dBm")
                }
                GridRow {
                    StatTile(label: L("Retransmissões"), value: l?.retransmissionPercent.map(String.init) ?? "—", unit: "%")
                    StatTile(label: L("Banda"), value: bandText(l?.band))
                }
            }
            Divider().opacity(0.4)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                if let t = device.linkType { InfoRow(label: L("Link"), value: t) }
                if let e = device.encryption { InfoRow(label: L("Criptografia"), value: e) }
                InfoRow(label: L("Energia"), value: powerText)
                if let h = device.connectionHandle, h != 0 { InfoRow(label: "Handle HCI", value: String(format: "0x%04X", h)) }
            }
        }
    }

    private var powerText: String? {
        guard let raw = device.powerMode else { return nil }
        let mode = L(raw)
        if let i = device.sniffIntervalMs { return "\(mode) · \(Fmt.ms(i)) ms" }
        return mode
    }

    private func bandText(_ band: String?) -> String {
        guard let band else { return "—" }
        return band == "ISM2.4" ? L("2,4 GHz") : band
    }
}

// MARK: - Controles

struct ControlsCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        GlassCard(title: L("Volume e saída"), symbol: "speaker.wave.3.fill", tint: .orange) {
            if let audio = device.audio, audio.outputID != nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("Volume")).font(.callout.weight(.medium))
                        Spacer()
                        Text("\(Int(((audio.volume ?? 0) * 100).rounded()))%")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    HStack(spacing: 10) {
                        Button { store.toggleMute(for: device.id) } label: {
                            Image(systemName: audio.muted == true ? "speaker.slash.fill" : "speaker.fill")
                                .frame(width: 18)
                        }
                        .buttonStyle(.glass)
                        .help(audio.muted == true ? L("Reativar som") : L("Silenciar"))
                        Slider(value: Binding(get: { Double(audio.volume ?? 0) },
                                              set: { store.setVolume(Float($0), for: device.id) }),
                               in: 0...1)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
                if audio.balance != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("Balanço")).font(.callout.weight(.medium))
                            Spacer()
                            Text(balanceText(audio.balance ?? 0.5))
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Text("E").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            Slider(value: Binding(get: { Double(audio.balance ?? 0.5) },
                                                  set: { v in
                                                      let snapped = abs(v - 0.5) < 0.03 ? 0.5 : v
                                                      store.setBalance(Float(snapped), for: device.id)
                                                  }),
                                   in: 0...1)
                            Text("D").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider().opacity(0.4)
                OutputFormatControls(device: device, audio: audio)
                Divider().opacity(0.4)
                HStack {
                    Label(audio.isDefaultOutput ? L("Saída de áudio do Mac") : L("Não é a saída atual"),
                          systemImage: audio.isDefaultOutput ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(audio.isDefaultOutput ? .green : .secondary)
                        .font(.callout)
                    Spacer()
                    if !audio.isDefaultOutput {
                        Button(L("Usar agora")) { store.makeDefaultOutput(device.id) }
                            .buttonStyle(.glass)
                    }
                }
            } else {
                Text(L("O macOS ainda não criou uma saída de áudio para este fone."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func balanceText(_ b: Float) -> String {
        let offset = Int(((b - 0.5) * 200).rounded())
        if offset == 0 { return L("Centro") }
        return offset < 0 ? L("E %@%%", "\(-offset)") : L("D %@%%", "\(offset)")
    }
}

/// Taxa de amostragem e formato da saída, como na Configuração de Áudio e MIDI.
struct OutputFormatControls: View {
    let device: HeadphoneDevice
    let audio: AudioRouteInfo
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        let rates = audio.availableRates
        let formats = audio.availableFormats
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Taxa de amostragem")).font(.callout.weight(.medium))
                Spacer()
                Picker(L("Taxa de amostragem"), selection: Binding(
                    get: { audio.sampleRate ?? 0 },
                    set: { store.setSampleRate($0, for: device.id) })) {
                    if let current = audio.sampleRate, !rates.contains(current) {
                        Text("\(Fmt.kHz(current)) kHz").tag(current)
                    }
                    ForEach(rates, id: \.self) { rate in
                        Text("\(Fmt.kHz(rate)) kHz").tag(rate)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(rates.count < 2)
            }
            HStack {
                Text(L("Formato")).font(.callout.weight(.medium))
                Spacer()
                Picker(L("Formato"), selection: Binding(
                    get: { audio.currentFormat ?? formats.first ?? StreamFormat(bits: 0, channels: 0, isFloat: false) },
                    set: { store.setFormat($0, for: device.id) })) {
                    if let current = audio.currentFormat, !formats.contains(current) {
                        Text(current.label).tag(current)
                    }
                    ForEach(formats, id: \.self) { format in
                        Text(format.label).tag(format)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(formats.count < 2)
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var note: String? {
        let fixedRate = audio.availableRates.count < 2
        let fixedFormat = audio.availableFormats.count < 2
        if device.isWired {
            if fixedRate && fixedFormat { return L("Este dispositivo só trabalha nesta taxa e neste formato.") }
            if fixedFormat { return L("Nesta taxa, o dispositivo só oferece este formato.") }
            return nil
        }
        if fixedRate && fixedFormat {
            return L("No Bluetooth, a taxa e o formato vêm do codec que o fone negocia; o macOS não deixa escolher.")
        }
        return L("No Bluetooth, taxas de 32 kHz ou menos são do modo de chamada e não aparecem aqui.")
    }
}

// MARK: - Sinal ao vivo

struct LiveSignalCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        let samples = store.history[device.id] ?? []
        let rssiPoints = samples.compactMap { s in s.rssi.map { (s.date, $0) } }
        let bitratePoints = samples.compactMap { s in s.bitrate.map { (s.date, $0) } }

        GlassCard(title: L("Sinal ao vivo"), symbol: "chart.xyaxis.line", tint: .green) {
            if rssiPoints.count < 2 {
                Text(L("Coletando amostras…")).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Text("RSSI (dBm)").font(.caption).foregroundStyle(.secondary)
                Chart {
                    ForEach(rssiPoints, id: \.0) { point in
                        AreaMark(x: .value("Hora", point.0), yStart: .value("Base", -100), yEnd: .value("RSSI", point.1))
                            .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Hora", point.0), y: .value("RSSI", point.1))
                            .foregroundStyle(.green)
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: -100 ... -20)
                .chartXAxis(.hidden)
                .frame(height: 110)

                if bitratePoints.count >= 2 {
                    Text("Bitrate (kbps)").font(.caption).foregroundStyle(.secondary)
                    Chart {
                        ForEach(bitratePoints, id: \.0) { point in
                            LineMark(x: .value("Hora", point.0), y: .value("kbps", point.1))
                                .foregroundStyle(.pink)
                                .interpolationMethod(.stepEnd)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: true))
                    .chartXAxis(.hidden)
                    .frame(height: 70)
                }
            }
        }
    }
}

// MARK: - Detalhes técnicos

struct DetailsCard: View {
    let device: HeadphoneDevice
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        GlassCard(title: L("Informações técnicas"), symbol: "info.circle", tint: .secondary) {
            let p = device.profiler
            HStack(alignment: .top, spacing: 32) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    InfoRow(label: L("Endereço"), value: device.address)
                    InfoRow(label: L("Fabricante"), value: device.vendorName)
                    InfoRow(label: L("ID do produto"), value: p?.productID)
                    InfoRow(label: "Firmware", value: p?.firmware)
                    if let cv = p?.caseVersion { InfoRow(label: L("Firmware do estojo"), value: cv) }
                    InfoRow(label: L("Tipo"), value: p?.minorType ?? device.kind.label)
                    InfoRow(label: L("Classe (CoD)"), value: String(format: "0x%06X", device.classOfDevice))
                    InfoRow(label: L("Perfis"), value: p?.services)
                    if let s = p?.serial { InfoRow(label: L("Nº de série"), value: s) }
                    if let s = p?.serialLeft { InfoRow(label: L("Série esquerdo"), value: s) }
                    if let s = p?.serialRight { InfoRow(label: L("Série direito"), value: s) }
                    InfoRow(label: L("Último acesso"), value: device.lastAccess?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localizer.current.locale)))
                }
                if let c = store.controller {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                        GridRow {
                            Text(L("Bluetooth do Mac")).font(.callout.weight(.semibold)).gridCellColumns(2)
                        }
                        InfoRow(label: "Chip", value: c.chipset)
                        InfoRow(label: L("Versão"), value: c.bluetoothVersion)
                        InfoRow(label: "Firmware", value: c.firmware)
                        InfoRow(label: L("Barramento"), value: c.transport)
                        InfoRow(label: L("Endereço"), value: c.address)
                        InfoRow(label: L("Perfis"), value: c.services)
                    }
                }
            }
            if let date = store.lastProbe {
                Text(L("Diagnóstico atualizado %@", date.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(Localizer.current.locale))))
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Explica e pede a permissão de Acessibilidade usada para trocar o modo de ruído.
struct AccessibilityNotice: View {
    @Environment(BluetoothStore.self) private var store
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("Permissão necessária"), systemImage: "hand.raised.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            if !compact {
                Text(L("A troca de modo é feita pelo menu de Som da Central de Controle. Permita o BTPhone Info em Ajustes › Privacidade e Segurança › Acessibilidade."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(L("Permitir controle")) { store.requestAccessibility() }
                .buttonStyle(.glass)
        }
    }
}
