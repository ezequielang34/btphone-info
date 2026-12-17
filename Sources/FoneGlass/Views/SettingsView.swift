import SwiftUI
import AppKit

/// Janela de Ajustes (⌘,).
struct SettingsView: View {
    @Bindable var settings = AppSettings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TabView(selection: $settings.settingsTab) {
            Tab(L("Ajustes"), systemImage: "gearshape", value: AppSettings.SettingsTab.settings) {
                page {
                    languageCard
                    appearanceCard
                    transparencyCard
                    generalCard
                }
                .frame(height: 820)
            }
            Tab(L("Permissões"), systemImage: "lock.shield", value: AppSettings.SettingsTab.permissions) {
                page { PermissionsPage() }
                    .frame(height: 680)
            }
            .badge(Permissions.shared.allGranted ? 0 : Permissions.Kind.allCases.filter { Permissions.shared.states[$0] != .granted }.count)
            Tab(L("Atualizações"), systemImage: "arrow.down.circle", value: AppSettings.SettingsTab.updates) {
                page { UpdatesSettingsPage() }
                    .frame(height: Updater.shared.updateAvailable ? 720 : 470)
            }
            .badge(Updater.shared.updateAvailable ? 1 : 0)
            Tab(L("Sobre"), systemImage: "heart.circle", value: AppSettings.SettingsTab.about) {
                page { AboutView() }
                    .frame(height: 800)
            }
        }
        .frame(width: 480)
        .environment(\.locale, settings.language.locale)
        .onAppear { settings.refreshLaunchAtLogin() }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ZStack {
            AmbientBackground(accent: .gray)
            ScrollView {
                VStack(spacing: 18) { content() }
                    .padding(22)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }

    // MARK: Idioma

    private var languageCard: some View {
        GlassCard(title: L("Idioma"), symbol: "globe", tint: .blue) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(AppLanguage.allCases) { language in
                        let selected = settings.language == language
                        Button {
                            withAnimation(.snappy) { settings.language = language }
                        } label: {
                            VStack(spacing: 6) {
                                Text(language.flag).font(.system(size: 26))
                                Text(language.nativeName)
                                    .font(.callout.weight(selected ? .semibold : .regular))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(selected ? .regular.tint(.accentColor.opacity(0.35)).interactive()
                                              : .regular.interactive(),
                                     in: .rect(cornerRadius: 18))
                    }
                }
            }
            Text(L("Menus do sistema, como Sair e Ajustes…, mudam de idioma ao reabrir o app."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Aparência

    private var appearanceCard: some View {
        GlassCard(title: L("Aparência"), symbol: "paintpalette.fill", tint: .indigo) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(AppSettings.Appearance.allCases) { option in
                        let selected = settings.appearance == option
                        Button {
                            withAnimation(.snappy) { settings.appearance = option }
                        } label: {
                            VStack(spacing: 8) {
                                AppearanceThumb(option: option)
                                Text(option.title)
                                    .font(.callout.weight(selected ? .semibold : .regular))
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(selected ? .regular.tint(.accentColor.opacity(0.35)).interactive()
                                              : .regular.interactive(),
                                     in: .rect(cornerRadius: 18))
                    }
                }
            }
            Text(L("Automático segue o modo claro ou escuro do macOS."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Transparência

    private var transparencyCard: some View {
        GlassCard(title: L("Transparência"), symbol: "square.on.square.intersection.dashed", tint: .cyan) {
            HStack(spacing: 12) {
                Image(systemName: "square.fill").foregroundStyle(.secondary)
                Slider(value: $settings.transparency, in: 0...1)
                Image(systemName: "square.dashed").foregroundStyle(.secondary)
                Text("\(Int((settings.transparency * 100).rounded()))%")
                    .font(.callout.monospacedDigit())
                    .frame(width: 42, alignment: .trailing)
            }

            // Prévia com o mesmo vidro do painel do menu.
            ZStack {
                LinearGradient(colors: [.pink, .orange, .yellow, .green, .blue, .purple],
                               startPoint: .leading, endPoint: .trailing)
                    .overlay {
                        HStack(spacing: 18) {
                            ForEach(0..<7, id: \.self) { _ in
                                Text("Aa").font(.title.bold()).foregroundStyle(.white.opacity(0.9))
                            }
                        }
                    }
                HStack(spacing: 10) {
                    Image(systemName: "airpodspro").font(.title2).foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Painel, pop-up e janela")).font(.callout.weight(.semibold))
                        Text(L("Prévia do vidro")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .frame(width: 260)
                .appGlass(in: .rect(cornerRadius: 20))
            }
            .frame(height: 110)
            .clipShape(.rect(cornerRadius: 18))

            HStack {
                Text(L("O mesmo vidro em todo o app: janela, ajustes, painel e menu da barra de menus e pop-ups. No padrão, é o Liquid Glass do sistema."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Padrão")) { withAnimation { settings.transparency = AppSettings.defaultTransparency } }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(abs(settings.transparency - AppSettings.defaultTransparency) < 0.005)
            }
        }
    }

    // MARK: Geral

    private var generalCard: some View {
        GlassCard(title: L("Geral"), symbol: "gearshape.fill", tint: .gray) {
            Toggle(isOn: Binding(get: { settings.launchAtLogin },
                                 set: { settings.setLaunchAtLogin($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Iniciar junto com o sistema"))
                    Text(L("Abre o BTPhone Info na barra de menus ao entrar no Mac."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            if settings.launchAtLoginNeedsApproval {
                HStack {
                    Label(L("Aguardando aprovação em Itens de Início."), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("Abrir Ajustes")) { settings.openLoginItemsSettings() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
            if let error = settings.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            Divider()

            Toggle(isOn: $settings.showConnectionPopup) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Aviso ao conectar e desconectar"))
                    Text(L("Mostra o pop-up no alto da tela quando um fone conecta ou desconecta."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            Divider()

            Toggle(isOn: $settings.showVolumePopup) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Aviso de volume"))
                    Text(L("Mostra um pop-up no alto da tela ao mudar o volume ou ao tirar e devolver o som."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            if settings.showVolumePopup {
                Toggle(isOn: $settings.hideSystemVolumeHUD) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Esconder o pop-up do macOS"))
                        Text(ControlCenterBridge.isTrusted
                             ? L("As teclas de volume e de mudo mostram só o aviso do app, sem o pop-up de volume do sistema.")
                             : L("Precisa da permissão de Acessibilidade (aba Permissões). Até lá, o pop-up do macOS continua aparecendo."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .padding(.leading, 18)
            }

            Divider()

            Toggle(isOn: $settings.showMediaPopup) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Aviso de música"))
                    Text(L("Mostra a capa, a música, o artista e o álbum ao trocar de faixa, pausar ou voltar a tocar no Spotify, Apple Music e outros apps de música."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
        }
    }
}

/// Miniatura de janela clara/escura para o seletor de aparência.
private struct AppearanceThumb: View {
    let option: AppSettings.Appearance

    var body: some View {
        ZStack {
            switch option {
            case .light: thumb(dark: false)
            case .dark: thumb(dark: true)
            case .system:
                thumb(dark: false)
                    .overlay { thumb(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 46) } }
            }
        }
        .frame(width: 92, height: 60)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15)))
    }

    private func thumb(dark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark ? [Color(white: 0.12), Color(white: 0.28)] : [Color(white: 0.97), Color(white: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(.red).frame(width: 5)
                    Circle().fill(.yellow).frame(width: 5)
                    Circle().fill(.green).frame(width: 5)
                }
                RoundedRectangle(cornerRadius: 4)
                    .fill(dark ? Color.white.opacity(0.18) : Color.white.opacity(0.85))
                    .frame(width: 60, height: 16)
                RoundedRectangle(cornerRadius: 3)
                    .fill(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                    .frame(width: 40, height: 8)
            }
            .padding(7)
        }
        .frame(width: 92, height: 60)
    }
}
