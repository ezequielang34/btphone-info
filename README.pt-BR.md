# BTPhone Info

🇺🇸 [English](README.md) · 🇧🇷 **Português**

App nativo para macOS 26+ (SwiftUI + Liquid Glass) que mostra informações que o macOS esconde sobre fones Bluetooth e permite controlá-los.

<p align="center">
  <img src="docs/screenshots/main-pt.png" width="820" alt="Janela principal do BTPhone Info">
</p>

<table align="center">
  <tr>
    <td align="center"><img src="docs/screenshots/panel-pt.png" width="330"><br><sub>Painel da barra de menus</sub></td>
    <td align="center"><img src="docs/screenshots/popup-pt.png" width="330"><br><sub>Aviso de conexão</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/settings-pt.png" width="330"><br><sub>Ajustes</sub></td>
    <td align="center"><img src="docs/screenshots/about-pt.png" width="330"><br><sub>Sobre e doações</sub></td>
  </tr>
</table>

## O que mostra

| Área | Dados | Origem |
|---|---|---|
| Bateria | Fone, esquerdo/direito/estojo (AirPods), último valor conhecido quando desconectado | IOBluetooth (privado), `system_profiler` |
| Áudio | Codec real (AAC-LC, SBC, aptX…), bitrate real em kbps, amostragem, formato, perfil A2DP/HFP, latência de saída, buffer de jitter | log do `bluetoothd` (AuLQ), CoreAudio |
| Conexão | RSSI, SNR, piso de ruído, taxa de retransmissão, banda, modo de energia (Ativo/Sniff) | IOBluetooth, log do `bluetoothd` |
| Controles | Volume, mudo, balanço E/D, usar como saída, conectar/desconectar, liberar microfone (sai do HFP) | CoreAudio, IOBluetooth |
| Ajustes (⌘,) | Idioma (português, inglês ou espanhol); modo claro, escuro ou automático; transparência do vidro da janela, do painel e do pop-up; iniciar com o sistema; ligar ou desligar o aviso de conexão | `NSApp.appearance`, `SMAppService.mainApp` |
| Aviso de conexão | Pop-up de Liquid Glass no alto da tela, com bateria, ao conectar ou desconectar um fone | Notificações de conexão do IOBluetooth |
| Ruído | Cancelamento / Transparência / Adaptativo (e Desligado, se ativado nos ajustes dos AirPods) | Menu de Som da Central de Controle, via Acessibilidade; modo atual lido do log do `bluetoothd` |
| Técnico | Firmware, IDs de fabricante e produto, números de série, perfis, chip e firmware do Bluetooth do Mac | `system_profiler` |

Também tem um ícone na barra de menus com bateria, modo de ruído e volume.

## Instalar

1. Baixe `BTPhone-Info-<versão>.zip` em [Releases](https://github.com/ezequielang34/btphone-info/releases/latest) e descompacte.
2. Mova o **BTPhone Info.app** para a pasta Aplicativos.
3. O app não é autenticado pela Apple (isso exige uma conta paga de desenvolvedor), então o macOS bloqueia na primeira vez. Abra uma vez, vá em **Ajustes do Sistema › Privacidade e Segurança** e clique em **Abrir Mesmo Assim**.

Precisa do macOS 26 ou mais novo, em Apple Silicon ou Intel.

## Privacidade

- Nada sai do seu Mac: o app não faz conexões de rede. Os únicos links que ele abre são os botões de PayPal e GitHub da aba Sobre, no seu navegador.
- Endereços Bluetooth e números de série só aparecem na tela e nunca são gravados em disco.
- O app salva só os ajustes e o último modo de ruído visto para cada **modelo** de fone (por exemplo, AirPods Pro), não para cada aparelho.

## Compilar

Precisa só das Command Line Tools (não precisa do Xcode):

```bash
./build.sh          # uso local
./build.sh debug    # inclui os modos de diagnóstico abaixo
./build.sh dist     # app universal + zip para uma release
open "build/BTPhone Info.app"
```

Os builds locais são assinados com um certificado de assinatura de código chamado **BTPhone Info Local Signing**, se ele existir nas suas Chaves; assim as permissões de Bluetooth e Acessibilidade continuam valendo nos builds novos. Sem ele, a assinatura é ad-hoc e o macOS pede as permissões de novo a cada build.

Na primeira abertura o macOS pede permissão de Bluetooth. Para trocar o modo de ruído, ative o BTPhone Info em Ajustes › Privacidade e Segurança › Acessibilidade.

Diagnóstico, só em compilações `./build.sh debug` (se uma atualização do macOS mudar o menu de Som):

```bash
open -W "build/BTPhone Info.app" --args --dump-cc     # grava ~/Library/Caches/btphone-ax.txt
open -W "build/BTPhone Info.app" --args --test-mode 2 # 1 desligado, 2 cancelamento, 3 transparência, 4 adaptativo
open "build/BTPhone Info.app" --args --test-popup   # mostra o aviso de conexão e de desconexão
```

## Limitações

- O cancelamento de ruído de fones Sony, Bose, JBL etc. usa protocolos proprietários; o macOS não tem como controlá-lo.
- A API direta de modo de ruído (`CBController`) exige um entitlement exclusivo da Apple, por isso a troca passa pelo menu de Som, que precisa estar visível na barra de menus e pisca por um instante.
- Codec e bitrate vêm do diagnóstico do `bluetoothd` e só aparecem enquanto há áudio tocando.
- As propriedades privadas do IOBluetooth podem mudar em versões futuras do macOS; o app verifica cada uma antes de usar.

## Apoie o projeto ☕

O BTPhone Info é gratuito. Se ele te ajuda, [me pague um café pelo PayPal](https://www.paypal.com/donate/?business=ezequiel199912%40live.com) (ezequiel199912@live.com). Também dá para doar pela aba **Sobre** nos Ajustes do app.

Encontrou um problema ou tem uma ideia? [Abra uma issue](https://github.com/ezequielang34/btphone-info/issues/new).

## Licença

[MIT](LICENSE) © Ezequiel
