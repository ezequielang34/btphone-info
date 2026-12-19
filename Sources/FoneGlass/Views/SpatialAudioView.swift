import SwiftUI
import AppKit

/// Aba Áudio Espacial: liga o efeito, escolhe os apps e mostra o rastreamento de cabeça.
struct SpatialAudioView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                SpatialStatusCard()
                HeadTrackingCard()
                SpatialAppsCard()
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .onAppear {
            SpatialAudio.shared.setListVisible(true)
            HeadMotion.shared.start()
        }
        .onDisappear {
            SpatialAudio.shared.setListVisible(false)
            HeadMotion.shared.stop()
        }
    }
}

// MARK: - Ligar e estado

private struct SpatialStatusCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var spatial = SpatialAudio.shared
        GlassCard(title: L("Áudio espacial"), symbol: "rotate.3d", tint: .cyan) {
            SpatialDevicePicker()
            Divider()
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Som em volta de você, em qualquer app"))
                        .font(.headline)
                    Text(L("O som dos apps escolhidos abaixo passa pelo áudio espacial da Apple, como no Apple Music, e volta para o seu fone. Funciona melhor com AirPods e outros fones."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle(L("Áudio espacial"), isOn: $spatial.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.large)
            }
            Divider()
            HStack(spacing: 8) {
                if spatial.isEditingOutput {
                    Image(systemName: statusSymbol).foregroundStyle(statusColor)
                    Text(statusText).font(.callout)
                } else {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text(L("Estes ajustes valem quando %@ for a saída de som do Mac.", spatial.editingName)).font(.callout)
                }
                Spacer()
                if spatial.status == .denied {
                    Button(L("Abrir Ajustes do Sistema")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { openURL(url) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
    }

    private var statusText: String {
        switch SpatialAudio.shared.status {
        case .off: L("Desligado.")
        case .requestingPermission: L("Esperando a permissão de Gravação de Áudio do Sistema…")
        case .denied: L("Sem permissão para capturar o som dos apps. Permita o BTPhone Info em Privacidade e Segurança › Gravação de Áudio do Sistema.")
        case .waiting:
            SpatialAudio.shared.chosenApps.isEmpty
                ? L("Ligado. Escolha abaixo os apps que devem ter áudio espacial.")
                : L("Ligado. Esperando um dos apps escolhidos tocar algum som.")
        case .running(let output, let apps):
            apps == 1 ? L("Espacializando 1 app em %@.", output) : L("Espacializando %@ apps em %@.", String(apps), output)
        case .failed(let message): message
        }
    }

    private var statusSymbol: String {
        switch SpatialAudio.shared.status {
        case .running: "checkmark.circle.fill"
        case .failed, .denied: "exclamationmark.triangle.fill"
        case .off: "circle"
        default: "hourglass"
        }
    }

    private var statusColor: Color {
        switch SpatialAudio.shared.status {
        case .running: .green
        case .failed, .denied: .orange
        default: .secondary
        }
    }
}

/// Escolhe de qual dispositivo são os ajustes na tela. Acompanha a saída do Mac sozinho.
private struct SpatialDevicePicker: View {
    var body: some View {
        let spatial = SpatialAudio.shared
        HStack(spacing: 10) {
            Text(L("Dispositivo")).font(.callout.weight(.medium))
            Menu {
                Section(L("Conectados")) {
                    ForEach(spatial.outputs) { output in
                        Button {
                            spatial.edit(output.key)
                        } label: {
                            Label(output.key == spatial.outputKey ? L("%@ (saída atual)", output.name) : output.name,
                                  systemImage: output.symbol)
                        }
                    }
                }
                if !spatial.savedDisconnected.isEmpty {
                    Section(L("Desconectados")) {
                        ForEach(spatial.savedDisconnected, id: \.key) { item in
                            Button {
                                spatial.edit(item.key)
                            } label: {
                                Label(item.device.name, systemImage: item.device.symbol)
                            }
                        }
                    }
                }
            } label: {
                Label(spatial.editingName, systemImage: spatial.editingSymbol)
                    .frame(minWidth: 180, alignment: .leading)
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .fixedSize()
            .help(L("Cada dispositivo tem o seu áudio espacial, com os seus apps. Escolha qual ajustar."))
            if spatial.isEditingOutput {
                Label(L("Saída atual"), systemImage: "speaker.wave.2.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                if spatial.outputKey != nil {
                    Button(L("Voltar à saída atual")) { spatial.editOutput() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                if !spatial.outputs.contains(where: { $0.key == spatial.editingKey }) {
                    Button(L("Esquecer")) { spatial.forget(spatial.editingKey) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help(L("Apaga os ajustes guardados deste dispositivo"))
                }
            }
            Spacer()
        }
    }
}

// MARK: - Rastreamento de cabeça

private struct HeadTrackingCard: View {
    var body: some View {
        @Bindable var spatial = SpatialAudio.shared
        let motion = HeadMotion.shared
        GlassCard(title: L("Rastreamento de cabeça"), symbol: "person.crop.circle.badge.checkmark", tint: .purple) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L("Rastrear a cabeça"), isOn: $spatial.headTracking)
                        .toggleStyle(.switch)
                        .font(.headline)
                    Text(spatial.headTracking
                         ? L("O som fica preso à frente do Mac: ao virar a cabeça, ele continua no mesmo lugar.")
                         : L("Fixo: o som acompanha a cabeça, sempre à sua frente."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(L("Centralizar")) { motion.recenter() }
                    .buttonStyle(.glass)
                    .disabled(motion.state != .tracking)
                    .help(L("A posição atual da cabeça passa a ser a de frente."))
            }

            HStack(spacing: 18) {
                HeadGauge(view: .top, angle: motion.yaw, label: L("Virar"), tracking: spatial.headTracking)
                HeadGauge(view: .side, angle: motion.pitch, label: L("Inclinar"), tracking: spatial.headTracking)
                HeadGauge(view: .front, angle: motion.roll, label: L("Tombar"), tracking: spatial.headTracking)
            }
            .frame(maxWidth: .infinity)
            .opacity(motion.state == .tracking ? 1 : 0.35)

            Label(L("Centraliza sozinho quando a cabeça fica parada por 5 segundos fora do centro."), systemImage: "scope")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note = note(motion.state) {
                Label(note, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func note(_ state: HeadMotion.State) -> String? {
        switch state {
        case .tracking, .idle: nil
        case .denied: L("O macOS não deixou ler o movimento da cabeça. Permita o BTPhone Info em Ajustes do Sistema › Privacidade e Segurança › Movimento e Condicionamento.")
        case .noHeadphones: L("Coloque nos ouvidos AirPods com sensor de movimento (AirPods Pro, AirPods 3ª geração ou mais novos, AirPods Max) para ver a cabeça se mexer aqui.")
        }
    }
}

/// Uma cabeça desenhada de cima, de lado ou de frente, girando com o ângulo medido.
/// Na vista de cima, as duas caixas de som mostram onde o som está: paradas quando o
/// rastreamento está ligado, girando junto com a cabeça quando está desligado.
private struct HeadGauge: View {
    enum Kind { case top, side, front }
    let view: Kind
    let angle: Double
    let label: String
    let tracking: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .strokeBorder(.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                if view == .top {
                    speakers.rotationEffect(.degrees(tracking ? 0 : drawn))
                }
                head.rotationEffect(.degrees(drawn))
            }
            .frame(width: 130, height: 130)
            .animation(.linear(duration: 0.08), value: angle)
            Text(label).font(.caption.weight(.semibold))
            Text(valueText)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
    }

    /// Ângulo do desenho (graus, horário positivo). O CoreMotion conta virar para a
    /// esquerda e inclinar para cima como positivos.
    private var drawn: Double {
        switch view {
        case .top, .side: -angle
        case .front: angle
        }
    }

    private var valueText: String {
        guard view == .top else { return String(format: "%+.0f°", angle) }
        let deg = Int(abs(angle).rounded())
        if deg == 0 { return "0°" }
        return angle > 0 ? L("%@° à esquerda", String(deg)) : L("%@° à direita", String(deg))
    }

    private var speakers: some View {
        ZStack {
            ForEach([-30.0, 30.0], id: \.self) { a in
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.cyan)
                    .offset(y: -56)
                    .rotationEffect(.degrees(a))
            }
        }
    }

    @ViewBuilder private var head: some View {
        let skin = Color.primary.opacity(0.12)
        let line = Color.primary.opacity(0.7)
        switch view {
        case .top:
            // De cima: cabeça redonda, nariz para a frente (para cima), orelhas dos lados.
            ZStack {
                Capsule().fill(line).frame(width: 7, height: 16).offset(x: -31)
                Capsule().fill(line).frame(width: 7, height: 16).offset(x: 31)
                Circle().fill(skin).overlay(Circle().stroke(line, lineWidth: 2)).frame(width: 60, height: 60)
                Triangle().fill(line).frame(width: 14, height: 11).offset(y: -35)
            }
        case .side:
            // De lado: olhando para a direita; inclinar para cima gira para trás.
            ZStack {
                Circle().fill(skin).overlay(Circle().stroke(line, lineWidth: 2)).frame(width: 60, height: 60)
                Triangle().fill(line).frame(width: 14, height: 11).rotationEffect(.degrees(90)).offset(x: 35)
                Circle().fill(line).frame(width: 6, height: 6).offset(x: 15, y: -8)
                Capsule().fill(line).frame(width: 8, height: 15).offset(x: -4)
            }
        case .front:
            // De frente: olhos e orelhas; tombar inclina para os ombros.
            ZStack {
                Capsule().fill(line).frame(width: 7, height: 16).offset(x: -31)
                Capsule().fill(line).frame(width: 7, height: 16).offset(x: 31)
                Circle().fill(skin).overlay(Circle().stroke(line, lineWidth: 2)).frame(width: 60, height: 60)
                Circle().fill(line).frame(width: 6, height: 6).offset(x: -11, y: -6)
                Circle().fill(line).frame(width: 6, height: 6).offset(x: 11, y: -6)
                Capsule().fill(line).frame(width: 16, height: 3).offset(y: 13)
            }
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

// MARK: - Apps

private struct SpatialAppsCard: View {
    var body: some View {
        let spatial = SpatialAudio.shared
        GlassCard(title: L("Apps com áudio espacial"), symbol: "square.stack.3d.up", tint: .blue) {
            Text(L("Marque os apps que devem ter áudio espacial. A lista mostra os apps que estão tocando som ou tocaram há pouco; os que você marcou ficam guardados."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if spatial.apps.isEmpty {
                Label(L("Nenhum app tocando som agora. Dê play em algo e ele aparece aqui."), systemImage: "speaker.slash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 2) {
                    ForEach(spatial.apps) { app in
                        AudioAppRow(app: app, chosen: spatial.chosenApps.contains(app.id)) {
                            spatial.toggle(app.id)
                        }
                    }
                }
            }
            Label(L("O Apple Music e outros apps compatíveis já têm o próprio áudio espacial (na Central de Controle). Marcar um deles aqui usa o deste app no lugar."),
                  systemImage: "lightbulb")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Um app na lista de escolha (áudio espacial e equalizador).
struct AudioAppRow: View {
    let app: SpatialAudio.AudioApp
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon = SpatialAudio.appIcon(app.id) {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                } else {
                    Image(systemName: "app.dashed").font(.title2).frame(width: 28, height: 28)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(.body.weight(.medium))
                    Text(app.playing ? L("Tocando som") : L("Sem som agora"))
                        .font(.caption)
                        .foregroundStyle(app.playing ? .green : .secondary)
                }
                Spacer()
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(chosen ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(chosen ? Color.accentColor.opacity(0.1) : .clear, in: .rect(cornerRadius: 12))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
