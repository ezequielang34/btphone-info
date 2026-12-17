import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import Observation
import os

/// Áudio espacial em qualquer app.
///
/// O macOS só oferece áudio espacial nos apps que o suportam (Apple Music, Safari com
/// alguns sites...). Aqui o som dos apps escolhidos é capturado por um *process tap*
/// (o original fica mudo enquanto isso), passa pelo misturador espacial da própria Apple
/// (`AUSpatialMixer`, o mesmo motor do "estéreo espacializado") e volta para a saída
/// atual. O misturador faz o rastreamento de cabeça sozinho, com os sensores dos AirPods.
/// Nada é gravado: as amostras passam só pela memória, a cada ciclo de áudio.
@MainActor
@Observable
final class SpatialAudio {
    static let shared = SpatialAudio()

    enum Status: Equatable {
        case off
        case requestingPermission
        case denied
        /// Ligado, mas nenhum app escolhido está tocando agora.
        case waiting
        case running(output: String, apps: Int)
        case failed(String)
    }

    /// Um app que toca (ou já tocou) som, para a lista da aba.
    struct AudioApp: Identifiable, Hashable {
        let id: String          // identificador do app (bundle)
        let name: String
        let playing: Bool
    }

    private(set) var status: Status = .off

    var enabled: Bool = UserDefaults.standard.bool(forKey: "spatialEnabled") {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: "spatialEnabled")
            enabled ? start() : stop()
        }
    }

    /// Apps escolhidos (identificadores de bundle).
    var chosenApps: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "spatialApps") ?? []) {
        didSet {
            guard chosenApps != oldValue else { return }
            UserDefaults.standard.set(Array(chosenApps).sorted(), forKey: "spatialApps")
            scheduleRebuild()
        }
    }

    /// Rastrear a cabeça: o som fica preso ao lugar enquanto a cabeça vira.
    /// Desligado, o som acompanha a cabeça ("fixo").
    var headTracking: Bool = UserDefaults.standard.object(forKey: "spatialHeadTracking") as? Bool ?? true {
        didSet {
            guard headTracking != oldValue else { return }
            UserDefaults.standard.set(headTracking, forKey: "spatialHeadTracking")
            applyHeadTracking()
        }
    }

    /// Apps com som agora e os escolhidos, para a lista da aba.
    private(set) var apps: [AudioApp] = []

    /// Processos de áudio sendo capturados agora (o equalizador deixa estes de fora).
    @ObservationIgnored private(set) var tappedProcesses: [AudioObjectID] = []

    @ObservationIgnored let render = SpatialRenderState()
    @ObservationIgnored private var tapID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var procID: AudioDeviceIOProcID?
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var appsTimer: Timer?
    @ObservationIgnored private var lastTargets: [AudioObjectID] = []

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.teardown() }
        }
        refreshApps()
        // Depois da abertura: o equalizador pode estar sendo criado agora e é consultado na montagem.
        Task { @MainActor [weak self] in
            guard let self, self.enabled else { return }
            self.start()
        }
    }

    func toggle(_ app: String) {
        if chosenApps.contains(app) { chosenApps.remove(app) } else { chosenApps.insert(app) }
    }

    // MARK: Ligar e desligar

    private func start() {
        installListeners()
        switch AudioCapturePermission.preflight() {
        case .authorized:
            build()
        case .denied:
            status = .denied
        case .unknown:
            status = .requestingPermission
            AudioCapturePermission.request { granted in
                Task { @MainActor [weak self] in
                    guard let self, self.enabled else { return }
                    if granted { self.build() } else { self.status = .denied }
                }
            }
        }
    }

    private func stop() {
        rebuildTask?.cancel()
        teardown()
        status = .off
        excludedProcessesChanged()
    }

    /// Lista os apps com som de tempo em tempo enquanto a aba está aberta.
    func setListVisible(_ visible: Bool) {
        appsTimer?.invalidate()
        appsTimer = nil
        guard visible else { return }
        refreshApps()
        appsTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshApps() }
        }
    }

    // MARK: Montagem

    private func build() {
        guard enabled else { return }
        let targets = Self.processes(for: chosenApps)
        // Nada mudou e já está rodando: não remonta (evita um corte no som).
        if targets == lastTargets, procID != nil, aggregateID != kAudioObjectUnknown { return }
        teardown()
        lastTargets = targets
        guard !targets.isEmpty else {
            status = .waiting
            excludedProcessesChanged()
            return
        }
        let output = CA.defaultOutputDevice()
        guard output != kAudioObjectUnknown, let outputUID = CA.string(output, kAudioDevicePropertyDeviceUID) else {
            status = .failed(L("Nenhuma saída de áudio encontrada."))
            return
        }
        let outputName = CA.string(output, kAudioObjectPropertyName) ?? L("Saída atual")

        let tap = CATapDescription(stereoMixdownOfProcesses: targets)
        tap.uuid = UUID()
        tap.name = "BTPhone Info Spatial"
        tap.isPrivate = true
        tap.muteBehavior = .mutedWhenTapped
        var newTap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(tap, &newTap)
        guard err == noErr else { return fail(L("Não foi possível capturar o som dos apps"), err) }
        tapID = newTap

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BTPhone Info Spatial",
            kAudioAggregateDeviceUIDKey: "app.foneglass.spatial." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: tap.uuid.uuidString]],
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate)
        guard err == noErr else { return fail(L("Não foi possível criar a saída do áudio espacial"), err) }
        aggregateID = newAggregate
        let rate = CA.nominalSampleRate(newAggregate) ?? 48_000
        CA.setBuffer(newAggregate, frames: 256)

        err = render.makeMixer(sampleRate: rate, headTracking: headTracking)
        guard err == noErr else { return fail(L("Não foi possível iniciar o misturador espacial"), err) }
        syncEqualizer(from: EqualizerStore.shared.engine)

        let render = self.render
        var newProc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&newProc, newAggregate, nil) { _, input, _, output, _ in
            render.process(input: input, output: output)
        }
        guard err == noErr, let newProc else { return fail(L("Não foi possível iniciar o áudio espacial"), err) }
        procID = newProc
        err = AudioDeviceStart(newAggregate, newProc)
        guard err == noErr else { return fail(L("Não foi possível iniciar o áudio espacial"), err) }

        tappedProcesses = targets
        status = .running(output: outputName, apps: Set(targets.compactMap { Self.appID(of: $0) }).count)
        excludedProcessesChanged()
    }

    private func fail(_ message: String, _ err: OSStatus) {
        teardown()
        status = .failed("\(message) (\(err)).")
        excludedProcessesChanged()
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        render.disposeMixer()
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        tappedProcesses = []
        lastTargets = []
    }

    private func applyHeadTracking() {
        guard render.setHeadTracking(headTracking) else { scheduleRebuild(); return }
    }

    /// O equalizador (se ligado) também passa no som espacializado, e deixa de capturar
    /// os apps que vêm para cá (senão eles tocariam duas vezes).
    private func excludedProcessesChanged() {
        let eq = EqualizerStore.shared.engine
        eq.excludedProcessesChanged()
        syncEqualizer(from: eq)
    }

    func syncEqualizer(from eq: SystemAudioEQ) {
        render.eq.set(coefficients: eq.currentCoefficients, preampGain: eq.currentPreampGain)
        render.eqEnabled = eq.isActive
    }

    // MARK: Avisos do sistema

    private func installListeners() {
        guard !listening else { return }
        listening = true
        let system = AudioObjectID(kAudioObjectSystemObject)
        // Saída nova (fone conectou ou outro foi escolhido): remonta nela.
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(system, &output, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.lastTargets = []
                self?.scheduleRebuild()
            }
        }
        // Um app abriu ou fechou o som (um processo de áudio novo): inclui ou tira da captura.
        var processes = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(system, &processes, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.refreshApps()
                self?.scheduleRebuild()
            }
        }
    }

    private func scheduleRebuild() {
        guard enabled, status != .denied else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled, self.enabled else { return }
            self.build()
        }
    }

    // MARK: Apps com som

    func refreshApps() {
        var playing: [String: Bool] = [:]
        for p in Self.processObjects() {
            guard let app = Self.appID(of: p) else { continue }
            playing[app] = (playing[app] ?? false) || Self.isRunningOutput(p)
        }
        for app in chosenApps where playing[app] == nil { playing[app] = false }
        let list = playing.map { AudioApp(id: $0.key, name: Self.appName($0.key), playing: $0.value) }
            .sorted { a, b in
                if a.playing != b.playing { return a.playing }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        if list != apps { apps = list }
    }

    /// Processos de áudio que pertencem aos apps escolhidos.
    static func processes(for chosen: Set<String>) -> [AudioObjectID] {
        guard !chosen.isEmpty else { return [] }
        return processObjects().filter { p in appID(of: p).map(chosen.contains) ?? false }
    }

    static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    static func isRunningOutput(_ process: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func pid(of process: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    /// O app a que um processo de áudio pertence. Navegadores tocam som por processos
    /// auxiliares ("com.google.Chrome.helper"), contados como o próprio navegador; o som
    /// do Safari sai pelo processo de GPU do WebKit.
    static func appID(of process: AudioObjectID) -> String? {
        let bundle = CA.string(process, kAudioProcessPropertyBundleID) ?? ""
        let own = Bundle.main.bundleIdentifier ?? "app.foneglass.FoneGlass"
        if bundle.hasPrefix("com.apple.WebKit") { return "com.apple.Safari" }
        if let pid = pid(of: process), pid == getpid() { return nil }
        if let pid = pid(of: process), let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular, let id = app.bundleIdentifier {
            return id == own ? nil : id
        }
        guard !bundle.isEmpty else { return nil }
        let regular = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
        let owner = regular.filter { bundle == $0 || bundle.hasPrefix($0 + ".") }.max { $0.count < $1.count }
        return owner == own ? nil : owner
    }

    static func appName(_ bundle: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundle
    }

    static func appIcon(_ bundle: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: - Processamento em tempo real

/// O misturador espacial e os buffers usados pela thread de áudio. Tudo é criado na
/// montagem; durante o processamento nada aloca memória nem espera trava.
final class SpatialRenderState: @unchecked Sendable {
    static let maxFrames = 4096

    private(set) var unit: AudioUnit?
    /// Captura do ciclo atual, lida pelo callback de entrada do misturador.
    fileprivate var currentInput: UnsafePointer<AudioBufferList>?
    private let scratch: UnsafeMutableAudioBufferListPointer
    private var sampleTime = 0.0
    /// O equalizador aplicado depois do efeito espacial, quando está ligado.
    let eq = EQRenderState()
    var eqEnabled = false
    #if DEBUG
    var debugCalls = 0
    var debugInPeak: Float = 0
    var debugOutPeak: Float = 0
    var debugRenderError: OSStatus = 0
    #endif

    init() {
        scratch = AudioBufferList.allocate(maximumBuffers: 2)
        for i in 0..<2 {
            let bytes = Self.maxFrames * MemoryLayout<Float>.size
            scratch[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes),
                                     mData: UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16))
        }
    }

    /// Cria o AUSpatialMixer: entrada estéreo tratada como "cama" de ambiente (cada canal
    /// numa posição, como caixas à frente), saída binaural para fones.
    func makeMixer(sampleRate: Double, headTracking: Bool) -> OSStatus {
        disposeMixer()
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Mixer,
                                             componentSubType: kAudioUnitSubType_SpatialMixer,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &desc) else { return -1 }
        var newUnit: AudioUnit?
        var err = AudioComponentInstanceNew(component, &newUnit)
        guard err == noErr, let au = newUnit else { return err }

        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T) -> OSStatus {
            var v = value
            return AudioUnitSetProperty(au, property, scope, 0, &v, UInt32(MemoryLayout<T>.size))
        }
        var busCount: UInt32 = 1
        _ = AudioUnitSetProperty(au, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &busCount, 4)
        let format = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        err = set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, format)
        if err == noErr { err = set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, format) }
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        _ = set(kAudioUnitProperty_AudioChannelLayout, kAudioUnitScope_Input, layout)
        _ = set(kAudioUnitProperty_AudioChannelLayout, kAudioUnitScope_Output, layout)
        if err == noErr { err = set(kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, AUSpatializationAlgorithm.spatializationAlgorithm_UseOutputType.rawValue) }
        if err == noErr { err = set(kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, AUSpatialMixerSourceMode.spatialMixerSourceMode_AmbienceBed.rawValue) }
        if err == noErr { err = set(kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, AUSpatialMixerOutputType.spatialMixerOutputType_Headphones.rawValue) }
        _ = set(kAudioUnitProperty_SpatialMixerPersonalizedHRTFMode, kAudioUnitScope_Global, AUSpatialMixerPersonalizedHRTFMode.auto.rawValue)
        _ = set(kAudioUnitProperty_SpatialMixerEnableHeadTracking, kAudioUnitScope_Global, UInt32(headTracking ? 1 : 0))
        if err == noErr { err = set(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, UInt32(Self.maxFrames)) }
        var callback = AURenderCallbackStruct(inputProc: spatialInputProc,
                                              inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        if err == noErr {
            err = AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                       &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        }
        if err == noErr { err = AudioUnitInitialize(au) }
        guard err == noErr else { AudioComponentInstanceDispose(au); return err }
        sampleTime = 0
        eq.reset()
        unit = au
        return noErr
    }

    /// Liga ou desliga o rastreamento com o misturador rodando. false = precisa remontar.
    func setHeadTracking(_ on: Bool) -> Bool {
        guard let unit else { return true }
        var v: UInt32 = on ? 1 : 0
        return AudioUnitSetProperty(unit, kAudioUnitProperty_SpatialMixerEnableHeadTracking,
                                    kAudioUnitScope_Global, 0, &v, 4) == noErr
    }

    func disposeMixer() {
        guard let au = unit else { return }
        unit = nil
        AudioUnitUninitialize(au)
        AudioComponentInstanceDispose(au)
    }

    /// Um ciclo de áudio: captura → misturador espacial → (equalizador) → saída.
    func process(input: UnsafePointer<AudioBufferList>?, output: UnsafeMutablePointer<AudioBufferList>) {
        let outList = UnsafeMutableAudioBufferListPointer(output)
        guard let unit, let first = outList.first(where: { $0.mNumberChannels > 0 }) else { silence(outList); return }
        let frames = min(Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels)), Self.maxFrames)
        guard frames > 0 else { return }
        currentInput = input
        for i in 0..<2 { scratch[i].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size) }
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = sampleTime
        stamp.mFlags = .sampleTimeValid
        sampleTime += Double(frames)
        let err = AudioUnitRender(unit, &flags, &stamp, 0, UInt32(frames), scratch.unsafeMutablePointer)
        currentInput = nil
        #if DEBUG
        debugCalls += 1
        debugRenderError = err
        if let src = scratch[0].mData?.assumingMemoryBound(to: Float.self) { for f in 0..<frames { debugOutPeak = max(debugOutPeak, abs(src[f])) } }
        if let input, let (p, s, n) = channel(0, in: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))) { for f in 0..<n { debugInPeak = max(debugInPeak, abs(p[f * s])) } }
        #endif
        guard err == noErr else { silence(outList); return }

        // Esquerdo e direito do misturador nos dois primeiros canais da saída; o resto, silêncio.
        var outChannel = 0
        for ob in outList {
            let nc = Int(ob.mNumberChannels)
            guard nc > 0, let data = ob.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = min(Int(ob.mDataByteSize) / (MemoryLayout<Float>.size * nc), frames)
            for c in 0..<nc {
                defer { outChannel += 1 }
                if outChannel < 2, let src = scratch[outChannel].mData?.assumingMemoryBound(to: Float.self) {
                    for f in 0..<n { data[f * nc + c] = src[f] }
                } else {
                    for f in 0..<n { data[f * nc + c] = 0 }
                }
            }
        }
        if eqEnabled { eq.process(input: UnsafePointer(output), output: output) }
    }

    /// Entrega ao misturador a captura do ciclo, separada em esquerdo e direito.
    fileprivate func fillInput(frames: Int, into io: UnsafeMutablePointer<AudioBufferList>) {
        let dest = UnsafeMutableAudioBufferListPointer(io)
        guard let input = currentInput else {
            for b in dest { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var total = 0
        for b in src { total += Int(b.mNumberChannels) }
        for (i, b) in dest.enumerated() {
            guard let out = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            guard total > 0, let (p, stride, n) = channel(min(i, total - 1), in: src) else {
                memset(out, 0, Int(b.mDataByteSize)); continue
            }
            let count = min(n, frames)
            for f in 0..<count { out[f] = p[f * stride] }
            for f in count..<frames { out[f] = 0 }
        }
    }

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

/// Callback de entrada do misturador (função C: não pode capturar nada).
private let spatialInputProc: AURenderCallback = { refCon, _, _, _, frames, ioData in
    guard let ioData else { return noErr }
    let state = Unmanaged<SpatialRenderState>.fromOpaque(refCon).takeUnretainedValue()
    state.fillInput(frames: Int(frames), into: ioData)
    return noErr
}
