import AppKit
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
    /// Recebe cada leitura (graus, já centralizada), para o áudio espacial.
    @ObservationIgnored var onAttitude: ((Double, Double, Double) -> Void)?
    @ObservationIgnored private var lastUpdate = Date.distantPast
    /// Centralização automática: posição em que a cabeça parou e desde quando.
    @ObservationIgnored private var stillSince = Date()
    @ObservationIgnored private var stillAnchor = (yaw: 0.0, pitch: 0.0, roll: 0.0)
    /// Tempo parado até centralizar sozinho, e quanto a cabeça pode mexer e ainda contar como parada.
    static let autoRecenterDelay: TimeInterval = 5
    static let stillTolerance = 3.0
    /// Momento da última centralização automática (para a aba mostrar um aviso rápido).
    private(set) var autoRecenteredAt: Date?
    @ObservationIgnored private var watchdog: Timer?

    private init() {
        // Toda vez que o app abre (ou volta para a frente), a posição atual é a de frente.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recenter() }
        }
    }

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
    func recenter() {
        recenterNext = true
        stillAnchor = (0, 0, 0)
        stillSince = Date()
    }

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
                self.onAttitude?(0, 0, 0)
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
        onAttitude?(y, p, r)
        // Só redesenha quando muda pelo menos meio grau.
        if abs(y - yaw) >= 0.5 { yaw = y }
        if abs(p - pitch) >= 0.5 { pitch = p }
        if abs(r - roll) >= 0.5 { roll = r }
        if state != .tracking { state = .tracking }
        autoRecenter(y, p, r)
    }

    /// Cabeça parada por 5 s fora do centro (ex.: virou para outra tela e ficou):
    /// essa posição passa a ser a de frente.
    #if DEBUG
    var debugStill: String { String(format: "parado=%.1fs âncora=(%+.0f %+.0f %+.0f) amostras=%d", Date().timeIntervalSince(stillSince), stillAnchor.yaw, stillAnchor.pitch, stillAnchor.roll, debugSamples) }
    var debugSamples = 0
    #endif

    private func autoRecenter(_ y: Double, _ p: Double, _ r: Double) {
        #if DEBUG
        debugSamples += 1
        #endif
        let moved = max(abs(y - stillAnchor.yaw), abs(p - stillAnchor.pitch), abs(r - stillAnchor.roll))
        if moved > Self.stillTolerance {
            stillAnchor = (y, p, r)
            stillSince = Date()
            return
        }
        let offCenter = max(abs(y), abs(p), abs(r))
        guard offCenter > Self.stillTolerance, Date().timeIntervalSince(stillSince) >= Self.autoRecenterDelay else { return }
        recenterNext = true
        stillAnchor = (0, 0, 0)
        stillSince = Date()
        autoRecenteredAt = Date()
    }
}
