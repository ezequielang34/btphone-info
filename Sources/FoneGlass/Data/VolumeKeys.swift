import AppKit
import CoreAudio
import CoreGraphics

/// Com o aviso de volume ligado, o app atende ele mesmo as teclas de volume e de mudo
/// do teclado: muda o volume da saída atual e não deixa o pop-up do macOS aparecer,
/// para só o aviso do app ficar na tela. Precisa da permissão de Acessibilidade;
/// sem ela (ou numa saída sem controle de volume), as teclas seguem para o sistema.
@MainActor
final class VolumeKeys {
    static let shared = VolumeKeys()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retryTimer: Timer?

    /// Passo de cada toque, como o do macOS (16 passos; com ⌥⇧, 64).
    private let step: Float = 1 / 16
    private let fineStep: Float = 1 / 64

    private init() {}

    var isActive: Bool { tap != nil }

    /// Liga ou desliga conforme os Ajustes. Sem Acessibilidade, tenta de novo de tempos
    /// em tempos, para começar a funcionar assim que a permissão for dada.
    func update() {
        let wanted = AppSettings.shared.showVolumePopup && AppSettings.shared.hideSystemVolumeHUD
        retryTimer?.invalidate()
        retryTimer = nil
        if !wanted { stop(); return }
        if tap == nil, !start() {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard VolumeKeys.shared.start() else { return }
                    VolumeKeys.shared.retryTimer?.invalidate()
                    VolumeKeys.shared.retryTimer = nil
                }
            }
        }
    }

    @discardableResult
    private func start() -> Bool {
        guard tap == nil else { return true }
        guard ControlCenterBridge.isTrusted else { return false }
        // NX_SYSDEFINED (14): o tipo de evento das teclas de mídia e de volume.
        let mask = CGEventMask(1) << 14
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: volumeKeysCallback, userInfo: nil) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    private func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        self.source = nil
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    enum Key { case up, down, mute }

    /// true = o app tratou a tecla e o evento é descartado (sem o pop-up do macOS).
    fileprivate func handle(_ key: Key, fine: Bool, isRepeat: Bool) -> Bool {
        guard let device = AudioSystem.defaultDevice(output: true), device != 0 else { return false }
        let muted = AudioSystem.muted(device) ?? false
        switch key {
        case .mute:
            guard !isRepeat else { return true }
            guard AudioSystem.muted(device) != nil else { return false }
            AudioSystem.setMuted(device, !muted)
        case .up, .down:
            guard let volume = AudioSystem.volume(device) else { return false }
            let delta = (fine ? fineStep : step) * (key == .up ? 1 : -1)
            // Arredonda para o passo, como o macOS faz.
            let unit = fine ? fineStep : step
            let target = min(max(((volume + delta) / unit).rounded() * unit, 0), 1)
            if muted { AudioSystem.setMuted(device, false) }
            AudioSystem.setVolume(device, target)
            if !isRepeat { playFeedback() }
        }
        return true
    }

    /// O som de "plim" ao mudar o volume, se estiver ligado em Ajustes do Sistema › Som.
    private func playFeedback() {
        guard UserDefaults(suiteName: UserDefaults.globalDomain)?.integer(forKey: "com.apple.sound.beep.feedback") == 1 else { return }
        let path = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
        NSSound(contentsOfFile: path, byReference: true)?.play()
    }
}

private func volumeKeysCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { VolumeKeys.shared.reenable() }
        return Unmanaged.passUnretained(event)
    }
    guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
        return Unmanaged.passUnretained(event)
    }
    let data = ns.data1
    let code = (data & 0xFFFF_0000) >> 16
    let state = (data & 0xFF00) >> 8   // 0xA = apertou, 0xB = soltou
    let isRepeat = data & 0x1 == 1
    let key: VolumeKeys.Key
    switch code {
    case 0: key = .up      // NX_KEYTYPE_SOUND_UP
    case 1: key = .down    // NX_KEYTYPE_SOUND_DOWN
    case 7: key = .mute    // NX_KEYTYPE_MUTE
    default: return Unmanaged.passUnretained(event)
    }
    let fine = ns.modifierFlags.contains([.option, .shift])
    let handled: Bool = MainActor.assumeIsolated {
        // Soltar a tecla: só é descartado se a mesma tecla foi tratada ao apertar.
        state == 0xA ? VolumeKeys.shared.handle(key, fine: fine, isRepeat: isRepeat) : VolumeKeys.shared.canHandle(key)
    }
    return handled ? nil : Unmanaged.passUnretained(event)
}

extension VolumeKeys {
    fileprivate func canHandle(_ key: Key) -> Bool {
        guard let device = AudioSystem.defaultDevice(output: true), device != 0 else { return false }
        return key == .mute ? AudioSystem.muted(device) != nil : AudioSystem.volume(device) != nil
    }
}
