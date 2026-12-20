import AppKit
import CoreAudio
import Foundation
import Observation
import UniformTypeIdentifiers

/// Ajustes do equalizador de um dispositivo de saída.
struct DeviceEQ: Codable, Equatable {
    var name: String
    var symbol: String
    var enabled: Bool
    var profileID: String
    var preamp: Double
    var bands: [EQBand]
    /// Ver `EQProfile.parametric`. nil = salvo antes de existir.
    var parametric: Bool?
    /// Só nos apps escolhidos (nil ou false = o sistema todo). Opcionais: os ajustes
    /// salvos por versões anteriores não têm estes campos.
    var onlyApps: Bool?
    var apps: [String]?

    /// O que o motor usa: nil = o sistema todo.
    var scope: Set<String>? { onlyApps == true ? Set(apps ?? []) : nil }
}

/// Estado do equalizador. Cada saída (fone, alto-falante, monitor) tem o seu:
/// ligado ou não, perfil, bandas e pré-amplificação. A biblioteca de perfis é
/// compartilhada. Ao trocar a saída do Mac, o equalizador passa para os ajustes
/// do novo dispositivo. Tudo fica em UserDefaults, pelo nome e tipo de conexão
/// do dispositivo, nunca pelo endereço Bluetooth.
@MainActor
@Observable
final class EqualizerStore {
    static let shared = EqualizerStore()

    private(set) var customProfiles: [EQProfile] = []
    private(set) var currentProfileID: String
    var bands: [EQBand] { didSet { changed() } }
    /// O perfil em uso é importado: os filtros se somam (ver `EQProfile.parametric`).
    private(set) var parametric = false
    var preamp: Double { didSet { changed() } }
    /// Ligado para o dispositivo em edição.
    var enabled: Bool {
        didSet {
            guard enabled != oldValue, !applying else { return }
            persistEditing()
            syncEngine()
        }
    }
    /// Onde o equalizador do dispositivo em edição atua: false = no sistema todo;
    /// true = só nos apps de `chosenApps`.
    var onlyApps = false {
        didSet {
            guard onlyApps != oldValue, !applying else { return }
            persistEditing()
            syncEngine()
        }
    }
    /// Apps escolhidos (identificadores de bundle). Ficam guardados mesmo no modo do sistema todo.
    var chosenApps: Set<String> = [] {
        didSet {
            guard chosenApps != oldValue, !applying else { return }
            persistEditing()
            refreshApps()
            syncEngine()
        }
    }
    /// Apps com som agora e os escolhidos, para a lista da aba.
    private(set) var apps: [SpatialAudio.AudioApp] = []
    @ObservationIgnored private var appsTimer: Timer?

    var selectedBand = 0
    var draggingBand: Int?

    /// Dispositivo cujos ajustes estão na tela.
    private(set) var editingKey: String
    /// Saída atual do Mac (onde o equalizador é aplicado).
    private(set) var outputKey: String?
    /// Saídas conectadas agora.
    private(set) var outputs: [AudioSystem.OutputDevice] = []
    /// Ajustes salvos de cada dispositivo.
    private(set) var devices: [String: DeviceEQ] = [:]

    // Estado da interface (o @State não existe nesta toolchain).
    var namingProfile = false
    var profileName = ""
    var confirmingDelete = false
    var showingImportResult = false
    var importTitle = ""
    var importMessage = ""

    let engine = SystemAudioEQ()

    private let defaults = UserDefaults.standard
    private var applying = false

    private enum Keys {
        static let devices = "eqByDevice"
        static let custom = "eqCustomProfiles"
        // Da versão com um ajuste só para o Mac inteiro (migrados para a saída atual).
        static let legacyEnabled = "eqEnabled"
        static let legacyProfileID = "eqProfileID"
        static let legacyWorking = "eqWorking"
    }

    private init() {
        var custom = (defaults.data(forKey: Keys.custom))
            .flatMap { try? JSONDecoder().decode([EQProfile].self, from: $0) } ?? []
        var saved = (defaults.data(forKey: Keys.devices))
            .flatMap { try? JSONDecoder().decode([String: DeviceEQ].self, from: $0) } ?? [:]
        // Perfis e ajustes da versão de 15 bandas passam para 30 sem mudar o som.
        var upgradedCustom = false, upgradedDevices = false
        for i in custom.indices where custom[i].bands.count != EQ.bandCount {
            custom[i].bands = EQ.filled(custom[i].bands); upgradedCustom = true
        }
        for (key, var state) in saved where state.bands.count != EQ.bandCount {
            let up = EQ.upgraded(profileID: state.profileID, preamp: state.preamp, bands: state.bands)
            state.preamp = up.preamp; state.bands = up.bands
            saved[key] = state; upgradedDevices = true
        }
        // Antes, as bandas vizinhas se somavam. Pré-definições sem alteração passam para os
        // valores novos (mesmo som); perfis importados continuam somando.
        for i in custom.indices where custom[i].parametric == nil {
            custom[i].parametric = EQ.looksParametric(custom[i].bands); upgradedCustom = true
        }
        for (key, var state) in saved where state.parametric == nil {
            if let p = EQ.renewedPreset(state.profileID, preamp: state.preamp, bands: state.bands) {
                state.preamp = p.preamp; state.bands = p.bands
            }
            state.parametric = EQ.looksParametric(state.bands)
            saved[key] = state; upgradedDevices = true
        }
        customProfiles = custom
        devices = saved

        let output = AudioSystem.currentOutputDevice()
        outputKey = output?.key
        outputs = AudioSystem.outputDevices()
        editingKey = output?.key ?? "none"

        let flat = EQ.presets[0]
        currentProfileID = flat.id
        bands = flat.bands
        preamp = flat.preamp
        enabled = false

        if upgradedCustom { persistCustom() }
        if upgradedDevices { persistDevices() }
        migrateLegacy(to: output)
        load(editingKey)
        installListeners()
        syncEngine()
    }

    // MARK: Dispositivos

    var editingDevice: DeviceEQ? { devices[editingKey] }
    var editingName: String {
        devices[editingKey]?.name ?? outputs.first { $0.key == editingKey }?.name ?? L("Nenhuma saída")
    }
    var editingSymbol: String {
        devices[editingKey]?.symbol ?? outputs.first { $0.key == editingKey }?.symbol ?? "speaker.wave.2"
    }
    var isEditingOutput: Bool { editingKey == outputKey }

    /// Dispositivos com ajustes salvos que não estão conectados agora.
    var savedDisconnected: [(key: String, device: DeviceEQ)] {
        devices.filter { key, _ in !outputs.contains { $0.key == key } }
            .map { (key: $0.key, device: $0.value) }
            .sorted { $0.device.name.localizedStandardCompare($1.device.name) == .orderedAscending }
    }

    /// Mostra (e passa a editar) os ajustes de outro dispositivo.
    func edit(_ key: String) {
        guard key != editingKey else { return }
        persistEditing()
        editingKey = key
        load(key)
    }

    func editOutput() {
        if let outputKey { edit(outputKey) }
    }

    /// Esquece os ajustes de um dispositivo desconectado.
    func forget(_ key: String) {
        devices[key] = nil
        persistDevices()
        if key == editingKey { editingKey = outputKey ?? "none"; load(editingKey) }
    }

    private func load(_ key: String) {
        let state = devices[key]
        let flat = EQ.presets[0]
        applying = true
        currentProfileID = state?.profileID ?? flat.id
        parametric = state?.parametric ?? false
        if let b = state?.bands, b.count == EQ.bandCount { bands = b } else { bands = flat.bands }
        preamp = state?.preamp ?? flat.preamp
        enabled = state?.enabled ?? false
        onlyApps = state?.onlyApps ?? false
        chosenApps = Set(state?.apps ?? [])
        applying = false
        if appsTimer != nil { refreshApps() }
        selectedBand = 0
    }

    /// Guarda os ajustes na tela no dispositivo em edição.
    private func persistEditing() {
        guard editingKey != "none" else { return }
        let info = outputs.first { $0.key == editingKey }
        let name = info?.name ?? devices[editingKey]?.name ?? editingKey
        let symbol = info?.symbol ?? devices[editingKey]?.symbol ?? "speaker.wave.2"
        let state = DeviceEQ(name: name, symbol: symbol, enabled: enabled, profileID: currentProfileID,
                             preamp: preamp, bands: bands, parametric: parametric,
                             onlyApps: onlyApps, apps: chosenApps.sorted())
        guard devices[editingKey] != state else { return }
        devices[editingKey] = state
        persistDevices()
    }

    /// Liga, desliga ou atualiza o motor conforme os ajustes da saída atual.
    private func syncEngine() {
        guard let outputKey, let state = devices[outputKey], state.enabled else {
            if engine.isActive { engine.stop() }
            engine.setScope(outputKey.flatMap { devices[$0] }?.scope)
            return
        }
        engine.setScope(state.scope)
        engine.update(bands: state.bands, parametric: state.parametric ?? false, preamp: state.preamp)
        if !engine.isActive { engine.start() }
    }

    func toggleApp(_ app: String) {
        if chosenApps.contains(app) { chosenApps.remove(app) } else { chosenApps.insert(app) }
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

    private func refreshApps() {
        let list = SpatialAudio.audioApps(including: chosenApps)
        if list != apps { apps = list }
    }

    private func outputChanged() {
        outputs = AudioSystem.outputDevices()
        let newKey = AudioSystem.currentOutputDevice()?.key
        guard newKey != outputKey else { return }
        persistEditing()
        outputKey = newKey
        // A tela acompanha a saída: ao trocar de fone, mostra os ajustes do novo.
        if let newKey { edit(newKey) }
        syncEngine()
    }

    private func installListeners() {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.outputChanged() }
            }
        }
    }

    /// Os ajustes únicos da versão anterior passam a ser os da saída atual.
    private func migrateLegacy(to output: AudioSystem.OutputDevice?) {
        guard defaults.object(forKey: Keys.legacyEnabled) != nil || defaults.object(forKey: Keys.legacyWorking) != nil
        else { return }
        if let output, devices[output.key] == nil {
            let working = (defaults.data(forKey: Keys.legacyWorking))
                .flatMap { try? JSONDecoder().decode(EQProfile.self, from: $0) }
            let id = defaults.string(forKey: Keys.legacyProfileID) ?? EQ.presets[0].id
            let base = working ?? (EQ.presets + customProfiles).first { $0.id == id } ?? EQ.presets[0]
            let profileID = (EQ.presets + customProfiles).contains { $0.id == id } ? id : EQ.presets[0].id
            let up = EQ.upgraded(profileID: profileID, preamp: base.preamp, bands: base.bands)
            devices[output.key] = DeviceEQ(name: output.name, symbol: output.symbol,
                                           enabled: defaults.bool(forKey: Keys.legacyEnabled),
                                           profileID: profileID, preamp: up.preamp, bands: up.bands)
            persistDevices()
        }
        for key in [Keys.legacyEnabled, Keys.legacyProfileID, Keys.legacyWorking] { defaults.removeObject(forKey: key) }
    }

    private func persistDevices() {
        if let data = try? JSONEncoder().encode(devices) { defaults.set(data, forKey: Keys.devices) }
    }

    var allProfiles: [EQProfile] { EQ.presets + customProfiles }
    var currentProfile: EQProfile? { allProfiles.first { $0.id == currentProfileID } }

    /// Os ajustes atuais diferem do perfil salvo.
    var isModified: Bool {
        guard let p = currentProfile else { return true }
        return p.bands != bands || p.preamp != preamp
    }

    var canOverwrite: Bool { currentProfile.map { !$0.isPreset } ?? false }

    func select(_ profile: EQProfile) {
        applying = true
        currentProfileID = profile.id
        parametric = profile.parametric ?? false
        bands = profile.bands
        preamp = profile.preamp
        applying = false
        changed()
    }

    /// Salva por cima do perfil do usuário selecionado.
    func saveCurrent() {
        guard let i = customProfiles.firstIndex(where: { $0.id == currentProfileID }) else { return }
        customProfiles[i].bands = bands
        customProfiles[i].preamp = preamp
        customProfiles[i].parametric = parametric
        persistCustom()
    }

    func beginSaveAs() {
        profileName = canOverwrite ? (currentProfile?.name ?? "") : ""
        namingProfile = true
    }

    func saveAs() {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let i = customProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            customProfiles[i].bands = bands
            customProfiles[i].preamp = preamp
            customProfiles[i].parametric = parametric
            currentProfileID = customProfiles[i].id
        } else {
            let p = EQProfile(id: UUID().uuidString, name: name, preamp: preamp, bands: bands, parametric: parametric)
            customProfiles.append(p)
            currentProfileID = p.id
        }
        persistCustom()
        changed()
    }

    func deleteCurrent() {
        guard canOverwrite else { return }
        customProfiles.removeAll { $0.id == currentProfileID }
        persistCustom()
        select(EQ.presets[0])
    }

    // MARK: Importar do AutoEq

    func chooseFileToImport() {
        let panel = NSOpenPanel()
        panel.title = L("Importar perfil do AutoEq")
        panel.message = L("Escolha o arquivo ParametricEQ.txt baixado do autoeq.app.")
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importFiles(panel.urls)
    }

    func importFiles(_ urls: [URL]) {
        var imported: [String] = []
        var problems: [String] = []
        for url in urls {
            let name = EQImport.profileName(from: url)
            guard let data = try? Data(contentsOf: url), data.count < 200_000,
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                problems.append("\(name): " + L("não foi possível ler o arquivo."))
                continue
            }
            do {
                let result = try EQImport.parse(text)
                addProfile(name: name, preamp: result.preamp, bands: result.bands)
                var line = L("“%@”: %@ filtros", name, "\(result.used)")
                if result.skipped > 0 { line += " " + L("(%@ ignorados)", "\(result.skipped)") }
                imported.append(line)
            } catch {
                problems.append("\(name): " + error.message)
            }
        }
        importTitle = imported.isEmpty ? L("Não foi possível importar") : L("Perfil importado")
        importMessage = (imported + problems).joined(separator: "\n")
        showingImportResult = true
    }

    /// Cria (ou substitui, se o nome já existir) um perfil do usuário e o seleciona.
    private func addProfile(name: String, preamp: Double, bands: [EQBand]) {
        if let i = customProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            customProfiles[i].preamp = preamp
            customProfiles[i].bands = bands
            customProfiles[i].parametric = true
            persistCustom()
            select(customProfiles[i])
        } else {
            let p = EQProfile(id: UUID().uuidString, name: name, preamp: preamp, bands: bands, parametric: true)
            customProfiles.append(p)
            persistCustom()
            select(p)
        }
        selectedBand = 0
    }

    /// Volta os ajustes para o perfil salvo.
    func revert() {
        if let p = currentProfile { select(p) }
    }

    func resetBand(_ index: Int) {
        guard bands.indices.contains(index) else { return }
        bands[index] = EQBand(id: index, frequency: EQ.defaultFrequencies[index], gain: 0, q: EQ.defaultQ, type: .peak)
    }

    func autoPreamp() { preamp = EQ.safePreamp(for: bands, parametric: parametric) }

    // MARK: Interno

    private func changed() {
        guard !applying else { return }
        persistEditing()
        if isEditingOutput, enabled { engine.update(bands: bands, parametric: parametric, preamp: preamp) }
    }

    private func persistCustom() {
        if let data = try? JSONEncoder().encode(customProfiles) { defaults.set(data, forKey: Keys.custom) }
    }
}
