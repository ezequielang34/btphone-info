import Foundation
import AppKit
import ApplicationServices

/// Troca o modo de ruído dos AirPods clicando, via Acessibilidade, no menu de
/// Som da Central de Controle. É o único caminho que funciona fora dos apps da
/// Apple: a API direta (CBController) exige um entitlement exclusivo da Apple.
///
/// Com o ícone de Som na barra de menus, abre o menu dele. Sem o ícone, abre a
/// Central de Controle (sempre presente) e o módulo de Som dela, que mostra a
/// mesma lista de saídas com os modos de audição.
enum ControlCenterBridge {
    enum Failure: LocalizedError {
        case notTrusted, controlCenterNotRunning, soundItemNotFound, optionNotFound(String)

        var errorDescription: String? {
            switch self {
            case .notTrusted: L("Permita o BTPhone Info em Ajustes › Privacidade e Segurança › Acessibilidade.")
            case .controlCenterNotRunning: L("A Central de Controle não está respondendo.")
            case .soundItemNotFound: L("Mostre o ícone de Som na barra de menus (Ajustes › Central de Controle › Som).")
            case .optionNotFound(let mode): L("A opção “%@” não apareceu no menu de Som. Os AirPods precisam ser a saída de áudio atual.", mode)
            }
        }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Nomes que o menu usa para cada modo (o macOS 27 chama Transparência de "Ambiente").
    static func labels(for mode: ListeningMode) -> [String] {
        switch mode {
        case .off: ["desativado", "desligado", "off"]
        case .noiseCancellation: ["cancelamento de ruído", "cancelamento de ruido", "noise cancellation"]
        case .transparency: ["ambiente", "transparência", "transparencia", "transparency", "ambient"]
        case .adaptive: ["adaptável", "adaptativo", "adaptive"]
        }
    }

    /// Títulos da seção do menu de Som que contém os modos.
    private static let sectionHeadings = ["modo de audição", "modo de escuta", "controle de ruído",
                                          "listening mode", "noise control"]

    // MARK: Troca de modo

    /// Bloqueante (abre o menu, espera ele aparecer, clica). Chame fora da main thread.
    static func setMode(_ mode: ListeningMode) throws {
        guard isTrusted else { throw Failure.notTrusted }
        let apps = hostApps()
        guard !apps.isEmpty else { throw Failure.controlCenterNotRunning }
        let opener: AXUIElement
        var needsSoundModule = false
        if let soundItem = soundMenuItem(in: apps) {
            opener = soundItem
        } else if let cc = controlCenterItem(in: apps) {
            opener = cc
            needsSoundModule = true
        } else {
            throw Failure.soundItemNotFound
        }

        AXUIElementPerformAction(opener, kAXPressAction as CFString)
        defer { closeMenu(apps: apps, item: opener) }

        let wanted = labels(for: mode)
        var expanded = false
        // O menu leva alguns décimos de segundo para montar.
        for attempt in 0..<30 {
            Thread.sleep(forTimeInterval: 0.1)
            let elements = menuElements(in: apps)
            if needsSoundModule {
                // Central de Controle aberta: entra no módulo de Som quando ele aparecer.
                if let module = elements.first(where: { string($0, kAXIdentifierAttribute) == "module-Sound" }) {
                    AXUIElementPerformAction(module, kAXPressAction as CFString)
                    needsSoundModule = false
                }
                continue
            }
            if let option = listeningOption(in: elements, wanted: wanted) {
                if (valueText(option) ?? "") != "1" {
                    AXUIElementPerformAction(option, kAXPressAction as CFString)
                    Thread.sleep(forTimeInterval: 0.3)
                }
                return
            }
            // Se a seção do fone estiver recolhida, expande uma vez.
            if !expanded, attempt >= 5,
               let triangle = elements.first(where: { string($0, kAXRoleAttribute) == "AXDisclosureTriangle"
                   && (string($0, kAXIdentifierAttribute) ?? "").hasPrefix("sound-device") && valueText($0) == "0" }) {
                AXUIElementPerformAction(triangle, kAXPressAction as CFString)
                expanded = true
            }
        }
        throw Failure.optionNotFound(mode.title)
    }

    /// Elementos das janelas de menu, em ordem de leitura, sem os do próprio app
    /// (o MenuBarAgent espelha as janelas de outros apps na árvore dele).
    private static func menuElements(in apps: [AXUIElement]) -> [AXUIElement] {
        let me = getpid()
        var result: [AXUIElement] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            var pid: pid_t = 0
            AXUIElementGetPid(e, &pid)
            if pid == me || string(e, kAXRoleAttribute) == "AXApplication" { return }
            result.append(e)
            if depth < 16 { children(of: e).forEach { walk($0, depth + 1) } }
        }
        for app in apps {
            for window in children(of: copy(app, kAXWindowsAttribute)) { walk(window, 0) }
        }
        return result
    }

    /// Procura a opção só dentro da seção "Modo de Audição", para não confundir
    /// com itens de outras seções (ex.: "Desativada" em Detecção de Conversa).
    private static func listeningOption(in elements: [AXUIElement], wanted: [String]) -> AXUIElement? {
        var inSection = false
        for e in elements {
            let role = string(e, kAXRoleAttribute) ?? ""
            let label = (string(e, kAXDescriptionAttribute) ?? string(e, kAXTitleAttribute) ?? "")
                .lowercased().trimmingCharacters(in: .whitespaces)
            if role == "AXHeading" {
                inSection = sectionHeadings.contains(label)
                continue
            }
            if inSection, ["AXCheckBox", "AXButton", "AXRadioButton"].contains(role), wanted.contains(label) {
                return e
            }
        }
        return nil
    }

    // MARK: Diagnóstico

    /// Abre o menu de Som e grava a árvore de Acessibilidade em
    /// ~/Library/Caches/btphone-ax.txt. Usado com `open … --args --dump-cc`.
    #if DEBUG
    static func dumpSoundMenu() {
        var out = "trusted=\(isTrusted)\n"
        defer {
            let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/btphone-ax.txt")
            try? out.write(to: url, atomically: true, encoding: .utf8)
        }
        let apps = hostApps()
        guard isTrusted, !apps.isEmpty else { out += "sem acesso\n"; return }
        guard let sound = soundMenuItem(in: apps) else { out += "item de Som não encontrado\n"; return }
        out += "som: \(describe(sound))\n"
        AXUIElementPerformAction(sound, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 1.2)
        for (i, app) in apps.enumerated() {
            out += "== app \(hostBundleIDs[i])\n"
            for window in children(of: copy(app, kAXWindowsAttribute)) {
                dump(window, depth: 0, into: &out)
            }
        }
        closeMenu(apps: apps, item: sound)
    }
    #endif

    // MARK: Árvore AX

    /// Varre a faixa da barra de menus de cada tela perguntando ao sistema qual
    /// elemento de Acessibilidade está em cada ponto.
    static func menuBarScan() -> [(AXUIElement, pid_t)] {
        let system = AXUIElementCreateSystemWide()
        var seen = Set<String>()
        var result: [(AXUIElement, pid_t)] = []
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            let f = screen.frame
            let y = Float(primaryHeight - f.maxY + 12)   // coordenadas AX: origem no topo
            var x = Float(f.minX)
            while x < Float(f.maxX) {
                var element: AXUIElement?
                if AXUIElementCopyElementAtPosition(system, x, y, &element) == .success, let element {
                    var pid: pid_t = 0
                    AXUIElementGetPid(element, &pid)
                    let key = "\(pid)|\(describe(element))"
                    if seen.insert(key).inserted { result.append((element, pid)) }
                }
                x += 6
            }
        }
        return result
    }

    private static func actions(_ e: AXUIElement) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(e, &names)
        return (names as? [String]) ?? []
    }

    /// Processos que podem hospedar o ícone e o menu de Som: no macOS 27 os
    /// ícones ficam no MenuBarAgent e o conteúdo dos menus na Central de Controle.
    private static let hostBundleIDs = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]

    private static func hostApps() -> [AXUIElement] {
        hostBundleIDs.compactMap { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map {
                let app = AXUIElementCreateApplication($0.processIdentifier)
                AXUIElementSetMessagingTimeout(app, 2)
                return app
            }
        }
    }

    private static func isSoundItem(_ item: AXUIElement) -> Bool {
        let id = (string(item, kAXIdentifierAttribute) ?? "").lowercased()
        if id == "com.apple.menuextra.sound" { return true }
        guard string(item, kAXSubroleAttribute) == "AXMenuExtra" else { return false }
        let desc = [string(item, kAXDescriptionAttribute), string(item, kAXTitleAttribute)]
            .compactMap { $0?.lowercased() }
        return desc.contains("som") || desc.contains("sound")
    }

    private static func soundMenuItem(in apps: [AXUIElement]) -> AXUIElement? {
        for app in apps {
            if let item = children(of: copy(app, "AXExtrasMenuBar")).first(where: isSoundItem) { return item }
        }
        // Reserva: procura o ícone direto na barra de menus.
        return menuBarScan().map(\.0).first(where: isSoundItem)
    }

    /// Ícone da Central de Controle, que o macOS sempre mostra na barra de menus.
    private static func controlCenterItem(in apps: [AXUIElement]) -> AXUIElement? {
        let isCC: (AXUIElement) -> Bool = { string($0, kAXIdentifierAttribute) == "com.apple.menuextra.controlcenter" }
        for app in apps {
            if let item = children(of: copy(app, "AXExtrasMenuBar")).first(where: isCC) { return item }
        }
        return menuBarScan().map(\.0).first(where: isCC)
    }

    private static func closeMenu(apps: [AXUIElement], item: AXUIElement) {
        // Fecha o menu clicando de novo no ícone, se a janela dele ainda estiver aberta.
        let open = apps.contains { app in
            children(of: copy(app, kAXWindowsAttribute)).contains { string($0, kAXSubroleAttribute) == "AXSystemDialog" }
        }
        if open { AXUIElementPerformAction(item, kAXPressAction as CFString) }
    }

    private static func dump(_ element: AXUIElement, depth: Int, into out: inout String) {
        out += String(repeating: "  ", count: depth) + describe(element) + "\n"
        guard depth < 16 else { return }
        for child in children(of: element) { dump(child, depth: depth + 1, into: &out) }
    }

    private static func describe(_ e: AXUIElement) -> String {
        let parts: [(String, String?)] = [
            ("role", string(e, kAXRoleAttribute)), ("sub", string(e, kAXSubroleAttribute)),
            ("id", string(e, kAXIdentifierAttribute)), ("title", string(e, kAXTitleAttribute)),
            ("desc", string(e, kAXDescriptionAttribute)), ("value", valueText(e)),
        ]
        return parts.compactMap { k, v in v.flatMap { $0.isEmpty ? nil : "\(k)=\($0)" } }.joined(separator: " ")
    }

    private static func copy(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &value) == .success ? value : nil
    }

    private static func string(_ e: AXUIElement, _ attr: String) -> String? {
        copy(e, attr) as? String
    }

    private static func valueText(_ e: AXUIElement) -> String? {
        guard let v = copy(e, kAXValueAttribute) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    private static func children(of value: CFTypeRef?) -> [AXUIElement] {
        guard let value else { return [] }
        if CFGetTypeID(value) == AXUIElementGetTypeID() {
            let element = value as! AXUIElement
            return (copy(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return (value as? [AXUIElement]) ?? []
    }
}
