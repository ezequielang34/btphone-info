import AppKit
import CryptoKit
import Foundation
import Observation

/// A release mais nova do projeto no GitHub, com o zip do app.
struct AppRelease: Equatable, Sendable {
    var tag: String
    var version: String
    var notes: String
    var publishedAt: Date?
    var pageURL: URL
    var assetURL: URL
    var assetSize: Int
    /// SHA-256 do zip, do campo "digest" que o GitHub calcula para cada arquivo.
    var sha256: String?
    /// Build publicado (do nome do zip, "…-build9.zip", ou das notas, "**Build 9:**").
    /// Uma mesma versão pode ganhar builds novos com correções.
    var build: Int?

    /// Mais nova que o app aberto: versão maior, ou a mesma versão com build maior.
    var isNewerThanInstalled: Bool {
        if AppVersion.isNewer(version, than: AppVersion.current) { return true }
        guard !AppVersion.isNewer(AppVersion.current, than: version), let build else { return false }
        return build > AppVersion.buildNumber
    }

    /// "1.2", ou "1.1 (build 9)" quando é um build novo da versão instalada.
    var label: String {
        if let build, !AppVersion.isNewer(version, than: AppVersion.current) { return L("%@ (build %@)", version, String(build)) }
        return version
    }

    /// Chave para "deixar para depois" (versão e build).
    var key: String { version + "+" + String(build ?? 0) }
}

enum AppVersion {
    static var current: String {
        #if DEBUG
        // Diagnóstico: finge ser uma versão antiga para testar a atualização.
        if let i = CommandLine.arguments.firstIndex(of: "--pretend-version"), i + 1 < CommandLine.arguments.count {
            return CommandLine.arguments[i + 1]
        }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var build: String {
        #if DEBUG
        // Diagnóstico: finge ser um build antigo para testar o aviso de build novo.
        if let i = CommandLine.arguments.firstIndex(of: "--pretend-build"), i + 1 < CommandLine.arguments.count {
            return CommandLine.arguments[i + 1]
        }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    static var buildNumber: Int { Int(build) ?? 0 }

    /// "v1.2.0" → [1, 2, 0]. Sufixos como "-beta" são ignorados.
    static func components(_ text: String) -> [Int] {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.first == "v" || s.first == "V" { s.removeFirst() }
        let core = s.split(whereSeparator: { $0 == "-" || $0 == "+" || $0 == " " }).first.map(String.init) ?? s
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = components(a), y = components(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// "1.1.0" → "1.1"; "1.0.2" fica igual.
    static func display(_ text: String) -> String {
        var c = components(text)
        while c.count > 2, c.last == 0 { c.removeLast() }
        return c.map(String.init).joined(separator: ".")
    }
}

enum UpdateError: Error {
    case server(Int)
    case noAsset
    case download
    case checksum
    case unzip
    case badBundle
    case signature
    case notWritable(String)

    var message: String {
        switch self {
        case .server(let code): L("O GitHub respondeu com erro (%@). Tente de novo mais tarde.", "\(code)")
        case .noAsset: L("A release mais nova não tem o arquivo do app.")
        case .download: L("O download não terminou. Confira a internet e tente de novo.")
        case .checksum: L("O arquivo baixado não confere com o publicado no GitHub. Nada foi instalado.")
        case .unzip: L("Não foi possível abrir o arquivo baixado.")
        case .badBundle: L("O arquivo baixado não é uma versão mais nova do BTPhone Info. Nada foi instalado.")
        case .signature: L("A assinatura do app baixado não é válida. Nada foi instalado.")
        case .notWritable(let folder): L("Sem permissão para trocar o app em “%@”. Mova o BTPhone Info para a pasta Aplicativos e tente de novo.", folder)
        }
    }
}

/// Procura releases novas no GitHub e instala a atualização sozinho.
///
/// Só fala com o GitHub: lê a release mais nova do projeto e, se você mandar
/// baixar, o zip dela. Confere tamanho, SHA-256, identificador, versão e
/// assinatura antes de trocar o app, e reabre o app no fim.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()
    nonisolated static let repo = "ezequielang34/btphone-info"

    enum Phase: Equatable {
        case idle
        case checking
        case downloading(Double)
        case installing
    }

    private(set) var phase: Phase = .idle
    private(set) var latest: AppRelease?
    private(set) var lastCheck: Date?
    var errorMessage: String?

    var autoCheck: Bool {
        didSet {
            defaults.set(autoCheck, forKey: "updateAutoCheck")
            if autoCheck { scheduleChecks(firstDelay: 2) } else { checkLoop?.cancel() }
        }
    }

    var updateAvailable: Bool {
        latest?.isNewerThanInstalled ?? false
    }

    var isBusy: Bool { phase != .idle }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var checkLoop: Task<Void, Never>?
    @ObservationIgnored private var downloadTask: URLSessionDownloadTask?

    private init() {
        autoCheck = defaults.object(forKey: "updateAutoCheck") as? Bool ?? true
        lastCheck = defaults.object(forKey: "updateLastCheck") as? Date
        if autoCheck { scheduleChecks(firstDelay: 15) }
    }

    /// Ao abrir (depois de alguns segundos) e a cada 6 horas.
    private func scheduleChecks(firstDelay: Double) {
        checkLoop?.cancel()
        checkLoop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(firstDelay))
            while !Task.isCancelled {
                await self?.check(userInitiated: false)
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func checkNow() {
        Task { await check(userInitiated: true) }
    }

    func check(userInitiated: Bool) async {
        guard !isBusy else { return }
        phase = .checking
        if userInitiated { errorMessage = nil }
        do {
            let release = try await Self.fetchLatest()
            latest = release
            lastCheck = Date()
            defaults.set(lastCheck, forKey: "updateLastCheck")
            phase = .idle
            if updateAvailable, !userInitiated, !isPostponed(release) { UpdatePrompt.show() }
        } catch {
            phase = .idle
            // Na verificação automática, sem internet não é motivo para incomodar.
            if userInitiated { errorMessage = (error as? UpdateError)?.message ?? error.localizedDescription }
        }
    }

    // MARK: Deixar para depois

    /// Não mostra o aviso desta versão de novo por 24 horas.
    func postpone() {
        guard let latest else { return }
        defaults.set(latest.key, forKey: "updatePostponedVersion")
        defaults.set(Date().addingTimeInterval(24 * 3600), forKey: "updatePostponedUntil")
        UpdatePrompt.close()
    }

    private func isPostponed(_ release: AppRelease) -> Bool {
        guard defaults.string(forKey: "updatePostponedVersion") == release.key,
              let until = defaults.object(forKey: "updatePostponedUntil") as? Date else { return false }
        return until > Date()
    }

    // MARK: Baixar e instalar

    func downloadAndInstall() {
        guard let release = latest, updateAvailable, !isBusy else { return }
        errorMessage = nil
        let target = Bundle.main.bundleURL
        let folder = target.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: folder.path), fm.isWritableFile(atPath: target.path) else {
            errorMessage = UpdateError.notWritable(folder.lastPathComponent).message
            return
        }
        phase = .downloading(0)
        Task {
            do {
                let zip = try await download(release)
                phase = .installing
                let staged = try await Task.detached(priority: .userInitiated) {
                    try Self.prepare(zip: zip, release: release, target: target)
                }.value
                var relaunch = true
                #if DEBUG
                if CommandLine.arguments.contains("--update-no-relaunch") { relaunch = false }
                #endif
                try Self.launchInstaller(newApp: staged.app, staging: staged.folder, target: target, relaunch: relaunch)
                NSApp.terminate(nil)
            } catch {
                phase = .idle
                let cancelled = (error as NSError).code == NSURLErrorCancelled
                if !cancelled { errorMessage = (error as? UpdateError)?.message ?? error.localizedDescription }
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func download(_ release: AppRelease) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "BTPhoneInfoUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: "update.zip")
        var request = URLRequest(url: release.assetURL, timeoutInterval: 60)
        request.setValue("BTPhone-Info-Updater", forHTTPHeaderField: "User-Agent")

        let progress = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, let task = self.downloadTask, case .downloading = self.phase else { continue }
                self.phase = .downloading(task.progress.fractionCompleted)
            }
        }
        defer {
            progress.cancel()
            downloadTask = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: request) { file, response, error in
                if let error { continuation.resume(throwing: error); return }
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    continuation.resume(throwing: UpdateError.download); return
                }
                do {
                    try FileManager.default.moveItem(at: file, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            downloadTask = task
            task.resume()
        }
    }

    // MARK: GitHub

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            var name: String
            var browserDownloadUrl: URL
            var size: Int
            var digest: String?
        }
        var tagName: String
        var body: String?
        var htmlUrl: URL
        var publishedAt: Date?
        var assets: [Asset]
    }

    nonisolated static func fetchLatest() async throws -> AppRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BTPhone-Info-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.server(code) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let release = try decoder.decode(GitHubRelease.self, from: data)

        // Só aceita o zip publicado nas releases deste repositório.
        let prefix = "/\(repo)/releases/download/"
        guard let asset = release.assets.first(where: {
            $0.name.lowercased().hasPrefix("btphone-info") && $0.name.lowercased().hasSuffix(".zip")
                && $0.browserDownloadUrl.scheme == "https" && $0.browserDownloadUrl.host() == "github.com"
                && $0.browserDownloadUrl.path().hasPrefix(prefix)
        }) else { throw UpdateError.noAsset }

        let sha = asset.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)).lowercased() : nil }
        return AppRelease(tag: release.tagName, version: AppVersion.display(release.tagName),
                          notes: release.body ?? "", publishedAt: release.publishedAt, pageURL: release.htmlUrl,
                          assetURL: asset.browserDownloadUrl, assetSize: asset.size, sha256: sha,
                          build: Self.publishedBuild(assetName: asset.name, notes: release.body ?? ""))
    }

    /// Build do nome do zip ("…-build9.zip") ou, se não tiver, o maior "**Build N:**" das notas.
    nonisolated static func publishedBuild(assetName: String, notes: String) -> Int? {
        func numbers(_ pattern: String, in text: String) -> [Int] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
            return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).flatMap { Int(text[$0]) }
            }
        }
        if let b = numbers(#"build[-_ ]?(\d+)"#, in: assetName).first { return b }
        return numbers(#"\*\*Build (\d+):\*\*"#, in: notes).max()
    }

    // MARK: Conferir e trocar o app

    /// Confere o zip, extrai ao lado do app instalado (mesmo volume, para a troca
    /// ser só renomear) e confere o app extraído.
    nonisolated static func prepare(zip: URL, release: AppRelease, target: URL) throws -> (folder: URL, app: URL) {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: zip.deletingLastPathComponent()) }
        let data = try Data(contentsOf: zip)
        if release.assetSize > 0, data.count != release.assetSize { throw UpdateError.checksum }
        if let expected = release.sha256 {
            let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hex == expected else { throw UpdateError.checksum }
        }

        let staging = target.deletingLastPathComponent()
            .appending(path: ".BTPhone Info update \(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            guard run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path]) == 0 else { throw UpdateError.unzip }
            let items = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            guard let app = items.first(where: { $0.pathExtension == "app" }),
                  let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                  let version = info["CFBundleShortVersionString"] as? String,
                  AppVersion.isNewer(version, than: AppVersion.current)
                    || (!AppVersion.isNewer(AppVersion.current, than: version)
                        && Int(info["CFBundleVersion"] as? String ?? "") ?? 0 > AppVersion.buildNumber)
            else { throw UpdateError.badBundle }
            guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
                throw UpdateError.signature
            }
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
            return (staging, app)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Um script pequeno espera o app fechar, troca o pacote e reabre o app.
    /// Se a troca falhar, devolve o app antigo para o lugar.
    nonisolated static func launchInstaller(newApp: URL, staging: URL, target: URL, relaunch: Bool) throws {
        let script = """
        PID="$1"; NEW="$2"; TARGET="$3"; STAGING="$4"; RELAUNCH="$5"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done
        if mv "$TARGET" "$STAGING/old.app"; then
            if mv "$NEW" "$TARGET"; then rm -rf "$STAGING"; else mv "$STAGING/old.app" "$TARGET"; fi
        fi
        if [ "$RELAUNCH" = 1 ]; then open "$TARGET"; fi
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "btphone-update", "\(getpid())", newApp.path, target.path, staging.path,
                             relaunch ? "1" : "0"]
        try process.run()
    }

    nonisolated private static func run(_ path: String, _ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
