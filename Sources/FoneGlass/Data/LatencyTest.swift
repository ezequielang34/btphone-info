#if DEBUG
import Accelerate
import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Diagnóstico (--test-eqlatency <app A> <app B>): atraso real que o equalizador soma.
/// Grava na memória, no mesmo relógio, o som original de cada app e o que o BTPhone Info
/// devolve, e acha o deslocamento entre eles por correlação. Os dois apps precisam estar
/// tocando ruídos diferentes.
@MainActor
enum LatencyTest {
    private final class Recorder: @unchecked Sendable {
        static let seconds = 2
        let capacity = 96_000 * seconds
        let data: [UnsafeMutablePointer<Float>]
        var count = 0
        init() { data = (0..<3).map { _ in let p = UnsafeMutablePointer<Float>.allocate(capacity: 96_000 * Recorder.seconds); p.initialize(repeating: 0, count: 96_000 * Recorder.seconds); return p } }
        deinit { data.forEach { $0.deallocate() } }
        /// Canal esquerdo de cada um dos três taps estéreo.
        func write(_ input: UnsafePointer<AudioBufferList>) {
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard list.count >= 3 else { return }
            let nc = Int(list[0].mNumberChannels)
            let frames = min(Int(list[0].mDataByteSize) / (4 * max(nc, 1)), capacity - count)
            guard frames > 0 else { return }
            for t in 0..<3 {
                guard let d = list[t].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let c = Int(list[t].mNumberChannels)
                for f in 0..<frames { data[t][count + f] = d[f * c] }
            }
            count += frames
        }
    }

    /// Atraso (ms) e força (0...1) com que o som de cada app aparece na saída do BTPhone Info.
    private static func capture(_ a: String, _ b: String) async -> String {
        let groups = [SpatialAudio.processes(for: [a]), SpatialAudio.processes(for: [b]), [CA.processObject(pid: getpid())]]
        var taps: [AudioObjectID] = [], uids: [String] = []
        defer { taps.forEach { AudioHardwareDestroyProcessTap($0) } }
        for g in groups {
            let d = CATapDescription(stereoMixdownOfProcesses: g)
            d.uuid = UUID(); d.isPrivate = true; d.muteBehavior = .unmuted
            var id = AudioObjectID(kAudioObjectUnknown)
            guard AudioHardwareCreateProcessTap(d, &id) == noErr else { return "falha no tap" }
            taps.append(id); uids.append(d.uuid.uuidString)
        }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BTPhone Info Latency", kAudioAggregateDeviceUIDKey: "app.foneglass.latency." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: uids.map { [kAudioSubTapDriftCompensationKey: false, kAudioSubTapUIDKey: $0] as [String: Any] },
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(desc as CFDictionary, &agg) == noErr else { return "falha no agregado" }
        defer { AudioHardwareDestroyAggregateDevice(agg) }
        let rec = Recorder(), rate = CA.nominalSampleRate(agg) ?? 48_000
        var proc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil, { _, input, _, _, _ in rec.write(input) }) == noErr, let proc else { return "falha no proc" }
        AudioDeviceStart(agg, proc)
        try? await Task.sleep(for: .seconds(1.6))
        AudioDeviceStop(agg, proc)
        AudioDeviceDestroyIOProcID(agg, proc)
        return ["A", "B"].enumerated().map { i, n in
            let (lag, r) = correlate(rec.data[i], rec.data[2], count: rec.count)
            return r < 0.08 ? "\(n): não passa pelo EQ (r=\(String(format: "%.2f", r)))"
                            : String(format: "%@: %.1f ms (r=%.2f)", n, Double(lag) / rate * 1000, r)
        }.joined(separator: "  ")
    }

    private static func correlate(_ x: UnsafePointer<Float>, _ y: UnsafePointer<Float>, count: Int) -> (Int, Float) {
        let window = 24_000, lags = 12_000, start = 8_000
        guard count > start + window + lags else { return (0, 0) }
        var out = [Float](repeating: 0, count: lags)
        vDSP_conv(y + start, 1, x + start, 1, &out, 1, vDSP_Length(lags), vDSP_Length(window))
        var best: Float = 0, at: vDSP_Length = 0
        vDSP_maxmgvi(out, 1, &best, &at, vDSP_Length(lags))
        var ex: Float = 0, ey: Float = 0
        vDSP_svesq(x + start, 1, &ex, vDSP_Length(window))
        vDSP_svesq(y + start + Int(at), 1, &ey, vDSP_Length(window))
        return (Int(at), ex > 0 && ey > 0 ? best / sqrt(ex * ey) : 0)
    }

    static func run(_ a: String, _ b: String) async {
        let eq = EqualizerStore.shared, sp = SpatialAudio.shared
        let was = (eq.enabled, eq.onlyApps, eq.chosenApps), wasSpatial = (sp.enabled, sp.chosenApps), wasBuffer = eq.engine.bufferFrames
        try? await Task.sleep(for: .seconds(2))
        sp.enabled = false
        eq.chosenApps = [a]
        var log = "saída: \(CA.string(CA.defaultOutputDevice(), kAudioObjectPropertyName) ?? "?")\n"
        eq.enabled = false
        try? await Task.sleep(for: .seconds(1))
        log += "EQ desligado: " + (await capture(a, b)) + "\n"
        for buffer in [wasBuffer, 512] {
            eq.engine.bufferFrames = buffer
            for round in 1...3 {
                for only in [true, false] {
                    eq.enabled = false; eq.onlyApps = only; eq.enabled = true
                    try? await Task.sleep(for: .seconds(2.5))
                    let r = await capture(a, b)
                    log += String(format: "buffer pedido %d, em uso %d, volta %d, %@: %@ | medido pelo app: %.1f ms | direto=%d faltas=%d | %@\n", Int(buffer), Int(eq.engine.appliedBufferFrames ?? 0),
                                  round, only ? "só A" : "sistema", r, eq.engine.measuredDelayMs ?? -1, eq.engine.pipe?.direct == true ? 1 : 0, eq.engine.pipe?.ring.underruns.load(ordering: .relaxed) ?? -1, "\(eq.engine.status)")
                }
            }
        }
        eq.engine.bufferFrames = wasBuffer
        // Áudio espacial: sozinho e junto com o equalizador do sistema.
        sp.chosenApps = [a]
        for withEQ in [false, true] {
            eq.enabled = false; eq.onlyApps = false; eq.enabled = withEQ
            sp.enabled = false; sp.enabled = true
            try? await Task.sleep(for: .seconds(3))
            log += "espacial em A, EQ \(withEQ ? "no sistema" : "desligado"): " + (await capture(a, b))
            log += String(format: " | medido pelo app: espacial %.1f ms, EQ %.1f ms | direto=%d faltas=%d/%d\n", sp.measuredDelayMs ?? -1, eq.engine.measuredDelayMs ?? -1,
                          sp.pipe?.direct == true ? 1 : 0, sp.pipe?.ring.underruns.load(ordering: .relaxed) ?? -1, eq.engine.pipe?.ring.underruns.load(ordering: .relaxed) ?? -1)
        }
        // Um minuto tocando, para contar as vezes em que faltou som.
        let spRing = sp.pipe?.ring, eqRing = eq.engine.pipe?.ring
        for s in stride(from: 10, through: 60, by: 10) {
            try? await Task.sleep(for: .seconds(10))
            log += "+\(s)s faltas espacial=\(spRing?.underruns.load(ordering: .relaxed) ?? -1) EQ=\(eqRing?.underruns.load(ordering: .relaxed) ?? -1) atraso=\(sp.measuredDelayMs ?? -1)/\(eq.engine.measuredDelayMs ?? -1)\n"
        }
        sp.enabled = false; sp.chosenApps = wasSpatial.1
        eq.enabled = was.0; eq.onlyApps = was.1; eq.chosenApps = was.2; sp.enabled = wasSpatial.0
        try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-latency-test.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
