import CoreAudio
import AudioToolbox
import Foundation
import os

/// Nível do som do Mac em algumas faixas de frequência, para as barrinhas do
/// pop-up de música. Só roda enquanto o pop-up está na tela.
///
/// Usa um *process tap* do Core Audio sem silenciar nada (só escuta a mistura
/// de todos os apps) e precisa da permissão "Gravação de Áudio do Sistema", a
/// mesma do equalizador. Sem ela, não liga e o pop-up usa uma animação simples.
/// As amostras passam só pela memória: nada é gravado.
@MainActor
final class AudioLevelMeter {
    static let shared = AudioLevelMeter()
    /// Centros das faixas (Hz): grave, médio-grave, médio, médio-agudo, agudo.
    static let centers: [Double] = [70, 250, 1_000, 3_500, 10_000]

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let analyzer = LevelAnalyzer(bands: AudioLevelMeter.centers.count)

    var isRunning: Bool { procID != nil }

    /// Níveis de 0 a 1 por faixa (já suavizados).
    func levels() -> [Float] { analyzer.snapshot() }

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard AudioCapturePermission.preflight() == .authorized else { return false }
        let own = CA.processObject(pid: getpid())
        let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: own == kAudioObjectUnknown ? [] : [own])
        tap.uuid = UUID()
        tap.name = "BTPhone Info Meter"
        tap.isPrivate = true
        tap.muteBehavior = .unmuted
        var newTap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(tap, &newTap) == noErr else { return false }
        tapID = newTap

        // Só o tap, sem a saída: o medidor escuta sem mexer no dispositivo do fone
        // (incluí-lo poderia causar um corte breve no som a cada pop-up).
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BTPhone Info Meter",
            kAudioAggregateDeviceUIDKey: "app.foneglass.meter." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: false,
                                               kAudioSubTapUIDKey: tap.uuid.uuidString]],
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate) == noErr else { stop(); return false }
        aggregateID = newAggregate
        analyzer.configure(sampleRate: CA.nominalSampleRate(newAggregate) ?? 48_000, centers: Self.centers)

        let analyzer = self.analyzer
        var newProc: AudioDeviceIOProcID?
        let err = AudioDeviceCreateIOProcIDWithBlock(&newProc, newAggregate, nil) { _, input, _, _, _ in
            analyzer.process(input)
        }
        guard err == noErr, let newProc else { stop(); return false }
        procID = newProc
        guard AudioDeviceStart(newAggregate, newProc) == noErr else { stop(); return false }
        return true
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        analyzer.clear()
    }
}

/// Filtros passa-faixa (um por barra) sobre a mistura mono; guarda a energia de
/// cada faixa no último ciclo. Sem alocação na thread de áudio.
final class LevelAnalyzer: @unchecked Sendable {
    private let count: Int
    private let coefficients: UnsafeMutablePointer<Float>   // b0, b2, a1, a2 por faixa (b1 = 0)
    private let state: UnsafeMutablePointer<Float>          // z1, z2 por faixa
    private let energy = OSAllocatedUnfairLock(initialState: [Float]())
    private let smoothed = OSAllocatedUnfairLock(initialState: [Float]())

    init(bands: Int) {
        count = bands
        coefficients = .allocate(capacity: bands * 4)
        coefficients.initialize(repeating: 0, count: bands * 4)
        state = .allocate(capacity: bands * 2)
        state.initialize(repeating: 0, count: bands * 2)
        energy.withLock { $0 = Array(repeating: 0, count: bands) }
        smoothed.withLock { $0 = Array(repeating: 0, count: bands) }
    }

    deinit {
        coefficients.deallocate()
        state.deallocate()
    }

    /// Passa-faixa RBJ (ganho de pico 0 dB), Q ≈ 1,4 (cerca de uma oitava).
    func configure(sampleRate: Double, centers: [Double]) {
        for (i, f) in centers.prefix(count).enumerated() {
            let w = 2 * Double.pi * min(f, sampleRate * 0.45) / sampleRate
            let alpha = sin(w) / (2 * 1.4)
            let a0 = 1 + alpha
            coefficients[i * 4 + 0] = Float(alpha / a0)
            coefficients[i * 4 + 1] = Float(-alpha / a0)
            coefficients[i * 4 + 2] = Float(-2 * cos(w) / a0)
            coefficients[i * 4 + 3] = Float((1 - alpha) / a0)
        }
        state.update(repeating: 0, count: count * 2)
    }

    func clear() {
        smoothed.withLock { $0 = Array(repeating: 0, count: count) }
    }

    func process(_ input: UnsafePointer<AudioBufferList>?) {
        guard let input else { return }
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = list.first, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        let channels = max(Int(first.mNumberChannels), 1)
        let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        guard frames > 0 else { return }
        var sums = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
        withUnsafeMutableBytes(of: &sums) { raw in
            let acc = raw.bindMemory(to: Float.self)
            for f in 0..<frames {
                var x: Float = 0
                for c in 0..<channels { x += data[f * channels + c] }
                x /= Float(channels)
                for k in 0..<min(count, 8) {
                    let co = coefficients + k * 4
                    let z = state + k * 2
                    let y = co[0] * x + z[0]
                    z[0] = -co[2] * y + z[1]
                    z[1] = co[1] * x - co[3] * y
                    acc[k] += y * y
                }
            }
            let n = Float(frames)
            energy.withLockIfAvailable { e in
                for k in 0..<min(count, e.count, 8) { e[k] = (acc[k] / n).squareRoot() }
            }
        }
    }

    /// Níveis 0…1 em escala de dB (-40 a -6 dBFS, onde a música costuma ficar),
    /// com subida rápida e queda suave.
    func snapshot() -> [Float] {
        let raw = energy.withLock { $0 }
        return smoothed.withLock { s in
            for k in 0..<min(s.count, raw.count) {
                let db = 20 * log10(max(raw[k] * 2.5, 1e-6))
                let level = min(max((db + 40) / 34, 0), 1)
                s[k] = level > s[k] ? level : s[k] * 0.7 + level * 0.3
            }
            return s
        }
    }
}
