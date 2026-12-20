import Foundation

// MARK: - Modelo do equalizador paramétrico

enum EQFilterType: String, Codable, CaseIterable, Identifiable {
    case peak, lowShelf, highShelf
    var id: String { rawValue }

    var title: String {
        switch self {
        case .peak: L("Pico")
        case .lowShelf: L("Prateleira de graves")
        case .highShelf: L("Prateleira de agudos")
        }
    }

    var symbol: String {
        switch self {
        case .peak: "waveform.path"
        case .lowShelf: "arrow.down.left"
        case .highShelf: "arrow.up.right"
        }
    }
}

struct EQBand: Codable, Equatable, Identifiable {
    var id: Int
    var frequency: Double
    var gain: Double
    var q: Double
    var type: EQFilterType
}

struct EQProfile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var preamp: Double
    var bands: [EQBand]
    /// Perfil importado (AutoEq): os filtros se somam, como no arquivo. Nos demais, os
    /// vizinhos são compensados e o som passa pelo ganho de cada banda (`EQ.effective`).
    var parametric: Bool?
}

enum EQ {
    static let bandCount = 30
    static let gainRange: ClosedRange<Double> = -15...15
    static let preampRange: ClosedRange<Double> = -24...6
    static let qRange: ClosedRange<Double> = 0.1...10
    static let frequencyRange: ClosedRange<Double> = 20...20_000
    /// 30 bandas em 1/3 de oitava (frequências ISO), de 25 Hz a 20 kHz.
    static let defaultFrequencies: [Double] = [25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200,
                                               250, 315, 400, 500, 630, 800, 1_000, 1_250, 1_600, 2_000,
                                               2_500, 3_150, 4_000, 5_000, 6_300, 8_000, 10_000, 12_500, 16_000, 20_000]
    /// Bandas um pouco mais largas que 1/3 de oitava: vizinhas se somam sem ondular a curva.
    static let defaultQ = 2.0

    static func bands(_ gains: [Double]) -> [EQBand] {
        defaultFrequencies.enumerated().map { i, f in
            EQBand(id: i, frequency: f, gain: i < gains.count ? gains[i] : 0, q: defaultQ, type: .peak)
        }
    }

    /// Pré-ganho que evita distorção: compensa o pico da curva (bandas vizinhas se somam).
    static func safePreamp(for bands: [EQBand], parametric: Bool) -> Double {
        let peak = EQResponse.curve(bands: effective(bands, parametric: parametric), preamp: 0).map(\.1).max() ?? 0
        return -min(max(0, (peak * 2).rounded(.up) / 2), -preampRange.lowerBound)
    }

    private static func preset(_ id: String, _ name: String) -> EQProfile {
        // As listas de `oldPresetGains` são de filtros que se somam. O ganho mostrado em cada banda é o que
        // essa soma dá na frequência dela: o som é o mesmo, e os controles dizem o valor real.
        let summed = bands(oldPresetGains["preset." + id] ?? [])
        let b = bands(defaultFrequencies.map { f in (EQResponse.value(bands: summed, at: f) * 2).rounded() / 2 })
        return EQProfile(id: "preset." + id, name: name, preamp: safePreamp(for: b, parametric: false), bands: b,
                         parametric: false)
    }

    // MARK: Compensação entre bandas

    /// As bandas com os ganhos que os filtros precisam ter para a resposta passar pelo ganho
    /// ajustado em cada uma. Sem isso, bandas vizinhas se somam: quatro controles seguidos em
    /// +4 dB davam quase +10 dB.
    ///
    /// As bandas de pico com a largura padrão são resolvidas juntas. As de largura alterada
    /// vêm depois e só acertam o próprio centro, para o Q continuar valendo nos lados. As
    /// prateleiras somam por cima, com o ganho ajustado.
    static func effective(_ bands: [EQBand], parametric: Bool, sampleRate: Double = 48_000) -> [EQBand] {
        guard !parametric, bands.contains(where: { $0.gain != 0 }) else { return bands }
        var result = bands
        let peaks = bands.indices.filter { bands[$0].type == .peak }
        let regular = peaks.filter { abs(bands[$0].q - defaultQ) < 0.005 }
        let custom = peaks.filter { abs(bands[$0].q - defaultQ) >= 0.005 && bands[$0].gain != 0 }
        solve(&result, indices: regular, base: [], targets: regular.map { bands[$0].gain }, sampleRate: sampleRate)
        solve(&result, indices: custom, base: regular.map { result[$0] }, targets: custom.map { bands[$0].gain }, sampleRate: sampleRate)
        return result
    }

    /// Acha os ganhos de `indices` para a resposta (somada à de `base`) dar `targets` no centro
    /// de cada banda. Mínimos quadrados com amortecimento, refeito com a resposta exata: pontos
    /// quase na mesma frequência com ganhos diferentes não fazem os ganhos dispararem.
    private static func solve(_ bands: inout [EQBand], indices: [Int], base: [EQBand], targets: [Double], sampleRate: Double) {
        let n = indices.count
        guard n > 0, targets.contains(where: { $0 != 0 }) || !base.isEmpty else { return }
        let freqs = indices.map { bands[$0].frequency }
        let offsets = freqs.map { EQResponse.value(bands: base, at: $0, sampleRate: sampleRate) }
        // Quanto 1 dB na banda j muda a resposta no centro da banda i.
        let units = indices.map { i -> BiquadCoefficients in
            var b = bands[i]; b.gain = 1
            return BiquadCoefficients(band: b, sampleRate: sampleRate)
        }
        let m = freqs.map { f in units.map { $0.magnitudeDB(at: f, sampleRate: sampleRate) } }
        // Fatoração de Cholesky de MᵀM + λI.
        var l = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for i in 0..<n {
            for j in 0...i {
                var sum = i == j ? 0.002 : 0
                for k in 0..<n { sum += m[k][i] * m[k][j] }
                for k in 0..<j { sum -= l[i][k] * l[j][k] }
                l[i][j] = i == j ? sqrt(max(sum, 1e-9)) : sum / l[j][j]
            }
        }
        for i in indices { bands[i].gain = 0 }
        for _ in 0..<12 {
            let current = indices.map { BiquadCoefficients(band: bands[$0], sampleRate: sampleRate) }
            let error = (0..<n).map { i in
                targets[i] - offsets[i] - current.reduce(0) { $0 + $1.magnitudeDB(at: freqs[i], sampleRate: sampleRate) }
            }
            guard error.contains(where: { abs($0) > 0.01 }) else { break }
            var x = (0..<n).map { i in (0..<n).reduce(0) { $0 + m[$1][i] * error[$1] } }
            for i in 0..<n { for k in 0..<i { x[i] -= l[i][k] * x[k] }; x[i] /= l[i][i] }
            for i in (0..<n).reversed() { for k in (i + 1)..<n { x[i] -= l[k][i] * x[k] }; x[i] /= l[i][i] }
            for (k, i) in indices.enumerated() { bands[i].gain = min(max(bands[i].gain + x[k], -24), 24) }
        }
    }

    /// Ajustes salvos antes da compensação: os importados continuam somando os filtros.
    static func looksParametric(_ bands: [EQBand]) -> Bool {
        let used = bands.filter { $0.gain != 0 }
        return used.filter { $0.type != .peak || abs($0.q - defaultQ) >= 0.005 }.count * 2 > used.count
    }

    /// Se `saved` é a pré-definição `id` sem alteração, como era antes da compensação,
    /// devolve a versão atual dela (mesmo som).
    static func renewedPreset(_ id: String, preamp: Double, bands saved: [EQBand]) -> (preamp: Double, bands: [EQBand])? {
        guard let gains = oldPresetGains[id], bands(gains) == saved,
              let preset = presets.first(where: { $0.id == id }) else { return nil }
        return (preamp == safePreamp(for: saved, parametric: true) ? preset.preamp : preamp, preset.bands)
    }

    /// Pré-definições. O nome é traduzido na hora de mostrar (`displayName`).
    /// Os ganhos foram calculados para reproduzir a curva das pré-definições de 15 bandas.
    static let presets: [EQProfile] = [
        preset("flat", "Plano"),
        preset("bass", "Reforço de graves"),
        preset("bassCut", "Menos graves"),
        preset("treble", "Reforço de agudos"),
        preset("vocal", "Voz"),
        preset("speech", "Podcast e fala"),
        preset("rock", "Rock"),
        preset("electronic", "Eletrônica"),
        preset("classical", "Clássica"),
        preset("loudness", "Loudness"),
        preset("deharsh", "Menos sibilância"),
    ]

    private static let oldPresetGains: [String: [Double]] = [
        "preset.flat": Array(repeating: 0, count: bandCount),
        "preset.bass": [4.5, 4, 4, 3.5, 3.5, 3, 2.5, 2.5, 2, 1.5, 1, 0.5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "preset.bassCut": [-4.5, -3.5, -3.5, -3, -2.5, -2.5, -2, -1.5, -1.5, -1, -0.5, -0.5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "preset.treble": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2.5, 2.5, 3, 3, 3.5, 3.5, 3],
        "preset.vocal": [-2.5, -2, -2, -1.5, -1.5, -1, -0.5, -0.5, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2, 2, 2, 2, 1.5, 1.5, 1, 0.5, 0.5, 0, 0, 0, 0, 0, 0],
        "preset.speech": [-4.5, -3.5, -3, -2.5, -2, -1.5, -1, -0.5, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2, 2, 1.5, 1.5, 1, 0.5, 0.5, 0, -0.5, -0.5, -1, -1.5, -1.5, -2, -2],
        "preset.rock": [3, 2.5, 2.5, 2.5, 2, 1.5, 0.5, 0, -0.5, -1, -1, -1, -0.5, -0.5, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2.5, 2.5, 2.5, 2.5, 2.5, 2, 2, 2, 1.5],
        "preset.electronic": [3.5, 3.5, 3, 3, 2.5, 2, 1.5, 0.5, 0, -0.5, -0.5, -0.5, -0.5, -0.5, 0, 0, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2, 2, 2, 2, 1.5, 1.5, 1],
        "preset.classical": [2.5, 2, 2, 1.5, 1.5, 1, 0.5, 0.5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.5, 0.5, 1, 1, 1.5, 1.5, 1.5, 2, 2, 2, 1.5],
        "preset.loudness": [3.5, 3, 2.5, 2.5, 2, 1.5, 1, 0.5, 0, -0.5, -0.5, -0.5, -0.5, -0.5, 0, 0, 0, 0, 0, 0.5, 0.5, 1, 1.5, 1.5, 2, 2, 2, 1.5, 1.5, 1],
        "preset.deharsh": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -0.5, -0.5, -1.5, -2, -2.5, -2.5, -2, -1.5, -0.5, 0, 0],
    ]

    static func isPreset(_ id: String) -> Bool { id.hasPrefix("preset.") }

    // MARK: Bandas de versões anteriores

    /// Completa uma lista com menos bandas (perfis de 15 bandas, filtros do AutoEq) até `bandCount`.
    /// As bandas acrescentadas ficam zeradas, então o som não muda.
    static func filled(_ bands: [EQBand]) -> [EQBand] {
        guard bands.count < bandCount else { return Array(bands.prefix(bandCount)) }
        var result = bands
        let spare = defaultFrequencies.filter { f in !bands.contains { abs(log2($0.frequency / f)) < 0.15 } }
        for f in spare where result.count < bandCount {
            result.append(EQBand(id: result.count, frequency: f, gain: 0, q: defaultQ, type: .peak))
        }
        for f in defaultFrequencies where result.count < bandCount {
            result.append(EQBand(id: result.count, frequency: f, gain: 0, q: defaultQ, type: .peak))
        }
        result.sort { $0.frequency < $1.frequency }
        for i in result.indices { result[i].id = i }
        return result
    }

    /// Pré-definições da versão de 15 bandas, para reconhecer quem as usava sem alterar.
    private static let legacyFrequencies: [Double] = [25, 40, 63, 100, 160, 250, 400, 630,
                                                      1_000, 1_600, 2_500, 4_000, 6_300, 10_000, 16_000]
    private static let legacyPresetGains: [String: [Double]] = [
        "flat": Array(repeating: 0, count: 15),
        "bass": [6, 6, 5, 4, 3, 1.5, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "bassCut": [-6, -5, -4, -3, -2, -1, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "treble": [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 5],
        "vocal": [-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, 0, 0],
        "speech": [-6, -5, -3, -1, 0, 1, 2, 3, 3, 2, 1, 0, -1, -2, -3],
        "rock": [4, 4, 3, 1, -1, -2, -1, 0, 1, 2, 3, 4, 4, 3, 3],
        "electronic": [5, 5, 4, 2, 0, -1, -1, 0, 0, 1, 2, 3, 3, 3, 2],
        "classical": [3, 3, 2, 1, 0, 0, 0, 0, 0, 0, 1, 2, 2, 3, 3],
        "loudness": [5, 4, 3, 1, 0, -1, -1, 0, 0, 0, 1, 2, 3, 3, 2],
        "deharsh": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -3, -4, -2, 0],
    ]

    /// Converte os ajustes de um dispositivo salvos com outro número de bandas.
    /// Uma pré-definição usada sem alteração vira a nova versão dela; o resto é completado.
    static func upgraded(profileID: String, preamp: Double, bands: [EQBand]) -> (preamp: Double, bands: [EQBand]) {
        guard bands.count != bandCount else { return (preamp, bands) }
        if isPreset(profileID), let preset = presets.first(where: { $0.id == profileID }),
           let gains = legacyPresetGains[String(profileID.dropFirst("preset.".count))],
           bands.count == gains.count,
           zip(bands, zip(legacyFrequencies, gains)).allSatisfy({ b, fg in
               b.frequency == fg.0 && b.gain == fg.1 && b.q == 1.4 && b.type == .peak }) {
            return (preset.preamp, preset.bands)
        }
        return (preamp, filled(bands))
    }
}

extension EQProfile {
    var isPreset: Bool { EQ.isPreset(id) }
    var displayName: String { isPreset ? L(name) : name }
}

// MARK: - Filtros biquad (RBJ Audio EQ Cookbook)

struct BiquadCoefficients: Equatable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    static let identity = BiquadCoefficients()

    init() {}

    init(band: EQBand, sampleRate: Double) {
        let f = min(max(band.frequency, 10), sampleRate * 0.49)
        let a = pow(10, band.gain / 40)
        let w0 = 2 * Double.pi * f / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let alpha = sinw / (2 * max(band.q, 0.05))
        var b0, b1, b2, a0, a1, a2: Double
        switch band.type {
        case .peak:
            b0 = 1 + alpha * a; b1 = -2 * cosw; b2 = 1 - alpha * a
            a0 = 1 + alpha / a; a1 = -2 * cosw; a2 = 1 - alpha / a
        case .lowShelf:
            let s = 2 * sqrt(a) * alpha
            b0 = a * ((a + 1) - (a - 1) * cosw + s)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
            b2 = a * ((a + 1) - (a - 1) * cosw - s)
            a0 = (a + 1) + (a - 1) * cosw + s
            a1 = -2 * ((a - 1) + (a + 1) * cosw)
            a2 = (a + 1) + (a - 1) * cosw - s
        case .highShelf:
            let s = 2 * sqrt(a) * alpha
            b0 = a * ((a + 1) + (a - 1) * cosw + s)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
            b2 = a * ((a + 1) + (a - 1) * cosw - s)
            a0 = (a + 1) - (a - 1) * cosw + s
            a1 = 2 * ((a - 1) - (a + 1) * cosw)
            a2 = (a + 1) - (a - 1) * cosw - s
        }
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0
        self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    /// Ganho em dB na frequência `f` (para desenhar a curva).
    func magnitudeDB(at f: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * f / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        let mag2 = (nr * nr + ni * ni) / max(dr * dr + di * di, 1e-20)
        return 10 * log10(max(mag2, 1e-20))
    }
}

enum EQResponse {
    /// Resposta (dB) numa frequência.
    static func value(bands: [EQBand], at f: Double, sampleRate: Double = 48_000) -> Double {
        bands.reduce(0) { $1.gain == 0 ? $0 : $0 + BiquadCoefficients(band: $1, sampleRate: sampleRate).magnitudeDB(at: f, sampleRate: sampleRate) }
    }

    /// Resposta total (dB) em `count` pontos espaçados em escala logarítmica de 20 Hz a 20 kHz.
    static func curve(bands: [EQBand], preamp: Double, count: Int = 240, sampleRate: Double = 48_000) -> [(Double, Double)] {
        let coeffs = bands.map { BiquadCoefficients(band: $0, sampleRate: sampleRate) }
        let lo = log10(EQ.frequencyRange.lowerBound), hi = log10(EQ.frequencyRange.upperBound)
        return (0..<count).map { i in
            let f = pow(10, lo + (hi - lo) * Double(i) / Double(count - 1))
            return (f, preamp + coeffs.reduce(0) { $0 + $1.magnitudeDB(at: f, sampleRate: sampleRate) })
        }
    }
}

enum EQFormat {
    static func frequency(_ f: Double) -> String {
        if f >= 1_000 {
            let k = f / 1_000
            return (k == k.rounded() ? String(format: "%.0f", k) : String(format: "%.1f", k)) + "k"
        }
        // 31,5 Hz mostra a casa decimal; as demais frequências abaixo de 1 kHz são inteiras.
        return f < 100 && f != f.rounded() ? String(format: "%.1f", f) : String(format: "%.0f", f)
    }

    static func gain(_ g: Double) -> String {
        var v = (g * 10).rounded() / 10
        if v == 0 { v = 0 }   // evita "-0"
        return (v > 0 ? "+" : "") + String(format: v == v.rounded() ? "%.0f" : "%.1f", v)
    }
}

// MARK: - Importação de perfis do AutoEq (formato ParametricEQ do Equalizer APO)

/// Lê arquivos como o "ParametricEQ.txt" do autoeq.app:
///
///     Preamp: -13.76 dB
///     Filter 1: ON LSC Fc 105.0 Hz Gain 8.8 dB Q 0.70
///     Filter 2: ON PK Fc 20.0 Hz Gain 3.7 dB Q 5.27
///
/// Aceita PK/PEQ (pico), LS/LSC/LSQ (prateleira de graves) e HS/HSC/HSQ
/// (prateleira de agudos). Filtros desligados ou de outros tipos são ignorados.
enum EQImport {
    enum Failure: Error {
        case noFilters
        case tooManyFilters(Int)

        var message: String {
            switch self {
            case .noFilters:
                L("O arquivo não tem filtros que o equalizador entenda. Use o formato ParametricEQ do AutoEq.")
            case .tooManyFilters(let n):
                L("O arquivo tem %@ filtros, e o equalizador tem 30 bandas.", "\(n)")
            }
        }
    }

    struct Result {
        var preamp: Double
        var bands: [EQBand]
        var used: Int
        var skipped: Int
    }

    static func parse(_ text: String) throws(Failure) -> Result {
        var preamp = 0.0
        var filters: [(EQFilterType, Double, Double, Double)] = []
        var skipped = 0
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            if line.lowercased().hasPrefix("preamp:") {
                preamp = number(after: "Preamp:", in: line) ?? 0
                continue
            }
            guard line.lowercased().hasPrefix("filter") else { continue }
            let words = line.split(separator: " ").map(String.init)
            guard let onIndex = words.firstIndex(where: { $0 == "ON" || $0 == "OFF" }) else { continue }
            guard words[onIndex] == "ON", onIndex + 1 < words.count else { skipped += 1; continue }
            let type: EQFilterType
            switch words[onIndex + 1].uppercased() {
            case "PK", "PEQ", "MODAL": type = .peak
            case "LS", "LSC", "LSQ": type = .lowShelf
            case "HS", "HSC", "HSQ": type = .highShelf
            default: skipped += 1; continue
            }
            guard let fc = value(after: "Fc", in: words) else { skipped += 1; continue }
            let gain = value(after: "Gain", in: words) ?? 0
            let q = value(after: "Q", in: words) ?? 0.707
            filters.append((type, fc, gain, q))
        }
        guard !filters.isEmpty else { throw .noFilters }
        guard filters.count <= EQ.bandCount else { throw .tooManyFilters(filters.count) }

        // Bandas na ordem das frequências; as que sobram ficam zeradas (não alteram o som).
        filters.sort { $0.1 < $1.1 }
        var bands = filters.enumerated().map { i, f in
            EQBand(id: i, frequency: min(max(f.1, EQ.frequencyRange.lowerBound), EQ.frequencyRange.upperBound),
                   gain: min(max(f.2, EQ.gainRange.lowerBound), EQ.gainRange.upperBound),
                   q: min(max(f.3, EQ.qRange.lowerBound), EQ.qRange.upperBound), type: f.0)
        }
        bands = EQ.filled(bands)
        return Result(preamp: min(max(preamp, EQ.preampRange.lowerBound), EQ.preampRange.upperBound),
                      bands: bands, used: filters.count, skipped: skipped)
    }

    /// "Philips SHP9500 ParametricEQ.txt" vira "Philips SHP9500".
    static func profileName(from url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        for suffix in [" ParametricEQ", " ParametricEq", "_ParametricEQ", "-ParametricEQ", " ParametricEQ (1)"] {
            if name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? L("Perfil importado") : name
    }

    private static func value(after key: String, in words: [String]) -> Double? {
        guard let i = words.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }), i + 1 < words.count
        else { return nil }
        return Double(words[i + 1])
    }

    private static func number(after prefix: String, in line: String) -> Double? {
        line.dropFirst(prefix.count).split(separator: " ").lazy.compactMap { Double($0) }.first
    }
}
