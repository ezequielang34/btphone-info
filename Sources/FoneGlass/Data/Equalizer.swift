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
}

enum EQ {
    static let bandCount = 15
    static let gainRange: ClosedRange<Double> = -12...12
    static let preampRange: ClosedRange<Double> = -12...6
    static let qRange: ClosedRange<Double> = 0.3...8
    static let frequencyRange: ClosedRange<Double> = 20...20_000
    /// 15 bandas em 2/3 de oitava, de 25 Hz a 16 kHz.
    static let defaultFrequencies: [Double] = [25, 40, 63, 100, 160, 250, 400, 630,
                                               1_000, 1_600, 2_500, 4_000, 6_300, 10_000, 16_000]
    static let defaultQ = 1.4

    static func bands(_ gains: [Double]) -> [EQBand] {
        defaultFrequencies.enumerated().map { i, f in
            EQBand(id: i, frequency: f, gain: i < gains.count ? gains[i] : 0, q: defaultQ, type: .peak)
        }
    }

    /// Pré-ganho que evita distorção: compensa o maior reforço.
    static func safePreamp(for bands: [EQBand]) -> Double {
        -max(0, bands.map(\.gain).max() ?? 0).rounded(.up)
    }

    private static func preset(_ id: String, _ name: String, _ gains: [Double]) -> EQProfile {
        let b = bands(gains)
        return EQProfile(id: "preset." + id, name: name, preamp: safePreamp(for: b), bands: b)
    }

    /// Pré-definições. O nome é traduzido na hora de mostrar (`displayName`).
    static let presets: [EQProfile] = [
        preset("flat", "Plano", Array(repeating: 0, count: bandCount)),
        preset("bass", "Reforço de graves", [6, 6, 5, 4, 3, 1.5, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        preset("bassCut", "Menos graves", [-6, -5, -4, -3, -2, -1, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        preset("treble", "Reforço de agudos", [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 5]),
        preset("vocal", "Voz", [-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, 0, 0]),
        preset("speech", "Podcast e fala", [-6, -5, -3, -1, 0, 1, 2, 3, 3, 2, 1, 0, -1, -2, -3]),
        preset("rock", "Rock", [4, 4, 3, 1, -1, -2, -1, 0, 1, 2, 3, 4, 4, 3, 3]),
        preset("electronic", "Eletrônica", [5, 5, 4, 2, 0, -1, -1, 0, 0, 1, 2, 3, 3, 3, 2]),
        preset("classical", "Clássica", [3, 3, 2, 1, 0, 0, 0, 0, 0, 0, 1, 2, 2, 3, 3]),
        preset("loudness", "Loudness", [5, 4, 3, 1, 0, -1, -1, 0, 0, 0, 1, 2, 3, 3, 2]),
        preset("deharsh", "Menos sibilância", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -3, -4, -2, 0]),
    ]

    static func isPreset(_ id: String) -> Bool { id.hasPrefix("preset.") }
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
            return (k >= 10 || k == k.rounded() ? String(format: "%.0f", k) : String(format: "%.1f", k)) + "k"
        }
        return String(format: "%.0f", f)
    }

    static func gain(_ g: Double) -> String {
        var v = (g * 10).rounded() / 10
        if v == 0 { v = 0 }   // evita "-0"
        return (v > 0 ? "+" : "") + String(format: v == v.rounded() ? "%.0f" : "%.1f", v)
    }
}
