import SwiftUI

// MARK: - Cartão de vidro

struct GlassCard<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = .primary
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                trailing
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appGlass(in: .rect(cornerRadius: 26))
    }
}

// MARK: - Fundo ambiente (dá o que refratar ao vidro)

struct AmbientBackground: View {
    var accent: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Tema claro: cinza claro chapado (#F6F6F6). Tema escuro: degradê monocromático,
        // só tons de cinza, com áreas claras e escuras para o Liquid Glass ter o que refratar.
        let dark = scheme == .dark
        if !dark {
            Color(nsColor: .appWindowBackground).ignoresSafeArea()
        } else {
        let g: (Double) -> Color = { level in
            Color(white: dark ? 0.04 + level * 0.30 : 0.97 - level * 0.36)
        }
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.55, 0], [1, 0],
                     [0, 0.45], [0.6, 0.55], [1, 0.4],
                     [0, 1], [0.45, 1], [1, 1]],
            colors: [g(0.85), g(0.55), g(0.95),
                     g(0.35), g(0.05), g(0.6),
                     g(0.7), g(0.25), g(1.0)])
            .ignoresSafeArea()
        }
    }
}

// MARK: - Estatística

struct StatTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var symbol: String? = nil
    var emphasis = false
    /// Complemento em cinza depois da unidade, ex.: "(172 ms com EQ)".
    var extra: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(label)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: emphasis ? 26 : 19, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit).font(.callout).foregroundStyle(.secondary)
                }
                if let extra {
                    Text(extra)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InfoRow: View {
    let label: String
    let value: String?

    var body: some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            Text(value ?? "—")
                .textSelection(.enabled)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
    }
}

// MARK: - Anel de bateria

struct BatteryRing: View {
    let level: Int
    let label: String
    let symbol: String
    var stale = false

    private var color: Color {
        level <= 10 ? .red : level <= 25 ? .orange : .green
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(.primary.opacity(0.1), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: CGFloat(level) / 100)
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(stale ? 0.45 : 1)
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 16))
                    Text("\(level)%")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .contentTransition(.numericText())
                }
            }
            .frame(width: 76, height: 76)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .animation(.smooth, value: level)
    }
}

// MARK: - Barras de sinal

struct SignalBars: View {
    let rssi: Int?

    static func strength(_ rssi: Int?) -> Int {
        guard let rssi else { return 0 }
        switch rssi {
        case (-55)...: return 4
        case (-67)...: return 3
        case (-75)...: return 2
        default: return 1
        }
    }

    static func label(_ rssi: Int?) -> String {
        switch strength(rssi) {
        case 4: L("Excelente")
        case 3: L("Bom")
        case 2: L("Razoável")
        case 1: L("Fraco")
        default: L("Sem leitura")
        }
    }

    var body: some View {
        let s = Self.strength(rssi)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i <= s ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(.primary.opacity(0.15)))
                    .frame(width: 6, height: CGFloat(6 + i * 5))
            }
        }
        .animation(.smooth, value: s)
    }
}

// MARK: - Chip

struct Chip: View {
    let text: String
    let symbol: String
    var tint: Color? = nil

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(tint.map { .regular.tint($0.opacity(0.35)) } ?? .regular, in: .capsule)
    }
}

// MARK: - Formatação

enum Fmt {
    static func kHz(_ rate: Double?) -> String {
        guard let rate, rate > 0 else { return "—" }
        return (rate / 1000).formatted(.number.precision(.fractionLength(0...1)).locale(Localizer.current.locale))
    }

    /// Latência de saída somada ao atraso do equalizador e do áudio espacial, quando eles
    /// estão processando esta saída. Os apps no áudio espacial não passam pelo equalizador
    /// (ele é aplicado lá dentro), então cada caminho tem a sua latência.
    @MainActor
    static func latencyWithEQ(_ audio: AudioRouteInfo?) -> String? {
        guard let audio, audio.isDefaultOutput, let base = audio.latencyMs else { return nil }
        let engine = EqualizerStore.shared.engine
        var eqTotal: Double?
        if case .running = engine.status, let frames = engine.appliedBufferFrames, engine.currentSampleRate > 0 {
            eqTotal = base + (engine.measuredDelayMs ?? Double(frames * 2) / engine.currentSampleRate * 1000)
        }
        let spatial = SpatialAudio.shared
        var spatialTotal: Double?
        if case .running = spatial.status, let d = spatial.measuredDelayMs { spatialTotal = base + d }
        switch (eqTotal, spatialTotal) {
        case let (e?, s?): return L("(%@ ms com EQ · %@ ms com áudio espacial)", ms(e), ms(s))
        case let (e?, nil): return L("(%@ ms com EQ)", ms(e))
        case let (nil, s?): return L("(%@ ms com áudio espacial)", ms(s))
        default: return nil
        }
    }

    static func ms(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v.formatted(.number.precision(.fractionLength(0)).locale(Localizer.current.locale))
    }

    static func relative(_ date: Date?) -> String? {
        guard let date else { return nil }
        return date.formatted(.relative(presentation: .named).locale(Localizer.current.locale))
    }
}
