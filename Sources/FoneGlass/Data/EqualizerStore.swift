import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Estado do equalizador: perfil escolhido, ajustes em edição e perfis do usuário.
/// Tudo é salvo em UserDefaults; nada identifica o aparelho.
@MainActor
@Observable
final class EqualizerStore {
    static let shared = EqualizerStore()

    private(set) var customProfiles: [EQProfile] = []
    private(set) var currentProfileID: String
    var bands: [EQBand] { didSet { changed() } }
    var preamp: Double { didSet { changed() } }
    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: Keys.enabled)
            enabled ? engine.start() : engine.stop()
        }
    }
    var selectedBand = 0
    var draggingBand: Int?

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
        static let enabled = "eqEnabled"
        static let profileID = "eqProfileID"
        static let custom = "eqCustomProfiles"
        static let working = "eqWorking"
    }

    private init() {
        let custom = (defaults.data(forKey: Keys.custom))
            .flatMap { try? JSONDecoder().decode([EQProfile].self, from: $0) } ?? []
        let working = (defaults.data(forKey: Keys.working))
            .flatMap { try? JSONDecoder().decode(EQProfile.self, from: $0) }
        let flat = EQ.presets[0]
        let id = defaults.string(forKey: Keys.profileID) ?? flat.id
        let base = working ?? (EQ.presets + custom).first { $0.id == id } ?? flat
        customProfiles = custom
        currentProfileID = (EQ.presets + custom).contains { $0.id == id } ? id : flat.id
        bands = base.bands.count == EQ.bandCount ? base.bands : flat.bands
        preamp = base.preamp
        enabled = defaults.bool(forKey: Keys.enabled)
        pushToEngine()
        if enabled { engine.start() }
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
        bands = profile.bands
        preamp = profile.preamp
        applying = false
        defaults.set(profile.id, forKey: Keys.profileID)
        changed()
    }

    /// Salva por cima do perfil do usuário selecionado.
    func saveCurrent() {
        guard let i = customProfiles.firstIndex(where: { $0.id == currentProfileID }) else { return }
        customProfiles[i].bands = bands
        customProfiles[i].preamp = preamp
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
            currentProfileID = customProfiles[i].id
        } else {
            let p = EQProfile(id: UUID().uuidString, name: name, preamp: preamp, bands: bands)
            customProfiles.append(p)
            currentProfileID = p.id
        }
        defaults.set(currentProfileID, forKey: Keys.profileID)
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
            persistCustom()
            select(customProfiles[i])
        } else {
            let p = EQProfile(id: UUID().uuidString, name: name, preamp: preamp, bands: bands)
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

    func autoPreamp() { preamp = EQ.safePreamp(for: bands) }

    // MARK: Interno

    private func changed() {
        guard !applying else { return }
        pushToEngine()
        let working = EQProfile(id: currentProfileID, name: "", preamp: preamp, bands: bands)
        if let data = try? JSONEncoder().encode(working) { defaults.set(data, forKey: Keys.working) }
    }

    private func pushToEngine() {
        engine.update(bands: bands, preamp: preamp)
    }

    private func persistCustom() {
        if let data = try? JSONEncoder().encode(customProfiles) { defaults.set(data, forKey: Keys.custom) }
    }
}
