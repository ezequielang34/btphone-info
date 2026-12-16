import Foundation

/// Lê dados que o macOS não expõe em APIs públicas:
/// - `system_profiler SPBluetoothDataType` (firmware, IDs, números de série, bateria em cache)
/// - o log do `bluetoothd` com a "qualidade do link de áudio" (AuLQ): bitrate real, codec,
///   jitter buffer, ruído, retransmissões, RSSI e SNR. Rodar o system_profiler faz o
///   bluetoothd registrar uma linha AuLQ nova, por isso as duas leituras andam juntas.
enum SystemProbe {
    struct Result {
        var controller: ControllerInfo?
        var devices: [String: ProfilerDevice] = [:]
        var links: [LinkQuality] = []
        /// Modo de escuta e máscara de modos permitidos, por endereço normalizado,
        /// tirados do log do bluetoothd (o IOBluetooth não informa mais isso).
        var listeningModes: [String: UInt8] = [:]
        var listeningConfigs: [String: UInt32] = [:]
    }

    /// `logWindow`: quanto do log ler. A primeira leitura usa uma janela longa
    /// para achar o modo atual; as seguintes só acompanham as mudanças.
    static func read(logWindow: String = "20s") -> Result {
        var result = readProfiler()
        // Dá um instante para o bluetoothd escrever a linha AuLQ disparada acima.
        Thread.sleep(forTimeInterval: 0.35)
        let log = readLog(window: logWindow)
        result.links = log.links
        result.listeningModes = log.listeningModes
        result.listeningConfigs = log.listeningConfigs
        return result
    }

    /// Só o `system_profiler` (cerca de 0,1 s): nome completo, fabricante, produto, firmware.
    static func readProfiler() -> Result {
        var result = Result()
        if let json = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]) {
            parseProfiler(json, into: &result)
        }
        return result
    }

    /// O log do bluetoothd. Janelas longas demoram (30 min ≈ 6 s), por isso a busca
    /// longa, só pelo modo de escuta, é feita à parte, depois que o resto já apareceu.
    static func readLog(window: String, listeningOnly: Bool = false) -> Result {
        var result = Result()
        let listening = "eventMessage BEGINSWITH \"Listening Mode is set to\" "
            + "OR eventMessage BEGINSWITH \"Listening Mode Configs is set to\""
        let predicate = "process == \"bluetoothd\" AND ("
            + (listeningOnly ? listening : "eventMessage CONTAINS \"AuLQ\" OR " + listening) + ")"
        if let log = run("/usr/bin/log", ["show", "--last", window, "--style", "compact", "--predicate", predicate]) {
            if !listeningOnly { parseLinkQuality(log, into: &result) }
            parseListening(log, into: &result)
        }
        return result
    }

    // MARK: Processo

    /// Versão LMP de cada fone clássico que conectou dentro de `window` (ex.: "30s", "3h").
    ///
    /// Na conexão o bluetoothd registra "ACL connected: <endereço>" e, na mesma thread,
    /// logo em seguida, "Remote classic version information: ... LMPVersion=0000000C"
    /// (com o endereço oculto). O par das duas linhas diz de qual aparelho é a versão.
    /// O resultado fica só na memória de quem chama.
    static func remoteVersions(window: String) -> [String: UInt8] {
        let predicate = #"process == "bluetoothd" AND (eventMessage BEGINSWITH "ACL connected:" OR eventMessage CONTAINS "Remote classic version information")"#
        guard let text = run("/usr/bin/log", ["show", "--last", window, "--style", "compact", "--predicate", predicate])
        else { return [:] }
        var lastByThread: [String: String] = [:]
        var lastAddress: String?
        var result: [String: UInt8] = [:]
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            let thread = firstMatch(#"bluetoothd\[\d+:([0-9a-f]+)\]"#, in: line) ?? ""
            if let address = firstMatch(#"ACL connected: ((?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2})"#, in: line) {
                let id = BTAddress.normalize(address)
                lastByThread[thread] = id
                lastAddress = id
            } else if let hex = firstMatch(#"LMPVersion=([0-9A-Fa-f]+)"#, in: line), let lmp = UInt8(hex, radix: 16),
                      let id = lastByThread[thread] ?? lastAddress {
                result[id] = lmp
                lastByThread[thread] = nil
            }
        }
        return result
    }

    private static func run(_ path: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    // MARK: system_profiler

    private static func parseProfiler(_ text: String, into result: inout Result) {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let section = (root["SPBluetoothDataType"] as? [[String: Any]])?.first else { return }

        if let c = section["controller_properties"] as? [String: Any] {
            result.controller = ControllerInfo(
                chipset: c["controller_chipset"] as? String,
                firmware: (c["controller_firmwareVersion"] as? String)?
                    .replacingOccurrences(of: "MAC FW Version: ", with: "")
                    .replacingOccurrences(of: "PHY FW Version: ", with: "PHY "),
                address: c["controller_address"] as? String,
                transport: c["controller_transport"] as? String,
                services: cleanServices(c["controller_supportedServices"] as? String),
                vendor: c["controller_vendorID"] as? String,
                productID: c["controller_productID"] as? String,
                lmpVersion: nil,
                poweredOn: (c["controller_state"] as? String) == "attrib_on")
        }

        for key in ["device_connected", "device_not_connected"] {
            guard let list = section[key] as? [[String: Any]] else { continue }
            for entry in list {
                for (name, value) in entry {
                    guard let props = value as? [String: Any],
                          let address = props["device_address"] as? String else { continue }
                    let device = ProfilerDevice(
                        name: name,
                        address: address,
                        firmware: props["device_firmwareVersion"] as? String,
                        vendorID: props["device_vendorID"] as? String,
                        productID: props["device_productID"] as? String,
                        services: cleanServices(props["device_services"] as? String),
                        minorType: props["device_minorType"] as? String,
                        serial: props["device_serialNumber"] as? String,
                        serialLeft: props["device_serialNumberLeft"] as? String,
                        serialRight: props["device_serialNumberRight"] as? String,
                        caseVersion: props["device_caseVersion"] as? String,
                        battery: BatteryInfo(single: pct(props["device_batteryLevelMain"]) ?? pct(props["device_batteryLevel"]),
                                             left: pct(props["device_batteryLevelLeft"]),
                                             right: pct(props["device_batteryLevelRight"]),
                                             caseLevel: pct(props["device_batteryLevelCase"])),
                        rssi: (props["device_rssi"] as? String).flatMap { Int($0) })
                    result.devices[BTAddress.normalize(address)] = device
                }
            }
        }
    }

    private static func pct(_ any: Any?) -> Int? {
        guard let s = any as? String else { return nil }
        return Int(s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
    }

    /// "0x800039 < HFP AVRCP A2DP HID ACL >" -> "HFP · AVRCP · A2DP · HID · ACL"
    private static func cleanServices(_ s: String?) -> String? {
        guard let s, let lt = s.firstIndex(of: "<"), let gt = s.lastIndex(of: ">"), lt < gt else { return s }
        return s[s.index(after: lt)..<gt]
            .split(separator: " ").joined(separator: " · ")
    }

    // MARK: Log AuLQ

    private static func parseLinkQuality(_ text: String, into result: inout Result) {
        guard let line = text.split(separator: "\n").last(where: { $0.contains("AuLQ [") }) else { return }
        let s = String(line)

        if let lmp = firstMatch(#"LMPv (\d+)"#, in: s).flatMap(Int.init) {
            result.controller?.lmpVersion = lmp
        }
        guard let start = s.range(of: "AuLQ [") else { return }
        let rest = s[start.upperBound...]
        guard let end = rest.range(of: "}]") else { return }
        let body = String(rest[..<end.lowerBound])

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        for chunk in body.components(separatedBy: "},") {
            let entry = chunk.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
            guard let name = firstMatch(#"DvNm '([^']*)'"#, in: entry) else { continue }
            let time = firstMatch(#"Time: ([0-9\-]+ [0-9:.]+)"#, in: entry).flatMap { formatter.date(from: $0) }
            // Fone conectado mas sem áudio passando por ele: o bluetoothd registra a
            // entrada com tudo zerado (0 kbps, RSSI 0, banda Unknown). Não é leitura real.
            let bitrate = firstMatch(#"BtRt (\d+) Kbps"#, in: entry).flatMap(Int.init) ?? 0
            guard bitrate > 0 else { continue }
            result.links.append(LinkQuality(
                deviceName: name,
                bitrateKbps: firstMatch(#"BtRt (\d+) Kbps"#, in: entry).flatMap(Int.init),
                codec: firstMatch(#"Codc ([^,]+)"#, in: entry)?.trimmingCharacters(in: .whitespaces),
                band: firstMatch(#"Freq ([^,]+)"#, in: entry),
                jitterBufferMs: firstMatch(#"JtBf (\d+) ms"#, in: entry).flatMap(Int.init),
                noiseFloor: firstMatch(#"NsFl (-?\d+)"#, in: entry).flatMap(Int.init),
                retransmissionPercent: firstMatch(#"RtmR (\d+)%"#, in: entry).flatMap(Int.init),
                rssi: firstMatch(#"RSSI (-?\d+)"#, in: entry).flatMap(Int.init).flatMap { $0 == 0 ? nil : $0 },
                snr: firstMatch(#"SNR (-?\d+)"#, in: entry).flatMap(Int.init),
                timestamp: time ?? Date()))
        }
    }

    private static func parseListening(_ text: String, into result: inout Result) {
        // "Listening Mode is set to 3 for Device AA:BB:CC:11:22:33" (a última linha vale)
        for line in text.split(separator: "\n") where line.contains("Listening Mode") {
            let s = String(line)
            if let m = groups(#"Listening Mode Configs is set to (\d+) for Device ([0-9A-Fa-f:]{17})"#, in: s),
               let v = UInt32(m[0]) {
                result.listeningConfigs[BTAddress.normalize(m[1])] = v
            } else if let m = groups(#"Listening Mode is set to (\d+) for Device ([0-9A-Fa-f:]{17})"#, in: s),
                      let v = UInt8(m[0]) {
                result.listeningModes[BTAddress.normalize(m[1])] = v
            }
        }
    }

    private static func groups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}
