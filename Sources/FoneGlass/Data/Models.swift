import Foundation
import SwiftUI
import CoreAudio

// MARK: - Tipo de dispositivo

enum DeviceKind: String {
    case airpods, airpodsPro, airpodsMax, beats, headphones, headset, speaker
    case phone, computer, keyboard, mouse, gamepad, other

    var isAudio: Bool {
        switch self {
        case .airpods, .airpodsPro, .airpodsMax, .beats, .headphones, .headset, .speaker: true
        default: false
        }
    }

    var isAirPodsFamily: Bool { self == .airpods || self == .airpodsPro }

    var symbol: String {
        switch self {
        case .airpods: "airpods"
        case .airpodsPro: "airpodspro"
        case .airpodsMax: "airpodsmax"
        case .beats: "beats.headphones"
        case .headphones, .headset: "headphones"
        case .speaker: "hifispeaker.fill"
        case .phone: "iphone"
        case .computer: "laptopcomputer"
        case .keyboard: "keyboard"
        case .mouse: "computermouse"
        case .gamepad: "gamecontroller"
        case .other: "dot.radiowaves.left.and.right"
        }
    }

    var label: String {
        switch self {
        case .airpods: "AirPods"
        case .airpodsPro: "AirPods Pro"
        case .airpodsMax: "AirPods Max"
        case .beats: "Beats"
        case .headphones: L("Fone de ouvido")
        case .headset: L("Headset")
        case .speaker: L("Alto-falante")
        case .phone: L("Telefone")
        case .computer: L("Computador")
        case .keyboard: L("Teclado")
        case .mouse: L("Mouse")
        case .gamepad: L("Controle")
        case .other: L("Dispositivo")
        }
    }

    var accent: Color {
        switch self {
        case .airpods, .airpodsPro, .airpodsMax: .teal
        case .beats: .red
        case .headphones, .headset: .indigo
        case .speaker: .orange
        default: .blue
        }
    }
}

// MARK: - Bateria

struct BatteryInfo: Equatable {
    var single: Int?
    var left: Int?
    var right: Int?
    var caseLevel: Int?

    var isEmpty: Bool { single == nil && left == nil && right == nil && caseLevel == nil }

    /// Menor nível entre os componentes, usado na lista lateral.
    var summary: Int? {
        if let single { return single }
        let buds = [left, right].compactMap { $0 }
        return buds.min() ?? caseLevel
    }

    func merged(with fallback: BatteryInfo?) -> BatteryInfo {
        guard let fallback else { return self }
        return BatteryInfo(single: single ?? fallback.single,
                           left: left ?? fallback.left,
                           right: right ?? fallback.right,
                           caseLevel: caseLevel ?? fallback.caseLevel)
    }
}

// MARK: - Modo de escuta (cancelamento de ruído)

enum ListeningMode: UInt8, CaseIterable, Identifiable {
    case off = 1
    case noiseCancellation = 2
    case transparency = 3
    case adaptive = 4

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .off: L("Desligado")
        case .noiseCancellation: L("Cancelamento")
        case .transparency: L("Transparência")
        case .adaptive: L("Adaptativo")
        }
    }

    var symbol: String {
        switch self {
        case .off: "circle.slash"
        case .noiseCancellation: "waveform.slash"
        case .transparency: "ear.and.waveform"
        case .adaptive: "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .off: .gray
        case .noiseCancellation: .indigo
        case .transparency: .teal
        case .adaptive: .purple
        }
    }
}

// MARK: - Qualidade do link de áudio (log "AuLQ" do bluetoothd)

struct LinkQuality: Equatable {
    var deviceName: String
    var bitrateKbps: Int?
    var codec: String?
    var band: String?
    var jitterBufferMs: Int?
    var noiseFloor: Int?
    var retransmissionPercent: Int?
    var rssi: Int?
    var snr: Int?
    var timestamp: Date
}

// MARK: - Dados do system_profiler

struct ProfilerDevice: Equatable {
    var name: String
    var address: String
    var firmware: String?
    var vendorID: String?
    var productID: String?
    var services: String?
    var minorType: String?
    var serial: String?
    var serialLeft: String?
    var serialRight: String?
    var caseVersion: String?
    var battery: BatteryInfo
    var rssi: Int?
}

struct ControllerInfo: Equatable {
    var chipset: String?
    var firmware: String?
    var address: String?
    var transport: String?
    var services: String?
    var vendor: String?
    var productID: String?
    var lmpVersion: Int?
    var poweredOn: Bool

    var bluetoothVersion: String? {
        guard let lmpVersion else { return nil }
        if let v = BluetoothVersion.name(lmp: lmpVersion) { return "Bluetooth \(v)" }
        return "LMP \(lmpVersion)"
    }
}

/// Versão do Bluetooth a partir da versão LMP (tabela "Link Manager Version" do Bluetooth SIG).
enum BluetoothVersion {
    static func name(lmp: Int) -> String? {
        let map: [Int: String] = [0: "1.0b", 1: "1.1", 2: "1.2", 3: "2.0", 4: "2.1", 5: "3.0",
                                  6: "4.0", 7: "4.1", 8: "4.2", 9: "5.0", 10: "5.1",
                                  11: "5.2", 12: "5.3", 13: "5.4", 14: "6.0", 15: "6.1", 16: "6.2"]
        return map[lmp]
    }
}

// MARK: - Rota de áudio (CoreAudio)

/// Formato físico de saída (profundidade, ponto flutuante e canais).
struct StreamFormat: Hashable, Sendable {
    var bits: UInt32
    var channels: UInt32
    var isFloat: Bool

    init(bits: UInt32, channels: UInt32, isFloat: Bool) {
        self.bits = bits
        self.channels = channels
        self.isFloat = isFloat
    }

    init(_ d: AudioStreamBasicDescription) {
        self.init(bits: d.mBitsPerChannel, channels: d.mChannelsPerFrame, isFloat: d.mFormatFlags & kAudioFormatFlagIsFloat != 0)
    }

    var label: String {
        let ch = channels == 1 ? L("mono") : channels == 2 ? L("estéreo") : "\(channels) ch"
        return "\(bits)-bit\(isFloat ? " float" : "") \(ch)"
    }
}

struct AudioRouteInfo: Equatable {
    /// Taxas e formatos que a saída aceita (para trocar no card Volume e saída).
    var availableRates: [Double] = []
    var availableFormats: [StreamFormat] = []
    var outputID: AudioDeviceID?
    var inputID: AudioDeviceID?
    var sampleRate: Double?
    var inputSampleRate: Double?
    var bitDepth: UInt32?
    var channels: UInt32?
    var isFloat: Bool = false
    var latencyMs: Double?
    var volume: Float?
    var balance: Float?
    var muted: Bool?
    var isDefaultOutput = false
    var isDefaultInput = false
    var isPlaying = false
    var micInUse = false

    /// Taxas de 8/16/24/32 kHz indicam o perfil de chamada (HFP), que derruba a qualidade.
    var currentFormat: StreamFormat? {
        guard let bitDepth, bitDepth > 0, let channels else { return nil }
        return StreamFormat(bits: bitDepth, channels: channels, isFloat: isFloat)
    }

    var isCallProfile: Bool {
        guard let sampleRate else { return false }
        return sampleRate <= 32_000
    }

    var profileName: String {
        if sampleRate == nil { return "—" }
        return isCallProfile ? L("HFP (chamada)") : L("A2DP (alta qualidade)")
    }
}

// MARK: - Amostra do histórico de sinal

struct SignalSample: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let rssi: Int?
    let bitrate: Int?
}

// MARK: - Dispositivo completo

struct HeadphoneDevice: Identifiable, Equatable {
    let id: String              // endereço normalizado (hex maiúsculo, sem separadores)
    var name: String
    var address: String
    var isConnected: Bool
    var isPaired: Bool
    var kind: DeviceKind
    var classMajor: UInt32
    var classMinor: UInt32
    var classOfDevice: UInt32
    var rssi: Int?
    var battery: BatteryInfo
    var batteryIsLive: Bool
    var listeningMode: ListeningMode?
    var availableModes: [ListeningMode]
    var primaryInEar: Bool?
    var secondaryInEar: Bool?
    var linkType: String?
    var encryption: String?
    var powerMode: String?
    var sniffIntervalMs: Double?
    var connectionHandle: UInt16?
    var codecID: UInt8?
    var lastAccess: Date?
    var profiler: ProfilerDevice?
    var audio: AudioRouteInfo?
    var link: LinkQuality?
    /// Versão LMP informada pelo próprio fone na conexão.
    var remoteLMPVersion: UInt8? = nil
    /// Bluetooth, ou fone com fio no P2 ou no USB (esses não têm dados de Bluetooth).
    var connection: AudioConnection = .bluetooth
    /// Fabricante informado pelo Core Audio (fones com fio).
    var manufacturer: String? = nil

    var isWired: Bool { connection != .bluetooth }

    /// Fone com fio, montado a partir do dispositivo de áudio do Core Audio.
    static func wired(_ w: WiredHeadphone) -> HeadphoneDevice {
        HeadphoneDevice(
            id: "wired-" + w.uid, name: w.name, address: "",
            isConnected: true, isPaired: false, kind: w.input != nil ? .headset : .headphones,
            classMajor: 0, classMinor: 0, classOfDevice: 0,
            rssi: nil, battery: BatteryInfo(), batteryIsLive: false,
            listeningMode: nil, availableModes: [],
            primaryInEar: nil, secondaryInEar: nil,
            linkType: nil, encryption: nil, powerMode: nil, sniffIntervalMs: nil,
            connectionHandle: nil, codecID: nil, lastAccess: nil, profiler: nil,
            audio: AudioSystem.routeInfo(output: w.output, input: w.input), link: nil,
            connection: w.connection, manufacturer: w.manufacturer)
    }

    /// Ex.: "6.0". Versões que a tabela ainda não conhece aparecem como "LMP n".
    var bluetoothVersion: String? {
        guard let lmp = remoteLMPVersion.map(Int.init) else { return nil }
        return BluetoothVersion.name(lmp: lmp) ?? "LMP \(lmp)"
    }

    var supportsListeningModes: Bool { availableModes.count > 1 }

    var displayCodec: String? {
        if let c = link?.codec { return c }
        if audio?.isCallProfile == true { return "mSBC / CVSD (HFP)" }
        return nil
    }

    var vendorName: String? {
        guard let v = profiler?.vendorID else { return nil }
        let known: [String: String] = ["0x004C": "Apple", "0x009E": "Bose", "0x054C": "Sony",
                                       "0x0075": "Samsung", "0x046D": "Logitech", "0x000A": "Qualcomm"]
        let key = String(v.prefix(6)).uppercased().replacingOccurrences(of: "0X", with: "0x")
        if v.contains("(") { return v }
        return known[key].map { "\(v) (\($0))" } ?? v
    }
}

/// Como o fone está ligado ao Mac.
enum AudioConnection: Equatable, Sendable {
    case bluetooth, jack, usb

    var label: String {
        switch self {
        case .bluetooth: "Bluetooth"
        case .jack: L("P2 (3,5 mm)")
        case .usb: "USB"
        }
    }

    var symbol: String {
        switch self {
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .jack: "cable.connector.horizontal"
        case .usb: "cable.connector"
        }
    }
}

/// Fone com fio encontrado no Core Audio.
struct WiredHeadphone: Equatable, Sendable {
    var uid: String
    var name: String
    var manufacturer: String?
    var connection: AudioConnection
    var output: AudioDeviceID
    var input: AudioDeviceID?
}

// MARK: - Utilidades

enum BTAddress {
    static func normalize(_ s: String) -> String {
        s.uppercased().filter { $0.isHexDigit }
    }

    static func pretty(_ s: String) -> String {
        let hex = Array(normalize(s))
        guard hex.count == 12 else { return s.uppercased() }
        return stride(from: 0, to: 12, by: 2).map { String(hex[$0..<$0 + 2]) }.joined(separator: ":")
    }
}

extension String {
    var normalizedName: String {
        precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
