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

    // MARK: Resumo

    static func routeInfo(forAddress normalizedAddress: String, name: String) -> AudioRouteInfo? {
        let (out, inp) = endpoints(forAddress: normalizedAddress, name: name)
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
