import AppKit
import CoreBluetooth
import CoreMotion
import Foundation
import Observation
import Security

/// As permissões do macOS que o app usa, com o estado de cada uma, para a aba Permissões.
/// Quem guarda as permissões é o macOS, presas à assinatura do app: com a assinatura
/// fixa (veja build.sh), elas continuam valendo depois de cada atualização.
@MainActor
@Observable
final class Permissions {
    static let shared = Permissions()

    enum Kind: CaseIterable, Identifiable {
        case bluetooth, accessibility, audioCapture, motion
        var id: Self { self }
    }

    enum State: Equatable {
        case granted
        case denied
        /// Ainda não foi pedida.
        case notAsked
    }

    private(set) var states: [Kind: State] = [:]

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var bluetoothProbe: CBCentralManager?
    @ObservationIgnored private var motionProbe: CMHeadphoneMotionManager?

    private init() {
        refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Enquanto a aba está aberta, confere de tempos em tempos (a pessoa pode estar
    /// mudando nos Ajustes do Sistema ao lado).
    func setVisible(_ visible: Bool) {
        timer?.invalidate()
        timer = nil
        guard visible else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        var new: [Kind: State] = [:]
        switch CBManager.authorization {
        case .allowedAlways: new[.bluetooth] = .granted
        case .notDetermined: new[.bluetooth] = .notAsked
        default: new[.bluetooth] = .denied
        }
        new[.accessibility] = ControlCenterBridge.isTrusted ? .granted : .denied
        switch AudioCapturePermission.preflight() {
        case .authorized: new[.audioCapture] = .granted
        case .denied: new[.audioCapture] = .denied
        case .unknown: new[.audioCapture] = .notAsked
        }
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: new[.motion] = .granted
        case .notDetermined: new[.motion] = .notAsked
        default: new[.motion] = .denied
        }
        if new != states { states = new }
    }

    var allGranted: Bool { Kind.allCases.allSatisfy { states[$0] == .granted } }

    /// Assinado com o certificado fixo (e não ad-hoc): o macOS reconhece cada build novo
    /// como o mesmo app e mantém as permissões depois de atualizar.
    let stableSignature: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return false }
        let flags = (dict[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let adhoc: UInt32 = 0x0002
        return flags & adhoc == 0 && dict[kSecCodeInfoCertificates as String] != nil
    }()

    /// Pede a permissão (se o macOS ainda não perguntou) ou abre o lugar certo nos
    /// Ajustes do Sistema.
    func request(_ kind: Kind) {
        let state = states[kind] ?? .notAsked
        switch kind {
        case .bluetooth:
            if state == .notAsked {
                bluetoothProbe = CBCentralManager(delegate: nil, queue: nil)
            } else {
                openSettings("Privacy_Bluetooth")
            }
        case .accessibility:
            ControlCenterBridge.requestTrust()
        case .audioCapture:
            if state == .notAsked {
                AudioCapturePermission.request { _ in
                    Task { @MainActor in Permissions.shared.refresh() }
                }
            } else {
                openSettings("Privacy_AudioCapture")
            }
        case .motion:
            if state == .notAsked {
                // O macOS só pergunta quando o app começa a ler o movimento dos fones.
                let probe = CMHeadphoneMotionManager()
                motionProbe = probe
                probe.startDeviceMotionUpdates(to: .main) { _, _ in }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    self?.motionProbe?.stopDeviceMotionUpdates()
                    self?.motionProbe = nil
                    self?.refresh()
                }
            } else {
                openSettings("Privacy_Motion")
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.refresh()
        }
    }

    private func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
