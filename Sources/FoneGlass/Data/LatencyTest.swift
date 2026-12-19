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

    /// Horários dos cliques na entrada e na saída do equalizador (segundos no relógio host).
    static func pulses(_ a: String) async {
        let eq = EqualizerStore.shared, sp = SpatialAudio.shared, r = eq.engine.render
        let was = (eq.enabled, eq.onlyApps, eq.chosenApps), wasSpatial = sp.enabled
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let ticks = 1e9 * Double(tb.denom) / Double(tb.numer)
        try? await Task.sleep(for: .seconds(2))
        sp.enabled = false; eq.chosenApps = [a]
        var log = ""
        for only in [true, false, true, false] {
            eq.enabled = false; eq.onlyApps = only; eq.enabled = true
            try? await Task.sleep(for: .seconds(2))
            r.debugPulses = []
            try? await Task.sleep(for: .seconds(5))
            let rate = eq.engine.currentSampleRate
            for p in r.debugPulses { log += "\(only ? "app" : "sistema") \(Double(p.0) / ticks + Double(p.2) / rate) \(Double(p.1) / ticks + Double(p.2) / rate)\n" }
        }
        eq.enabled = was.0; eq.onlyApps = was.1; eq.chosenApps = was.2; sp.enabled = wasSpatial
        try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-pulse-test.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    private final class Hits: @unchecked Sendable { var list: [(UInt64, UInt64, Int)] = []; var gap = 1_000_000 }

    /// Compara maneiras de montar a captura: só o tap; tap + saída; tap preso à saída.
    static func variants(_ a: String) async {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let ticks = 1e9 * Double(tb.denom) / Double(tb.numer)
        try? await Task.sleep(for: .seconds(2))
        let was = (SpatialAudio.shared.enabled, EqualizerStore.shared.enabled)
        SpatialAudio.shared.enabled = false; EqualizerStore.shared.enabled = false
        let out = CA.string(CA.defaultOutputDevice(), kAudioDevicePropertyDeviceUID) ?? ""
        let procs = SpatialAudio.processes(for: [a])
        var log = ""
        for (name, withOutput, bound, drift) in [("so-tap", false, false, false), ("tap+saida", true, false, true), ("tap+saida-sem-drift", true, false, false), ("tap-do-dispositivo", false, true, false), ("tap-do-dispositivo+saida", true, true, false)] {
            let d = bound ? CATapDescription(processes: procs, deviceUID: out, stream: 0) : CATapDescription(stereoMixdownOfProcesses: procs)
            d.uuid = UUID(); d.isPrivate = true; d.muteBehavior = .unmuted
            var tap = AudioObjectID(0), agg = AudioObjectID(0)
            guard AudioHardwareCreateProcessTap(d, &tap) == noErr else { log += "\(name) falhou\n"; continue }
            var desc: [String: Any] = [kAudioAggregateDeviceNameKey: "BTPhone Info V", kAudioAggregateDeviceUIDKey: "app.foneglass.v." + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: drift, kAudioSubTapUIDKey: d.uuid.uuidString] as [String: Any]]]
            if withOutput { desc[kAudioAggregateDeviceMainSubDeviceKey] = out; desc[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: out]] }
            let hits = Hits()
            if AudioHardwareCreateAggregateDevice(desc as CFDictionary, &agg) == noErr {
                let rate = CA.nominalSampleRate(agg) ?? 48_000
                var proc: AudioDeviceIOProcID?
                AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil) { now, input, inTime, _, _ in
                    let l = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                    guard l.count > 0, let p = l[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                    let c = Int(l[0].mNumberChannels), n = Int(l[0].mDataByteSize) / 4 / max(c, 1)
                    for f in 0..<n {
                        if abs(p[f * c]) > 0.03 { if hits.gap > 10_000 { hits.list.append((inTime.pointee.mHostTime, now.pointee.mHostTime, f)) }; hits.gap = 0 } else { hits.gap += 1 }
                    }
                }
                AudioDeviceStart(agg, proc)
                try? await Task.sleep(for: .seconds(4))
                if let proc { AudioDeviceStop(agg, proc); AudioDeviceDestroyIOProcID(agg, proc) }
                AudioHardwareDestroyAggregateDevice(agg)
                // Segundo valor: o instante em que o app recebeu o clique.
                for h in hits.list.dropFirst() { log += "\(name) \(Double(h.0) / ticks + Double(h.2) / rate) \(Double(h.1) / ticks)\n" }
                if hits.list.isEmpty { log += "\(name) sem-cliques\n" }
            }
            AudioHardwareDestroyProcessTap(tap)
        }
        SpatialAudio.shared.enabled = was.0; EqualizerStore.shared.enabled = was.1
        try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-pulse-test.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    static func run(_ a: String, _ b: String) async {
        let eq = EqualizerStore.shared, sp = SpatialAudio.shared
        let was = (eq.enabled, eq.onlyApps, eq.chosenApps), wasSpatial = sp.enabled, wasBuffer = eq.engine.bufferFrames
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
                    log += String(format: "buffer pedido %d, em uso %d, volta %d, %@: %@ | medido pelo app: %.1f ms | %@\n", Int(buffer), Int(eq.engine.appliedBufferFrames ?? 0),
                                  round, only ? "só A" : "sistema", r, eq.engine.measuredDelayMs ?? -1, "\(eq.engine.status)")
                }
            }
        }
        eq.engine.bufferFrames = wasBuffer
        eq.enabled = was.0; eq.onlyApps = was.1; eq.chosenApps = was.2; sp.enabled = wasSpatial
        try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-latency-test.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
