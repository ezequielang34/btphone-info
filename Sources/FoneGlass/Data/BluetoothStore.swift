import Foundation
import IOBluetooth
import Observation
import CoreAudio

@MainActor
@Observable
final class BluetoothStore {
    var devices: [HeadphoneDevice] = []
    var controller: ControllerInfo?
    var selectedID: String?
    var showOtherDevices = false
    var history: [String: [SignalSample]] = [:]
    var isProbing = false
    var lastProbe: Date?
    var message: String?
    var pendingConnection: Set<String> = []
    /// Fone escolhido como saída antes de estar conectado: vira a saída assim que o som dele aparecer.
    @ObservationIgnored private var outputAfterConnect: (id: String, until: Date)?
    var accessibilityTrusted = ControlCenterBridge.isTrusted
    var switchingMode = false

    var selected: HeadphoneDevice? {
        devices.first { $0.id == selectedID }
    }

    var audioDevices: [HeadphoneDevice] { devices.filter { $0.kind.isAudio } }
    var otherDevices: [HeadphoneDevice] { devices.filter { !$0.kind.isAudio } }
    var connectedAudio: [HeadphoneDevice] { audioDevices.filter(\.isConnected) }

    /// Saída de som atual do Mac (identificador do Core Audio), atualizada a cada leitura.
    var outputDeviceID: AudioDeviceID = 0

    /// Fone conectado por onde o som do Mac está saindo agora.
    var currentOutputHeadphone: HeadphoneDevice? { connectedAudio.first { $0.audio?.isDefaultOutput == true } }

    var bluetoothOn: Bool { controller?.poweredOn ?? (IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON) }

    @ObservationIgnored private var handles: [String: IOBluetoothDevice] = [:]
    @ObservationIgnored private var profilerDevices: [String: ProfilerDevice] = [:]
    @ObservationIgnored private var links: [String: LinkQuality] = [:]   // chave: nome normalizado
    @ObservationIgnored private var fastTimer: Timer?
    @ObservationIgnored private var slowTimer: Timer?
    @ObservationIgnored private let connector = ConnectionHelper()
    @ObservationIgnored private var modeOverride: [String: (ListeningMode, Date)] = [:]
    /// Último modo de escuta e máscara de modos vistos no log, por endereço.
    /// Ficam só na memória: o endereço Bluetooth nunca é gravado em disco.
    @ObservationIgnored private var knownModes: [String: UInt8] = [:]
    @ObservationIgnored private var knownConfigs: [String: UInt32] = [:]
    /// O que é salvo entre aberturas, por modelo (ID do produto, ex.: "0x2024"),
    /// que não identifica o aparelho de ninguém.
    @ObservationIgnored private var modelModes: [String: Int] =
        UserDefaults.standard.dictionary(forKey: "listeningModesByModel") as? [String: Int] ?? [:]
    @ObservationIgnored private var modelConfigs: [String: Int] =
        UserDefaults.standard.dictionary(forKey: "listeningConfigsByModel") as? [String: Int] ?? [:]
    @ObservationIgnored private var didLongProbe = false
    /// Última bateria lida de cada aparelho, para não sumir quando o IOBluetooth
    /// perde o valor. Só na memória, como o resto do que usa o endereço.
    @ObservationIgnored private var lastBattery: [String: BatteryInfo] = [:]
    /// Bateria lida pelo processo auxiliar (`BatteryProbe`) e quando.
    @ObservationIgnored private var probedBattery: [String: (BatteryInfo, Date)] = [:]
    @ObservationIgnored private var batteryProbeRunning = false
    @ObservationIgnored private var lastBatteryProbe = Date.distantPast
    @ObservationIgnored private var batteryProbeInterval: TimeInterval = 60
    /// Versão LMP de cada fone, lida do log da conexão. Por endereço, só na memória.
    @ObservationIgnored private var remoteVersions: [String: UInt8] = [:]
    /// A mesma versão guardada por modelo (fabricante + produto), que não identifica o aparelho.
    @ObservationIgnored private var modelVersions: [String: Int] =
        UserDefaults.standard.dictionary(forKey: "bluetoothVersionByModel") as? [String: Int] ?? [:]
    @ObservationIgnored private var didScanVersions = false
    /// Fones de áudio conectados na última atualização (nil antes da primeira),
    /// usado para detectar conexões e desconexões.
    @ObservationIgnored private var lastConnectedAudio: Set<String>?
    /// Chamado quando um fone de áudio conecta (true) ou desconecta (false).
    @ObservationIgnored var onConnectionChange: ((HeadphoneDevice, Bool) -> Void)?

    init() {
        Self.removeLegacyAddressData()
        connector.onComplete = { [weak self] id, status in
            Task { @MainActor in
                guard let self else { return }
                self.pendingConnection.remove(id)
                if status != kIOReturnSuccess { self.flash(L("Não foi possível conectar (erro %@).", String(format: "0x%08X", status))) }
                self.refreshFast()
                self.probe()
            }
        }
        connector.onLinkChange = { [weak self] in
            // Conexão/desconexão avisada pelo IOBluetooth: atualiza na hora
            // (e de novo logo depois, quando bateria e áudio já estão prontos).
            Task { @MainActor in
                self?.refreshFast()
                try? await Task.sleep(for: .seconds(1.5))
                self?.refreshFast()
                self?.probe()
            }
        }
        connector.startMonitoring()
        // A leitura do system_profiler começa antes, em paralelo com a primeira leitura local.
        probe()
        refreshFast()
        fastTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshFast() }
        }
        slowTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.probe() }
        }
    }

    // MARK: Atualização rápida (IOBluetooth + CoreAudio, a cada 2 s)

    func refreshFast() {
        let trusted = ControlCenterBridge.isTrusted
        if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
        let output = AudioSystem.defaultDevice(output: true) ?? 0
        if output != outputDeviceID { outputDeviceID = output }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        var result: [HeadphoneDevice] = []
        var newHandles: [String: IOBluetoothDevice] = [:]
        var needsBatteryProbe = false

        for bt in paired {
            guard let rawAddress = bt.addressString else { continue }
            let id = BTAddress.normalize(rawAddress)
            guard !id.isEmpty, newHandles[id] == nil else { continue }
            newHandles[id] = bt

            let prof = profilerDevices[id]
            // O nome do system_profiler é o que o usuário vê nos Ajustes (ex.: "AirPods Pro da
            // Maria") e o mesmo que o bluetoothd usa no log; o IOBluetooth às vezes dá só o modelo.
            let name = prof?.name ?? bt.name ?? BTAddress.pretty(rawAddress)
            let connected = bt.isConnected()
            let kind = Self.detectKind(name: name, major: bt.deviceClassMajor, minor: bt.deviceClassMinor,
                                       vendorID: prof?.vendorID, productID: prof?.productID, minorType: prof?.minorType)

            var device = HeadphoneDevice(
                id: id, name: name, address: BTAddress.pretty(rawAddress),
                isConnected: connected, isPaired: bt.isPaired(), kind: kind,
                classMajor: bt.deviceClassMajor, classMinor: bt.deviceClassMinor, classOfDevice: bt.classOfDevice,
                rssi: nil, battery: BatteryInfo(), batteryIsLive: false,
                listeningMode: nil, availableModes: [],
                primaryInEar: nil, secondaryInEar: nil,
                linkType: nil, encryption: nil, powerMode: nil, sniffIntervalMs: nil,
                connectionHandle: nil, codecID: nil,
                lastAccess: bt.recentAccessDate(), profiler: prof, audio: nil, link: nil)

            if connected {
                var live = PrivateBT.battery(of: bt)
                if live.isEmpty {
                    if let (probed, when) = probedBattery[id], Date().timeIntervalSince(when) < 90 {
                        live = probed
                    } else if kind.isAudio {
                        needsBatteryProbe = true
                    }
                }
                if !live.isEmpty { lastBattery[id] = live.merged(with: lastBattery[id]) }
                device.battery = live.merged(with: prof?.battery).merged(with: lastBattery[id])
                device.batteryIsLive = !live.isEmpty

                let raw = Int(bt.rawRSSI())
                if raw != 127 && raw != 0 { device.rssi = raw }

                device.availableModes = PrivateBT.availableModes(of: bt, productID: prof?.productID, configs: knownConfigs[id] ?? modelValue(modelConfigs, prof).map { UInt32(clamping: $0) })
                if device.supportsListeningModes {
                    device.listeningMode = (knownModes[id] ?? modelValue(modelModes, prof).map { UInt8(clamping: $0) })
                        .flatMap(ListeningMode.init(rawValue:)) ?? PrivateBT.listeningMode(of: bt)
                    if let (mode, when) = modeOverride[id], Date().timeIntervalSince(when) < 4 {
                        device.listeningMode = mode
                    }
                }
                (device.primaryInEar, device.secondaryInEar) = PrivateBT.inEar(of: bt)
                (device.powerMode, device.sniffIntervalMs) = PrivateBT.powerMode(of: bt)
                device.codecID = PrivateBT.codecID(of: bt)
                device.connectionHandle = PrivateBT.u16(bt, "getConnectionHandle")
                device.remoteLMPVersion = remoteVersions[id]
                    ?? Self.versionModelKey(prof).flatMap { modelVersions[$0] }.map { UInt8(clamping: $0) }
                    ?? PrivateBT.remoteLMPVersion(of: bt)

                switch bt.getLinkType() {
                case 0: device.linkType = L("SCO (voz)")
                case 1: device.linkType = L("ACL (dados/A2DP)")
                case 2: device.linkType = L("eSCO (voz estendida)")
                default: device.linkType = nil
                }
                let enc = bt.getEncryptionMode()
                // 0 também é devolvido quando o valor não está disponível, então só mostramos se ativo.
                if enc != 0 { device.encryption = enc == 2 ? L("Ativada (AES-CCM)") : L("Ativada") }

                if kind.isAudio {
                    device.audio = AudioSystem.routeInfo(forAddress: id, name: name)
                }
                let nameKeys = [prof?.name, bt.name, name].compactMap { $0?.normalizedName }
                if let link = nameKeys.lazy.compactMap({ self.links[$0] }).first,
                   Date().timeIntervalSince(link.timestamp) < 45 {
                    device.link = link
                    if device.rssi == nil { device.rssi = link.rssi }
                }
                if device.rssi == nil, let r = prof?.rssi, r != 0 { device.rssi = r }
                appendSample(for: id, rssi: device.rssi, bitrate: device.link?.bitrateKbps)
            } else {
                remoteVersions[id] = nil
                device.battery = prof?.battery ?? BatteryInfo()
            }
            result.append(device)
        }

        // Fones com fio (P2 e USB): só os dados de áudio, sem nada de Bluetooth.
        for wired in AudioSystem.wiredHeadphones() where !result.contains(where: { $0.id == "wired-" + wired.uid }) {
            result.append(.wired(wired))
        }

        result.sort { a, b in
            if a.isConnected != b.isConnected { return a.isConnected }
            if a.kind.isAudio != b.kind.isAudio { return a.kind.isAudio }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        handles = newHandles
        if needsBatteryProbe { runBatteryProbe() }
        let previousDevices = devices
        if result != devices { devices = result }
        if let want = outputAfterConnect {
            if want.until < Date() {
                outputAfterConnect = nil
            } else if let out = result.first(where: { $0.id == want.id })?.audio?.outputID {
                outputAfterConnect = nil
                selectOutput(out)
            }
        }

        let connectedIDs = Set(result.filter { $0.isConnected && $0.kind.isAudio }.map(\.id))
        if let before = lastConnectedAudio {
            let newlyConnected = connectedIDs.subtracting(before)
            for id in newlyConnected {
                if let d = result.first(where: { $0.id == id }) { onConnectionChange?(d, true) }
            }
            if newlyConnected.contains(where: { id in
                result.first { $0.id == id }.map { !$0.isWired && $0.remoteLMPVersion == nil } ?? false }) {
                scanVersions(window: "40s", delay: 2)
            }
            for id in before.subtracting(connectedIDs) {
                let d = result.first(where: { $0.id == id }) ?? previousDevices.first(where: { $0.id == id })
                if let d { onConnectionChange?(d, false) }
            }
        }
        lastConnectedAudio = connectedIDs
        if selectedID == nil || !devices.contains(where: { $0.id == selectedID }) {
            selectedID = (connectedAudio.first ?? audioDevices.first ?? devices.first)?.id
        }
    }

    // MARK: Versão do Bluetooth do fone

    /// Lê no log do bluetoothd a versão dos fones que conectaram dentro de `window`.
    private func scanVersions(window: String, delay: Double = 0) {
        Task.detached(priority: .background) { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            let found = SystemProbe.remoteVersions(window: window)
            await self?.applyRemoteVersions(found)
        }
    }

    private func applyRemoteVersions(_ found: [String: UInt8]) {
        guard !found.isEmpty else { return }
        remoteVersions.merge(found) { _, new in new }
        for (id, lmp) in found {
            if let key = Self.versionModelKey(profilerDevices[id]) { modelVersions[key] = Int(lmp) }
        }
        UserDefaults.standard.set(modelVersions, forKey: "bluetoothVersionByModel")
        refreshFast()
    }

    /// Ex.: "0x05d6:0x000a". Sem fabricante e produto, não guarda.
    private static func versionModelKey(_ prof: ProfilerDevice?) -> String? {
        guard let vid = prof?.vendorID, let pid = prof?.productID else { return nil }
        return (vid + ":" + pid).lowercased()
    }

    // MARK: Bateria por processo auxiliar

    private func runBatteryProbe() {
        guard !batteryProbeRunning, Date().timeIntervalSince(lastBatteryProbe) >= batteryProbeInterval else { return }
        batteryProbeRunning = true
        lastBatteryProbe = Date()
        Task.detached(priority: .utility) { [weak self] in
            let result = BatteryProbe.read()
            await self?.applyBatteryProbe(result)
        }
    }

    private func applyBatteryProbe(_ result: [String: BatteryInfo]) {
        batteryProbeRunning = false
        let now = Date()
        for (id, battery) in result where !battery.isEmpty { probedBattery[id] = (battery, now) }
        // Fones que nunca informam bateria não devem abrir um processo por minuto.
        batteryProbeInterval = result.values.contains { !$0.isEmpty } ? 60 : 300
        refreshFast()
    }

    // MARK: Memória do modo de ruído (por modelo, sem endereço)

    private func modelValue(_ table: [String: Int], _ prof: ProfilerDevice?) -> Int? {
        prof?.productID.flatMap { table[Self.modelKey($0)] }
    }

    private func rememberForModel(_ id: String, mode: Int? = nil, configs: Int? = nil) {
        guard let pid = profilerDevices[id]?.productID else { return }
        let key = Self.modelKey(pid)
        if let mode { modelModes[key] = mode }
        if let configs { modelConfigs[key] = configs }
        UserDefaults.standard.set(modelModes, forKey: "listeningModesByModel")
        UserDefaults.standard.set(modelConfigs, forKey: "listeningConfigsByModel")
    }

    private static func modelKey(_ productID: String) -> String {
        String(productID.prefix(6)).lowercased()
    }

    /// Apaga o que versões anteriores gravaram indexado pelo endereço Bluetooth.
    private static func removeLegacyAddressData() {
        UserDefaults.standard.removeObject(forKey: "listeningModes")
        UserDefaults.standard.removeObject(forKey: "listeningConfigs")
    }

    // MARK: Leitura profunda (system_profiler + log do bluetoothd)

    func probe() {
        guard !isProbing else { return }
        isProbing = true
        let first = !didLongProbe
        didLongProbe = true
        Task.detached(priority: .userInitiated) { [weak self] in
            // Em etapas, para cada dado aparecer assim que fica pronto:
            // 1) system_profiler (~0,1 s): nome completo, modelo e, pelo modelo, a versão do Bluetooth;
            let profiler = SystemProbe.readProfiler()
            await self?.apply(profiler, final: false)
            // 2) log recente (~1 s): codec, bitrate, sinal e mudanças de modo;
            try? await Task.sleep(for: .milliseconds(350))   // tempo para o bluetoothd escrever a linha AuLQ
            let recent = SystemProbe.readLog(window: "20s")
            await self?.apply(recent, final: true)
            // 3) só na abertura: o modo de escuta atual, que pode estar até 30 min atrás no log.
            if first {
                let older = SystemProbe.readLog(window: "30m", listeningOnly: true)
                await self?.applyOlderModes(older)
            }
        }
    }

    /// Modos vindos da busca longa: não sobrepõem um modo mais novo já visto.
    private func applyOlderModes(_ result: SystemProbe.Result) {
        for (id, mode) in result.listeningModes where knownModes[id] == nil {
            knownModes[id] = mode
            rememberForModel(id, mode: Int(mode))
        }
        for (id, configs) in result.listeningConfigs where knownConfigs[id] == nil {
            knownConfigs[id] = configs
            rememberForModel(id, configs: Int(configs))
        }
        refreshFast()
    }

    private func apply(_ result: SystemProbe.Result, final: Bool = true) {
        if final {
            isProbing = false
            lastProbe = Date()
        }
        if var c = result.controller {
            if c.lmpVersion == nil { c.lmpVersion = controller?.lmpVersion }
            controller = c
        }
        profilerDevices.merge(result.devices) { _, new in new }
        if !didScanVersions, !result.devices.isEmpty {
            // Uma vez por abertura, depois de saber o modelo de cada fone: busca no log (lenta,
            // ~1 min para 3 h) só se algum fone Bluetooth ainda não tem a versão guardada.
            didScanVersions = true
            refreshFast()
            if connectedAudio.contains(where: { !$0.isWired && $0.remoteLMPVersion == nil }) { scanVersions(window: "3h") }
        }
        for link in result.links {
            links[link.deviceName.normalizedName] = link
        }
        if !result.listeningModes.isEmpty || !result.listeningConfigs.isEmpty {
            knownModes.merge(result.listeningModes) { _, new in new }
            knownConfigs.merge(result.listeningConfigs) { _, new in new }
            for (id, mode) in result.listeningModes { rememberForModel(id, mode: Int(mode)) }
            for (id, configs) in result.listeningConfigs { rememberForModel(id, configs: Int(configs)) }
        }
        refreshFast()
    }

    private func appendSample(for id: String, rssi: Int?, bitrate: Int?) {
        var list = history[id] ?? []
        list.append(SignalSample(date: Date(), rssi: rssi, bitrate: bitrate))
        if list.count > 90 { list.removeFirst(list.count - 90) }
        history[id] = list
    }

    // MARK: Ações

    /// Troca o modo pelo menu de Som da Central de Controle (via Acessibilidade).
    /// O setter do IOBluetooth só muda o valor em cache no Mac e não chega ao fone.
    func setListeningMode(_ mode: ListeningMode, for id: String) {
        guard device(id) != nil else { return }
        accessibilityTrusted = ControlCenterBridge.isTrusted
        guard accessibilityTrusted else {
            flash(L("Permita o BTPhone Info em Acessibilidade para trocar o modo."))
            return
        }
        let previous = device(id)?.listeningMode
        modeOverride[id] = (mode, Date())
        update(id) { $0.listeningMode = mode }
        switchingMode = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var failure: String?
            do { try ControlCenterBridge.setMode(mode) } catch { failure = error.localizedDescription }
            await MainActor.run {
                guard let self else { return }
                self.switchingMode = false
                if let failure {
                    self.modeOverride[id] = nil
                    self.update(id) { $0.listeningMode = previous }
                    self.flash(failure)
                } else {
                    self.knownModes[id] = mode.rawValue
                    self.rememberForModel(id, mode: Int(mode.rawValue))
                }
                self.refreshFast()
            }
        }
    }

    func requestAccessibility() {
        ControlCenterBridge.requestTrust()
    }

    func setVolume(_ value: Float, for id: String) {
        guard let out = device(id)?.audio?.outputID else { return }
        VolumeWatcher.shared.suppressBriefly()
        AudioSystem.setVolume(out, value)
        update(id) { $0.audio?.volume = value }
    }

    func setBalance(_ value: Float, for id: String) {
        guard let out = device(id)?.audio?.outputID else { return }
        AudioSystem.setBalance(out, value)
        update(id) { $0.audio?.balance = value }
    }

    func toggleMute(for id: String) {
        guard let audio = device(id)?.audio, let out = audio.outputID else { return }
        let newValue = !(audio.muted ?? false)
        VolumeWatcher.shared.suppressBriefly()
        AudioSystem.setMuted(out, newValue)
        update(id) { $0.audio?.muted = newValue }
    }

    func setSampleRate(_ rate: Double, for id: String) {
        guard let out = device(id)?.audio?.outputID else { return }
        if AudioSystem.setSampleRate(out, rate) {
            update(id) { $0.audio?.sampleRate = rate }
        } else {
            flash(L("O dispositivo não aceitou %@ kHz.", Fmt.kHz(rate)))
        }
        refreshSoon()
    }

    func setFormat(_ format: StreamFormat, for id: String) {
        guard let audio = device(id)?.audio, let out = audio.outputID, let rate = audio.sampleRate else { return }
        if AudioSystem.setFormat(out, format, sampleRate: rate) {
            update(id) {
                $0.audio?.bitDepth = format.bits
                $0.audio?.channels = format.channels
                $0.audio?.isFloat = format.isFloat
            }
        } else {
            flash(L("O dispositivo não aceitou o formato %@.", format.label))
        }
        refreshSoon()
    }

    /// O Core Audio leva um instante para refletir a troca.
    private func refreshSoon() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            self?.refreshFast()
        }
    }

    /// Troca a saída do Mac para qualquer dispositivo (fone, alto-falantes, monitor…).
    func selectOutput(_ deviceID: AudioDeviceID) {
        guard AudioSystem.setDefaultDevice(deviceID, output: true) else { return }
        outputDeviceID = deviceID
        var updated = devices
        for i in updated.indices where updated[i].audio != nil {
            let isOutput = updated[i].audio?.outputID == deviceID
            updated[i].audio?.isDefaultOutput = isOutput
        }
        devices = updated
        refreshSoon()
    }

    func makeDefaultOutput(_ id: String) {
        guard let out = device(id)?.audio?.outputID else { return }
        if AudioSystem.setDefaultDevice(out, output: true) {
            // Monta a lista nova e troca de uma vez: ler e alterar `devices` na mesma
            // expressão é acesso simultâneo e encerra o app.
            var updated = devices
            for i in updated.indices where updated[i].audio != nil {
                let isOutput = updated[i].id == id
                updated[i].audio?.isDefaultOutput = isOutput
            }
            devices = updated
        }
    }

    /// Volta o microfone padrão para o do Mac, tirando o fone do perfil HFP (chamada)
    /// e devolvendo a qualidade A2DP.
    func releaseMicrophone() {
        let builtIn = AudioSystem.deviceIDs().first { isBuiltInInput($0) }
        if let builtIn { AudioSystem.setDefaultDevice(builtIn, output: false) }
        refreshFast()
    }

    private func isBuiltInInput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var t: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &t) == noErr,
              t == kAudioDeviceTransportTypeBuiltIn else { return false }
        var sAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                               mScope: kAudioDevicePropertyScopeInput,
                                               mElement: kAudioObjectPropertyElementMain)
        var sSize: UInt32 = 0
        AudioObjectGetPropertyDataSize(id, &sAddr, 0, nil, &sSize)
        return sSize > 0
    }

    func connect(_ id: String) {
        guard let bt = handles[id] else { return }
        pendingConnection.insert(id)
        connector.connect(bt, id: id)
    }

    /// Escolhido na lista de saídas sem estar conectado: conecta e, quando o som dele
    /// aparecer no Mac (até 20 s), passa a ser a saída.
    func connectAsOutput(_ id: String) {
        outputAfterConnect = (id, Date().addingTimeInterval(20))
        connect(id)
    }

    func disconnect(_ id: String) {
        guard let bt = handles[id] else { return }
        bt.closeConnection()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshFast() }
    }

    func device(_ id: String) -> HeadphoneDevice? { devices.first { $0.id == id } }

    private func update(_ id: String, _ change: (inout HeadphoneDevice) -> Void) {
        guard let i = devices.firstIndex(where: { $0.id == id }) else { return }
        change(&devices[i])
    }

    private func flash(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }

    // MARK: Identificação

    static func detectKind(name: String, major: UInt32, minor: UInt32,
                           vendorID: String?, productID: String?, minorType: String?) -> DeviceKind {
        let lower = name.lowercased()
        let isApple = vendorID?.lowercased().hasPrefix("0x004c") ?? false
        let pid = productID?.lowercased().prefix(6).description ?? ""

        if isApple || lower.contains("airpods") {
            if ["0x200a", "0x201f"].contains(pid) || lower.contains("max") { return .airpodsMax }
            if ["0x200e", "0x2014", "0x2024", "0x2027"].contains(pid) || lower.contains("pro") { return .airpodsPro }
            if lower.contains("airpods") || ["0x2002", "0x200f", "0x2013", "0x2019", "0x201b"].contains(pid) { return .airpods }
        }
        if lower.hasPrefix("beats") || lower.contains("powerbeats") { return .beats }

        switch minorType?.lowercased() {
        case "headphones": return .headphones
        case "headset", "handsfree": return .headset
        case "loudspeaker", "portable audio", "hifi audio": return .speaker
        case "keyboard": return .keyboard
        case "mouse", "trackpad": return .mouse
        case "gamepad", "joystick": return .gamepad
        default: break
        }

        switch major {
        case 0x04:
            switch minor {
            case 0x01, 0x02: return .headset
            case 0x05, 0x07, 0x0A: return .speaker
            default: return .headphones
            }
        case 0x01: return .computer
        case 0x02: return .phone
        case 0x05:
            if minor & 0x10 != 0 { return .keyboard }
            if minor & 0x20 != 0 { return .mouse }
            return .gamepad
        default: return .other
        }
    }
}

/// Recebe o callback assíncrono do `openConnection:`.
final class ConnectionHelper: NSObject {
    var onComplete: ((String, IOReturn) -> Void)?
    private var pending: [ObjectIdentifier: String] = [:]

    func connect(_ device: IOBluetoothDevice, id: String) {
        pending[ObjectIdentifier(device)] = id
        let status = device.openConnection(self)
        if status != kIOReturnSuccess {
            pending[ObjectIdentifier(device)] = nil
            onComplete?(id, status)
        }
    }

    var onLinkChange: (() -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    /// Recebe avisos de conexão de qualquer dispositivo e, para cada um conectado,
    /// registra o aviso de desconexão.
    func startMonitoring() {
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self,
                                                         selector: #selector(deviceConnected(_:device:)))
    }

    @objc func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        // Fora deste aviso: ao registrar, o IOBluetooth chama aqui na hora para cada
        // dispositivo já conectado, ainda no meio da própria lista; registrar outro aviso
        // dentro dessa chamada corrompia a lista e o app fechava ao abrir.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let id = BTAddress.normalize(device.addressString ?? "")
            self.disconnectNotifications[id]?.unregister()
            self.disconnectNotifications[id] = device.register(forDisconnectNotification: self,
                                                               selector: #selector(self.deviceDisconnected(_:device:)))
            self.onLinkChange?()
        }
    }

    @objc func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let id = BTAddress.normalize(device.addressString ?? "")
        disconnectNotifications.removeValue(forKey: id)?.unregister()
        onLinkChange?()
    }

    @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        let id = pending.removeValue(forKey: ObjectIdentifier(device)) ?? BTAddress.normalize(device.addressString ?? "")
        onComplete?(id, status)
    }
}

