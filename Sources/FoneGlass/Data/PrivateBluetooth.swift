import Foundation
import IOBluetooth

/// Leitura segura de propriedades não documentadas do `IOBluetoothDevice`
/// (as mesmas que a Central de Controle usa para bateria e modo de escuta).
/// Cada chamada verifica `responds(to:)` antes, então nada quebra se a Apple
/// remover ou renomear o seletor numa versão futura do macOS.
enum PrivateBT {
    private typealias U8Fn = @convention(c) (AnyObject, Selector) -> UInt8
    private typealias U16Fn = @convention(c) (AnyObject, Selector) -> UInt16
    private typealias U32Fn = @convention(c) (AnyObject, Selector) -> UInt32
    private typealias IntFn = @convention(c) (AnyObject, Selector) -> Int
    private typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias SetU8Fn = @convention(c) (AnyObject, Selector, UInt8) -> Void

    private static func lookup(_ obj: NSObject, _ name: String) -> (IMP, Selector)? {
        let sel = NSSelectorFromString(name)
        guard obj.responds(to: sel), let imp = obj.method(for: sel) else { return nil }
        return (imp, sel)
    }

    static func u8(_ obj: NSObject, _ name: String) -> UInt8? {
        guard let (imp, sel) = lookup(obj, name) else { return nil }
        return unsafeBitCast(imp, to: U8Fn.self)(obj, sel)
    }

    static func u16(_ obj: NSObject, _ name: String) -> UInt16? {
        guard let (imp, sel) = lookup(obj, name) else { return nil }
        return unsafeBitCast(imp, to: U16Fn.self)(obj, sel)
    }

    static func u32(_ obj: NSObject, _ name: String) -> UInt32? {
        guard let (imp, sel) = lookup(obj, name) else { return nil }
        return unsafeBitCast(imp, to: U32Fn.self)(obj, sel)
    }

    static func int(_ obj: NSObject, _ name: String) -> Int? {
        guard let (imp, sel) = lookup(obj, name) else { return nil }
        return unsafeBitCast(imp, to: IntFn.self)(obj, sel)
    }

    static func bool(_ obj: NSObject, _ name: String) -> Bool? {
        guard let (imp, sel) = lookup(obj, name) else { return nil }
        return unsafeBitCast(imp, to: BoolFn.self)(obj, sel)
    }

    @discardableResult
    static func setU8(_ obj: NSObject, _ name: String, _ value: UInt8) -> Bool {
        guard let (imp, sel) = lookup(obj, name) else { return false }
        unsafeBitCast(imp, to: SetU8Fn.self)(obj, sel, value)
        return true
    }

    // MARK: Conveniências

    /// Porcentagem 1...100 ou nil (0 significa "desconhecido" nessas propriedades).
    static func percent(_ obj: NSObject, _ name: String) -> Int? {
        guard let v = u8(obj, name), v > 0, v <= 100 else { return nil }
        return Int(v)
    }

    static func battery(of device: IOBluetoothDevice) -> BatteryInfo {
        var info = BatteryInfo(single: percent(device, "batteryPercentSingle"),
                               left: percent(device, "batteryPercentLeft"),
                               right: percent(device, "batteryPercentRight"),
                               caseLevel: percent(device, "batteryPercentCase"))
        if info.single == nil, info.left == nil, info.right == nil,
           let hs = int(device, "headsetBattery"), hs > 0, hs <= 100 {
            // Bateria informada via HFP (AT+IPHONEACCEV) por fones de terceiros.
            info.single = hs
        }
        if info.single == nil, info.left == nil, info.right == nil,
           let combined = percent(device, "batteryPercentCombined") {
            info.single = combined
        }
        return info
    }

    static func listeningMode(of device: IOBluetoothDevice) -> ListeningMode? {
        guard let raw = u8(device, "listeningMode") else { return nil }
        return ListeningMode(rawValue: raw)
    }

    /// `configs`: máscara de modos permitidos no ciclo do fone (bit 0 = Desligado,
    /// 1 = Cancelamento, 2 = Transparência), lida do log do bluetoothd. Adaptativo
    /// não entra na máscara: aparece sempre nos modelos compatíveis.
    static func availableModes(of device: IOBluetoothDevice, productID: String?, configs: UInt32?) -> [ListeningMode] {
        let anc = bool(device, "isANCSupported") ?? false
        let transparency = bool(device, "isTransparencySupported") ?? false
        guard anc || transparency else { return [] }

        let adaptivePIDs: Set<String> = ["0x2024", "0x2027"]
        let supportsAdaptive = anc && productID.map { adaptivePIDs.contains(String($0.prefix(6)).lowercased()) } == true

        var modes: [ListeningMode] = []
        if let configs, configs != 0 {
            if configs & 0x1 != 0 { modes.append(.off) }
            if transparency && configs & 0x4 != 0 { modes.append(.transparency) }
            if supportsAdaptive { modes.append(.adaptive) }
            if anc && configs & 0x2 != 0 { modes.append(.noiseCancellation) }
        } else {
            modes = [.off]
            if transparency { modes.append(.transparency) }
            if supportsAdaptive { modes.append(.adaptive) }
            if anc { modes.append(.noiseCancellation) }
        }
        return modes
    }

    static func setListeningMode(_ mode: ListeningMode, on device: IOBluetoothDevice) -> Bool {
        setU8(device, "setListeningMode:", mode.rawValue)
    }

    static func inEar(of device: IOBluetoothDevice) -> (Bool?, Bool?) {
        guard bool(device, "isInEarDetectionSupported") == true else { return (nil, nil) }
        // 0 = no ouvido, 1 = fora, 2 = no estojo (observado em AirPods).
        func map(_ v: UInt8?) -> Bool? { v.map { $0 == 0 } }
        return (map(u8(device, "primaryInEar")), map(u8(device, "secondaryInEar")))
    }

    static func powerMode(of device: IOBluetoothDevice) -> (String?, Double?) {
        guard let mode = u8(device, "connectionMode") else { return (nil, nil) }
        let names = [0: "Ativo", 1: "Hold", 2: "Sniff (economia)", 3: "Park"]
        var interval: Double?
        if mode == 2, let slots = u16(device, "connectionModeInterval"), slots > 0 {
            interval = Double(slots) * 0.625   // 1 slot = 625 µs
        }
        return (names[Int(mode)] ?? "Modo \(mode)", interval)
    }

    static func codecID(of device: IOBluetoothDevice) -> UInt8? {
        u8(device, "codecType")
    }

    /// Versão LMP do aparelho remoto, trocada na conexão (`getRemoteVersionInfo:lmpVersion:lmpSubversion:`).
    static func remoteLMPVersion(of device: IOBluetoothDevice) -> UInt8? {
        typealias Fn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<UInt16>,
                                       UnsafeMutablePointer<UInt8>, UnsafeMutablePointer<UInt16>) -> Void
        guard let (imp, sel) = lookup(device, "getRemoteVersionInfo:lmpVersion:lmpSubversion:") else { return nil }
        var manufacturer: UInt16 = 0, lmp: UInt8 = 0xFF, subversion: UInt16 = 0
        unsafeBitCast(imp, to: Fn.self)(device, sel, &manufacturer, &lmp, &subversion)
        // 0xFF = não informado. 0 (Bluetooth 1.0b) não existe em fones atuais e indica valor vazio.
        return lmp == 0xFF || lmp == 0 ? nil : lmp
    }
}
