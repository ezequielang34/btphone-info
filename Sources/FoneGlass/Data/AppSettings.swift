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
        transparency = defaults.object(forKey: "transparency") as? Double ?? Self.defaultTransparency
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

    static let defaultTransparency = 0.4

    /// Como a barra de transparência vira vidro, igual para tudo (cards da janela, ajustes,
    /// painel e menu da barra de menus, pop-ups).
    /// - 0% a 40% (padrão): o Liquid Glass normal, coberto por uma camada da cor do fundo
    ///   que vai de quase opaca (0%) a nenhuma (40%).
    /// - 40% a 100%: o próprio vidro vai sumindo, até ficar só um véu (100%).
    struct GlassLook {
        var fill: Double
        var glassOpacity: Double
    }

    var glassLook: GlassLook {
        let t = transparency, d = Self.defaultTransparency
        if t <= d { return GlassLook(fill: (d - t) / d * 0.85, glassOpacity: 1) }
        return GlassLook(fill: 0, glassOpacity: 1 - (t - d) / (1 - d) * 0.85)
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
    /// Aplica o vidro do app (o mesmo em toda parte) conforme a transparência e o modo claro/escuro.
    /// `floating`: superfícies soltas na tela (painel e pop-ups) ganham sombra só por fora.
    func appGlass(in shape: some Shape, floating: Bool = false) -> some View {
        modifier(AppGlass(shape: AnyShape(shape), floating: floating))
    }
}

private struct AppGlass: ViewModifier {
    let shape: AnyShape
    let floating: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let look = AppSettings.shared.glassLook
        let dark = scheme == .dark
        content
            // Camada da cor do fundo por cima do vidro (deixa mais fechado).
            .background {
                if look.fill > 0.005 {
                    shape.fill(Color(white: dark ? 0.11 : 0.96).opacity(look.fill))
                }
            }
            // O vidro numa camada própria, para poder ir sumindo sem apagar o conteúdo.
            .background {
                Color.clear
                    .glassEffect(.regular, in: shape)
                    .opacity(look.glassOpacity)
            }
            // Sombra só do lado de fora: por dentro ela apareceria através do vidro.
            .background {
                if floating {
                    shape.fill(.black)
                        .shadow(color: .black.opacity(dark ? 0.4 : 0.2), radius: 18, y: 7)
                        .mask {
                            Rectangle().padding(-80)
                                .overlay { shape.fill(.black).blendMode(.destinationOut) }
                                .compositingGroup()
                        }
                        .allowsHitTesting(false)
                }
            }
    }
}
