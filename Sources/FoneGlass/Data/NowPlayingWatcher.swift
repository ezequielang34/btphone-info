import AppKit
import Foundation

/// Acompanha a música em reprodução no Mac ("Tocando agora") e avisa quando a
/// faixa muda ou quando ela pausa ou volta a tocar, só para apps de música.
///
/// A leitura é feita por `Contents/Frameworks/NowPlayingBridge.dylib`, carregada
/// pelo /usr/bin/perl (veja Helpers/NowPlayingBridge.m para o motivo). Tudo fica
/// na memória: nada é gravado nem enviado.
@MainActor
final class NowPlayingWatcher {
    static let shared = NowPlayingWatcher()

    struct Track: Equatable {
        var bundle: String
        var title: String
        var artist: String
        var album: String
        var playing: Bool
        var artworkKey: String?
    }

    enum Event { case newTrack, played, paused, artwork }

    /// Chamado na troca de faixa, ao pausar ou tocar, e quando a capa chega depois.
    var onChange: ((Track, NSImage?, Event) -> Void)?

    private var process: Process?
    private var buffer = Data()
    private var latest: Track?
    private var shown: Track?
    /// Último estado visto de um app de música, para reconhecer quando o "Tocando agora"
    /// só volta para ele (ex.: ao fechar a aba do navegador) sem nada mudar na música.
    private var lastMusic: Track?
    private var hasBaseline = false
    private var evaluateTask: Task<Void, Never>?
    private var artworks: [String: NSImage] = [:]
    private var restarts = 0
    private var wanted = false

    /// Apps de música e streaming aceitos (o resto, como navegadores, vídeos e podcasts, é ignorado).
    static func isMusicApp(_ bundle: String) -> Bool {
        let id = bundle.lowercased()
        if ["com.apple.music", "com.apple.itunes", "com.spotify.client"].contains(id) { return true }
        return ["spotify", "deezer", "tidal", "amazon.music", "qobuz", "youtube-music", "youtubemusic",
                "ytmd", "cider", "soundcloud", "pandora", "napster", "audirvana", "roon", "plexamp"]
            .contains { id.contains($0) }
    }

    func setEnabled(_ on: Bool) {
        wanted = on
        if on { start() } else { stop() }
    }

    private func start() {
        guard process == nil,
              let lib = Bundle.main.privateFrameworksURL?.appendingPathComponent("NowPlayingBridge.dylib"),
              FileManager.default.fileExists(atPath: lib.path) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", #"use DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or exit 4; DynaLoader::dl_install_xsub("main::npb", DynaLoader::dl_find_symbol($l, "npb_stream") || exit 5); npb();"#, lib.path]
        let out = Pipe()
        p.standardOutput = out
        p.standardInput = Pipe()          // fechado quando o app sai: a ponte termina junto
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            Task { @MainActor in self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.terminated() }
        }
        guard (try? p.run()) != nil else { return }
        process = p
        hasBaseline = false
    }

    private func stop() {
        evaluateTask?.cancel()
        if let p = process {
            (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            p.terminationHandler = nil
            if p.isRunning { p.terminate() }
        }
        process = nil
        buffer.removeAll()
        latest = nil
        shown = nil
        lastMusic = nil
    }

    /// A ponte caiu: tenta de novo algumas vezes, com intervalo crescente.
    private func terminated() {
        process = nil
        buffer.removeAll()
        guard wanted, restarts < 5 else { return }
        restarts += 1
        let delay = Double(restarts * restarts) * 2
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if self.wanted { self.start() }
        }
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(obj) }
        }
    }

    private func handle(_ obj: [String: Any]) {
        restarts = 0
        let bundle = obj["bundle"] as? String ?? ""
        let parent = obj["parent"] as? String ?? ""
        var track = Track(bundle: bundle.isEmpty ? parent : bundle,
                          title: obj["title"] as? String ?? "",
                          artist: obj["artist"] as? String ?? "",
                          album: obj["album"] as? String ?? "",
                          playing: obj["playing"] as? Bool ?? false,
                          artworkKey: obj["artworkKey"] as? String)
        if let key = track.artworkKey, let b64 = obj["artwork"] as? String,
           let data = Data(base64Encoded: b64), let image = NSImage(data: data) {
            if artworks.count > 20 { artworks.removeAll() }
            artworks[key] = image
        }
        if track.artworkKey == nil, let prev = latest, prev.sameSong(as: track) { track.artworkKey = prev.artworkKey }
        latest = track

        if !hasBaseline {
            // Primeiro estado depois de abrir: só registra, sem pop-up.
            hasBaseline = true
            shown = track
            return
        }
        // A troca de faixa chega em várias mensagens (título, depois estado, depois capa):
        // espera um instante e avalia só o estado final.
        evaluateTask?.cancel()
        evaluateTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self.evaluate()
        }
    }

    private func evaluate() {
        guard let track = latest else { return }
        defer { shown = track }
        guard Self.isMusicApp(track.bundle), !track.title.isEmpty else { return }
        let previousMusic = lastMusic
        lastMusic = track
        let artwork = track.artworkKey.flatMap { artworks[$0] }
        guard let before = shown, before.bundle == track.bundle else {
            // O "Tocando agora" mudou de app. Isso acontece sozinho quando outro app para
            // ou fecha (uma aba do navegador, um vídeo) e o macOS volta a mostrar o app de
            // música, pausado. Só avisa se a música começou a tocar de fato agora.
            guard track.playing else { return }
            if let prev = previousMusic, prev.sameSong(as: track), prev.playing { return }
            onChange?(track, artwork, .newTrack)
            return
        }
        if !before.sameSong(as: track) {
            onChange?(track, artwork, .newTrack)
        } else if before.playing != track.playing {
            onChange?(track, artwork, track.playing ? .played : .paused)
        } else if before.artworkKey != track.artworkKey, artwork != nil {
            onChange?(track, artwork, .artwork)
        }
    }

    #if DEBUG
    /// Diagnóstico: passa uma sequência de estados do "Tocando agora" e devolve os avisos que sairiam.
    func simulate(_ steps: [[String: Any]]) async -> [String] {
        var fired: [String] = []
        let saved = onChange
        onChange = { t, _, e in fired.append("\(t.bundle) \(t.title) \(e)") }
        hasBaseline = false; shown = nil; latest = nil; lastMusic = nil
        for step in steps {
            handle(step)
            try? await Task.sleep(for: .milliseconds(400))
            fired.append("-- depois de: \(step["bundle"] ?? "") \(step["title"] ?? "") playing=\(step["playing"] ?? false)")
        }
        onChange = saved
        return fired
    }
    #endif

    /// Nome do app (ex.: "Spotify"), pelo próprio pacote instalado.
    static func appName(_ bundle: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundle
    }
}

private extension NowPlayingWatcher.Track {
    func sameSong(as other: Self) -> Bool {
        bundle == other.bundle && title == other.title && artist == other.artist && album == other.album
    }
}
