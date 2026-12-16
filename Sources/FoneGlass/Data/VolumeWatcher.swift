import CoreAudio
import AudioToolbox
import Foundation

/// Acompanha o volume e o modo sem som da saída de áudio atual do Mac,
/// venham as mudanças do teclado, da Central de Controle ou de outro app.
@MainActor
final class VolumeWatcher {
    static let shared = VolumeWatcher()

    struct Change {
        let device: AudioDeviceID
        let volume: Float?
        let muted: Bool
    }

    /// Chamado a cada mudança de volume ou de mudo feita pelo usuário.
    var onChange: ((Change) -> Void)?

    private var device: AudioDeviceID = 0
    private var lastVolume: Float?
    private var lastMuted = false
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var suppressedUntil = Date.distantPast
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bindToDefaultOutput() }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block)
        bindToDefaultOutput()
    }

    /// Mudanças feitas pelos controles do próprio app não abrem o pop-up.
    func suppressBriefly() {
        suppressedUntil = Date().addingTimeInterval(0.8)
    }

    private func bindToDefaultOutput() {
        let id = AudioSystem.defaultDevice(output: true) ?? 0
        guard id != device else { return }
        removeListeners()
        device = id
        // Ao trocar de saída só guarda os valores: o pop-up é para mudanças de volume.
        lastVolume = AudioSystem.volume(id)
        lastMuted = AudioSystem.muted(id) ?? false
        guard id != 0 else { return }

        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
            (kAudioDevicePropertyVolumeScalar, 2),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
        ]
        for (selector, element) in selectors {
            var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                  mElement: element)
            guard AudioObjectHasProperty(id, &addr) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.check() }
            }
            if AudioObjectAddPropertyListenerBlock(id, &addr, .main, block) == noErr {
                listeners.append((id, addr, block))
            }
        }
    }

    private func removeListeners() {
        for (id, addr, block) in listeners {
            var addr = addr
            AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block)
        }
        listeners.removeAll()
    }

    private func check() {
        guard device != 0 else { return }
        let volume = AudioSystem.volume(device)
        let muted = AudioSystem.muted(device) ?? false
        // Vários avisos chegam juntos (volume geral e de cada canal): só conta se algo mudou.
        let volumeChanged = abs((volume ?? -1) - (lastVolume ?? -1)) > 0.004
        guard volumeChanged || muted != lastMuted else { return }
        lastVolume = volume
        lastMuted = muted
        guard Date() >= suppressedUntil else { return }
        onChange?(Change(device: device, volume: volume, muted: muted))
    }
}
