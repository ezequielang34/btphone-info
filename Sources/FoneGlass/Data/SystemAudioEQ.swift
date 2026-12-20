import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import Observation
import os

/// Equalizador aplicado a todo o áudio do Mac, ou só aos apps escolhidos.
///
/// Usa um *process tap* do Core Audio (macOS 14.2+): captura a mistura de todos
/// os apps (ou só a dos escolhidos), silencia a saída original enquanto captura e devolve o som, já
/// filtrado, para a saída atual (o fone) por um dispositivo agregado privado.
/// Nada é gravado: as amostras passam só pela memória, a cada ciclo de áudio.
@MainActor
@Observable
final class SystemAudioEQ {
    enum Status: Equatable {
        case off
        case requestingPermission
        case denied
        /// Só nos apps escolhidos, e nenhum deles tem som aberto agora.
        case waiting
        /// `apps`: quantos apps passam pelo equalizador; nil = o sistema todo.
        case running(output: String, apps: Int?)
        case failed(String)
    }

    private(set) var status: Status = .off

    /// Apps que passam pelo equalizador (identificadores de bundle). nil = o sistema todo.
    private(set) var scope: Set<String>?

    /// Tamanhos de buffer oferecidos na aba Perfil (amostras por ciclo de áudio).
    static let bufferChoices: [UInt32] = [32, 64, 128, 256, 512, 1024]

    /// Buffer escolhido pelo usuário. Menor = menos atraso; maior = mais folga contra falhas no som.
    var bufferFrames: UInt32 = {
        let saved = UInt32(UserDefaults.standard.integer(forKey: "eqBufferFrames"))
        return SystemAudioEQ.bufferChoices.contains(saved) ? saved : 64
    }() {
        didSet {
            UserDefaults.standard.set(Int(bufferFrames), forKey: "eqBufferFrames")
            applyBuffer()
        }
    }

    /// O que a saída aceitou de fato (o Bluetooth, por exemplo, não desce de 256). nil = desligado.
    private(set) var appliedBufferFrames: UInt32?
    /// Taxa da saída em uso, para converter amostras em milissegundos.
    private(set) var currentSampleRate = 48_000.0
    /// Atraso real que o equalizador adiciona: o horário em que cada amostra sai menos o
    /// horário em que ela sairia sem ele. Medido a cada ciclo de áudio.
    private(set) var measuredDelayMs: Double?
    @ObservationIgnored private var delayTimer: Timer?

    @ObservationIgnored let render = EQRenderState()
    @ObservationIgnored private(set) var pipe: TapPipe?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var bands: [EQBand] = []
    @ObservationIgnored private var parametric = false
    @ObservationIgnored private var preamp = 0.0
    @ObservationIgnored private var sampleRate = 48_000.0
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    /// Processos do tap montado: os excluídos (sistema todo) ou os capturados (apps).
    @ObservationIgnored private var builtProcesses: [AudioObjectID] = []
    @ObservationIgnored private var processesTask: Task<Void, Never>?
    /// Avisa quando a taxa da saída muda (pelo BTPhone Info ou pela Configuração de Áudio e MIDI).
    @ObservationIgnored private var rateListener: (device: AudioObjectID, block: AudioObjectPropertyListenerBlock)?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.teardown() }
        }
    }

    /// O equalizador deve estar rodando (mesmo que ainda esperando permissão ou remontando).
    var isActive: Bool { wanted }

    func update(bands: [EQBand], parametric: Bool, preamp: Double) {
        self.bands = bands
        self.parametric = parametric
        self.preamp = preamp
        pushCoefficients()
    }

    /// Troca entre o sistema todo (nil) e só os apps escolhidos.
    func setScope(_ new: Set<String>?) {
        guard new != scope else { return }
        let kindChanged = (new == nil) != (scope == nil)
        scope = new
        SpatialAudio.shared.equalizerScopeChanged(self)
        guard wanted, status != .denied, status != .requestingPermission else { return }
        // Outro tipo de captura precisa de um tap novo; outra lista de apps, não.
        if kindChanged { build() } else { processesChanged() }
    }

    /// Este processo de áudio passa pelo equalizador?
    func covers(_ process: AudioObjectID) -> Bool {
        guard let scope else { return true }
        return SpatialAudio.appID(of: process).map(scope.contains) ?? false
    }

    /// Processos para o tap. Sistema todo: os que ficam de fora. Apps: os capturados.
    private func tapProcesses() -> [AudioObjectID] {
        // Os apps que estão no áudio espacial sempre ficam de fora: o som deles já chega ao
        // fone por lá (com este equalizador aplicado), e tocariam duas vezes.
        let spatial = SpatialAudio.shared.tappedProcesses
        if let scope { return SpatialAudio.processes(for: scope).filter { !spatial.contains($0) } }
        // O próprio app fica de fora: senão o tap capturaria (e silenciaria) o som que
        // o equalizador devolve ao fone.
        let own = CA.processObject(pid: getpid())
        return (own == kAudioObjectUnknown ? [] : [own]) + spatial
    }

    private func runningStatus(output: String) -> Status {
        guard scope != nil else { return .running(output: output, apps: nil) }
        let apps = Set(builtProcesses.compactMap { SpatialAudio.appID(of: $0) }).count
        return apps == 0 ? .waiting : .running(output: output, apps: apps)
    }

    func start() {
        wanted = true
        installOutputListener()
        switch AudioCapturePermission.preflight() {
        case .authorized:
            build()
        case .denied:
            status = .denied
        case .unknown:
            status = .requestingPermission
            AudioCapturePermission.request { granted in
                Task { @MainActor [weak self] in
                    guard let self, self.wanted else { return }
                    if granted { self.build() } else { self.status = .denied }
                }
            }
        }
    }

    func stop() {
        wanted = false
        rebuildTask?.cancel()
        processesTask?.cancel()
        teardown()
        status = .off
        SpatialAudio.shared.syncEqualizer(from: self)
    }

    // MARK: Montagem

    private func build() {
        dlog("eq build")
        teardown()
        guard wanted else { return }
        let output = CA.defaultOutputDevice()
        guard output != kAudioObjectUnknown, let outputUID = CA.string(output, kAudioDevicePropertyDeviceUID) else {
            status = .failed(L("Nenhuma saída de áudio encontrada."))
            return
        }
        let outputName = CA.string(output, kAudioObjectPropertyName) ?? L("Saída atual")

        let processes = tapProcesses()
        builtProcesses = processes
        if scope != nil, processes.isEmpty {
            status = .waiting
            return
        }
        // Latência: o filtro em si não atrasa nada (biquads, amostra a amostra); o atraso vem
        // da captura e do buffer da saída, que o usuário escolhe na aba Perfil. Saídas
        // Bluetooth não descem de 256 quadros.
        sampleRate = CA.nominalSampleRate(output) ?? 48_000
        currentSampleRate = sampleRate
        render.reset()
        pushCoefficients()
        let render = self.render
        do {
            pipe = try TapPipe.open(name: "BTPhone Info EQ", processes: [processes], excluding: scope == nil,
                                    device: output, uid: outputUID, frames: bufferFrames) { input, output in
                render.process(input: input, output: output)
            }
        } catch TapPipe.Failure.tap(let err) {
            return fail(L("Não foi possível capturar o áudio do sistema"), err)
        } catch TapPipe.Failure.device(let err) {
            return fail(L("Não foi possível criar a saída do equalizador"), err)
        } catch TapPipe.Failure.start(let err) {
            return fail(L("Não foi possível iniciar o equalizador"), err)
        } catch { return fail(L("Não foi possível iniciar o equalizador"), -1) }
        appliedBufferFrames = pipe?.bufferFrames
        status = runningStatus(output: outputName)
        watchRate(of: output)
        delayTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let ms = self.pipe?.delayMs
                if ms.map({ ($0 * 10).rounded() }) != self.measuredDelayMs.map({ ($0 * 10).rounded() }) { self.measuredDelayMs = ms }
            }
        }

        #if DEBUG
        let info = "direto=\(pipe?.direct ?? false) rate=\(sampleRate) perm=\(AudioCapturePermission.preflight())\n"
        try? info.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-eq.txt", atomically: true, encoding: .utf8)
        Task { @MainActor [render] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(1))
                let l = "calls=\(render.debugCalls) in=\(render.debugInChannels) out=\(render.debugOutChannels) frames=\(render.debugFrames) inPeak=\(render.debugInPeak) outPeak=\(render.debugOutPeak)\n"
                render.debugInPeak = 0; render.debugOutPeak = 0
                if let h = FileHandle(forWritingAtPath: NSHomeDirectory() + "/Library/Caches/btphone-eq.txt") { h.seekToEndOfFile(); h.write(Data(l.utf8)); try? h.close() }
            }
        }
        #endif
    }

    /// Aplica o buffer escolhido ao dispositivo do equalizador (também com ele tocando).
    private func applyBuffer() {
        guard let pipe else { appliedBufferFrames = nil; return }
        pipe.setBuffer(bufferFrames)
        appliedBufferFrames = pipe.bufferFrames
    }

    private func fail(_ message: String, _ err: OSStatus) {
        teardown()
        status = .failed("\(message) (\(err)).")
    }

    private func teardown() {
        if let (device, block) = rateListener {
            var address = Self.rateAddress
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, block)
            rateListener = nil
        }
        pipe?.close()
        pipe = nil
        delayTimer?.invalidate()
        delayTimer = nil
        measuredDelayMs = nil
        appliedBufferFrames = nil
    }

    private func pushCoefficients() {
        render.set(coefficients: currentCoefficients, preampGain: currentPreampGain)
        SpatialAudio.shared.syncEqualizer(from: self)
    }

    var currentCoefficients: [BiquadCoefficients] {
        EQ.effective(bands, parametric: parametric, sampleRate: sampleRate).map { BiquadCoefficients(band: $0, sampleRate: sampleRate) }
    }
    var currentPreampGain: Double { pow(10, preamp / 20) }

    /// Os processos do tap mudaram: o áudio espacial passou a capturar (ou soltou) apps,
    /// um app escolhido abriu ou fechou o som, ou a escolha de apps mudou.
    func processesChanged() {
        guard wanted, status != .denied, status != .requestingPermission else { return }
        let now = tapProcesses()
        guard now != builtProcesses else { return }
        dlog("eq processes \(builtProcesses) -> \(now)")
        // Rodando: só troca a lista, sem desmontar (sem corte e sem o som tocar em dobro
        // enquanto remonta).
        if let pipe {
            if pipe.update([now]) {
                builtProcesses = now
                dlog("eq updateTap ok")
                if scope != nil {
                    status = runningStatus(output: CA.string(CA.defaultOutputDevice(), kAudioObjectPropertyName) ?? L("Saída atual"))
                }
                return
            }
        }
        if status == .waiting { build() } else { scheduleRebuild() }
    }

    /// Ao trocar de saída (fone conectou, desconectou ou outro foi escolhido), remonta na nova.
    private func installOutputListener() {
        guard !listening else { return }
        listening = true
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
        // Só nos apps escolhidos: um deles abriu ou fechou o som.
        address.mSelector = kAudioHardwarePropertyProcessObjectList
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.processListChanged() }
        }
    }

    private func processListChanged() {
        guard wanted, scope != nil else { return }
        processesTask?.cancel()
        processesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled, self.scope != nil else { return }
            self.processesChanged()
        }
    }

    private static var rateAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Os filtros são calculados para a taxa da saída; se ela mudar, remonta.
    private func watchRate(of device: AudioObjectID) {
        var address = Self.rateAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let rate = CA.nominalSampleRate(device), rate != self.sampleRate else { return }
                self.scheduleRebuild()
            }
        }
        if AudioObjectAddPropertyListenerBlock(device, &address, .main, block) == noErr {
            rateListener = (device, block)
        }
    }

    private func scheduleRebuild() {
        guard wanted, status != .denied else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled, self.wanted else { return }
            self.build()
        }
    }
}

// MARK: - Processamento em tempo real

/// Coeficientes e estado dos filtros, usados pela thread de áudio.
/// A thread de áudio nunca espera a trava: se ela estiver ocupada, usa os
/// coeficientes do ciclo anterior. Nada aqui aloca memória durante o processamento.
final class EQRenderState: @unchecked Sendable {
    static let maxBands = 32
    static let maxChannels = 16

    private struct Shared {
        var coefficients: [Float] = Array(repeating: 0, count: EQRenderState.maxBands * 5)
        var bandCount = 0
        var preamp: Float = 1
        var version: UInt64 = 0
        var resetVersion: UInt64 = 0
    }

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    // Só a thread de áudio mexe nestes.
    private let active = UnsafeMutablePointer<Float>.allocate(capacity: EQRenderState.maxBands * 5)
    private let state = UnsafeMutablePointer<Float>.allocate(capacity: EQRenderState.maxChannels * EQRenderState.maxBands * 2)
    private var activeBands = 0
    private var activePreamp: Float = 1
    private var activeVersion: UInt64 = 0
    private var activeReset: UInt64 = 0
    #if DEBUG
    var debugCalls = 0, debugInChannels = 0, debugOutChannels = 0
    var debugInPeak: Float = 0, debugOutPeak: Float = 0, debugFrames = 0
    #endif

    init() {
        active.initialize(repeating: 0, count: Self.maxBands * 5)
        state.initialize(repeating: 0, count: Self.maxChannels * Self.maxBands * 2)
    }

    deinit {
        active.deallocate()
        state.deallocate()
    }

    func set(coefficients: [BiquadCoefficients], preampGain: Double) {
        shared.withLock { s in
            let n = min(coefficients.count, Self.maxBands)
            for (i, c) in coefficients.prefix(n).enumerated() {
                s.coefficients[i * 5 + 0] = Float(c.b0)
                s.coefficients[i * 5 + 1] = Float(c.b1)
                s.coefficients[i * 5 + 2] = Float(c.b2)
                s.coefficients[i * 5 + 3] = Float(c.a1)
                s.coefficients[i * 5 + 4] = Float(c.a2)
            }
            s.bandCount = n
            s.preamp = Float(preampGain)
            s.version &+= 1
        }
    }

    /// Zera o estado dos filtros (ao remontar o dispositivo).
    func reset() {
        shared.withLock { $0.resetVersion &+= 1 }
    }

    func process(input: UnsafePointer<AudioBufferList>?, output: UnsafeMutablePointer<AudioBufferList>) {
        syncCoefficients()
        let outList = UnsafeMutableAudioBufferListPointer(output)
        guard let input else { silence(outList); return }
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))

        var inChannels = 0
        for b in inList { inChannels += Int(b.mNumberChannels) }
        #if DEBUG
        debugCalls += 1
        debugInChannels = inChannels
        var oc = 0; for b in outList { oc += Int(b.mNumberChannels) }; debugOutChannels = oc
        if let (p, s, n) = channel(0, in: inList) { for f in 0..<n { debugInPeak = max(debugInPeak, abs(p[f * s])) }; debugFrames = n }
        #endif
        guard inChannels > 0 else { silence(outList); return }

        var outChannel = 0
        for ob in outList {
            let nc = Int(ob.mNumberChannels)
            guard nc > 0, let outData = ob.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let frames = Int(ob.mDataByteSize) / (MemoryLayout<Float>.size * nc)
            for c in 0..<nc {
                defer { outChannel += 1 }
                // Fonte: o canal de mesmo número na captura (ou o último, se a captura tiver menos).
                guard let (src, srcStride, srcFrames) = channel(min(outChannel, inChannels - 1), in: inList) else {
                    for f in 0..<frames { outData[f * nc + c] = 0 }
                    continue
                }
                let n = min(frames, srcFrames)
                let z = state + min(outChannel, Self.maxChannels - 1) * Self.maxBands * 2
                for f in 0..<n {
                    var x = src[f * srcStride] * activePreamp
                    var k = 0
                    while k < activeBands {
                        let co = active + k * 5
                        let y = co[0] * x + z[k * 2]
                        z[k * 2] = co[1] * x - co[3] * y + z[k * 2 + 1]
                        z[k * 2 + 1] = co[2] * x - co[4] * y
                        x = y
                        k += 1
                    }
                    outData[f * nc + c] = min(max(x, -1), 1)
                    #if DEBUG
                    debugOutPeak = max(debugOutPeak, abs(x))
                    #endif
                }
                for f in n..<frames { outData[f * nc + c] = 0 }
            }
        }
    }

    private func syncCoefficients() {
        let snapshot: (UInt64, UInt64)? = shared.withLockIfAvailable { s in
            if s.version != activeVersion {
                for i in 0..<(s.bandCount * 5) { active[i] = s.coefficients[i] }
                activeBands = s.bandCount
                activePreamp = s.preamp
            }
            return (s.version, s.resetVersion)
        }
        guard let (version, resetVersion) = snapshot else { return }
        activeVersion = version
        if resetVersion != activeReset {
            activeReset = resetVersion
            state.update(repeating: 0, count: Self.maxChannels * Self.maxBands * 2)
        }
    }

    /// Ponteiro, passo entre amostras e número de quadros do canal global `index`.
    private func channel(_ index: Int, in list: UnsafeMutableAudioBufferListPointer) -> (UnsafeMutablePointer<Float>, Int, Int)? {
        var base = 0
        for b in list {
            let nc = Int(b.mNumberChannels)
            if index < base + nc {
                guard let data = b.mData?.assumingMemoryBound(to: Float.self) else { return nil }
                return (data + (index - base), nc, Int(b.mDataByteSize) / (MemoryLayout<Float>.size * nc))
            }
            base += nc
        }
        return nil
    }

    private func silence(_ list: UnsafeMutableAudioBufferListPointer) {
        for b in list { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
    }
}

// MARK: - Permissão de captura de áudio do sistema

/// Consulta a permissão "Gravação de Áudio do Sistema" antes de criar o tap: sem
/// ela o tap recebe silêncio, e o áudio do Mac ficaria mudo. Usa as funções do
/// framework TCC (as mesmas que o macOS usa para mostrar o pedido).
enum AudioCapturePermission {
    enum State { case authorized, denied, unknown }

    nonisolated(unsafe) private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static func preflight() -> State {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        typealias Fn = @convention(c) (CFString, CFDictionary?) -> Int
        switch unsafeBitCast(sym, to: Fn.self)(service, nil) {
        case 0: return .authorized
        case 1: return .denied
        default: return .unknown
        }
    }

    static func request(_ done: @escaping @Sendable (Bool) -> Void) {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else { done(true); return }
        typealias Fn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        unsafeBitCast(sym, to: Fn.self)(service, nil) { granted in done(granted) }
    }
}

// MARK: - Auxiliares do Core Audio

enum CA {
    /// Quantas correntes de áudio a saída tem (quase sempre uma).
    static func streamCount(_ device: AudioObjectID) -> Int {
        streams(device).count
    }

    private static func streams(_ device: AudioObjectID) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    /// Latência da saída (dispositivo + corrente), em quadros.
    static func outputLatencyFrames(_ device: AudioObjectID) -> UInt32 {
        func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        return read(device, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput)
            + (streams(device).first.map { read($0, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal) } ?? 0)
    }

    /// Troca a descrição (a lista de processos) de um tap que já está rodando, sem cortar
    /// o som. false = o sistema recusou; aí é preciso recriar o tap.
    static func updateTap(_ tap: AudioObjectID, _ description: CATapDescription) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyDescription,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var ref = Unmanaged.passUnretained(description).toOpaque()
        return AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &ref) == noErr
    }

    static func defaultOutputDevice() -> AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    /// Objeto de áudio do processo (para excluí-lo do tap).
    static func processObject(pid: pid_t) -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                   UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return object
    }

    /// Pede `frames` quadros por ciclo (limitado à faixa que o dispositivo aceita) e
    /// devolve o tamanho que ficou valendo.
    @discardableResult
    static func setBuffer(_ device: AudioObjectID, frames wanted: UInt32) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSizeRange,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        var frames = wanted
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &range) == noErr {
            frames = min(max(frames, UInt32(range.mMinimum.rounded(.up))), UInt32(range.mMaximum))
        }
        address.mSelector = kAudioDevicePropertyBufferFrameSize
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
        var actual: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &actual) == noErr else { return nil }
        return actual
    }

    static func nominalSampleRate(_ object: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &rate) == noErr, rate > 0 else { return nil }
        return rate
    }
}
