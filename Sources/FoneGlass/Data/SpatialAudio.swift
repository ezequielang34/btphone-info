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

    /// Ajustes de um dispositivo. Cada saída (fone, alto-falante, monitor) tem os seus,
    /// guardados pelo nome e tipo de conexão (a mesma chave do equalizador), nunca pelo
    /// endereço Bluetooth. Ao trocar a saída do Mac, valem os ajustes do novo dispositivo.
    struct DeviceSpatial: Codable, Equatable {
        var name: String
        var symbol: String
        var enabled = false
        var apps: [String] = []
        var headTracking = true
    }

    /// Ajustes salvos de cada dispositivo.
    private(set) var devices: [String: DeviceSpatial] = [:]
    /// Saída atual do Mac (onde o áudio espacial é aplicado).
    private(set) var outputKey: String?
    /// Dispositivo cujos ajustes estão na tela.
    private(set) var editingKey: String = "none"
    /// Saídas conectadas agora.
    private(set) var outputs: [AudioSystem.OutputDevice] = []
    @ObservationIgnored private var loading = false

    // Os três ajustes abaixo são os do dispositivo na tela. Quando ele é a saída atual,
    // mudar um deles liga, desliga ou remonta o áudio espacial na hora.

    var enabled: Bool = false {
        didSet {
            guard enabled != oldValue, !loading else { return }
            persistEditing()
            if isEditingOutput { enabled ? start() : stop() }
        }
    }

    /// Apps escolhidos (identificadores de bundle).
    var chosenApps: Set<String> = [] {
        didSet {
            guard chosenApps != oldValue, !loading else { return }
            persistEditing()
            refreshApps()
            if isEditingOutput { scheduleRebuild() }
        }
    }

    /// Rastrear a cabeça: o som fica preso ao lugar enquanto a cabeça vira.
    /// Desligado, o som acompanha a cabeça ("fixo").
    var headTracking: Bool = true {
        didSet {
            guard headTracking != oldValue, !loading else { return }
            persistEditing()
            if isEditingOutput { applyHeadTracking() }
        }
    }

    /// Ajustes da saída atual, os que o motor usa.
    private var active: DeviceSpatial? { outputKey.flatMap { devices[$0] } }
    private var activeEnabled: Bool { active?.enabled ?? false }
    private var activeApps: Set<String> { Set(active?.apps ?? []) }
    private var activeHeadTracking: Bool { active?.headTracking ?? true }

    var isEditingOutput: Bool { editingKey == outputKey }
    var editingName: String {
        outputs.first { $0.key == editingKey }?.name ?? devices[editingKey]?.name ?? L("Nenhuma saída")
    }
    var editingSymbol: String {
        outputs.first { $0.key == editingKey }?.symbol ?? devices[editingKey]?.symbol ?? "speaker.wave.2"
    }
    /// Dispositivos com ajustes salvos que não estão conectados agora.
    var savedDisconnected: [(key: String, device: DeviceSpatial)] {
        devices.filter { key, _ in !outputs.contains { $0.key == key } }
            .map { (key: $0.key, device: $0.value) }
            .sorted { $0.device.name.localizedStandardCompare($1.device.name) == .orderedAscending }
    }

    /// Mostra (e passa a editar) os ajustes de outro dispositivo.
    func edit(_ key: String) {
        guard key != editingKey else { return }
        editingKey = key
        load(key)
    }

    func editOutput() { if let outputKey { edit(outputKey) } }

    /// Esquece os ajustes de um dispositivo desconectado.
    func forget(_ key: String) {
        devices[key] = nil
        persistDevices()
        if key == editingKey { editingKey = outputKey ?? "none"; load(editingKey) }
    }

    private func load(_ key: String) {
        let state = devices[key]
        loading = true
        enabled = state?.enabled ?? false
        chosenApps = Set(state?.apps ?? [])
        headTracking = state?.headTracking ?? true
        loading = false
        refreshApps()
    }

    private func persistEditing() {
        guard editingKey != "none" else { return }
        let info = outputs.first { $0.key == editingKey }
        let state = DeviceSpatial(name: info?.name ?? devices[editingKey]?.name ?? editingKey,
                                  symbol: info?.symbol ?? devices[editingKey]?.symbol ?? "speaker.wave.2",
                                  enabled: enabled, apps: Array(chosenApps).sorted(), headTracking: headTracking)
        guard devices[editingKey] != state else { return }
        devices[editingKey] = state
        persistDevices()
    }

    private func persistDevices() {
        if let data = try? JSONEncoder().encode(devices) { UserDefaults.standard.set(data, forKey: "spatialByDevice") }
    }

    /// A saída do Mac mudou: a tela passa para o novo dispositivo e o áudio espacial liga,
    /// desliga ou remonta conforme os ajustes dele.
    private func outputChanged() {
        outputs = AudioSystem.outputDevices()
        let newKey = AudioSystem.currentOutputDevice()?.key
        guard newKey != outputKey else { return }
        outputKey = newKey
        if let newKey { edit(newKey) }
        if activeEnabled {
            if procID == nil, status == .off || status == .waiting { start() } else { scheduleRebuild() }
        } else if status != .off {
            stop()
        }
        applyHeadTracking()
    }

    /// Apps com som agora e os escolhidos, para a lista da aba.
    private(set) var apps: [AudioApp] = []

    /// Atraso que o áudio espacial soma ao som dos apps escolhidos: o tempo entre a
    /// captura e a saída (medido a cada ciclo) mais o atraso interno do misturador.
    private(set) var measuredDelayMs: Double?
    @ObservationIgnored private var delayTimer: Timer?
    @ObservationIgnored private var builtRate = 48_000.0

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
    @ObservationIgnored private var tapDescription: CATapDescription?
    // Segundo tap: os apps que não passam pelo equalizador, quando só parte deles passa.
    @ObservationIgnored private var plainTapID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var plainDescription: CATapDescription?
    @ObservationIgnored private var lastPlain: [AudioObjectID] = []
    @ObservationIgnored private var builtOutputUID: String?

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.teardown() }
        }
        let defaults = UserDefaults.standard
        devices = defaults.data(forKey: "spatialByDevice")
            .flatMap { try? JSONDecoder().decode([String: DeviceSpatial].self, from: $0) } ?? [:]
        outputs = AudioSystem.outputDevices()
        let output = AudioSystem.currentOutputDevice()
        outputKey = output?.key
        // Da versão com um ajuste só para o Mac inteiro: passa para a saída atual.
        if defaults.object(forKey: "spatialEnabled") != nil || defaults.object(forKey: "spatialApps") != nil {
            if let output, devices[output.key] == nil {
                devices[output.key] = DeviceSpatial(name: output.name, symbol: output.symbol,
                                                    enabled: defaults.bool(forKey: "spatialEnabled"),
                                                    apps: defaults.stringArray(forKey: "spatialApps") ?? [],
                                                    headTracking: defaults.object(forKey: "spatialHeadTracking") as? Bool ?? true)
                persistDevices()
            }
            for k in ["spatialEnabled", "spatialApps", "spatialHeadTracking"] { defaults.removeObject(forKey: k) }
        }
        editingKey = output?.key ?? "none"
        load(editingKey)
        installListeners()
        // Depois da abertura: o equalizador pode estar sendo criado agora e é consultado na montagem.
        Task { @MainActor [weak self] in
            guard let self, self.activeEnabled else { return }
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
                    guard let self, self.activeEnabled else { return }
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
        guard activeEnabled else { return }
        let targets = Self.processes(for: activeApps)
        let parts = split(targets, by: EqualizerStore.shared.engine)
        dlog("spatial build targets=\(targets) last=\(lastTargets)")
        let running = procID != nil && aggregateID != kAudioObjectUnknown && tapID != kAudioObjectUnknown
        let output = CA.defaultOutputDevice()
        let outputUID = output == kAudioObjectUnknown ? nil : CA.string(output, kAudioDevicePropertyDeviceUID)
        if running, outputUID == builtOutputUID {
            // Mesma saída: nada mudou, ou só a lista de processos (um app abriu ou fechou
            // o som). Troca a lista no tap rodando, sem desmontar: sem corte nem estalo.
            if targets == lastTargets, parts.mode == equalized, parts.plain == lastPlain { return }
            // Passar de um para dois taps (ou o contrário) exige remontar.
            if let tapDescription, (parts.mode == .some) == (equalized == .some) {
                tapDescription.processes = parts.eq
                plainDescription?.processes = parts.plain
                if CA.updateTap(tapID, tapDescription), plainDescription.map({ CA.updateTap(plainTapID, $0) }) ?? true {
                    equalized = parts.mode
                    lastPlain = parts.plain
                    dlog("spatial updateTap ok")
                    lastTargets = targets
                    tappedProcesses = targets
                    if targets.isEmpty {
                        status = .waiting
                    } else if case .running(let name, _) = status {
                        status = .running(output: name, apps: Set(targets.compactMap { Self.appID(of: $0) }).count)
                    } else {
                        status = .running(output: CA.string(output, kAudioObjectPropertyName) ?? L("Saída atual"),
                                          apps: Set(targets.compactMap { Self.appID(of: $0) }).count)
                    }
                    excludedProcessesChanged()
                    return
                }
            }
        }
        dlog("spatial teardown+rebuild")
        teardown()
        lastTargets = targets
        guard !targets.isEmpty else {
            status = .waiting
            excludedProcessesChanged()
            return
        }
        guard let outputUID else {
            status = .failed(L("Nenhuma saída de áudio encontrada."))
            return
        }
        let outputName = CA.string(output, kAudioObjectPropertyName) ?? L("Saída atual")

        let tap = CATapDescription(stereoMixdownOfProcesses: parts.eq)
        tapDescription = tap
        equalized = parts.mode
        lastPlain = parts.plain
        builtOutputUID = outputUID
        tap.uuid = UUID()
        tap.name = "BTPhone Info Spatial"
        tap.isPrivate = true
        tap.muteBehavior = .mutedWhenTapped
        var newTap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(tap, &newTap)
        guard err == noErr else { return fail(L("Não foi possível capturar o som dos apps"), err) }
        tapID = newTap

        // Só parte dos apps passa pelo equalizador: os demais vêm por um segundo tap.
        var taps: [[String: Any]] = [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: tap.uuid.uuidString]]
        if parts.mode == .some {
            let plain = CATapDescription(stereoMixdownOfProcesses: parts.plain)
            plain.uuid = UUID()
            plain.name = "BTPhone Info Spatial 2"
            plain.isPrivate = true
            plain.muteBehavior = .mutedWhenTapped
            var second = AudioObjectID(kAudioObjectUnknown)
            err = AudioHardwareCreateProcessTap(plain, &second)
            guard err == noErr else { return fail(L("Não foi possível capturar o som dos apps"), err) }
            plainTapID = second
            plainDescription = plain
            taps.append([kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: plain.uuid.uuidString])
        }
        render.splitInput = parts.mode == .some

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BTPhone Info Spatial",
            kAudioAggregateDeviceUIDKey: "app.foneglass.spatial." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: taps,
        ]
        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate)
        guard err == noErr else { return fail(L("Não foi possível criar a saída do áudio espacial"), err) }
        aggregateID = newAggregate
        let rate = CA.nominalSampleRate(newAggregate) ?? 48_000
        // 512 amostras (~11 ms): folga para o Bluetooth sem estalar quando o Mac está ocupado.
        CA.setBuffer(newAggregate, frames: 512)

        err = render.makeMixer(sampleRate: rate)
        guard err == noErr else { return fail(L("Não foi possível iniciar o misturador espacial"), err) }
        syncEqualizer(from: EqualizerStore.shared.engine)
        applyHeadTracking()

        let render = self.render
        var newProc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&newProc, newAggregate, nil) { _, input, inTime, output, outTime in
            render.recordGap(outTime.pointee.mSampleTime - inTime.pointee.mSampleTime)
            render.process(input: input, output: output)
        }
        guard err == noErr, let newProc else { return fail(L("Não foi possível iniciar o áudio espacial"), err) }
        procID = newProc
        err = AudioDeviceStart(newAggregate, newProc)
        guard err == noErr else { return fail(L("Não foi possível iniciar o áudio espacial"), err) }

        tappedProcesses = targets
        builtRate = rate
        delayTimer?.invalidate()
        delayTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateDelay() }
        }
        #if DEBUG
        render.debugBuilds += 1
        var ov = AudioObjectPropertyAddress(mSelector: kAudioDeviceProcessorOverload, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let r = render
        AudioObjectAddPropertyListenerBlock(newAggregate, &ov, .main) { _, _ in r.debugOverloads += 1 }
        #endif
        status = .running(output: outputName, apps: Set(targets.compactMap { Self.appID(of: $0) }).count)
        excludedProcessesChanged()
    }

    private func updateDelay() {
        let gap = render.lastGap
        guard gap > 0, builtRate > 0 else { return }
        let ms = gap / builtRate * 1000 + render.mixerLatency * 1000
        if (ms * 10).rounded() != ((measuredDelayMs ?? -1) * 10).rounded() { measuredDelayMs = ms }
    }

    private func fail(_ message: String, _ err: OSStatus) {
        teardown()
        status = .failed("\(message) (\(err)).")
        excludedProcessesChanged()
    }

    private func teardown() {
        // Abaixa o som em ~30 ms antes de parar, para não estalar.
        if procID != nil, render.unit != nil {
            render.fadeTarget = 0
            Thread.sleep(forTimeInterval: 0.04)
        }
        tapDescription = nil
        builtOutputUID = nil
        delayTimer?.invalidate()
        delayTimer = nil
        measuredDelayMs = nil
        render.recordGap(0)
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        render.disposeMixer()
        applyHeadTracking()
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        if plainTapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(plainTapID) }
        plainTapID = AudioObjectID(kAudioObjectUnknown)
        plainDescription = nil
        lastPlain = []
        equalized = .all
        tappedProcesses = []
        lastTargets = []
    }

    /// Rastreamento de cabeça: o ângulo vem dos sensores dos AirPods (HeadMotion) e é
    /// passado ao misturador. O rastreamento interno do AUSpatialMixer não é usado: ao
    /// ligá-lo, os AirPods se reconfiguram e a captura dos apps fica muda.
    @ObservationIgnored private var motionActive = false

    private func applyHeadTracking() {
        let want = activeHeadTracking && render.unit != nil
        if want, !motionActive {
            motionActive = true
            let render = self.render
            HeadMotion.shared.onAttitude = { yaw, pitch, roll in render.setHead(yaw: yaw, pitch: pitch, roll: roll) }
            HeadMotion.shared.start()
        } else if !want, motionActive {
            motionActive = false
            HeadMotion.shared.onAttitude = nil
            HeadMotion.shared.stop()
        }
        if !want { render.setHead(yaw: 0, pitch: 0, roll: 0) }
    }

    /// O equalizador (se ligado) também passa no som espacializado, e deixa de capturar
    /// os apps que vêm para cá (senão eles tocariam duas vezes).
    private func excludedProcessesChanged() {
        let eq = EqualizerStore.shared.engine
        eq.processesChanged()
        syncEqualizer(from: eq)
    }

    func syncEqualizer(from eq: SystemAudioEQ) {
        render.eq.set(coefficients: eq.currentCoefficients, preampGain: eq.currentPreampGain)
        render.eqEnabled = eq.isActive && equalized != .none
    }

    /// Quais dos apps espacializados passam pelo equalizador (que pode valer só para
    /// alguns apps). Em `.some` há dois taps: o dos equalizados e o dos demais.
    private enum Equalized { case all, none, some }
    @ObservationIgnored private var equalized = Equalized.all

    /// Separa os processos capturados: primeiro os equalizados, depois os demais.
    private func split(_ targets: [AudioObjectID], by eq: SystemAudioEQ) -> (mode: Equalized, eq: [AudioObjectID], plain: [AudioObjectID]) {
        guard eq.scope != nil, !targets.isEmpty else { return (.all, targets, []) }
        let covered = targets.filter { eq.covers($0) }
        if covered.count == targets.count { return (.all, targets, []) }
        if covered.isEmpty { return (.none, targets, []) }
        return (.some, covered, targets.filter { !covered.contains($0) })
    }

    /// O equalizador passou a valer para outros apps.
    func equalizerScopeChanged(_ eq: SystemAudioEQ) {
        guard !lastTargets.isEmpty else { return }
        let new = split(lastTargets, by: eq)
        if new.mode != .some, equalized != .some {
            // Continua com um tap só: basta ligar ou desligar o filtro.
            equalized = new.mode
            syncEqualizer(from: eq)
        } else {
            scheduleRebuild()
        }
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
                dlog("default output changed")
                self?.outputChanged()
                self?.scheduleRebuild()
            }
        }
        // Fones que conectam ou desconectam: atualiza a lista de dispositivos da aba.
        var devicesAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(system, &devicesAddress, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.outputs = AudioSystem.outputDevices()
                self?.outputChanged()
            }
        }
        // Um app abriu ou fechou o som (um processo de áudio novo): inclui ou tira da captura.
        var processes = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(system, &processes, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                dlog("process list changed")
                self?.refreshApps()
                self?.scheduleRebuild()
            }
        }
    }

    private func scheduleRebuild() {
        guard activeEnabled, status != .denied else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled, self.activeEnabled else { return }
            self.build()
        }
    }

    // MARK: Apps com som

    func refreshApps() {
        let list = Self.audioApps(including: chosenApps)
        if list != apps { apps = list }
    }

    /// Apps com som aberto, mais os escolhidos (mesmo sem som agora). Os que tocam vêm antes.
    static func audioApps(including chosenApps: Set<String>) -> [AudioApp] {
        var playing: [String: Bool] = [:]
        for p in Self.processObjects() {
            guard let app = Self.appID(of: p) else { continue }
            playing[app] = (playing[app] ?? false) || Self.isRunningOutput(p)
        }
        for app in chosenApps where playing[app] == nil { playing[app] = false }
        return playing.map { AudioApp(id: $0.key, name: Self.appName($0.key), playing: $0.value) }
            .sorted { a, b in
                if a.playing != b.playing { return a.playing }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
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
#if DEBUG
@MainActor var spatialDebugEvents: [String] = []
@MainActor let spatialDebugStart = Date()
@MainActor func dlog(_ s: String) { spatialDebugEvents.append(String(format: "%.2f ", Date().timeIntervalSince(spatialDebugStart)) + s) }
#else
@MainActor @inline(__always) func dlog(_ s: @autoclosure () -> String) {}
#endif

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
    /// Dois taps: os canais 0 e 1 são dos apps equalizados e os 2 e 3 dos demais. O filtro
    /// passa só nos primeiros, antes do misturador. Só muda com o dispositivo parado.
    var splitInput = false
    /// O misturador espacial deixa o som ~2 dB mais alto na média e até ~6 dB nos picos.
    /// Compensa a média e segura os picos com um limitador, para nunca saturar (distorcer).
    static let trim: Float = 0.8             // −2 dB: mesma altura média do som original
    static let ceiling: Float = 0.94         // −0,5 dBFS
    private var limiterGain: Float = 1
    private var limiterRelease: Float = 0.9997
    /// Fade de entrada/saída (0...1), para ligar, desligar e remontar sem estalo.
    var fadeTarget: Float = 1
    private var fade: Float = 0
    private var fadeStep: Float = 1 / 1440
    private var sampleRate: Float = 48_000
    /// Atraso interno do misturador (segundos), lido ao criá-lo.
    private(set) var mixerLatency = 0.0
    private let gap = UnsafeMutablePointer<Double>.allocate(capacity: 1)
    func recordGap(_ frames: Double) { gap.pointee = frames }
    var lastGap: Double { gap.pointee }
    #if DEBUG
    var debugCalls = 0
    var debugMixPeak: Float = 0      // entrada do misturador com dois taps
    var debugInPeak: Float = 0
    var debugOutPeak: Float = 0
    var debugRenderError: OSStatus = 0
    var debugMaxCycle = 0.0          // ms
    var debugBudget = 0.0            // ms por ciclo
    var debugFrameMismatch = 0       // ciclos em que entrada e saída tinham tamanhos diferentes
    var debugMaxJump: Float = 0      // maior salto entre amostras seguidas na saída (estalo)
    var debugLastL: Float = 0
    var debugFrames = Set<Int>()
    var debugBuilds = 0
    var debugOverloads = 0
    var debugInSq = 0.0, debugOutSq = 0.0
    var debugLSq = 0.0, debugRSq = 0.0
    #endif

    init() {
        gap.initialize(to: 0)
        scratch = AudioBufferList.allocate(maximumBuffers: 2)
        for i in 0..<2 {
            let bytes = Self.maxFrames * MemoryLayout<Float>.size
            scratch[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes),
                                     mData: UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16))
        }
    }

    /// Cria o AUSpatialMixer: entrada estéreo tratada como "cama" de ambiente (cada canal
    /// numa posição, como caixas à frente), saída binaural para fones.
    func makeMixer(sampleRate: Double) -> OSStatus {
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
        // Sempre desligado: o ângulo da cabeça é passado por setHead (ver applyHeadTracking).
        _ = set(kAudioUnitProperty_SpatialMixerEnableHeadTracking, kAudioUnitScope_Global, UInt32(0))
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
        var latency: Float64 = 0
        var latencySize = UInt32(MemoryLayout<Float64>.size)
        mixerLatency = AudioUnitGetProperty(au, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &latencySize) == noErr ? max(0, latency) : 0
        self.sampleRate = Float(sampleRate)
        head = headTarget
        eq.reset()
        limiterGain = 1
        limiterRelease = Float(exp(-1 / (0.12 * sampleRate)))   // volta em ~120 ms
        fade = 0
        fadeTarget = 1
        fadeStep = Float(1 / (0.03 * sampleRate))                // 30 ms
        unit = au
        return noErr
    }

    /// Orientação da cabeça, em graus (convenção do CoreMotion: virar para a esquerda,
    /// inclinar para cima e tombar para a direita são positivos).
    /// Só guarda o alvo; o ciclo de áudio aproxima o ângulo aos poucos (sem degraus, que
    /// estalam) e passa ao misturador.
    func setHead(yaw: Double, pitch: Double, roll: Double) {
        headTarget = (Float(Self.yawSign * yaw), Float(max(-90, min(90, pitch))), Float(Self.rollSign * roll))
    }
    private var headTarget: (Float, Float, Float) = (0, 0, 0)
    private var head: (Float, Float, Float) = (0, 0, 0)

    private func smoothHead(_ unit: AudioUnit, frames: Int) {
        let t = headTarget
        // Constante de tempo de ~40 ms; o yaw anda pelo caminho mais curto (±180°).
        let a = min(1, Float(frames) / (0.04 * sampleRate))
        var dy = t.0 - head.0
        if dy > 180 { dy -= 360 } else if dy < -180 { dy += 360 }
        head.0 += dy * a
        if head.0 > 180 { head.0 -= 360 } else if head.0 < -180 { head.0 += 360 }
        head.1 += (t.1 - head.1) * a
        head.2 += (t.2 - head.2) * a
        AudioUnitSetParameter(unit, AudioUnitParameterID(kSpatialMixerParam_HeadYaw), kAudioUnitScope_Global, 0, head.0, 0)
        AudioUnitSetParameter(unit, AudioUnitParameterID(kSpatialMixerParam_HeadPitch), kAudioUnitScope_Global, 0, head.1, 0)
        AudioUnitSetParameter(unit, AudioUnitParameterID(kSpatialMixerParam_HeadRoll), kAudioUnitScope_Global, 0, head.2, 0)
    }
    static var yawSign = -1.0
    static var rollSign = -1.0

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
        #if DEBUG
        let t0 = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            debugMaxCycle = max(debugMaxCycle, ms)
            debugBudget = Double(frames) / 48.0
            debugFrames.insert(frames)
            if let input, let (p, s, n) = channel(0, in: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))) {
                if n != frames { debugFrameMismatch += 1 }
                for f in 0..<n { debugInSq += Double(p[f * s] * p[f * s]) }
            }
            if let d = outList.first?.mData?.assumingMemoryBound(to: Float.self) {
                let nc = Int(outList[0].mNumberChannels)
                for f in 0..<frames { debugOutSq += Double(d[f * nc] * d[f * nc]) }
                if nc >= 2 { for f in 0..<frames { debugLSq += Double(d[f * nc] * d[f * nc]); debugRSq += Double(d[f * nc + 1] * d[f * nc + 1]) } }
            }
            if let d = outList.first?.mData?.assumingMemoryBound(to: Float.self) {
                let nc = Int(outList[0].mNumberChannels)
                var prev = debugLastL
                for f in 0..<frames { let v = d[f * nc]; debugMaxJump = max(debugMaxJump, abs(v - prev)); prev = v }
                debugLastL = prev
            }
        }
        #endif
        smoothHead(unit, frames: frames)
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
        if eqEnabled, !splitInput { eq.process(input: UnsafePointer(output), output: output) }
        applyLevel(outList, frames: frames)
    }

    /// Compensação de nível, fade e limitador (ganho igual nos dois lados, para a imagem
    /// espacial não se deslocar). Ataque imediato, liberação suave.
    private func applyLevel(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        // Ponteiros para esquerdo e direito, onde quer que estejam na saída.
        var left: (UnsafeMutablePointer<Float>, Int)?
        var right: (UnsafeMutablePointer<Float>, Int)?
        for buf in list where right == nil {
            let nc = Int(buf.mNumberChannels)
            guard nc > 0, let d = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for c in 0..<nc where right == nil {
                if left == nil { left = (d + c, nc) } else { right = (d + c, nc) }
            }
        }
        guard let (l, ls) = left else { return }
        let stereo = right != nil
        let (r, rs) = right ?? (l, ls)
        let ceiling = Self.ceiling
        var g = limiterGain, fd = fade
        for f in 0..<frames {
            if fd < fadeTarget { fd = min(fadeTarget, fd + fadeStep) } else if fd > fadeTarget { fd = max(fadeTarget, fd - fadeStep) }
            let k = Self.trim * fd
            let a = l[f * ls] * k, b = r[f * rs] * k
            let peak = max(abs(a), abs(b))
            let needed: Float = peak > ceiling ? ceiling / peak : 1
            g = needed < g ? needed : needed + (g - needed) * limiterRelease
            l[f * ls] = max(-1, min(1, a * g))
            if stereo { r[f * rs] = max(-1, min(1, b * g)) }
        }
        limiterGain = g
        fade = fd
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
        guard splitInput, total >= 4 else { return }
        if eqEnabled { eq.process(input: UnsafePointer(io), output: io) }
        for (i, b) in dest.enumerated() where i < 2 {
            guard let out = b.mData?.assumingMemoryBound(to: Float.self),
                  let (p, stride, n) = channel(2 + i, in: src) else { continue }
            for f in 0..<min(n, frames) { out[f] += p[f * stride] }
        }
        #if DEBUG
        if let d = dest.first?.mData?.assumingMemoryBound(to: Float.self) { for f in 0..<frames { debugMixPeak = max(debugMixPeak, abs(d[f])) } }
        #endif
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
