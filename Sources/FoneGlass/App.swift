import SwiftUI
import AppKit
import IOBluetooth

@main
struct FoneGlassApp: App {
    // Instância única criada no init do App (o toolchain das Command Line Tools
    // não inclui o plugin de macro do @State).
    private let store: BluetoothStore
    private let popup: ConnectionPopupController
    private let volumePopup: VolumePopupController
    private let mediaPopup: MediaPopupController

    init() {
        BatteryProbe.runIfRequested()
        #if DEBUG
        // Modos de diagnóstico: só existem na compilação de desenvolvimento.
        if let i = CommandLine.arguments.firstIndex(of: "--test-mode"), i + 1 < CommandLine.arguments.count,
           let raw = UInt8(CommandLine.arguments[i + 1]), let mode = ListeningMode(rawValue: raw) {
            // Diagnóstico: troca o modo pela Central de Controle, registra e sai.
            DispatchQueue.global().async {
                var log = "test \(mode.title)\n"
                let airpods = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).first { $0.isConnected() && ($0.name ?? "").contains("AirPods") }
                log += "before raw=\(airpods.flatMap { PrivateBT.u8($0, "listeningMode") }.map(String.init) ?? "nil")\n"
                let start = Date()
                do { try ControlCenterBridge.setMode(mode); log += "ok em \(String(format: "%.2f", Date().timeIntervalSince(start)))s\n" }
                catch { log += "erro: \(error.localizedDescription)\n" }
                Thread.sleep(forTimeInterval: 1.5)
                log += "after raw=\(airpods.flatMap { PrivateBT.u8($0, "listeningMode") }.map(String.init) ?? "nil")\n"
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-test.txt", atomically: true, encoding: .utf8)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        if CommandLine.arguments.contains("--dump-cc") {
            // Diagnóstico: grava a árvore do menu de Som e sai.
            DispatchQueue.global().async {
                ControlCenterBridge.dumpSoundMenu()
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        #endif
        AppSettings.shared.applyAppearance()
        store = BluetoothStore()
        popup = ConnectionPopupController(store: store)
        volumePopup = VolumePopupController(store: store)
        mediaPopup = MediaPopupController()
        MenuBarController.install(store: store)
        DockController.install()
        _ = EqualizerStore.shared   // religa o equalizador se ele estava ligado
        _ = SpatialAudio.shared     // religa o áudio espacial se ele estava ligado
        _ = Updater.shared          // procura versões novas no GitHub, se estiver ligado
        WhatsNew.checkOnLaunch()    // primeira abertura depois de atualizar: mostra as novidades
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--import-eq"), i + 1 < CommandLine.arguments.count {
            // Diagnóstico: importa um ParametricEQ.txt pelo caminho, sem abrir o seletor de arquivos.
            let url = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            Task { @MainActor in
                AppSettings.shared.mainTab = .equalizer
                EqualizerStore.shared.importFiles([url])
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--shot"), i + 1 < CommandLine.arguments.count {
            // Diagnóstico: deixa uma tela pronta para os prints do README.
            let shot = CommandLine.arguments[i + 1]
            let store = store, popup = popup, mediaPopup = mediaPopup, volumePopup = volumePopup
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if let air = store.devices.first(where: { $0.name.contains("HD-II") && $0.isConnected }) { store.selectedID = air.id }
                switch shot {
                case "equalizer": AppSettings.shared.mainTab = .equalizer
                case "equalizer-edit":
                    AppSettings.shared.mainTab = .equalizer
                    if let i = CommandLine.arguments.firstIndex(of: "--device"), i + 1 < CommandLine.arguments.count { EqualizerStore.shared.edit(CommandLine.arguments[i + 1]) }
                case "equalizer-apps":
                    // Mostra a escolha de apps por alguns segundos e volta como estava.
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(3))
                        AppSettings.shared.mainTab = .equalizer
                        let eq = EqualizerStore.shared, was = (eq.onlyApps, eq.chosenApps)
                        eq.onlyApps = true; eq.chosenApps = ["com.spotify.client"]
                        try? await Task.sleep(for: .seconds(10))
                        eq.onlyApps = was.0; eq.chosenApps = was.1
                    }
                case "spatial":
                    AppSettings.shared.mainTab = .spatial
                    // A seleção da barra lateral pode mudar logo depois e voltar para Fones.
                    Task { @MainActor in try? await Task.sleep(for: .seconds(3)); AppSettings.shared.mainTab = .spatial }
                case "panel": MenuBarController.shared?.open()
                case "media":
                    mediaPopup.show(.init(bundle: "com.spotify.client", title: "Teste", artist: "Artista", album: "Álbum",
                                          playing: true, artworkKey: nil), artwork: nil, event: .newTrack)
                case "volume":
                    volumePopup.show(.init(device: AudioSystem.defaultDevice(output: true) ?? 0, volume: 0.5, muted: false))
                case "popup":
                    if let d = store.audioDevices.first(where: \.isConnected) { popup.show(d, connected: true) }
                case "settings": AppWindows.openSettings(tab: .settings)
                case "permissions": AppWindows.openSettings(tab: .permissions)
                case "updates": AppWindows.openSettings(tab: .updates)
                case "about": AppWindows.openSettings(tab: .about)
                case "whatsnew": WhatsNew.showCurrent()
                default: AppSettings.shared.mainTab = .devices
                }
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--test-spatial"), i + 1 < CommandLine.arguments.count {
            // Diagnóstico: espacializa um app por alguns segundos, mede o som e volta como estava.
            let app = CommandLine.arguments[i + 1]
            Task { @MainActor in
                let sp = SpatialAudio.shared
                let wasOn = sp.enabled, wasApps = sp.chosenApps
                try? await Task.sleep(for: .seconds(2))
                sp.chosenApps = [app]
                sp.enabled = true
                var log = ""
                for s in 1...14 {
                    try? await Task.sleep(for: .seconds(1))
                    if s == 6 { sp.chosenApps.insert("com.hnc.Discord"); log += "+ Discord\n" }
                    if s == 10 { sp.chosenApps.remove("com.hnc.Discord"); log += "- Discord\n" }
                    let r = sp.render
                    log += String(format: "t=%2ds calls=%d in=%.3f out=%.3f err=%d ciclo=%.2f/%.2fms frames=%@ difTam=%d salto=%.3f montagens=%d tapped=%@ %@\n", s, r.debugCalls, r.debugInPeak, r.debugOutPeak, r.debugRenderError, r.debugMaxCycle, r.debugBudget, "\(r.debugFrames.sorted())", r.debugFrameMismatch, r.debugMaxJump, r.debugBuilds, "\(sp.tappedProcesses)", "\(sp.status)")
                    log += String(format: "      RMS ganho=%.2fx (%.1f dB)\n", sqrt(r.debugOutSq / max(r.debugInSq, 1e-12)), 10 * log10(r.debugOutSq / max(r.debugInSq, 1e-12)))
                    r.debugInSq = 0; r.debugOutSq = 0
                    r.debugInPeak = 0; r.debugOutPeak = 0; r.debugMaxCycle = 0; r.debugMaxJump = 0; r.debugFrames = []
                }
                sp.headTracking.toggle()
                try? await Task.sleep(for: .seconds(1))
                log += "headTracking trocado em execução: status=\(sp.status) calls=\(sp.render.debugCalls)\n"
                sp.headTracking.toggle()
                sp.enabled = wasOn
                sp.chosenApps = wasApps
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-spatial-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--test-toggle"), i + 1 < CommandLine.arguments.count {
            // Diagnóstico: liga e desliga o áudio espacial várias vezes e mede se o som chega.
            let app = CommandLine.arguments[i + 1]
            Task { @MainActor in
                let sp = SpatialAudio.shared
                let wasOn = sp.enabled, wasApps = sp.chosenApps, wasHT = sp.headTracking
                sp.enabled = false
                if CommandLine.arguments.contains("--no-ht") { sp.headTracking = false }
                try? await Task.sleep(for: .seconds(1))
                sp.chosenApps = [app]
                var log = ""
                for round in 1...8 {
                    dlog("— ligando volta \(round)")
                    sp.enabled = true
                    let t0 = Date()
                    for _ in 0..<6 {
                        try? await Task.sleep(for: .milliseconds(500))
                        let r = sp.render
                        log += String(format: "volta %d +%.1fs calls=%d in=%.3f out=%.3f %@ tapped=%@\n", round, Date().timeIntervalSince(t0), r.debugCalls, r.debugInPeak, r.debugOutPeak, "spotifyTocando=\(SpatialAudio.isRunningOutput(202)) saída=\(CA.nominalSampleRate(CA.defaultOutputDevice()) ?? 0)", "\(sp.tappedProcesses)")
                        r.debugInPeak = 0; r.debugOutPeak = 0
                        log += spatialDebugEvents.map { "   ev " + $0 + "\n" }.joined(); spatialDebugEvents = []
                    }
                    sp.enabled = false
                    dlog("— desligado")
                    try? await Task.sleep(for: .milliseconds(Int.random(in: 300...1500)))
                }
                sp.chosenApps = wasApps
                sp.headTracking = wasHT
                sp.enabled = wasOn
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-toggle-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--test-eqapps"), i + 2 < CommandLine.arguments.count {
            // Diagnóstico: equalizador só em alguns apps. Recebe dois apps que já estão tocando
            // e mede o pico do que cada captura recebe e devolve. Termina como estava.
            let a = CommandLine.arguments[i + 1], b = CommandLine.arguments[i + 2]
            Task { @MainActor in
                let eq = EqualizerStore.shared, sp = SpatialAudio.shared, r = eq.engine.render
                let was = (eq.enabled, eq.onlyApps, eq.chosenApps, eq.preamp), wasSp = (sp.enabled, sp.chosenApps, sp.headTracking)
                var log = ""
                @MainActor func measure(_ name: String) async {
                    try? await Task.sleep(for: .seconds(1.5))
                    r.debugInPeak = 0; r.debugOutPeak = 0
                    sp.render.debugInPeak = 0; sp.render.debugMixPeak = 0; sp.render.debugOutSq = 0; sp.render.debugInSq = 0
                    try? await Task.sleep(for: .seconds(1))
                    log += String(format: "%@: EQ in=%.4f out=%.4f | espacial in=%.4f mistura=%.4f ganho final=%.1f dB eq=%d dois=%d | %@ | %@\n", name, r.debugInPeak, r.debugOutPeak,
                                  sp.render.debugInPeak, sp.render.debugMixPeak, 10 * log10(max(sp.render.debugOutSq, 1e-12) / max(sp.render.debugInSq, 1e-12)), sp.render.eqEnabled ? 1 : 0, sp.render.splitInput ? 1 : 0, "\(eq.engine.status)", "\(sp.status)")
                }
                try? await Task.sleep(for: .seconds(2))
                sp.enabled = false; sp.headTracking = false
                eq.preamp = -20
                eq.chosenApps = []; eq.onlyApps = true; eq.enabled = true
                await measure("nenhum app")
                eq.chosenApps = [a]; await measure("só A")
                if CommandLine.arguments.contains("--late") {
                    // Espera o app A abrir e fechar por fora do teste.
                    for n in 1...5 { try? await Task.sleep(for: .seconds(1)); await measure("A abrindo e fechando \(n)") }
                }
                eq.chosenApps = [b]; await measure("só B")
                eq.chosenApps = [a, b]; await measure("A e B")
                eq.chosenApps = [a]; sp.chosenApps = [a, b]; sp.enabled = true; await measure("espacial A+B, EQ em A")
                eq.chosenApps = [b]; await measure("espacial A+B, EQ em B")
                eq.chosenApps = []; await measure("espacial A+B, EQ em nenhum")
                eq.chosenApps = [a, b]; await measure("espacial A+B, EQ nos dois")
                sp.chosenApps = [b]; eq.chosenApps = [a]; await measure("espacial B, EQ em A")
                sp.enabled = false; eq.onlyApps = false; await measure("sistema todo")
                sp.chosenApps = wasSp.1; sp.headTracking = wasSp.2; sp.enabled = wasSp.0
                eq.enabled = was.0; eq.onlyApps = was.1; eq.chosenApps = was.2; eq.preamp = was.3
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-eqapps-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--test-eqlatency"), i + 2 < CommandLine.arguments.count {
            let a = CommandLine.arguments[i + 1], b = CommandLine.arguments[i + 2]
            Task { @MainActor in
                await LatencyTest.run(a, b)
            }
        }
        if CommandLine.arguments.contains("--test-sign") {
            // Diagnóstico: cabeça virada para um lado (sem sensor), mede esquerdo × direito.
            Task { @MainActor in
                let sp = SpatialAudio.shared
                let wasOn = sp.enabled, wasApps = sp.chosenApps, wasHT = sp.headTracking
                sp.enabled = false
                sp.headTracking = false
                sp.chosenApps = ["com.spotify.client"]
                sp.enabled = true
                try? await Task.sleep(for: .seconds(1.5))
                var log = ""
                for (name, y, r) in [("frente", 0.0, 0.0), ("cabeça p/ esquerda 60", 60.0, 0.0), ("cabeça p/ direita 60", -60.0, 0.0), ("frente", 0.0, 0.0), ("tomba p/ direita 30", 0.0, 30.0)] {
                    sp.render.setHead(yaw: y, pitch: 0, roll: r)
                    try? await Task.sleep(for: .milliseconds(400))
                    sp.render.debugLSq = 0; sp.render.debugRSq = 0
                    try? await Task.sleep(for: .seconds(1.5))
                    let l = sp.render.debugLSq, rr = sp.render.debugRSq
                    log += String(format: "%@: esquerdo-direito = %+.1f dB\n", name, 10 * log10(max(l, 1e-12) / max(rr, 1e-12)))
                }
                sp.enabled = false
                sp.chosenApps = wasApps; sp.headTracking = wasHT; sp.enabled = wasOn
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-sign-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--test-perdevice") {
            // Diagnóstico: edita outro dispositivo e confere que a saída atual não muda.
            Task { @MainActor in
                let sp = SpatialAudio.shared
                try? await Task.sleep(for: .seconds(2))
                var log = "saída=\(sp.outputKey ?? "-") editando=\(sp.editingKey) ligado=\(sp.enabled) apps=\(sp.chosenApps.sorted()) status=\(sp.status)\n"
                log += "salvos=\(sp.devices.mapValues { "\($0.enabled) \($0.apps) ht=\($0.headTracking)" })\n"
                guard let other = sp.outputs.first(where: { $0.key != sp.outputKey && $0.name.contains("HD-II") }) else {
                    try? (log + "sem outro dispositivo").write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-perdevice.txt", atomically: true, encoding: .utf8)
                    NSApp.terminate(nil); return
                }
                let before = sp.status
                sp.edit(other.key)
                log += "editando outro: \(sp.editingName) ligado=\(sp.enabled) apps=\(sp.chosenApps.sorted()) isOutput=\(sp.isEditingOutput)\n"
                sp.enabled = true
                sp.chosenApps = ["com.spotify.client"]
                sp.headTracking = false
                try? await Task.sleep(for: .seconds(1.5))
                log += "depois de ligar no outro: status \(before) -> \(sp.status)\n"
                sp.editOutput()
                log += "de volta à saída: \(sp.editingName) ligado=\(sp.enabled) apps=\(sp.chosenApps.sorted()) ht=\(sp.headTracking)\n"
                sp.edit(other.key)
                log += "outro guardado: ligado=\(sp.enabled) apps=\(sp.chosenApps.sorted()) ht=\(sp.headTracking)\n"
                sp.forget(other.key)
                log += "depois de esquecer: editando=\(sp.editingName) salvos=\(sp.devices.keys.count)\n"
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-perdevice.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--test-switch") {
            // Diagnóstico: liga o áudio espacial só no HD-II, troca a saída para ele e de volta.
            Task { @MainActor in
                let sp = SpatialAudio.shared
                func id(_ name: String) -> AudioDeviceID? { AudioSystem.deviceIDs().first { AudioSystem.outputDevice($0)?.name.contains(name) == true } }
                try? await Task.sleep(for: .seconds(2))
                guard let usb = id("HD-II"), let original = AudioSystem.defaultDevice(output: true),
                      let usbKey = AudioSystem.outputDevice(usb)?.key else { NSApp.terminate(nil); return }
                var log = "início: saída=\(sp.outputKey ?? "-") status=\(sp.status)\n"
                sp.edit(usbKey)
                sp.enabled = true; sp.chosenApps = ["com.spotify.client"]; sp.headTracking = false
                sp.editOutput()
                log += "HD-II ligado nos ajustes; saída ainda: status=\(sp.status)\n"
                _ = AudioSystem.setDefaultDevice(usb, output: true)
                for t in 1...4 {
                    try? await Task.sleep(for: .seconds(1))
                    log += String(format: "  +%ds no HD-II: editando=%@ ligado=%@ status=%@ in=%.3f out=%.3f\n", t, sp.editingName, "\(sp.enabled)", "\(sp.status)", sp.render.debugInPeak, sp.render.debugOutPeak)
                    sp.render.debugInPeak = 0; sp.render.debugOutPeak = 0
                }
                _ = AudioSystem.setDefaultDevice(original, output: true)
                for t in 1...2 {
                    try? await Task.sleep(for: .seconds(1))
                    log += "  +\(t)s de volta: editando=\(sp.editingName) ligado=\(sp.enabled) status=\(sp.status)\n"
                }
                sp.forget(usbKey)
                log += "fim: saída=\(sp.outputKey ?? "-") salvos=\(sp.devices.count)\n"
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-switch.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--test-head") {
            // Diagnóstico: grava os ângulos da cabeça por 20 s e as centralizações automáticas.
            Task { @MainActor in
                let m = HeadMotion.shared
                m.start()
                var log = ""
                var lastAuto: Date?
                for i in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(500))
                    let auto = m.autoRecenteredAt != lastAuto ? " <- centralizou sozinho" : ""
                    lastAuto = m.autoRecenteredAt
                    log += String(format: "%4.1fs %@ yaw=%+.0f pitch=%+.0f roll=%+.0f%@\n", Double(i + 1) / 2, "\(m.state)", m.yaw, m.pitch, m.roll, auto + " " + m.debugStill)
                }
                m.stop()
                try? log.write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-head-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--test-nowplaying") {
            // Diagnóstico: Spotify tocando, pausa, navegador toca, aba fecha, Spotify volta a tocar.
            Task { @MainActor in
                let sp = "com.spotify.client", br = "com.google.Chrome"
                let steps: [[String: Any]] = [
                    ["bundle": sp, "title": "Be Alone", "artist": "A", "album": "X", "playing": true],
                    ["bundle": sp, "title": "Be Alone", "artist": "A", "album": "X", "playing": false],
                    ["bundle": br, "title": "Vídeo", "artist": "", "album": "", "playing": true],
                    ["bundle": br, "title": "Vídeo", "artist": "", "album": "", "playing": false],
                    ["bundle": sp, "title": "Be Alone", "artist": "A", "album": "X", "playing": false],
                    ["bundle": sp, "title": "Be Alone", "artist": "A", "album": "X", "playing": true],
                    ["bundle": br, "title": "Vídeo", "artist": "", "album": "", "playing": true],
                    ["bundle": sp, "title": "Be Alone", "artist": "A", "album": "X", "playing": true],
                    ["bundle": sp, "title": "Outra", "artist": "A", "album": "X", "playing": true],
                ]
                let out = await NowPlayingWatcher.shared.simulate(steps)
                try? out.joined(separator: "\n").write(toFile: NSHomeDirectory() + "/Library/Caches/btphone-nowplaying-test.txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--open-menu") {
            // Diagnóstico: abre o painel da barra de menus (e, com --open-list, a lista de saídas).
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if CommandLine.arguments.contains("--close-main") {
                    for w in NSApp.windows where w.identifier?.rawValue.hasPrefix("main") ?? false { w.close() }
                    try? await Task.sleep(for: .seconds(1))
                }
                MenuBarController.shared?.open()
                if CommandLine.arguments.contains("--open-list") {
                    try? await Task.sleep(for: .seconds(1))
                    MenuPanelState.shared.outputListOpen = true
                }
            }
        }
        if CommandLine.arguments.contains("--test-popup") {
            // Diagnóstico: mostra o aviso de conexão e depois o de desconexão.
            let store = store, popup = popup
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                // `--test-popup AirPods` escolhe o fone cujo nome contém o texto dado.
                let args = CommandLine.arguments
                let filter = args.firstIndex(of: "--test-popup").flatMap { i in
                    i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : nil }
                let audio = store.devices.filter { $0.kind.isAudio }
                guard let d = audio.first(where: { d in filter.map { d.name.localizedCaseInsensitiveContains($0) } ?? false && d.isConnected })
                    ?? audio.first(where: \.isConnected) ?? audio.first else { return }
                store.selectedID = d.id
                popup.show(d, connected: true)
                try? await Task.sleep(for: .seconds(6))
                popup.show(d, connected: false)
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup("BTPhone Info", id: "main") {
            ContentView()
                .environment(store)
                .environment(\.locale, AppSettings.shared.language.locale)
                .frame(minWidth: 900, minHeight: 640)
                .appWindowBackground()
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1120, height: 780)

        Settings {
            SettingsView()
                .appWindowBackground()
        }
    }
}
