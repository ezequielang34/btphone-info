import SwiftUI

/// Aba Equalizador: equalizador paramétrico de 30 bandas aplicado ao som do Mac.
struct EqualizerView: View {
    var body: some View {
        @Bindable var eq = EqualizerStore.shared
        ScrollView {
            VStack(spacing: 18) {
                EQStatusCard()
                EQScopeCard()
                EQProfileCard()
                EQCurveCard()
                EQBandsCard()
                EQBandEditorCard()
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .onAppear { eq.setListVisible(true) }
        .onDisappear { eq.setListVisible(false) }
        .alert(L("Salvar perfil"), isPresented: $eq.namingProfile) {
            TextField(L("Nome do perfil"), text: $eq.profileName)
            Button(L("Salvar")) { eq.saveAs() }
            Button(L("Cancelar"), role: .cancel) {}
        } message: {
            Text(L("Se já existir um perfil com esse nome, ele será substituído."))
        }
        .confirmationDialog(L("Excluir o perfil “%@”?", eq.currentProfile?.displayName ?? ""),
                            isPresented: $eq.confirmingDelete) {
            Button(L("Excluir"), role: .destructive) { eq.deleteCurrent() }
        }
        .alert(eq.importTitle, isPresented: $eq.showingImportResult) {
            Button("OK") {}
        } message: {
            Text(eq.importMessage)
        }
        // Arrastar arquivos ParametricEQ.txt para a aba também importa.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL }
            guard !files.isEmpty else { return false }
            eq.importFiles(files)
            return true
        }
    }
}

// MARK: - Ligar e estado

private struct EQStatusCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var eq = EqualizerStore.shared
        GlassCard(title: L("Equalizador"), symbol: "slider.vertical.3", tint: .mint) {
            HStack(spacing: 10) {
                Text(L("Dispositivo")).font(.callout.weight(.medium))
                Menu {
                    Section(L("Conectados")) {
                        ForEach(eq.outputs) { output in
                            Button {
                                eq.edit(output.key)
                            } label: {
                                Label(output.key == eq.outputKey ? L("%@ (saída atual)", output.name) : output.name,
                                      systemImage: output.symbol)
                            }
                        }
                    }
                    if !eq.savedDisconnected.isEmpty {
                        Section(L("Desconectados")) {
                            ForEach(eq.savedDisconnected, id: \.key) { item in
                                Button {
                                    eq.edit(item.key)
                                } label: {
                                    Label(item.device.name, systemImage: item.device.symbol)
                                }
                            }
                        }
                    }
                } label: {
                    Label(eq.editingName, systemImage: eq.editingSymbol)
                        .frame(minWidth: 180, alignment: .leading)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()
                .help(L("Cada dispositivo tem o seu equalizador. Escolha qual ajustar."))
                if eq.isEditingOutput {
                    Label(L("Saída atual"), systemImage: "speaker.wave.2.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    if eq.outputKey != nil {
                        Button(L("Voltar à saída atual")) { eq.editOutput() }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                    if !eq.outputs.contains(where: { $0.key == eq.editingKey }) {
                        Button(L("Esquecer")) { eq.forget(eq.editingKey) }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .help(L("Apaga os ajustes guardados deste dispositivo"))
                    }
                }
                Spacer()
            }
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Equalizador paramétrico de 30 bandas"))
                        .font(.title3.weight(.semibold))
                    statusLine
                }
                Spacer()
                Toggle(L("Ligado"), isOn: $eq.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.large)
            }
            if eq.engine.status == .denied {
                Button(L("Abrir Ajustes de Privacidade")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                        openURL(url)
                    }
                }
                .buttonStyle(.glass)
            }
            Text(L("Cada dispositivo tem o seu equalizador (ligado ou não, perfil e ajustes). Ao trocar a saída do Mac, o app aplica os ajustes do novo dispositivo. Na primeira vez, o macOS pede a permissão de Gravação de Áudio do Sistema: o som só passa pelos filtros e volta para o fone, nada é gravado."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var statusLine: some View {
        let eq = EqualizerStore.shared
        if !eq.isEditingOutput {
            Label(eq.enabled ? L("Ligado para %@: vale quando ele for a saída do Mac.", eq.editingName)
                             : L("Desligado para %@.", eq.editingName),
                  systemImage: eq.enabled ? "clock" : "power")
                .foregroundStyle(.secondary)
        } else {
            engineStatus
        }
    }

    @ViewBuilder private var engineStatus: some View {
        switch EqualizerStore.shared.engine.status {
        case .off:
            Label(L("Desligado: o som sai sem alteração."), systemImage: "power")
                .foregroundStyle(.secondary)
        case .requestingPermission:
            Label(L("Aguardando a permissão de Gravação de Áudio do Sistema…"), systemImage: "hourglass")
                .foregroundStyle(.orange)
        case .denied:
            Label(L("Sem permissão. Ative o BTPhone Info em Privacidade e Segurança › Gravação de Tela e Áudio do Sistema."), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .waiting:
            Label(EqualizerStore.shared.chosenApps.isEmpty
                  ? L("Ligado. Escolha abaixo os apps que devem passar pelo equalizador.")
                  : L("Ligado. Esperando um dos apps escolhidos tocar algum som."), systemImage: "hourglass")
                .foregroundStyle(.secondary)
        case .running(let output, let apps):
            Label(apps == nil ? L("Aplicando em: %@", output)
                  : apps == 1 ? L("Equalizando 1 app em %@.", output)
                  : L("Equalizando %@ apps em %@.", String(apps ?? 0), output), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }
}

// MARK: - Sistema todo ou apps escolhidos

private struct EQScopeCard: View {
    var body: some View {
        @Bindable var eq = EqualizerStore.shared
        GlassCard(title: L("Onde aplicar"), symbol: "square.stack.3d.up", tint: .blue) {
            Picker(L("Onde aplicar"), selection: $eq.onlyApps) {
                Text(L("Sistema todo")).tag(false)
                Text(L("Só nos apps escolhidos")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text(eq.onlyApps
                 ? L("Marque os apps que devem passar pelo equalizador; os outros tocam sem alteração. A lista mostra os apps que estão tocando som ou tocaram há pouco; os que você marcou ficam guardados.")
                 : L("O equalizador vale para todo o som do Mac."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if eq.onlyApps {
                if eq.apps.isEmpty {
                    Label(L("Nenhum app tocando som agora. Dê play em algo e ele aparece aqui."), systemImage: "speaker.slash")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 2) {
                        ForEach(eq.apps) { app in
                            AudioAppRow(app: app, chosen: eq.chosenApps.contains(app.id)) { eq.toggleApp(app.id) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Perfis e pré-amplificação

private struct EQProfileCard: View {
    var body: some View {
        @Bindable var eq = EqualizerStore.shared
        GlassCard(title: L("Perfil"), symbol: "list.bullet.rectangle", tint: .indigo) {
            HStack(spacing: 10) {
                Menu {
                    Section(L("Pré-definições")) {
                        ForEach(EQ.presets) { item(for: $0) }
                    }
                    if !eq.customProfiles.isEmpty {
                        Section(L("Meus perfis")) {
                            ForEach(eq.customProfiles) { item(for: $0) }
                        }
                    }
                } label: {
                    Label((eq.currentProfile?.displayName ?? L("Personalizado")) + (eq.isModified ? " · " + L("editado") : ""),
                          systemImage: "slider.horizontal.3")
                        .frame(minWidth: 200, alignment: .leading)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()

                Spacer(minLength: 8)

                Button(L("Desfazer")) { eq.revert() }
                    .disabled(!eq.isModified)
                Button(L("Salvar")) { eq.saveCurrent() }
                    .disabled(!(eq.canOverwrite && eq.isModified))
                    .help(L("Salva as alterações neste perfil"))
                Button(L("Salvar como…")) { eq.beginSaveAs() }
                    .buttonStyle(.glassProminent)
                Button(role: .destructive) { eq.confirmingDelete = true } label: {
                    Image(systemName: "trash")
                }
                .disabled(!eq.canOverwrite)
                .help(L("Excluir este perfil"))
            }
            .buttonStyle(.glass)

            HStack(spacing: 10) {
                Button {
                    eq.chooseFileToImport()
                } label: {
                    Label(L("Importar do AutoEq…"), systemImage: "square.and.arrow.down")
                }
                .help(L("Importa um arquivo ParametricEQ.txt do autoeq.app. Também dá para arrastar o arquivo para esta aba."))
                Link(destination: URL(string: "https://autoeq.app")!) {
                    Label(L("Abrir autoeq.app"), systemImage: "safari")
                }
                .help(L("Procure o seu fone, escolha “EqualizerAPO ParametricEq” e baixe o arquivo."))
                Spacer()
            }
            .buttonStyle(.glass)

            // Opção do site em inglês, como aparece lá.
            Label {
                let note = L("No autoeq.app, procure o seu fone e, em “Select equalizer app”, escolha **EqualizerAPO ParametricEq**. Depois baixe o arquivo e importe aqui.")
                Text((try? AttributedString(markdown: note)) ?? AttributedString(note))
            } icon: {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Text(L("Pré-amplificação"))
                    .font(.callout)
                Slider(value: $eq.preamp, in: EQ.preampRange, step: 0.5)
                Text("\(EQFormat.gain(eq.preamp)) dB")
                    .font(.callout.monospacedDigit())
                    .frame(width: 64, alignment: .trailing)
                Button(L("Automático")) { eq.autoPreamp() }
                    .buttonStyle(.glass)
                    .help(L("Abaixa o volume na medida do maior reforço, para não distorcer"))
            }

            EQLatencyRow(engine: eq.engine)
        }
    }

    @ViewBuilder private func item(for profile: EQProfile) -> some View {
        let eq = EqualizerStore.shared
        Button {
            eq.select(profile)
        } label: {
            if profile.id == eq.currentProfileID {
                Label(profile.displayName, systemImage: "checkmark")
            } else {
                Text(profile.displayName)
            }
        }
    }
}

// MARK: - Curva de resposta

private struct EQCurveCard: View {
    var body: some View {
        GlassCard(title: L("Curva"), symbol: "point.topleft.down.to.point.bottomright.curvepath", tint: .mint) {
            EQCurveView()
                .frame(height: 230)
            Text(L("Arraste um ponto para mudar a frequência e o ganho da banda. Dois cliques num ponto ou numa barra restauram a banda."))
                .font(.caption)
                .foregroundStyle(.secondary)
            if EqualizerStore.shared.parametric {
                Label(L("Perfil importado: os filtros se somam, como no arquivo original, então a curva pode não passar pelos pontos. A linha tracejada é só a banda selecionada."), systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct EQCurveView: View {
    private let dbRange = 15.0

    var body: some View {
        let eq = EqualizerStore.shared
        // A mesma conta que vai para os filtros, na taxa da saída: a curva é o som.
        let rate = eq.engine.currentSampleRate
        let curve = EQResponse.curve(bands: EQ.effective(eq.bands, parametric: eq.parametric, sampleRate: rate), preamp: 0, sampleRate: rate)
        // Num perfil importado os filtros se somam: mostra também o da banda selecionada.
        let own = eq.parametric ? EQResponse.curve(bands: eq.bands.filter { $0.id == eq.selectedBand && $0.gain != 0 }, preamp: 0, sampleRate: rate) : []
        GeometryReader { geo in
            let size = geo.size
            Canvas { ctx, size in
                drawGrid(ctx, size)
                // Área e linha da resposta
                var line = Path()
                for (i, p) in curve.enumerated() {
                    let pt = CGPoint(x: x(p.0, size), y: y(p.1, size))
                    i == 0 ? line.move(to: pt) : line.addLine(to: pt)
                }
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: y(0, size)))
                area.addLine(to: CGPoint(x: 0, y: y(0, size)))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [.mint.opacity(0.35), .mint.opacity(0.05)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(.mint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if !own.isEmpty {
                    var one = Path()
                    for (i, p) in own.enumerated() {
                        let pt = CGPoint(x: x(p.0, size), y: y(p.1, size))
                        i == 0 ? one.move(to: pt) : one.addLine(to: pt)
                    }
                    ctx.stroke(one, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
                // Pontos das bandas
                for band in eq.bands {
                    let pt = CGPoint(x: x(band.frequency, size), y: y(band.gain, size))
                    let selected = band.id == eq.selectedBand
                    let r: CGFloat = selected ? 7 : 4
                    let dot = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
                    ctx.fill(dot, with: .color(selected ? .white : .mint))
                    if selected { ctx.stroke(dot, with: .color(.mint), lineWidth: 3) }
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let eq = EqualizerStore.shared
                    if eq.draggingBand == nil {
                        // Pega o ponto mais perto do clique.
                        let nearest = eq.bands.min { a, b in
                            hypot(x(a.frequency, size) - value.startLocation.x, y(a.gain, size) - value.startLocation.y) <
                            hypot(x(b.frequency, size) - value.startLocation.x, y(b.gain, size) - value.startLocation.y)
                        }
                        eq.draggingBand = nearest?.id
                        eq.selectedBand = nearest?.id ?? eq.selectedBand
                    }
                    guard let i = eq.draggingBand, eq.bands.indices.contains(i) else { return }
                    let f = frequency(atX: value.location.x, size)
                    let g = ((dbRange - value.location.y / size.height * dbRange * 2) * 2).rounded() / 2
                    eq.bands[i].frequency = min(max(f, EQ.frequencyRange.lowerBound), EQ.frequencyRange.upperBound).rounded()
                    eq.bands[i].gain = min(max(g, EQ.gainRange.lowerBound), EQ.gainRange.upperBound)
                }
                .onEnded { _ in EqualizerStore.shared.draggingBand = nil })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                // Duplo clique num ponto da curva restaura aquela banda.
                let eq = EqualizerStore.shared
                guard let nearest = eq.bands.min(by: { a, b in
                    hypot(x(a.frequency, size) - tap.location.x, y(a.gain, size) - tap.location.y) <
                    hypot(x(b.frequency, size) - tap.location.x, y(b.gain, size) - tap.location.y)
                }) else { return }
                eq.selectedBand = nearest.id
                eq.resetBand(nearest.id)
            })
        }
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        let gridColor = Color.secondary.opacity(0.25)
        for db in stride(from: -12.0, through: 12.0, by: 6.0) {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: y(db, size)))
            p.addLine(to: CGPoint(x: size.width, y: y(db, size)))
            ctx.stroke(p, with: .color(db == 0 ? Color.secondary.opacity(0.5) : gridColor), lineWidth: db == 0 ? 1 : 0.5)
            ctx.draw(Text(EQFormat.gain(db)).font(.system(size: 9)).foregroundStyle(.secondary),
                     at: CGPoint(x: 4, y: y(db, size) - 7), anchor: .leading)
        }
        for f in [50.0, 100, 200, 500, 1_000, 2_000, 5_000, 10_000] {
            var p = Path()
            p.move(to: CGPoint(x: x(f, size), y: 0))
            p.addLine(to: CGPoint(x: x(f, size), y: size.height))
            ctx.stroke(p, with: .color(gridColor), lineWidth: 0.5)
            ctx.draw(Text(EQFormat.frequency(f)).font(.system(size: 9)).foregroundStyle(.secondary),
                     at: CGPoint(x: x(f, size) + 3, y: size.height - 6), anchor: .leading)
        }
    }

    private func x(_ f: Double, _ size: CGSize) -> CGFloat {
        let lo = log10(EQ.frequencyRange.lowerBound), hi = log10(EQ.frequencyRange.upperBound)
        return CGFloat((log10(max(f, 1)) - lo) / (hi - lo)) * size.width
    }

    private func y(_ db: Double, _ size: CGSize) -> CGFloat {
        CGFloat((dbRange - min(max(db, -dbRange), dbRange)) / (dbRange * 2)) * size.height
    }

    private func frequency(atX px: CGFloat, _ size: CGSize) -> Double {
        let lo = log10(EQ.frequencyRange.lowerBound), hi = log10(EQ.frequencyRange.upperBound)
        return pow(10, lo + Double(px / max(size.width, 1)) * (hi - lo))
    }
}

// MARK: - 30 bandas

private struct EQBandsCard: View {
    var body: some View {
        let eq = EqualizerStore.shared
        let half = (eq.bands.count + 1) / 2
        GlassCard(title: L("Bandas"), symbol: "slider.vertical.3", tint: .mint) {
            // Duas fileiras de 15: graves e médios em cima, médios e agudos embaixo.
            VStack(spacing: 6) {
                EQBandRow(bands: Array(eq.bands.prefix(half)))
                EQBandRow(bands: Array(eq.bands.dropFirst(half)))
            }
            Text(L("Clique duas vezes num controle para zerar a banda."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct EQBandRow: View {
    let bands: [EQBand]

    var body: some View {
        let eq = EqualizerStore.shared
        HStack(alignment: .top, spacing: 4) {
            ForEach(bands) { band in
                let selected = band.id == eq.selectedBand
                VStack(spacing: 8) {
                    Text(EQFormat.gain(band.gain))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(band.gain == 0 ? .secondary : .primary)
                    VerticalSlider(value: Binding(get: { band.gain },
                                                  set: { v in
                                                      eq.selectedBand = band.id
                                                      if eq.bands.indices.contains(band.id) { eq.bands[band.id].gain = v }
                                                  }),
                                   range: EQ.gainRange, step: 0.5,
                                   onDoubleClick: {
                                       eq.selectedBand = band.id
                                       eq.resetBand(band.id)
                                   })
                        .frame(height: 130)
                    Image(systemName: band.type.symbol)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .opacity(band.type == .peak ? 0 : 1)
                    Text(EQFormat.frequency(band.frequency))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(selected ? .primary : .secondary)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(selected ? Color.mint.opacity(0.15) : .clear, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
                .onTapGesture { eq.selectedBand = band.id }
            }
        }
    }
}

/// Controle deslizante vertical com o preenchimento partindo do zero.
struct VerticalSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 0
    /// Duplo clique: restaura (por padrão, volta o valor a zero).
    var onDoubleClick: (() -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let span = range.upperBound - range.lowerBound
            let pos = { (v: Double) in CGFloat((range.upperBound - v) / span) * h }
            let zeroY = pos(min(max(0, range.lowerBound), range.upperBound))
            let valueY = pos(value)
            ZStack(alignment: .top) {
                Capsule().fill(Color.secondary.opacity(0.22)).frame(width: 5)
                Capsule().fill(Color.mint)
                    .frame(width: 5, height: abs(valueY - zeroY))
                    .offset(y: min(valueY, zeroY))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: 16, height: 16)
                    .offset(y: valueY - 8)
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                var v = range.upperBound - Double(g.location.y / max(h, 1)) * span
                if step > 0 { v = (v / step).rounded() * step }
                value = min(max(v, range.lowerBound), range.upperBound)
            })
            // Simultâneo: com o arraste começando no clique (distância 0), um toque
            // comum nunca seria reconhecido e o duplo clique não fazia nada.
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if let onDoubleClick { onDoubleClick() } else { value = 0 }
            })
        }
    }
}

// MARK: - Banda selecionada

private struct EQBandEditorCard: View {
    var body: some View {
        @Bindable var eq = EqualizerStore.shared
        let i = min(max(eq.selectedBand, 0), eq.bands.count - 1)
        GlassCard(title: L("Banda %@", "\(i + 1)"), symbol: "dial.medium", tint: .mint,
                  trailing: AnyView(Button(L("Restaurar banda")) { eq.resetBand(i) }.buttonStyle(.glass))) {
            if eq.bands.indices.contains(i) {
                Picker(L("Tipo"), selection: $eq.bands[i].type) {
                    ForEach(EQFilterType.allCases) { t in
                        Label(t.title, systemImage: t.symbol).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        Text(L("Frequência"))
                        Slider(value: Binding(get: { log10(eq.bands[i].frequency) },
                                              set: { eq.bands[i].frequency = pow(10, $0).rounded() }),
                               in: log10(EQ.frequencyRange.lowerBound)...log10(EQ.frequencyRange.upperBound))
                        Text(EQFormat.frequency(eq.bands[i].frequency) + " Hz")
                            .monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                    GridRow {
                        Text(L("Ganho"))
                        Slider(value: $eq.bands[i].gain, in: EQ.gainRange, step: 0.5)
                        Text(EQFormat.gain(eq.bands[i].gain) + " dB")
                            .monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                    GridRow {
                        Text(L("Largura (Q)"))
                        Slider(value: $eq.bands[i].q, in: EQ.qRange)
                        Text(String(format: "%.2f", eq.bands[i].q))
                            .monospacedDigit().frame(width: 80, alignment: .trailing)
                    }
                }
                .font(.callout)
                Text(L("Q baixo afeta uma faixa larga de frequências; Q alto, uma faixa estreita."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Latência do equalizador: tamanho do buffer de áudio, de 32 a 1024 amostras.
private struct EQLatencyRow: View {
    @Bindable var engine: SystemAudioEQ

    private func ms(_ frames: UInt32) -> String {
        // Ligado: a taxa em uso; desligado: a da saída atual.
        let rate = engine.appliedBufferFrames != nil ? engine.currentSampleRate
            : (CA.nominalSampleRate(CA.defaultOutputDevice()) ?? engine.currentSampleRate)
        return String(format: "%.1f", Double(frames) / rate * 1000)
            .replacingOccurrences(of: ".", with: AppSettings.shared.language == .enUS ? "." : ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(L("Latência"))
                    .font(.callout)
                Picker("", selection: $engine.bufferFrames) {
                    ForEach(SystemAudioEQ.bufferChoices, id: \.self) { frames in
                        Text(L("%@ amostras (%@ ms)", String(frames), ms(frames))).tag(frames)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help(L("Menos amostras = menos atraso; mais amostras = mais folga contra estalos"))
                Spacer(minLength: 0)
            }
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var status: String {
        guard let applied = engine.appliedBufferFrames else {
            return L("Vale quando o equalizador está ligado. Valores baixos podem causar estalos; se ouvir algum, aumente.")
        }
        // Atraso medido (buffer + margens da saída); antes da primeira medição, a conta de dois ciclos.
        let delay = engine.measuredDelayMs ?? Double(applied * 2) / engine.currentSampleRate * 1000
        let total = String(format: "%.1f", delay)
            .replacingOccurrences(of: ".", with: AppSettings.shared.language == .enUS ? "." : ",")
        if applied > engine.bufferFrames {
            return L("Em uso: %@ amostras, o mínimo que esta saída aceita. Atraso do equalizador: cerca de %@ ms.", String(applied), total)
        }
        return L("Em uso: %@ amostras. Atraso do equalizador: cerca de %@ ms.", String(applied), total)
    }
}
