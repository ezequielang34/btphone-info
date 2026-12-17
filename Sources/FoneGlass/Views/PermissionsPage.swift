import SwiftUI

/// Aba Permissões dos Ajustes: tudo o que o app pede ao macOS, para que serve e o estado.
struct PermissionsPage: View {
    var body: some View {
        let perms = Permissions.shared
        GlassCard(title: L("Permissões"), symbol: "lock.shield", tint: .green) {
            Text(L("O que o BTPhone Info pede ao macOS para funcionar. Cada uma liga uma parte do app; sem ela, o resto continua funcionando."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 4) {
                ForEach(Permissions.Kind.allCases) { kind in
                    PermissionRow(kind: kind, state: perms.states[kind] ?? .notAsked) { perms.request(kind) }
                    if kind != Permissions.Kind.allCases.last { Divider() }
                }
            }
        }
        .onAppear { perms.setVisible(true) }
        .onDisappear { perms.setVisible(false) }

        GlassCard(title: L("Depois de atualizar"), symbol: "checkmark.seal", tint: .blue) {
            Label(perms.stableSignature
                  ? L("Este app tem assinatura fixa: o macOS guarda as permissões e elas continuam valendo depois de cada atualização.")
                  : L("Este build tem assinatura temporária: o macOS pode pedir as permissões de novo depois de atualizar."),
                  systemImage: perms.stableSignature ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(perms.stableSignature ? Color.green : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("Quem guarda as permissões é o próprio macOS, em Ajustes do Sistema › Privacidade e Segurança. Lá você também pode tirá-las quando quiser."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PermissionRow: View {
    let kind: Permissions.Kind
    let state: Permissions.State
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                Text(purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Image(systemName: state == .granted ? "checkmark.circle.fill" : state == .denied ? "xmark.circle.fill" : "questionmark.circle")
                    Text(stateText)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(state == .granted ? Color.green : state == .denied ? Color.orange : Color.secondary)
                .padding(.top, 2)
            }
            Spacer(minLength: 8)
            if state != .granted {
                Button(state == .notAsked ? L("Permitir") : L("Abrir Ajustes"), action: action)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        switch kind {
        case .bluetooth: L("Bluetooth")
        case .accessibility: L("Acessibilidade")
        case .audioCapture: L("Gravação de Áudio do Sistema")
        case .motion: L("Movimento e Condicionamento")
        }
    }

    private var purpose: String {
        switch kind {
        case .bluetooth: L("Ler bateria, sinal, codec e conexão dos fones Bluetooth, e conectar ou desconectar.")
        case .accessibility: L("Trocar o modo de ruído dos AirPods (Cancelamento, Transparência, Adaptativo) pelo menu de Som.")
        case .audioCapture: L("Passar o som pelo equalizador e pelo áudio espacial. Nada é gravado.")
        case .motion: L("Ler o movimento da cabeça pelos AirPods para o rastreamento do áudio espacial.")
        }
    }

    private var symbol: String {
        switch kind {
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .accessibility: "accessibility"
        case .audioCapture: "waveform"
        case .motion: "figure.walk.motion"
        }
    }

    private var tint: Color {
        switch kind {
        case .bluetooth: .blue
        case .accessibility: .purple
        case .audioCapture: .pink
        case .motion: .orange
        }
    }

    private var stateText: String {
        switch state {
        case .granted: L("Permitido")
        case .denied: kind == .accessibility ? L("Não permitido") : L("Negado")
        case .notAsked: L("Ainda não pedido")
        }
    }
}
