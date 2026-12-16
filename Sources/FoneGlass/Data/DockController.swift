import AppKit

/// Fechar a janela principal não encerra o app: ele sai do Dock e continua
/// na barra de menus. Quando a janela volta a abrir, o ícone volta ao Dock.
@MainActor
enum DockController {
    private static var observers: [NSObjectProtocol] = []

    static func install() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, isMain(window) else { return }
            MainActor.assumeIsolated {
                // A janela que está fechando ainda conta como visível neste momento.
                let others = NSApp.windows.contains { $0 !== window && isMain($0) && $0.isVisible }
                if !others { NSApp.setActivationPolicy(.accessory) }
            }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, isMain(window) else { return }
            MainActor.assumeIsolated {
                if NSApp.activationPolicy() != .regular {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
            }
        })
    }

    /// Janela do `WindowGroup(id: "main")`: o SwiftUI usa identificadores como "main-AppWindow-1".
    private static func isMain(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") ?? false
    }
}
