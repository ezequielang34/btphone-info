import SwiftUI
import AppKit
import ServiceManagement

/// Ajustes do app, salvos no UserDefaults.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String {
            switch self {
            case .system: L("Automático")
            case .light: L("Claro")
            case .dark: L("Escuro")
            }
        }
        var symbol: String {
            switch self {
            case .system: "circle.lefthalf.filled"
            case .light: "sun.max.fill"
            case .dark: "moon.fill"
            }
        }
    }

    enum SettingsTab: Hashable { case settings, updates, about }
    enum MainTab: Hashable { case devices, equalizer }
    /// Aba da janela principal (não é salva: o app sempre abre em Fones).
    var mainTab: MainTab = .devices
    /// Aba aberta na janela de Ajustes (não é salva).
    var settingsTab: SettingsTab = .settings
    /// Quando o e-mail do PayPal foi copiado, para mostrar "Copiado".
    var donationCopiedAt: Date?

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "language")
            Localizer.current = language
            // Menus do sistema (Sair, Ajustes…) seguem AppleLanguages ao reabrir o app.
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
    }

    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }

    /// 0 = vidro quase opaco, 1 = vidro bem transparente. Vale para janela, painel e pop-up.
    var transparency: Double {
        didSet { defaults.set(transparency, forKey: "transparency") }
    }

    var showConnectionPopup: Bool {
        didSet { defaults.set(showConnectionPopup, forKey: "showConnectionPopup") }
    }

    var showVolumePopup: Bool {
        didSet { defaults.set(showVolumePopup, forKey: "showVolumePopup") }
    }

    var showMediaPopup: Bool {
        didSet {
            defaults.set(showMediaPopup, forKey: "showMediaPopup")
            NowPlayingWatcher.shared.setEnabled(showMediaPopup)
        }
    }

    /// Estado real do item de login no sistema (pode ser mudado também em Ajustes do Sistema).
    private(set) var launchAtLogin = false
    private(set) var launchAtLoginNeedsApproval = false
    var launchAtLoginError: String?

    private let defaults = UserDefaults.standard

    private init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .preferred
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        transparency = defaults.object(forKey: "transparency") as? Double ?? 0.4
        showConnectionPopup = defaults.object(forKey: "showConnectionPopup") as? Bool ?? true
        showVolumePopup = defaults.object(forKey: "showVolumePopup") as? Bool ?? true
        showMediaPopup = defaults.object(forKey: "showMediaPopup") as? Bool ?? true
        refreshLaunchAtLogin()
    }

    // MARK: Aparência

    func applyAppearance() {
        NSApplication.shared.appearance = switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Vidro

    enum Surface { case panel, popup, card }

    /// Vidro de cada superfície conforme a transparência escolhida. No modo claro o
    /// vidro é clareado com branco; no escuro, escurecido com preto.
    func glass(_ surface: Surface, dark: Bool) -> Glass {
        let opacity = 1 - transparency
        let alpha: Double = switch surface {
        case .panel, .popup: 0.75 * opacity
        case .card: max(0, opacity - 0.6) * 1.4
        }
        let base: Glass = transparency >= 0.75 ? .clear : .regular
        guard alpha > 0.01 else { return base }
        return base.tint((dark ? Color.black : Color.white).opacity(dark ? alpha : alpha * 0.9))
    }

    // MARK: Iniciar com o sistema

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        launchAtLoginNeedsApproval = status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLoginError = L("Não foi possível mudar: %@", error.localizedDescription)
        }
        refreshLaunchAtLogin()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

extension View {
    /// Aplica o vidro da superfície conforme os ajustes e o modo claro/escuro.
    func appGlass(_ surface: AppSettings.Surface, in shape: some Shape) -> some View {
        modifier(AppGlass(surface: surface, shape: AnyShape(shape)))
    }
}

private struct AppGlass: ViewModifier {
    let surface: AppSettings.Surface
    let shape: AnyShape
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.glassEffect(AppSettings.shared.glass(surface, dark: scheme == .dark), in: shape)
    }
}
