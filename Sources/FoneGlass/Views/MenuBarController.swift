import SwiftUI
import AppKit
import CoreAudio

/// Ícone e painel da barra de menus, feitos à mão (como os pop-ups) em vez do
/// `MenuBarExtra`: a janela do sistema traz o próprio vidro, que não segue a
/// transparência do app. Aqui só aparece o vidro do app.
@MainActor
final class MenuBarController: NSObject {
    private(set) static var shared: MenuBarController?

    private let store: BluetoothStore
    private let item: NSStatusItem
    private var panel: MenuPanelWindow?
    private var host: NSHostingView<AnyView>?
    private var outsideMonitor: Any?
    private var keyMonitor: Any?
    private var resizeObserver: NSObjectProtocol?

    static func install(store: BluetoothStore) {
        guard shared == nil else { return }
        shared = MenuBarController(store: store)
    }

    private init(store: BluetoothStore) {
        self.store = store
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.setAccessibilityLabel("BTPhone Info")
        trackIcon()
        watchOutput()
    }

    /// Medido ao lado do Wi-Fi e do Bluetooth: 14 pt com traço médio tem a mesma altura e espessura.
    static let iconPointSize: CGFloat = 14
    static let iconWeight: NSFont.Weight = .medium

    private var currentSymbol = ""

    /// Símbolo da saída de som atual: o do fone (AirPods, Beats…) quando o app o conhece;
    /// senão, o do tipo de saída (alto-falantes do Mac, monitor, USB…).
    private func outputSymbol() -> String {
        let current = AudioSystem.defaultDevice(output: true) ?? store.outputDeviceID
        if let phone = store.connectedAudio.first(where: { $0.audio?.outputID == current }) { return phone.kind.symbol }
        return AudioSystem.outputChoices().first { $0.id == current }?.device.symbol ?? "headphones"
    }

    /// Acompanha o store (fones conectados, bateria…) e redesenha o ícone quando algo muda.
    private func trackIcon() {
        let name = withObservationTracking {
            _ = store.outputDeviceID
            _ = store.connectedAudio.map(\.id)
            return outputSymbol()
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.trackIcon() }
        }
        setIcon(name)
    }

    /// Troca de saída no macOS: atualiza na hora, sem esperar a próxima leitura do store.
    private func watchOutput() {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    MenuPanelState.shared.outputsVersion += 1
                    self?.setIcon(self?.outputSymbol() ?? "headphones")
                }
            }
        }
        // O ícone é desenhado alinhado aos pixels da posição atual; se a barra o mover, redesenha.
        if let window = item.button?.window {
            NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setIcon(self?.currentSymbol ?? "headphones", force: true) }
            }
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setIcon(self?.currentSymbol ?? "headphones", force: true) }
            }
        }
    }

    /// Desenha o símbolo numa imagem do tamanho do botão, com o símbolo em pixels inteiros
    /// da tela. O botão da barra fica em meio pixel, e o símbolo centralizado nele saía
    /// borrado (bordas cinzas dobradas); os ícones do sistema são alinhados assim.
    private func setIcon(_ name: String, force: Bool = false) {
        guard let button = item.button, force || name != currentSymbol || button.image == nil else { return }
        currentSymbol = name
        let config = NSImage.SymbolConfiguration(pointSize: Self.iconPointSize, weight: Self.iconWeight)
        guard let symbol = (NSImage(systemSymbolName: name, accessibilityDescription: "BTPhone Info")
            ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: "BTPhone Info"))?
            .withSymbolConfiguration(config) else { return }
        let box = button.bounds.size
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let inWindow = button.convert(button.bounds, to: nil).origin
        // Quanto a origem do botão está fora do grade de pixels (0…1 pixel).
        let fx = inWindow.x * scale - (inWindow.x * scale).rounded(.down)
        let fy = inWindow.y * scale - (inWindow.y * scale).rounded(.down)
        let s = symbol.size
        let image = NSImage(size: box, flipped: false) { rect in
            let x = (((rect.width - s.width) / 2 * scale).rounded() - fx) / scale
            let y = (((rect.height - s.height) / 2 * scale).rounded() - fy) / scale
            symbol.draw(in: NSRect(x: x, y: y, width: s.width, height: s.height))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "BTPhone Info"
        button.imageScaling = .scaleNone
        button.imagePosition = .imageOnly
        button.image = image
    }

    var isOpen: Bool { panel?.isVisible ?? false }

    @objc func toggle() {
        isOpen ? close() : open()
    }

    func open() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        MenuPanelState.shared.outputListOpen = false
        fitAndPosition()
        panel.alphaValue = 0
        // Sem virar a janela ativa, como os pop-ups: o macOS desenha o vidro de janela
        // ativa mais transparente, e o painel ficaria diferente do resto.
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        item.button?.highlight(true)
        // Clique fora (em outro app, na mesa ou em outra janela do app) fecha, como num menu.
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel, event.window !== self.item.button?.window { self.close() }
            return event
        }
    }

    func close() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m) }
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        outsideMonitor = nil
        keyMonitor = nil
        item.button?.highlight(false)
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    private func makePanel() -> MenuPanelWindow {
        let panel = MenuPanelWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 300),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        // Os controles se desenham como numa janela ativa, mesmo o painel não sendo.
        let root = AnyView(MenuBarPanel()
            .environment(\.controlActiveState, .key)
            .environment(store)
            .environment(\.locale, AppSettings.shared.language.locale))
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        self.host = host
        // A lista de saídas abre e fecha dentro do painel: a janela acompanha o tamanho, presa pelo topo.
        resizeObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: host, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitAndPosition() }
        }
        host.postsFrameChangedNotifications = true
        return panel
    }

    private var fitting = false

    /// Tamanho do conteúdo e posição logo abaixo do ícone, dentro da tela.
    private func fitAndPosition() {
        guard !fitting, let panel, let host, let button = item.button, let buttonWindow = button.window else { return }
        fitting = true
        defer { fitting = false }
        let size = host.fittingSize
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? anchor
        var x = anchor.midX - size.width / 2
        x = min(max(x, area.minX + 4), area.maxX - size.width - 4)
        let top = anchor.minY - 2
        let frame = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}

/// Janela flutuante (painel da barra de menus e pop-ups) que se desenha sempre como
/// janela ativa. Numa janela inativa o macOS troca o Liquid Glass por uma versão
/// achatada (mais desfoque, sem refração nem brilho nas bordas), que quase não muda
/// com a transparência. Estas janelas nunca são a ativa, então ficariam sempre assim.
/// Só muda o desenho: o teclado continua no app em que você está.
class GlassPanel: NSPanel {
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func _hasMainAppearance() -> Bool { true }
}

/// Painel sem borda que nunca vira a janela ativa (não toma o teclado de outro app).
final class MenuPanelWindow: GlassPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Ações de janela para quem está fora de uma cena do SwiftUI (o painel da barra de menus).
@MainActor
enum AppWindows {
    /// Guardado pela janela principal e pelos ajustes quando aparecem.
    static var openWindow: OpenWindowAction?

    static func openMain() {
        MenuBarController.shared?.close()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }) {
            window.makeKeyAndOrderFront(nil)
        } else if let openWindow {
            openWindow(id: "main")
        } else {
            // Sem janela aberta: o SwiftUI cria uma, como ao clicar no ícone do Dock.
            _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
        }
    }

    static func openSettings(tab: AppSettings.SettingsTab? = nil) {
        MenuBarController.shared?.close()
        if let tab { AppSettings.shared.settingsTab = tab }
        NSApp.activate()
        // O item "Ajustes…" do menu do app (⌘,) é o caminho que o SwiftUI aceita fora de uma cena.
        if let appMenu = NSApp.mainMenu?.items.first?.submenu,
           let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }) {
            appMenu.performActionForItem(at: index)
        }
    }
}
