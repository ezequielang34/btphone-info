import Foundation
import CoreAudio
import AudioToolbox

/// Acesso ao CoreAudio: encontra o dispositivo de áudio do fone Bluetooth
/// e lê/escreve volume, balanço, mudo, latência e formato.
enum AudioSystem {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var addr = addr
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr,
              let cf = value?.takeRetainedValue() else { return nil }
        return cf as String
    }

    private static func ids(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var addr = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    static func deviceIDs() -> [AudioDeviceID] {
        ids(system, address(kAudioHardwarePropertyDevices))
    }

    private static func streams(_ id: AudioDeviceID, output: Bool) -> [AudioStreamID] {
        ids(id, address(kAudioDevicePropertyStreams,
                        output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput))
    }

    private static func isBluetooth(_ id: AudioDeviceID) -> Bool {
        guard let t: UInt32 = get(id, address(kAudioDevicePropertyTransportType), 0) else { return false }
        return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Dispositivos Bluetooth usam UID no formato "E5-30-1C-6F-FC-A6:output".
    static func endpoints(forAddress normalizedAddress: String, name: String) -> (output: AudioDeviceID?, input: AudioDeviceID?) {
        var output: AudioDeviceID?
        var input: AudioDeviceID?
        for id in deviceIDs() where isBluetooth(id) {
            let uid = string(id, kAudioDevicePropertyDeviceUID) ?? ""
            let uidAddress = BTAddress.normalize(uid.components(separatedBy: ":").first ?? "")
            let matches = uidAddress == normalizedAddress
                || (uidAddress.count != 12 && (string(id, kAudioObjectPropertyName) ?? "").normalizedName == name.normalizedName)
            guard matches else { continue }
            if !streams(id, output: true).isEmpty { output = id }
            if !streams(id, output: false).isEmpty { input = id }
        }
        return (output, input)
    }

    // MARK: Padrões do sistema

    static func defaultDevice(output: Bool) -> AudioDeviceID? {
        let sel = output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        return get(system, address(sel), AudioDeviceID(0))
    }

    @discardableResult
    static func setDefaultDevice(_ id: AudioDeviceID, output: Bool) -> Bool {
        var addr = address(output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let ok = AudioObjectSetPropertyData(system, &addr, 0, nil, size, &value) == noErr
        if ok && output {
            var sysAddr = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
            AudioObjectSetPropertyData(system, &sysAddr, 0, nil, size, &value)
        }
        return ok
    }

    // MARK: Volume / balanço / mudo

    private static func serviceGet(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Float? {
        var addr = address(selector, kAudioDevicePropertyScopeOutput)
        guard AudioHardwareServiceHasProperty(id, &addr) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioHardwareServiceGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func serviceSet(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: Float) {
        var addr = address(selector, kAudioDevicePropertyScopeOutput)
        guard AudioHardwareServiceHasProperty(id, &addr) else { return }
        var v = Float32(min(max(value, 0), 1))
        AudioHardwareServiceSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }

    static func volume(_ id: AudioDeviceID) -> Float? { serviceGet(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume) }
    static func setVolume(_ id: AudioDeviceID, _ v: Float) { serviceSet(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, v) }
    static func balance(_ id: AudioDeviceID) -> Float? { serviceGet(id, kAudioHardwareServiceDeviceProperty_VirtualMainBalance) }
    static func setBalance(_ id: AudioDeviceID, _ v: Float) { serviceSet(id, kAudioHardwareServiceDeviceProperty_VirtualMainBalance, v) }

    static func muted(_ id: AudioDeviceID) -> Bool? {
        let v: UInt32? = get(id, address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), 0)
        return v.map { $0 != 0 }
    }

    static func setMuted(_ id: AudioDeviceID, _ muted: Bool) {
        var addr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    // MARK: Formato e latência

    static func sampleRate(_ id: AudioDeviceID) -> Double? {
        get(id, address(kAudioDevicePropertyNominalSampleRate), Float64(0))
    }

    static func physicalFormat(_ id: AudioDeviceID) -> AudioStreamBasicDescription? {
        guard let stream = streams(id, output: true).first else { return nil }
        return get(stream, address(kAudioStreamPropertyPhysicalFormat), AudioStreamBasicDescription())
    }

    /// Latência total de saída = latência do dispositivo + do stream + safety offset + buffer.
    static func outputLatencyMs(_ id: AudioDeviceID, sampleRate: Double) -> Double? {
        guard sampleRate > 0 else { return nil }
        let scope = kAudioDevicePropertyScopeOutput
        let device: UInt32 = get(id, address(kAudioDevicePropertyLatency, scope), 0) ?? 0
        let safety: UInt32 = get(id, address(kAudioDevicePropertySafetyOffset, scope), 0) ?? 0
        let buffer: UInt32 = get(id, address(kAudioDevicePropertyBufferFrameSize, scope), 0) ?? 0
        var stream: UInt32 = 0
        if let s = streams(id, output: true).first {
            stream = get(s, address(kAudioStreamPropertyLatency), UInt32(0)) ?? 0
        }
        let frames = Double(device + safety + buffer + stream)
        return frames > 0 ? frames / sampleRate * 1000 : nil
    }

    static func isRunningSomewhere(_ id: AudioDeviceID) -> Bool {
        let v: UInt32? = get(id, address(kAudioDevicePropertyDeviceIsRunningSomewhere), 0)
        return (v ?? 0) != 0
    }

    // MARK: Saídas, para o equalizador de cada dispositivo

    /// Uma saída de áudio. A chave junta o tipo de conexão e o nome, nunca o endereço Bluetooth.
    struct OutputDevice: Identifiable, Hashable, Sendable {
        let key: String
        let name: String
        let symbol: String
        var id: String { key }
    }

    static func outputDevice(_ id: AudioDeviceID) -> OutputDevice? {
        guard !streams(id, output: true).isEmpty, let name = string(id, kAudioObjectPropertyName),
              let t = transport(id), t != kAudioDeviceTransportTypeAggregate else { return nil }
        let hidden: UInt32? = get(id, address(kAudioDevicePropertyIsHidden), 0)
        guard hidden != 1 else { return nil }
        let tag: String, symbol: String
        switch t {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            tag = "bluetooth"; symbol = name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case kAudioDeviceTransportTypeUSB:
            tag = "usb"; symbol = "cable.connector"
        case kAudioDeviceTransportTypeBuiltIn:
            let uid = string(id, kAudioDevicePropertyDeviceUID) ?? ""
            tag = "builtin"; symbol = uid.localizedCaseInsensitiveContains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            tag = "display"; symbol = "tv"
        case kAudioDeviceTransportTypeAirPlay:
            tag = "airplay"; symbol = "airplayaudio"
        case kAudioDeviceTransportTypeVirtual:
            tag = "virtual"; symbol = "waveform"
        default:
            tag = "other"; symbol = "hifispeaker"
        }
        return OutputDevice(key: tag + "|" + name, name: name, symbol: symbol)
    }

    static func outputDevices() -> [OutputDevice] {
        var result: [OutputDevice] = []
        for id in deviceIDs() {
            if let d = outputDevice(id), !result.contains(where: { $0.key == d.key }) { result.append(d) }
        }
        return result
    }

    /// Saídas que podem virar a saída do Mac, com o identificador do Core Audio (para o menu de saída).
    static func outputChoices() -> [(id: AudioDeviceID, device: OutputDevice)] {
        var result: [(id: AudioDeviceID, device: OutputDevice)] = []
        for id in deviceIDs() {
            if let d = outputDevice(id), !result.contains(where: { $0.device.key == d.key }) { result.append((id, d)) }
        }
        return result
    }

    static func currentOutputDevice() -> OutputDevice? {
        defaultDevice(output: true).flatMap(outputDevice)
    }

    // MARK: Taxa de amostragem e formato

    private static let standardRates: [Double] = [8000, 11025, 16000, 22050, 32000, 44100, 48000, 88200, 96000,
                                                  176400, 192000, 352800, 384000, 705600, 768000]

    private static func array<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ zero: T) -> [T] {
        var addr = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [T](repeating: zero, count: Int(size) / MemoryLayout<T>.stride)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    static func availableSampleRates(_ id: AudioDeviceID) -> [Double] {
        var rates = Set<Double>()
        for r in array(id, address(kAudioDevicePropertyAvailableNominalSampleRates), AudioValueRange()) {
            if r.mMinimum == r.mMaximum { rates.insert(r.mMinimum) }
            else { standardRates.filter { $0 >= r.mMinimum && $0 <= r.mMaximum }.forEach { rates.insert($0) } }
        }
        return rates.sorted()
    }

    @discardableResult
    static func setSampleRate(_ id: AudioDeviceID, _ rate: Double) -> Bool {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var value = Float64(rate)
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &value) == noErr
    }

    private static func rangedFormats(_ id: AudioDeviceID) -> [AudioStreamRangedDescription] {
        guard let stream = streams(id, output: true).first else { return [] }
        return array(stream, address(kAudioStreamPropertyAvailablePhysicalFormats), AudioStreamRangedDescription())
            .filter { $0.mFormat.mFormatID == kAudioFormatLinearPCM }
    }

    private static func supports(_ r: AudioStreamRangedDescription, rate: Double) -> Bool {
        r.mFormat.mSampleRate == rate
            || (r.mFormat.mSampleRate == 0 && rate >= r.mSampleRateRange.mMinimum && rate <= r.mSampleRateRange.mMaximum)
    }

    /// Formatos disponíveis na taxa dada, do mais preciso para o menos, sem repetidos.
    static func availableFormats(_ id: AudioDeviceID, sampleRate: Double?) -> [StreamFormat] {
        var result: [StreamFormat] = []
        for r in rangedFormats(id) where sampleRate.map({ supports(r, rate: $0) }) ?? true {
            let f = StreamFormat(r.mFormat)
            if !result.contains(f) { result.append(f) }
        }
        return result.sorted { ($0.bits, $0.isFloat ? 1 : 0, $0.channels) > ($1.bits, $1.isFloat ? 1 : 0, $1.channels) }
    }

    @discardableResult
    static func setFormat(_ id: AudioDeviceID, _ format: StreamFormat, sampleRate: Double) -> Bool {
        guard let stream = streams(id, output: true).first,
              let match = rangedFormats(id).first(where: { supports($0, rate: sampleRate) && StreamFormat($0.mFormat) == format })
        else { return false }
        var description = match.mFormat
        description.mSampleRate = sampleRate
        var addr = address(kAudioStreamPropertyPhysicalFormat)
        return AudioObjectSetPropertyData(stream, &addr, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                                          &description) == noErr
    }

    // MARK: Fones com fio (P2 e USB)

    private static let terminalHeadphones: UInt32 = 0x68647068   // 'hdph'
    private static let terminalHeadsetMic: UInt32 = 0x686D6963   // 'hmic'
    private static let sourceHeadphones: UInt32 = 0x6864706E     // 'hdpn'

    private static func transport(_ id: AudioDeviceID) -> UInt32? {
        get(id, address(kAudioDevicePropertyTransportType), UInt32(0))
    }

    private static func terminal(_ id: AudioDeviceID, output: Bool) -> UInt32? {
        streams(id, output: output).first.flatMap { get($0, address(kAudioStreamPropertyTerminalType), UInt32(0)) }
    }

    /// Fones ligados no P2 (saída de fone do Mac) ou no USB.
    ///
    /// Interfaces de áudio, monitores HDMI e alto-falantes ficam de fora: só entra
    /// a saída que se declara fone (terminal "hdph", 0x302 ou 0x402 do padrão USB),
    /// a saída interna com a fonte "fones de ouvido" ou um USB com nome de fone.
    static func wiredHeadphones() -> [WiredHeadphone] {
        let all = deviceIDs()
        var result: [WiredHeadphone] = []
        for id in all where !streams(id, output: true).isEmpty {
            guard let t = transport(id), t == kAudioDeviceTransportTypeBuiltIn || t == kAudioDeviceTransportTypeUSB
            else { continue }
            let uid = string(id, kAudioDevicePropertyDeviceUID) ?? "\(id)"
            let name = string(id, kAudioObjectPropertyName) ?? ""
            let term = terminal(id, output: true)
            let headphoneTerminal = term == terminalHeadphones || term == 0x302 || term == 0x402

            if t == kAudioDeviceTransportTypeBuiltIn {
                let source: UInt32? = get(id, address(kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput), 0)
                let jack: UInt32? = get(id, address(kAudioDevicePropertyJackIsConnected, kAudioDevicePropertyScopeOutput), 0)
                guard headphoneTerminal || source == sourceHeadphones || uid.localizedCaseInsensitiveContains("headphone"),
                      jack != 0 else { continue }
                // No Intel a mesma saída serve aos alto-falantes e ao fone; aí o nome é genérico.
                let generic = !(name.localizedCaseInsensitiveContains("fone") || name.localizedCaseInsensitiveContains("headphone")
                                || name.localizedCaseInsensitiveContains("auricular"))
                let mic = all.first { other in
                    other != id && transport(other) == kAudioDeviceTransportTypeBuiltIn && !streams(other, output: false).isEmpty
                        && (terminal(other, output: false) == terminalHeadsetMic
                            || (string(other, kAudioDevicePropertyDeviceUID) ?? "").localizedCaseInsensitiveContains("headphone"))
                }
                result.append(WiredHeadphone(uid: uid, name: generic ? L("Fone de ouvido com fio") : name,
                                             manufacturer: string(id, kAudioObjectPropertyManufacturer),
                                             connection: .jack, output: id, input: mic))
            } else {
                let words = ["headphone", "headset", "fone", "earphone", "earbud", "auricular", "3.5mm", "3,5 mm"]
                guard headphoneTerminal || words.contains(where: { name.localizedCaseInsensitiveContains($0) }) else { continue }
                // O microfone do mesmo fone USB vem como outro dispositivo, com o mesmo nome e UID parecido.
                let base = uid.split(separator: ":").dropLast().joined(separator: ":")
                let mic = all.first { other in
                    guard other != id, transport(other) == kAudioDeviceTransportTypeUSB,
                          !streams(other, output: false).isEmpty else { return false }
                    let otherUID = string(other, kAudioDevicePropertyDeviceUID) ?? ""
                    return (!base.isEmpty && otherUID.hasPrefix(base)) || string(other, kAudioObjectPropertyName) == name
                }
                result.append(WiredHeadphone(uid: uid, name: name.isEmpty ? L("Fone USB") : name,
                                             manufacturer: string(id, kAudioObjectPropertyManufacturer),
                                             connection: .usb, output: id, input: mic))
            }
        }
        return result
    }

    // MARK: Resumo

    static func routeInfo(forAddress normalizedAddress: String, name: String) -> AudioRouteInfo? {
        let (out, inp) = endpoints(forAddress: normalizedAddress, name: name)
        return routeInfo(output: out, input: inp)
    }

    static func routeInfo(output out: AudioDeviceID?, input inp: AudioDeviceID?) -> AudioRouteInfo? {
        guard out != nil || inp != nil else { return nil }
        var info = AudioRouteInfo(outputID: out, inputID: inp)
        if let out {
            let rate = sampleRate(out)
            info.sampleRate = rate
            if let fmt = physicalFormat(out) {
                info.bitDepth = fmt.mBitsPerChannel
                info.channels = fmt.mChannelsPerFrame
                info.isFloat = fmt.mFormatFlags & kAudioFormatFlagIsFloat != 0
            }
            if let rate { info.latencyMs = outputLatencyMs(out, sampleRate: rate) }
            var rates = availableSampleRates(out)
            // No Bluetooth, 32 kHz ou menos é o perfil de chamada: escolher isso derrubaria a qualidade.
            if isBluetooth(out) { rates = rates.filter { $0 > 32_000 } }
            info.availableRates = rates
            info.availableFormats = availableFormats(out, sampleRate: rate)
            info.volume = volume(out)
            info.balance = balance(out)
            info.muted = muted(out)
            info.isDefaultOutput = defaultDevice(output: true) == out
            info.isPlaying = isRunningSomewhere(out)
        }
        if let inp {
            info.inputSampleRate = sampleRate(inp)
            info.isDefaultInput = defaultDevice(output: false) == inp
            info.micInUse = isRunningSomewhere(inp)
            if info.micInUse, let r = info.inputSampleRate { info.sampleRate = info.sampleRate ?? r }
        }
        return info
    }
}
