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

    enum SettingsTab: Hashable { case settings, permissions, updates, about }
    enum MainTab: Hashable { case devices, equalizer, spatial }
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
        didSet {
            defaults.set(showVolumePopup, forKey: "showVolumePopup")
            VolumeKeys.shared.update()
        }
    }

    /// Com o aviso de volume ligado, esconde o pop-up de volume do próprio macOS.
    var hideSystemVolumeHUD: Bool {
        didSet {
            defaults.set(hideSystemVolumeHUD, forKey: "hideSystemVolumeHUD")
            VolumeKeys.shared.update()
        }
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
        hideSystemVolumeHUD = defaults.object(forKey: "hideSystemVolumeHUD") as? Bool ?? true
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
    /// painel e menu da barra de menus, pop-ups). Só usa o que o próprio Liquid Glass oferece
    /// (o tipo de vidro e a tinta), para não perder a refração e os reflexos das bordas.
    /// - 0% a 40% (padrão): vidro normal (.regular) com uma tinta da cor do fundo que vai
    ///   de forte (0%) a nenhuma (40%, o Liquid Glass do sistema).
    /// - 40% a 100%: vidro transparente (.clear), com uma tinta escurecendo (ou clareando)
    ///   que vai sumindo até o vidro transparente puro (100%).
    func glass(dark: Bool) -> Glass {
        let t = transparency, d = Self.defaultTransparency
        let base: Glass
        let alpha: Double
        if t <= d {
            base = .regular
            alpha = (d - t) / d * 0.85
        } else {
            base = .clear
            alpha = (1 - t) / (1 - d) * 0.45
        }
        guard alpha > 0.01 else { return base }
        // No escuro, um cinza grafite (como o fundo das janelas do macOS) em vez de preto,
        // para o 0% ficar fechado sem virar um bloco preto.
        return base.tint(dark ? Color(white: 0.2).opacity(alpha * 0.85) : Color.white.opacity(alpha * 0.9))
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

extension NSColor {
    /// Fundo das janelas: cinza claro chapado (#F6F6F6) no tema claro; o do sistema no escuro.
    static let appWindowBackground = NSColor(name: "appWindowBackground") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .windowBackgroundColor
            : NSColor(srgbRed: 0xF6 / 255.0, green: 0xF6 / 255.0, blue: 0xF6 / 255.0, alpha: 1)
    }
}

extension View {
    /// Fundo da janela do app (ver `NSColor.appWindowBackground`).
    func appWindowBackground() -> some View { modifier(AppWindowBackground()) }
}

private struct AppWindowBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.containerBackground(scheme == .dark ? AnyShapeStyle(.windowBackground)
                                                    : AnyShapeStyle(Color(nsColor: .appWindowBackground)),
                                    for: .window)
    }
}

/// Folga acima do cartão dos pop-ups: a sombra (raio 18) sobe uns 40 pt; com menos, a
/// borda de cima da janela corta a sombra numa linha reta.
enum PopupShadow {
    static let topRoom: CGFloat = 44
}

private struct AppGlass: ViewModifier {
    let shape: AnyShape
    let floating: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .glassEffect(AppSettings.shared.glass(dark: dark), in: shape)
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
