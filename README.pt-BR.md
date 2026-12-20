# BTPhone Info

🇺🇸 [English](README.md) · 🇧🇷 **Português**

App nativo para macOS 26+ (SwiftUI + Liquid Glass) que mostra informações que o macOS esconde sobre fones Bluetooth e permite controlá-los.

**[⬇︎ Baixar a versão mais recente](https://github.com/ezequielang34/btphone-info/releases/latest)** · [🌐 Site](https://ezequielang34.github.io/btphone-info/) · macOS 26+ · Apple Silicon e Intel

<p align="center">
  <img src="docs/screenshots/main-pt.png" width="820" alt="Janela principal do BTPhone Info">
</p>

<p align="center">
  <img src="docs/screenshots/equalizer-pt.png" width="820" alt="Aba Equalizador">
</p>

<p align="center">
  <img src="docs/screenshots/spatial-pt.png" width="820" alt="Aba Áudio espacial">
</p>

<table align="center">
  <tr>
    <td align="center"><img src="docs/screenshots/panel-pt.png" width="330"><br><sub>Painel da barra de menus</sub></td>
    <td align="center"><img src="docs/screenshots/popup-pt.png" width="330"><br><sub>Aviso de conexão</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/settings-pt.png" width="330"><br><sub>Ajustes</sub></td>
    <td align="center"><img src="docs/screenshots/updates-pt.png" width="330"><br><sub>Atualizações</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/whatsnew-pt.png" width="330"><br><sub>Novidades depois de atualizar</sub></td>
    <td align="center"><img src="docs/screenshots/about-tab-pt.png" width="330"><br><sub>Sobre e doações</sub></td>
  </tr>
</table>

## O que mostra

| Área | Dados | Origem |
|---|---|---|
| Bateria | Fone, esquerdo/direito/estojo (AirPods), último valor conhecido quando desconectado | IOBluetooth (privado), `system_profiler` |
| Áudio | Codec real (AAC-LC, SBC, aptX…), bitrate real em kbps, amostragem, formato, perfil A2DP/HFP, latência de saída, buffer de jitter | log do `bluetoothd` (AuLQ), CoreAudio |
| Conexão | RSSI, SNR, piso de ruído, taxa de retransmissão, banda, modo de energia (Ativo/Sniff) | IOBluetooth, log do `bluetoothd` |
| Controles | Volume, mudo, balanço E/D, usar como saída, conectar/desconectar, liberar microfone (sai do HFP) | CoreAudio, IOBluetooth |
| Ajustes (⌘,) | Idioma (português, inglês ou espanhol); modo claro, escuro ou automático; uma só transparência do vidro para o app inteiro (janela, ajustes, painel da barra de menus e pop-ups), de quase opaco a Liquid Glass puro; iniciar com o sistema; ligar ou desligar os avisos de conexão, de volume e de música | `NSApp.appearance`, `SMAppService.mainApp` |
| Aviso de conexão | Pop-up de Liquid Glass no alto da tela, com bateria, ao conectar ou desconectar um fone | Notificações de conexão do IOBluetooth |
| Aviso de volume | Pop-up no mesmo estilo quando o volume da saída atual sobe ou desce, ou quando o som é cortado ou devolvido (teclado, Central de Controle ou qualquer app). Com ele ligado, as teclas de volume e de mudo não mostram o pop-up do macOS | *Listeners* de propriedades do Core Audio; *event tap* nas teclas de volume (precisa de Acessibilidade) |
| Aviso de música | Pop-up com a capa, a música, o artista e o álbum ao trocar de faixa, pausar ou voltar a tocar, só para Spotify, Apple Music e outros apps de música (navegadores, vídeos e podcasts são ignorados) | Informação de "Tocando agora" lida por uma pequena ponte incluída no app e executada pelo `perl` do sistema, já que desde o macOS 15.4 ela só responde a processos da Apple; nada é gravado nem enviado |
| Ruído | Cancelamento / Transparência / Adaptativo (e Desligado, se ativado nos ajustes dos AirPods) | Menu de Som da Central de Controle, via Acessibilidade; modo atual lido do log do `bluetoothd` |
| Técnico | Firmware, IDs de fabricante e produto, números de série, perfis, chip e firmware do Bluetooth do Mac | `system_profiler` |
| Equalizador | Equalizador paramétrico de 30 bandas (1/3 de oitava, de 25 Hz a 20 kHz; pico, prateleira de graves e de agudos; frequência, ganho e Q por banda) para todo o som do Mac ou só para os apps que você escolher, com ajustes separados para cada dispositivo de saída (trocam sozinhos com a saída do Mac), curva arrastável, 11 pré-definições, pré-amplificação, perfis salvos e importação de arquivos ParametricEQ do [AutoEq](https://autoeq.app) | *Process tap* do Core Audio (macOS 14.2+) |
| Áudio espacial | Áudio espacial em qualquer app que você escolher (Spotify, navegadores, Discord…), não só nos que o macOS suporta, com ajustes separados para cada dispositivo de saída (trocam sozinhos com a saída do Mac). Rastreamento de cabeça opcional pelos AirPods, com a cabeça mostrada ao vivo (virar, inclinar, tombar); centraliza ao abrir o app e quando a cabeça fica parada por 5 segundos. O equalizador continua valendo, e o atraso do áudio espacial entra na latência de saída | *Process tap* do Core Audio + `AUSpatialMixer` da Apple, CoreMotion (`CMHeadphoneMotionManager`) |
| Fones com fio | Fones no P2 ou no USB aparecem junto com os Bluetooth, com amostragem, formato, latência, microfone, volume, balanço e o pop-up de conexão, além da escolha de taxa de amostragem e de bits; o que é só do Bluetooth (bateria, codec, sinal) não aparece | CoreAudio (tipo de transporte e de terminal) |
| Atualizações | Consulta as releases do projeto no GitHub ao abrir e a cada 6 horas; quando há versão nova, oferece baixar agora ou depois e instala sozinho, depois de conferir o SHA-256 e a assinatura do arquivo | API de Releases do GitHub |

Também tem um ícone na barra de menus, do tamanho dos ícones do sistema, que muda conforme a saída de som atual. O painel dele, com o mesmo vidro dos pop-ups, tem uma lista para escolher a saída de som (fones pareados e desconectados aparecem também, e escolher um conecta ele) e mostra o fone que é a saída atual, com bateria, modo de ruído e volume. Fechar a janela mantém o app rodando ali, fora do Dock; para encerrar, use **Sair** nesse painel.

## Instalar

1. Baixe `BTPhone-Info-<versão>.zip` em [Releases](https://github.com/ezequielang34/btphone-info/releases/latest) e descompacte.
2. Mova o **BTPhone Info.app** para a pasta Aplicativos.
3. O app não é autenticado pela Apple (isso exige uma conta paga de desenvolvedor), então o macOS bloqueia na primeira vez. Abra uma vez, vá em **Ajustes do Sistema › Privacidade e Segurança** e clique em **Abrir Mesmo Assim**.
4. Quando o app pedir acesso ao Bluetooth, clique em **Permitir**.
5. Para trocar o modo de ruído dos AirPods, ative o BTPhone Info em **Ajustes do Sistema › Privacidade e Segurança › Acessibilidade**. O resto funciona sem isso.
6. Na primeira vez que você ligar o equalizador ou o áudio espacial, o macOS pede a permissão de **Gravação de Áudio do Sistema**. Sem ela, o resto funciona normalmente.
7. Para ver o rastreamento de cabeça, permita **Movimento e Condicionamento** quando for pedido (AirPods Pro, AirPods 3ª geração ou mais novos, AirPods Max).

Todas aparecem em **Ajustes › Permissões**, com o estado e um botão para permitir cada uma. O macOS as guarda depois das atualizações.

Precisa do macOS 26 ou mais novo, em Apple Silicon ou Intel.

### Desinstalar

Arraste o **BTPhone Info.app** para o Lixo e remova-o de **Privacidade e Segurança › Acessibilidade**. Para apagar também os ajustes:

```bash
defaults delete app.foneglass.FoneGlass
```

## Privacidade

- Nenhum dado seu sai do Mac. O único acesso à rede é a busca por atualizações, que lê a release mais nova do projeto em `api.github.com` (e, se você mandar instalar, baixa o zip dela do GitHub); dá para desligar em **Ajustes › Atualizações**. Os únicos links que ele abre, no seu navegador, são os botões de PayPal e GitHub da aba Sobre e o botão do autoeq.app na aba Equalizador.
- O equalizador e o áudio espacial só passam o som pelos filtros, na memória, e devolvem direto para a saída atual; nada é gravado nem salvo. O movimento da cabeça vindo dos AirPods só é usado na tela e no som, nunca salvo.
- Os ajustes do equalizador de cada dispositivo são guardados pelo nome e tipo de conexão, nunca pelo endereço Bluetooth.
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

Todos os builds (locais e `dist`) são assinados com um certificado de assinatura de código chamado **BTPhone Info Local Signing**, se ele existir nas suas Chaves; assim as permissões continuam valendo nos builds novos e nas atualizações. O `Scripts/make_signing_cert.sh` cria esse certificado uma vez (guarde um backup). Sem ele, a assinatura é ad-hoc e o macOS pede as permissões de novo a cada build.

As permissões são as mesmas de [Instalar](#instalar).

Diagnóstico, só em compilações `./build.sh debug` (se uma atualização do macOS mudar o menu de Som):

```bash
open -W "build/BTPhone Info.app" --args --dump-cc     # grava ~/Library/Caches/btphone-ax.txt
open -W "build/BTPhone Info.app" --args --test-mode 2 # 1 desligado, 2 cancelamento, 3 transparência, 4 adaptativo
open "build/BTPhone Info.app" --args --test-popup AirPods  # mostra o aviso de conexão e de desconexão desse fone
```

## Limitações

- O cancelamento de ruído de fones Sony, Bose, JBL etc. usa protocolos proprietários; o macOS não tem como controlá-lo.
- A API direta de modo de ruído (`CBController`) exige um entitlement exclusivo da Apple, por isso a troca passa pelo menu de Som, que pisca por um instante: o ícone de Som na barra de menus, se estiver lá, ou o módulo de Som da Central de Controle.
- Codec, bitrate e as leituras de sinal vêm do diagnóstico do `bluetoothd`, então só aparecem quando o fone é a saída de áudio e há algo tocando. Fora disso, o app mostra que não há leitura em vez de zeros.
- As propriedades privadas do IOBluetooth podem mudar em versões futuras do macOS; o app verifica cada uma antes de usar.

## Mudanças

- **1.2.1 (build 19):** a curva e o som do equalizador agora batem com o ganho ajustado em cada banda; bandas vizinhas não se somam mais (perfis importados do AutoEq mantêm o som original). **Build 18:** o equalizador pode valer para o sistema todo ou só para os apps que você escolher, em cada dispositivo; o equalizador e o áudio espacial não somam mais a latência do fone duas vezes (de 163 para cerca de 15 ms no equalizador, no fone Bluetooth testado), e a latência mostrada agora é a real.
- **1.2.0 (build 17):** com o aviso de volume ligado, as teclas de volume e de mudo não mostram mais o pop-up de volume do macOS. **Build 16:** aba Permissões nos Ajustes (Bluetooth, Acessibilidade, Gravação de Áudio do Sistema, Movimento) com o estado ao vivo; as releases passam a ter assinatura fixa, e o macOS guarda as permissões depois das atualizações. **Build 15:** áudio espacial com ajustes para cada dispositivo (ligado, apps e rastreamento de cabeça), trocando sozinhos com a saída do Mac. **Build 14:** nova aba Áudio espacial: áudio espacial em qualquer app, com rastreamento de cabeça opcional pelos AirPods mostrado ao vivo, centralização automática e o atraso somado à latência de saída; corrigido o app fechando ao abrir, ao registrar os avisos de Bluetooth.
- **1.1.1 (build 13):** o pop-up de música não aparece mais quando o navegador para de tocar ou a aba fecha. **Build 12:** a sombra dos pop-ups não é mais cortada em cima. **Build 11:** fundo branco chapado (#F6F6F6) no tema claro. **Build 10:** Liquid Glass de verdade em todo o app, com uma só transparência para janela, painel e pop-ups; painel da barra de menus refeito, com lista de saídas que atualiza sozinha e conecta fones pareados; ícone da barra de menus nítido e seguindo a saída de som; sombras dos pop-ups e do painel corrigidas; builds novos da mesma versão chegam como atualização; o atraso do equalizador é medido a cada ciclo de áudio.
- **1.1 (build 5):** fones com fio (P2 e USB), escolha de taxa de amostragem e formato, equalizador paramétrico de 30 bandas por dispositivo com importação do AutoEq, versão do Bluetooth do fone no card de Áudio, bateria mais estável e atualização automática (Ajustes › Atualizações). A versão 1.0 não tem o atualizador, então instale a 1.1 manualmente uma vez.
- **1.0 (build 4):** fechar a janela mantém o app na barra de menus, fora do Dock.
- **1.0 (build 3):** fones conectados mas sem tocar não mostram mais leituras zeradas (0 kbps, 0 dBm "Excelente") como se fossem reais.
- **1.0 (build 2):** primeira versão.

## Apoie o projeto ☕

O BTPhone Info é gratuito. Se ele te ajuda, [me pague um café pelo PayPal](https://www.paypal.com/donate/?business=ezequiel199912%40live.com) (ezequiel199912@live.com). Também dá para doar pela aba **Sobre** nos Ajustes do app.

Encontrou um problema ou tem uma ideia? [Abra uma issue](https://github.com/ezequielang34/btphone-info/issues/new).

## Licença

[MIT](LICENSE) © Ezequiel
