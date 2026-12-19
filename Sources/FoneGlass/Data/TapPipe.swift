import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

/// Captura o som de alguns apps e o devolve, processado, à mesma saída, com o menor atraso
/// possível. Usado pelo equalizador e pelo áudio espacial.
///
/// A captura e a saída são dois dispositivos separados, ligados por um buffer circular na
/// memória. Num dispositivo só (tap + saída no mesmo agregado), o macOS alinha a captura ao
/// instante em que o som é *ouvido*: ela chega atrasada pela latência inteira da saída, que
/// num fone Bluetooth passa de 150 ms e contaria duas vezes. O tap é preso à saída, então os
/// dois lados andam no mesmo relógio, na mesma taxa: nada é convertido nem reamostrado.
///
/// Se a saída não aceitar esse arranjo (várias correntes de áudio, por exemplo), usa o de um
/// dispositivo só, com o atraso maior.
@MainActor
final class TapPipe {
    enum Failure: Error { case tap(OSStatus), device(OSStatus), start(OSStatus) }
    typealias Render = @Sendable (UnsafePointer<AudioBufferList>, UnsafeMutablePointer<AudioBufferList>) -> Void

    let sampleRate: Double
    /// Buffer que a saída aceitou.
    private(set) var bufferFrames: UInt32?
    /// Captura e saída separadas (o arranjo de menor atraso).
    let direct: Bool
    let ring: TapRing

    private var taps: [(id: AudioObjectID, description: CATapDescription)] = []
    private var capture = AudioObjectID(kAudioObjectUnknown)
    private var captureProc: AudioDeviceIOProcID?
    private var output = AudioObjectID(kAudioObjectUnknown)
    private var outputProc: AudioDeviceIOProcID?
    private let outputLatency: Double

    /// Atraso somado ao som (ms), medido a cada ciclo pelos horários do Core Audio.
    var delayMs: Double? {
        let ms = ring.delayMs.pointee
        guard ms > 0 else { return nil }
        return direct ? ms : ms + outputLatency * 1000
    }

    /// Cada lista de processos vira um tap, entregue como um buffer separado ao `render`.
    /// `excluding`: o tap captura tudo menos os processos da (única) lista.
    static func open(name: String, processes: [[AudioObjectID]], excluding: Bool = false,
                     device: AudioObjectID, uid: String, frames: UInt32, render: @escaping Render) throws -> TapPipe {
        if CA.streamCount(device) == 1,
           let pipe = try? TapPipe(direct: true, name: name, processes: processes, excluding: excluding,
                                   device: device, uid: uid, frames: frames, render: render) { return pipe }
        return try TapPipe(direct: false, name: name, processes: processes, excluding: excluding,
                           device: device, uid: uid, frames: frames, render: render)
    }

    private init(direct: Bool, name: String, processes: [[AudioObjectID]], excluding: Bool,
                 device: AudioObjectID, uid: String, frames: UInt32, render: @escaping Render) throws {
        self.direct = direct
        let deviceRate = CA.nominalSampleRate(device) ?? 48_000
        sampleRate = deviceRate
        outputLatency = Double(CA.outputLatencyFrames(device)) / deviceRate
        ring = TapRing(taps: processes.count, rate: deviceRate)
        do {
            for list in processes {
                let d: CATapDescription
                switch (direct, excluding) {
                case (true, true): d = CATapDescription(excludingProcesses: list, deviceUID: uid, stream: 0)
                case (true, false): d = CATapDescription(processes: list, deviceUID: uid, stream: 0)
                case (false, true): d = CATapDescription(stereoGlobalTapButExcludeProcesses: list)
                case (false, false): d = CATapDescription(stereoMixdownOfProcesses: list)
                }
                d.uuid = UUID()
                d.name = name
                d.isPrivate = true
                d.muteBehavior = .mutedWhenTapped
                var id = AudioObjectID(kAudioObjectUnknown)
                let err = AudioHardwareCreateProcessTap(d, &id)
                guard err == noErr else { throw Failure.tap(err) }
                taps.append((id, d))
            }
            let tapList = taps.map { [kAudioSubTapDriftCompensationKey: !direct,
                                      kAudioSubTapUIDKey: $0.description.uuid.uuidString] as [String: Any] }
            let outputParts: [String: Any] = [kAudioAggregateDeviceMainSubDeviceKey: uid,
                                              kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]]]
            let ring = self.ring
            if direct {
                // Um agregado só com a saída (em vez da saída direto): o equalizador e o áudio
                // espacial tocam ao mesmo tempo e cada um tem o seu tamanho de buffer.
                output = try Self.aggregate(name, outputParts)
                capture = try Self.aggregate(name + " Tap", [kAudioAggregateDeviceTapListKey: tapList,
                                                             kAudioAggregateDeviceTapAutoStartKey: false])
                // Captura em pedaços pequenos: é parte do atraso.
                CA.setBuffer(capture, frames: min(max(frames, 32), 128))
                var err = AudioDeviceCreateIOProcIDWithBlock(&captureProc, capture, nil) { _, input, time, _, _ in
                    ring.write(input, time: time.pointee)
                }
                guard err == noErr else { throw Failure.start(err) }
                err = AudioDeviceCreateIOProcIDWithBlock(&outputProc, output, nil) { _, _, _, out, time in
                    ring.read(into: out, time: time.pointee, render: render)
                }
                guard err == noErr else { throw Failure.start(err) }
            } else {
                output = try Self.aggregate(name, outputParts.merging([kAudioAggregateDeviceTapListKey: tapList,
                                                                       kAudioAggregateDeviceTapAutoStartKey: true]) { a, _ in a })
                let err = AudioDeviceCreateIOProcIDWithBlock(&outputProc, output, nil) { _, input, inTime, out, outTime in
                    ring.delayMs.pointee = (outTime.pointee.mSampleTime - inTime.pointee.mSampleTime) / deviceRate * 1000
                    render(input, out)
                }
                guard err == noErr else { throw Failure.start(err) }
            }
            setBuffer(frames)
            if direct {
                let err = AudioDeviceStart(capture, captureProc)
                guard err == noErr else { throw Failure.start(err) }
            }
            let err = AudioDeviceStart(output, outputProc)
            guard err == noErr else { throw Failure.start(err) }
        } catch {
            close()
            throw error
        }
    }

    /// Troca o tamanho do buffer da saída, também com o som tocando.
    func setBuffer(_ frames: UInt32) {
        bufferFrames = CA.setBuffer(output, frames: frames)
        ring.realign.store(true, ordering: .releasing)
    }

    /// Troca os processos de cada tap sem desmontar. false = o sistema recusou.
    func update(_ processes: [[AudioObjectID]]) -> Bool {
        guard processes.count == taps.count else { return false }
        for (tap, list) in zip(taps, processes) {
            tap.description.processes = list
            guard CA.updateTap(tap.id, tap.description) else { return false }
        }
        return true
    }

    func close() {
        for (device, proc) in [(output, outputProc), (capture, captureProc)] where device != kAudioObjectUnknown {
            if let proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        outputProc = nil
        captureProc = nil
        output = AudioObjectID(kAudioObjectUnknown)
        capture = AudioObjectID(kAudioObjectUnknown)
        // Só depois de parar tudo: com o tap vivo, o som original continua mudo.
        for tap in taps { AudioHardwareDestroyProcessTap(tap.id) }
        taps = []
    }

    private static func aggregate(_ name: String, _ parts: [String: Any]) throws -> AudioObjectID {
        var description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: "app.foneglass.pipe." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
        ]
        description.merge(parts) { _, new in new }
        var id = AudioObjectID(kAudioObjectUnknown)
        let err = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
        guard err == noErr else { throw Failure.device(err) }
        return id
    }
}

/// Buffer circular entre a thread de captura (escreve) e a de saída (lê). Não aloca memória
/// nem espera trava. As posições vêm dos contadores de amostras dos dois dispositivos: se um
/// lado pular um ciclo, o outro continua alinhado, em vez de o atraso crescer.
final class TapRing: @unchecked Sendable {
    static let capacity = 16_384          // ~340 ms a 48 kHz
    static let maxChannels = 8
    static let maxFrames = 4_096

    private let taps: Int
    private let rate: Double
    private let ticksPerSecond: Double
    private let storage: [UnsafeMutablePointer<Float>]       // um por tap, intercalado
    private let channels: UnsafeMutablePointer<Int>          // canais de cada tap
    private let scratch: UnsafeMutableAudioBufferListPointer

    /// Fim do que já foi escrito. 0 = nada ainda.
    private let written = Atomic<Int>(0)
    /// Horário (host) em que a posição 0 sairia no original, para medir o atraso.
    private let originHost = Atomic<UInt64>(0)
    /// Pede para refazer o alinhamento (o buffer da saída mudou).
    let realign = Atomic<Bool>(false)
    /// Vezes em que faltou som na hora de tocar.
    let underruns = Atomic<Int>(0)
    let delayMs = UnsafeMutablePointer<Double>.allocate(capacity: 1)

    // Só a thread de captura.
    private var inputBase: Double?
    // Só a thread de saída.
    private var outputBase = 0.0
    private var offset = 0
    private var primed = false
    private var stalled = 0
    private var lastWritten = 0
    private var fade: Float = 0
    /// Folga além do pedaço capturado; cresce se faltar som.
    private var margin: Int
    private let chunk = Atomic<Int>(128)

    init(taps: Int, rate: Double) {
        self.taps = taps
        self.rate = rate
        margin = Int(rate * 0.002)
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        ticksPerSecond = 1e9 * Double(tb.denom) / Double(tb.numer)
        storage = (0..<taps).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity * Self.maxChannels)
            p.initialize(repeating: 0, count: Self.capacity * Self.maxChannels)
            return p
        }
        channels = .allocate(capacity: taps)
        channels.initialize(repeating: 2, count: taps)
        scratch = AudioBufferList.allocate(maximumBuffers: taps)
        for i in 0..<taps {
            scratch[i] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 0,
                                     mData: UnsafeMutableRawPointer.allocate(byteCount: Self.maxFrames * Self.maxChannels * 4, alignment: 16))
        }
        delayMs.initialize(to: 0)
    }

    deinit {
        storage.forEach { $0.deallocate() }
        for b in scratch { b.mData?.deallocate() }
        free(scratch.unsafeMutablePointer)
        channels.deallocate()
        delayMs.deallocate()
    }

    // MARK: Captura

    func write(_ input: UnsafePointer<AudioBufferList>, time: AudioTimeStamp) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard list.count >= taps, let first = list.first, first.mNumberChannels > 0 else { return }
        let frames = Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels))
        guard frames > 0, frames <= Self.maxFrames else { return }
        let base = inputBase ?? time.mSampleTime
        inputBase = base
        var position = Int((time.mSampleTime - base).rounded())
        let end = written.load(ordering: .relaxed)
        if position < end || position - end > Self.capacity / 2 {
            // O contador recomeçou: segue de onde estava.
            inputBase = time.mSampleTime - Double(end)
            position = end
        }
        // Ciclos pulados viram silêncio, para não repetir som velho.
        if position > end { for t in 0..<taps { fill(t, from: end, count: position - end, source: nil, stride: 0) } }
        for t in 0..<taps {
            let nc = Int(list[t].mNumberChannels)
            channels[t] = min(nc, Self.maxChannels)
            fill(t, from: position, count: frames, source: list[t].mData?.assumingMemoryBound(to: Float.self), stride: nc)
        }
        chunk.store(frames, ordering: .relaxed)
        if time.mFlags.contains(.hostTimeValid) {
            originHost.store(time.mHostTime &- UInt64(Double(position) / rate * ticksPerSecond), ordering: .relaxed)
        }
        written.store(position + frames, ordering: .releasing)
    }

    private func fill(_ tap: Int, from position: Int, count: Int, source: UnsafeMutablePointer<Float>?, stride: Int) {
        let nc = channels[tap], dest = storage[tap]
        for f in 0..<count {
            let at = ((position + f) & (Self.capacity - 1)) * nc
            for c in 0..<nc { dest[at + c] = source.map { $0[f * stride + c] } ?? 0 }
        }
    }

    // MARK: Saída

    func read(into output: UnsafeMutablePointer<AudioBufferList>, time: AudioTimeStamp, render: TapPipe.Render) {
        let out = UnsafeMutableAudioBufferListPointer(output)
        guard let first = out.first(where: { $0.mNumberChannels > 0 }) else { return }
        let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), Self.maxFrames)
        let end = written.load(ordering: .acquiring)
        if realign.exchange(false, ordering: .acquiring) { primed = false }

        // A captura parou de escrever: espera ela voltar e alinha de novo.
        stalled = end == lastWritten ? stalled + frames : 0
        lastWritten = end
        if stalled > Int(rate * 0.1) { primed = false }

        if !primed {
            let start = end - frames - chunk.load(ordering: .relaxed) - margin
            if start >= 0, stalled == 0 {
                outputBase = time.mSampleTime
                offset = start
                primed = true
                fade = 0
            }
        }
        var position = Int((time.mSampleTime - outputBase).rounded()) + offset
        if primed, position < 0 || position > end || end - position > Self.capacity / 2 {
            primed = false          // o contador da saída recomeçou ou saltou
        }
        if primed, position + frames > end, stalled <= frames + 4 * chunk.load(ordering: .relaxed) {
            // Faltou som: recua o ponto de leitura e passa a ter mais folga.
            underruns.add(1, ordering: .relaxed)
            margin = min(margin + 64, Int(rate * 0.03))
            let back = position + frames - end + 64
            offset -= back
            position -= back
            fade = 0
            if position < 0 { primed = false }
        }
        guard primed else {
            for t in 0..<taps { prepare(t, frames) ; memset(scratch[t].mData, 0, Int(scratch[t].mDataByteSize)) }
            render(UnsafePointer(scratch.unsafePointer), output)
            return
        }
        let available = max(0, min(frames, end - position))
        for t in 0..<taps {
            prepare(t, frames)
            let nc = channels[t], source = storage[t]
            guard let d = scratch[t].mData?.assumingMemoryBound(to: Float.self) else { continue }
            var gain = fade
            let step = Float(1 / (0.005 * rate))        // 5 ms, para entrar sem estalo
            for f in 0..<frames {
                let at = ((position + f) & (Self.capacity - 1)) * nc
                for c in 0..<nc { d[f * nc + c] = f < available ? source[at + c] * gain : 0 }
                if gain < 1 { gain = min(1, gain + step) }
            }
            if t == taps - 1 { fade = gain }
        }
        let origin = originHost.load(ordering: .relaxed)
        if origin != 0, time.mFlags.contains(.hostTimeValid) {
            let original = Double(origin) / ticksPerSecond + Double(position) / rate
            delayMs.pointee = (Double(time.mHostTime) / ticksPerSecond - original) * 1000
        }
        render(UnsafePointer(scratch.unsafePointer), output)
    }

    private func prepare(_ tap: Int, _ frames: Int) {
        scratch[tap].mNumberChannels = UInt32(channels[tap])
        scratch[tap].mDataByteSize = UInt32(frames * channels[tap] * 4)
    }
}
