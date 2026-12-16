import SwiftUI
import AppKit

/// Aba "Sobre" dos Ajustes: quem fez o app e o card "Me pague um café".
struct AboutView: View {
    private let settings = AppSettings.shared

    static let author = "Ezequiel"
    static let paypalEmail = "ezequiel199912@live.com"

    /// GitHub: preencha para o card aparecer na aba Sobre.
    /// `githubUser` é o seu usuário (ex.: "ezequiel"); `githubRepo` é o repositório
    /// do app (ex.: "btphone-info"). Sem repositório, o card mostra só o perfil.
    static let githubUser = "ezequielang34"
    static let githubRepo = "btphone-info"

    /// Página de doação do PayPal para o e-mail acima (o valor fica a critério de quem doa).
    static var donateURL: URL {
        var c = URLComponents(string: "https://www.paypal.com/donate/")!
        c.queryItems = [
            URLQueryItem(name: "business", value: paypalEmail),
            URLQueryItem(name: "item_name", value: L("Um café para o BTPhone Info")),
            URLQueryItem(name: "no_recurring", value: "0"),
        ]
        return c.url!
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return L("Versão %@ (%@)", short, build)
    }

    var body: some View {
        VStack(spacing: 18) {
            header
            if !Self.githubUser.isEmpty { githubCard }
            coffeeCard
        }
    }

    // MARK: App e autor

    private var header: some View {
        GlassCard(title: L("Sobre"), symbol: "info.circle.fill", tint: .blue) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 4) {
                    Text("BTPhone Info").font(.title2.weight(.bold))
                    Text(version).font(.callout).foregroundStyle(.secondary)
                    Label(L("Feito por %@", Self.author), systemImage: "person.crop.circle")
                        .font(.callout)
                        .padding(.top, 2)
                }
            }
            Text(L("Mostra o que o macOS esconde sobre seus fones Bluetooth: codec, bitrate real, bateria de cada peça, sinal e modo de ruído, com o visual Liquid Glass."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: GitHub

    private var githubCard: some View {
        let profile = URL(string: "https://github.com/\(Self.githubUser)")!
        let repo = Self.githubRepo.isEmpty ? nil : profile.appending(path: Self.githubRepo)
        return GlassCard(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", tint: .purple) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo == nil ? "@\(Self.githubUser)" : "\(Self.githubUser)/\(Self.githubRepo)")
                        .font(.callout.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                    Text(repo == nil ? L("Perfil no GitHub") : L("O código do BTPhone Info é aberto. Veja, sugira melhorias ou relate problemas."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if let repo {
                        linkButton(L("Repositório"), "folder.fill", repo)
                        linkButton(L("Relatar problema"), "ladybug.fill", repo.appending(path: "issues/new"))
                        linkButton(L("Dar estrela"), "star.fill", repo)
                    } else {
                        linkButton(L("Abrir perfil"), "arrow.up.right.square", profile)
                    }
                }
            }
        }
    }

    private func linkButton(_ title: String, _ symbol: String, _ url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Label(title, systemImage: symbol)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .help(url.absoluteString)
    }

    // MARK: Me pague um café

    private var coffeeCard: some View {
        GlassCard(title: L("Apoie o projeto"), symbol: "heart.fill", tint: .pink) {
            HStack(alignment: .top, spacing: 14) {
                Text("☕️")
                    .font(.system(size: 44))
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Me pague um café"))
                        .font(.title3.weight(.semibold))
                    Text(L("O BTPhone Info é gratuito. Se ele te ajuda, um café pelo PayPal mantém o projeto vivo e ganhando novidades."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                NSWorkspace.shared.open(Self.donateURL)
            } label: {
                Label(L("Me pague um café"), systemImage: "cup.and.heat.waves.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(.orange)
            .controlSize(.large)
            .help(L("Abre a página de doação do PayPal no navegador"))

            HStack(spacing: 8) {
                Image(systemName: "envelope.fill").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("PayPal")).font(.caption).foregroundStyle(.secondary)
                    Text(Self.paypalEmail)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.paypalEmail, forType: .string)
                    withAnimation { settings.donationCopiedAt = Date() }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation { settings.donationCopiedAt = nil }
                    }
                } label: {
                    Label(copied ? L("Copiado") : L("Copiar"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))

            Text(L("Obrigado pelo apoio! 💛"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    private var copied: Bool { settings.donationCopiedAt != nil }
}
