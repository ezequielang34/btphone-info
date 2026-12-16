import SwiftUI
import AppKit

// MARK: - Janela de aviso de versão nova

@MainActor
enum UpdatePrompt {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let host = NSHostingController(rootView: UpdatePromptView())
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.identifier = NSUserInterfaceItemIdentifier("update")
            self.window = window
        }
        window?.title = L("Atualização do BTPhone Info")
        window?.center()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close()
    }
}

struct UpdatePromptView: View {
    @Bindable var updater = Updater.shared
    @Bindable var settings = AppSettings.shared

    var body: some View {
        ZStack {
            AmbientBackground(accent: .blue)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Nova versão disponível"))
                            .font(.title2.bold())
                        if let latest = updater.latest {
                            Text(L("O BTPhone Info %@ já pode ser instalado. Você está com a versão %@.",
                                   latest.version, AppVersion.display(AppVersion.current)))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let latest = updater.latest {
                    ReleaseNotesView(release: latest, maxHeight: 170)
                }
                UpdateActions(showLater: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .padding(.bottom, 22)
        }
        .frame(width: 470)
        .environment(\.locale, settings.language.locale)
    }
}

// MARK: - Partes compartilhadas

/// Botões "Baixar e instalar" / "Deixar para depois", ou o progresso.
struct UpdateActions: View {
    var showLater: Bool
    @Bindable var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch updater.phase {
            case .downloading(let fraction):
                HStack(spacing: 12) {
                    ProgressView(value: fraction)
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.callout.monospacedDigit())
                        .frame(width: 42, alignment: .trailing)
                    Button(L("Cancelar")) { updater.cancelDownload() }
                        .buttonStyle(.glass)
                }
                Text(L("Baixando a atualização…"))
                    .font(.caption).foregroundStyle(.secondary)
            case .installing:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("Instalando… o BTPhone Info vai fechar e abrir de novo sozinho."))
                        .font(.callout)
                }
            case .idle, .checking:
                HStack(spacing: 10) {
                    if showLater {
                        Button(L("Deixar para depois")) { updater.postpone() }
                            .buttonStyle(.glass)
                    }
                    Spacer()
                    Button {
                        updater.downloadAndInstall()
                    } label: {
                        Label(L("Baixar e instalar"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(updater.phase == .checking)
                }
                .controlSize(.large)
            }
            if let error = updater.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Notas da release, em markdown simples.
struct ReleaseNotesView: View {
    let release: AppRelease
    var maxHeight: CGFloat

    var body: some View {
        let text = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            ScrollView {
                Text(Self.render(text))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .appGlass(.card, in: .rect(cornerRadius: 16))
        }
    }

    /// Markdown de uma linha por vez: títulos em negrito e listas com marcador.
    static func render(_ markdown: String) -> AttributedString {
        var result = AttributedString()
        for (index, raw) in markdown.components(separatedBy: .newlines).enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            var heading = false
            while line.hasPrefix("#") { line.removeFirst(); heading = true }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "• " + line.dropFirst(2) }
            var piece = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(line)
            if heading { piece.font = .callout.bold() }
            if index > 0 { result += AttributedString("\n") }
            result += piece
        }
        return result
    }
}

// MARK: - Aba Atualizações dos Ajustes

struct UpdatesSettingsPage: View {
    @Bindable var updater = Updater.shared

    var body: some View {
        GlassCard(title: L("Versão"), symbol: "app.badge", tint: .blue) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("BTPhone Info \(AppVersion.display(AppVersion.current))")
                        .font(.headline)
                    Text(L("Build %@", AppVersion.build))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    updater.checkNow()
                } label: {
                    Label(L("Verificar agora"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.glass)
                .disabled(updater.isBusy)
            }
            statusLine
        }

        if updater.updateAvailable, let latest = updater.latest {
            GlassCard(title: L("Novidades da versão %@", latest.version), symbol: "sparkles", tint: .orange) {
                if let date = latest.publishedAt {
                    Text(L("Publicada em %@", date.formatted(date: .long, time: .omitted)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ReleaseNotesView(release: latest, maxHeight: 220)
                UpdateActions(showLater: false)
                Link(destination: latest.pageURL) {
                    Label(L("Ver a release no GitHub"), systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
            }
        }

        GlassCard(title: L("Automático"), symbol: "clock.arrow.circlepath", tint: .green) {
            Toggle(isOn: $updater.autoCheck) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Procurar atualizações automaticamente"))
                    Text(L("Ao abrir o app e a cada 6 horas. Quando houver uma versão nova, aparece um aviso para baixar agora ou depois."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            Divider()

            Label {
                Text(L("O app só consulta a página de releases do projeto no GitHub; nenhum dado seu é enviado. Antes de instalar, ele confere se o arquivo é o mesmo publicado e se a assinatura é válida."))
            } icon: {
                Image(systemName: "lock.shield.fill").foregroundStyle(.green)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Label {
                Text(L("Depois de atualizar, o macOS pode pedir de novo as permissões de Bluetooth, Acessibilidade e Gravação de Áudio do Sistema."))
            } icon: {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if updater.phase == .checking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Procurando atualizações…")).font(.callout)
            }
        } else if updater.updateAvailable, let latest = updater.latest {
            Label(L("A versão %@ está disponível.", latest.version), systemImage: "arrow.down.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
        } else if updater.latest != nil {
            Label(L("Você está com a versão mais recente."), systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
        }
        if !updater.updateAvailable, let error = updater.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let date = updater.lastCheck {
            Text(L("Última verificação: %@", date.formatted(.relative(presentation: .named))))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
