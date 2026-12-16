import Foundation
import IOBluetooth

/// Leitura de bateria num processo novo do próprio app.
///
/// Num processo que roda há alguns minutos, o IOBluetooth zera a cópia local da
/// bateria de alguns fones (o Händz Beatz, por exemplo) e não a atualiza mais,
/// embora o bluetoothd ainda saiba o valor. Um processo recém-aberto lê o valor
/// certo, então o app se executa com `--battery-probe`, lê a resposta pela saída
/// padrão e descarta. Nada é gravado em disco.
enum BatteryProbe {
    static let argument = "--battery-probe"

    /// Modo do processo auxiliar: escreve uma linha por aparelho conectado e sai.
    static func runIfRequested() {
        guard CommandLine.arguments.contains(argument) else { return }
        var out = ""
        for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where d.isConnected() {
            guard let address = d.addressString else { continue }
            let b = PrivateBT.battery(of: d)
            let fields = [b.single, b.left, b.right, b.caseLevel].map { String($0 ?? -1) }
            out += ([BTAddress.normalize(address)] + fields).joined(separator: "\t") + "\n"
        }
        FileHandle.standardOutput.write(Data(out.utf8))
        exit(0)
    }

    /// Executa o processo auxiliar (até 10 s) e devolve a bateria por aparelho.
    static func read() -> [String: BatteryInfo] {
        guard let exe = Bundle.main.executableURL else { return [:] }
        let process = Process()
        process.executableURL = exe
        process.arguments = [argument]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            if process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var result: [String: BatteryInfo] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: "\t").map(String.init)
            guard f.count == 5 else { continue }
            let n = f[1...].map { Int($0).flatMap { (1...100).contains($0) ? $0 : nil } }
            result[f[0]] = BatteryInfo(single: n[0], left: n[1], right: n[2], caseLevel: n[3])
        }
        return result
    }
}
