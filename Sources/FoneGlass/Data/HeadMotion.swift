import CoreMotion
import Foundation
import Observation

/// Movimento da cabeça lido dos sensores dos AirPods (AirPods Pro, AirPods 3ª geração
/// ou mais novos, AirPods Max e alguns Beats), para mostrar o rastreamento ao vivo.
/// Só roda enquanto a aba de Áudio Espacial está aberta. Nada é gravado.
@MainActor
@Observable
final class HeadMotion {
    static let shared = HeadMotion()

    enum State: Equatable {
        case idle
        /// O Mac não tem acesso ao movimento (permissão negada nos Ajustes do Sistema).
        case denied
        /// Nenhum fone com sensor de movimento conectado.
        case noHeadphones
        case tracking
    }

    private(set) var state: State = .idle
    /// Ângulos em graus, relativos à posição "centralizada": virar (yaw), inclinar (pitch), tombar (roll).
    private(set) var yaw = 0.0
    private(set) var pitch = 0.0
    private(set) var roll = 0.0

    @ObservationIgnored private let manager = CMHeadphoneMotionManager()
    @ObservationIgnored private var reference: CMAttitude?
    @ObservationIgnored private var recenterNext = true
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var lastUpdate = Date.distantPast
    @ObservationIgnored private var watchdog: Timer?

    private init() {}

    func start() {
        users += 1
        guard users == 1 else { return }
        begin()
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        watchdog?.invalidate()
        watchdog = nil
        state = .idle
    }

    /// A posição atual passa a ser a de frente.
    func recenter() { recenterNext = true }

    private func begin() {
        if CMHeadphoneMotionManager.authorizationStatus() == .denied || CMHeadphoneMotionManager.authorizationStatus() == .restricted {
            state = .denied
            return
        }
        guard manager.isDeviceMotionAvailable else { state = .noHeadphones; return }
        state = .noHeadphones
        recenterNext = true
        // Sem leitura por 1,5 s: o fone saiu (ou tirou dos ouvidos).
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .tracking, Date().timeIntervalSince(self.lastUpdate) > 1.5 else { return }
                self.state = .noHeadphones
                self.recenterNext = true
            }
        }
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            MainActor.assumeIsolated {
                guard let self, self.users > 0 else { return }
                if error != nil, CMHeadphoneMotionManager.authorizationStatus() == .denied {
                    self.state = .denied
                    return
                }
                guard let motion else { return }
                self.apply(motion.attitude)
            }
        }
    }

    private func apply(_ attitude: CMAttitude) {
        lastUpdate = Date()
        if recenterNext || reference == nil {
            reference = attitude.copy() as? CMAttitude
            recenterNext = false
        }
        if let reference { attitude.multiply(byInverseOf: reference) }
        let deg = 180 / Double.pi
        let y = attitude.yaw * deg, p = attitude.pitch * deg, r = attitude.roll * deg
        // Só redesenha quando muda pelo menos meio grau.
        if abs(y - yaw) >= 0.5 { yaw = y }
        if abs(p - pitch) >= 0.5 { pitch = p }
        if abs(r - roll) >= 0.5 { roll = r }
        if state != .tracking { state = .tracking }
    }
}
