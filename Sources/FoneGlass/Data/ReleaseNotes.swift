import Foundation

/// Notas de cada versão, que o app mostra na primeira abertura depois de atualizar.
/// Ao lançar uma versão nova, acrescente uma entrada no topo de `ReleaseNotes.all`.
struct ReleaseNoteItem: Identifiable, Sendable {
    enum Kind: CaseIterable, Sendable { case new, improved, fixed }
    let id = UUID()
    let kind: Kind
    let pt: String
    let en: String
    let es: String

    var text: String {
        switch Localizer.current {
        case .ptBR: pt
        case .enUS: en
        case .esES: es
        }
    }
}

struct VersionNotes: Identifiable, Sendable {
    let version: String
    let build: String
    let items: [ReleaseNoteItem]
    var id: String { version }

    func items(_ kind: ReleaseNoteItem.Kind) -> [ReleaseNoteItem] { items.filter { $0.kind == kind } }
}

enum ReleaseNotes {
    static let all: [VersionNotes] = [
        VersionNotes(version: "1.2.1", build: "19", items: [
            .init(kind: .fixed,
                  pt: "A curva e o som do equalizador agora batem com o ganho ajustado em cada banda; antes, bandas vizinhas se somavam. Perfis seus com bandas vizinhas ajustadas podem soar mais leves. Os importados do AutoEq mantêm o som original.",
                  en: "The equalizer's curve and sound now match the gain set on each band; neighboring bands used to add up. Your own profiles with neighboring bands adjusted may sound lighter. Profiles imported from AutoEq keep their original sound.",
                  es: "La curva y el sonido del ecualizador ahora coinciden con la ganancia ajustada en cada banda; antes, las bandas vecinas se sumaban. Tus perfiles con bandas vecinas ajustadas pueden sonar más ligeros. Los importados de AutoEq mantienen su sonido original."),
            .init(kind: .new,
                  pt: "Equalizador no sistema todo ou só nos apps que você escolher: o novo cartão “Onde aplicar” tem a mesma lista de apps do áudio espacial, e cada dispositivo guarda a sua escolha.",
                  en: "Equalizer for the whole system or only for the apps you choose: the new “Where to apply” card has the same app list as spatial audio, and each device remembers its choice.",
                  es: "Ecualizador en todo el sistema o solo en las apps que elijas: la nueva tarjeta “Dónde aplicar” tiene la misma lista de apps que el audio espacial, y cada dispositivo guarda su elección."),
            .init(kind: .fixed,
                  pt: "O equalizador e o áudio espacial atrasavam o som pela latência do fone duas vezes. Num fone Bluetooth testado, o atraso do equalizador caiu de 163 para cerca de 15 ms.",
                  en: "The equalizer and spatial audio delayed the sound by the headphones' latency twice. On the Bluetooth headphones tested, the equalizer's delay dropped from 163 to about 15 ms.",
                  es: "El ecualizador y el audio espacial retrasaban el sonido dos veces por la latencia de los auriculares. En los auriculares Bluetooth probados, el retraso del ecualizador bajó de 163 a unos 15 ms."),
            .init(kind: .fixed,
                  pt: "A latência com equalizador ou áudio espacial agora mostra o atraso real; antes aparecia menor do que era.",
                  en: "Latency with the equalizer or spatial audio now shows the real delay; it used to be shown lower than it was.",
                  es: "La latencia con ecualizador o audio espacial ahora muestra el retraso real; antes aparecía menor de lo que era."),
        ]),
        VersionNotes(version: "1.2.0", build: "17", items: [
            .init(kind: .improved,
                  pt: "Com o aviso de volume ligado, as teclas de volume e de mudo mostram só o aviso do app, sem o pop-up do macOS (opção “Esconder o pop-up do macOS”, precisa de Acessibilidade).",
                  en: "With the volume alert on, the volume and mute keys show only the app's pop-up, without the macOS one (“Hide the macOS pop-up” option, needs Accessibility).",
                  es: "Con el aviso de volumen activado, las teclas de volumen y silencio muestran solo el aviso de la app, sin el de macOS (opción “Ocultar el aviso de macOS”, necesita Accesibilidad)."),
            .init(kind: .new,
                  pt: "Aba Permissões nos Ajustes: Bluetooth, Acessibilidade, Gravação de Áudio do Sistema e Movimento, com para que serve cada uma, o estado ao vivo e um botão para permitir.",
                  en: "Permissions tab in Settings: Bluetooth, Accessibility, System Audio Recording and Motion, with what each one is for, its live status and a button to allow it.",
                  es: "Pestaña Permisos en Ajustes: Bluetooth, Accesibilidad, Grabación de Audio del Sistema y Movimiento, con para qué sirve cada uno, su estado en vivo y un botón para permitirlo."),
            .init(kind: .improved,
                  pt: "O app agora tem assinatura fixa: o macOS guarda as permissões e não pede de novo a cada atualização. Ao atualizar para este build, ele ainda pode pedir uma última vez.",
                  en: "The app now has a fixed signature: macOS keeps the permissions and doesn't ask again after every update. When updating to this build, it may ask one last time.",
                  es: "La app ahora tiene firma fija: macOS guarda los permisos y no los vuelve a pedir en cada actualización. Al actualizar a esta compilación, puede pedirlos una última vez."),
            .init(kind: .improved,
                  pt: "O áudio espacial tem ajustes próprios para cada dispositivo (ligado, apps e rastreamento de cabeça), que trocam sozinhos com a saída do Mac, e um menu para ajustar outros fones, como no equalizador.",
                  en: "Spatial audio has its own settings for each device (on/off, apps and head tracking), which switch automatically with the Mac's output, and a menu to adjust other headphones, like the equalizer.",
                  es: "El audio espacial tiene ajustes propios para cada dispositivo (activado, apps y seguimiento de la cabeza), que cambian solos con la salida del Mac, y un menú para ajustar otros auriculares, como en el ecualizador."),
            .init(kind: .new,
                  pt: "Aba Áudio Espacial: áudio espacial em qualquer app, não só nos compatíveis. Marque os apps (Spotify, navegadores, Discord…) e o som deles passa pelo áudio espacial da Apple antes de chegar ao fone.",
                  en: "Spatial Audio tab: spatial audio in any app, not just compatible ones. Check the apps (Spotify, browsers, Discord…) and their sound goes through Apple's spatial audio before reaching your headphones.",
                  es: "Pestaña Audio espacial: audio espacial en cualquier app, no solo en las compatibles. Marca las apps (Spotify, navegadores, Discord…) y su sonido pasa por el audio espacial de Apple antes de llegar a los auriculares."),
            .init(kind: .new,
                  pt: "Rastreamento de cabeça pelos AirPods, que pode ser ligado ou desligado, com a cabeça mostrada ao vivo (virar, inclinar, tombar). Centraliza sozinho ao abrir o app e quando a cabeça fica parada 5 segundos.",
                  en: "Head tracking with AirPods, which can be turned on or off, with your head shown live (turn, tilt, lean). It recenters by itself when the app opens and when your head stays still for 5 seconds.",
                  es: "Seguimiento de la cabeza con los AirPods, que se puede activar o desactivar, con la cabeza mostrada en vivo (girar, inclinar, ladear). Se centra solo al abrir la app y cuando la cabeza se queda quieta 5 segundos."),
            .init(kind: .improved,
                  pt: "A latência de saída do fone soma também o atraso do áudio espacial, medido enquanto toca.",
                  en: "The headphones' output latency also adds the spatial audio delay, measured while playing.",
                  es: "La latencia de salida de los auriculares también suma el retardo del audio espacial, medido mientras suena."),
            .init(kind: .fixed,
                  pt: "O app às vezes fechava sozinho ao abrir, ao registrar os avisos de Bluetooth.",
                  en: "The app sometimes quit by itself on launch while registering Bluetooth notifications.",
                  es: "La app a veces se cerraba sola al abrirse, al registrar los avisos de Bluetooth."),
        ]),
        VersionNotes(version: "1.1.1", build: "13", items: [
            .init(kind: .fixed,
                  pt: "O pop-up de música não aparece mais quando algo para de tocar no navegador ou a aba é fechada.",
                  en: "The music pop-up no longer appears when something stops playing in the browser or the tab is closed.",
                  es: "La ventana de música ya no aparece cuando algo deja de sonar en el navegador o se cierra la pestaña."),
            .init(kind: .fixed,
                  pt: "A sombra dos pop-ups não é mais cortada em cima numa linha reta.",
                  en: "The pop-up shadow is no longer cut off in a straight line at the top.",
                  es: "La sombra de las ventanas emergentes ya no se corta arriba en línea recta."),
            .init(kind: .improved,
                  pt: "No tema claro, o fundo do app é um branco chapado (#F6F6F6), sem degradê.",
                  en: "In the light theme, the app background is a flat white (#F6F6F6), with no gradient.",
                  es: "En el tema claro, el fondo de la app es un blanco liso (#F6F6F6), sin degradado."),
            .init(kind: .improved,
                  pt: "Liquid Glass de verdade em todo o app, com refração e brilho nas bordas também no painel e nos pop-ups, e a barra de transparência mudando tudo igual, de quase opaco (0%) a vidro puro (100%).",
                  en: "Real Liquid Glass across the app, with refraction and edge highlights in the panel and pop-ups too, and the transparency slider changing everything the same way, from nearly opaque (0%) to pure glass (100%).",
                  es: "Liquid Glass de verdad en toda la app, con refracción y brillo en los bordes también en el panel y las ventanas emergentes, y el control de transparencia cambiando todo igual, de casi opaco (0%) a vidrio puro (100%)."),
            .init(kind: .improved,
                  pt: "Painel da barra de menus refeito: mesmo vidro dos pop-ups, lista de saídas que abre dentro dele, atualiza sozinha e conecta fones pareados.",
                  en: "Menu bar panel rebuilt: the same glass as the pop-ups, an output list that opens inside it, updates by itself and connects paired headphones.",
                  es: "Panel de la barra de menús rehecho: el mismo vidrio que las ventanas emergentes y una lista de salidas que se abre dentro de él, se actualiza sola y conecta auriculares emparejados."),
            .init(kind: .improved,
                  pt: "Ícone da barra de menus nítido e do tamanho dos ícones do sistema, mudando na hora conforme a saída de som.",
                  en: "Sharp menu bar icon, the same size as the system icons, changing right away with the sound output.",
                  es: "Icono de la barra de menús nítido y del tamaño de los del sistema, que cambia al instante según la salida de sonido."),
            .init(kind: .fixed,
                  pt: "A sombra do painel e dos pop-ups não aparece mais através do vidro nem é cortada embaixo.",
                  en: "The panel and pop-up shadow no longer shows through the glass or gets cut off at the bottom.",
                  es: "La sombra del panel y de las ventanas emergentes ya no se ve a través del vidrio ni se corta abajo."),
            .init(kind: .improved,
                  pt: "O app avisa e se atualiza sozinho também quando sai um build novo da mesma versão, com correções; o aviso mostra a versão e o build.",
                  en: "The app also notifies you and updates itself when a new build of the same version comes out with fixes; the notice shows the version and build.",
                  es: "La app también avisa y se actualiza sola cuando sale una nueva compilación de la misma versión con correcciones; el aviso muestra la versión y la compilación."),
            .init(kind: .improved,
                  pt: "O atraso do equalizador mostrado na aba Perfil e na latência de saída agora é medido a cada ciclo de áudio, incluindo a margem de segurança da saída.",
                  en: "The equalizer delay shown in the Profile card and in the output latency is now measured on every audio cycle, including the output's safety margin.",
                  es: "El retardo del ecualizador que se muestra en la tarjeta Perfil y en la latencia de salida ahora se mide en cada ciclo de audio, incluido el margen de seguridad de la salida."),
        ]),
        VersionNotes(version: "1.1", build: "8", items: [
            .init(kind: .improved,
                  pt: "O equalizador adiciona metade da latência de antes: cerca de 11 ms no Bluetooth, contra 23 ms.",
                  en: "The equalizer adds half the latency it used to: about 11 ms on Bluetooth, down from 23 ms.",
                  es: "El ecualizador añade la mitad de latencia que antes: unos 11 ms en Bluetooth, frente a 23 ms."),
            .init(kind: .new,
                  pt: "O pop-up de música ganhou barrinhas de equalizador que se mexem com o som (com a permissão de Gravação de Áudio do Sistema; sem ela, uma animação simples).",
                  en: "The music pop-up has little equalizer bars that move with the sound (with the System Audio Recording permission; without it, a simple animation).",
                  es: "El aviso de música tiene barritas de ecualizador que se mueven con el sonido (con el permiso de Grabación de audio del sistema; sin él, una animación simple)."),
            .init(kind: .new,
                  pt: "Latência do equalizador ajustável na aba Perfil, de 32 a 1024 amostras, mostrando o valor que a saída aceitou e o atraso medido em milissegundos.",
                  en: "Adjustable equalizer latency in the Profile card, from 32 to 1024 samples, showing the value the output accepted and the measured delay in milliseconds.",
                  es: "Latencia del ecualizador ajustable en la tarjeta Perfil, de 32 a 1024 muestras, mostrando el valor que aceptó la salida y el retardo medido en milisegundos."),
            .init(kind: .fixed,
                  pt: "Dois cliques numa barra ou num ponto da curva do equalizador voltam a restaurar a banda.",
                  en: "Double-clicking a slider or a curve point in the equalizer resets the band again.",
                  es: "Doble clic en una barra o en un punto de la curva del ecualizador vuelve a restaurar la banda."),
            .init(kind: .new,
                  pt: "Aba Equalizador: equalizador paramétrico de 30 bandas (1/3 de oitava) para todo o som do Mac, com curva arrastável, 11 pré-definições, pré-amplificação e perfis salvos.",
                  en: "Equalizer tab: a 30-band parametric equalizer (1/3 octave) for all Mac audio, with a draggable curve, 11 presets, preamp and saved profiles.",
                  es: "Pestaña Ecualizador: ecualizador paramétrico de 30 bandas (1/3 de octava) para todo el sonido del Mac, con curva arrastrable, 11 preajustes, preamplificación y perfiles guardados."),
            .init(kind: .new,
                  pt: "Um equalizador para cada dispositivo: ligado ou não, perfil e ajustes ficam guardados por fone, e mudam sozinhos quando você troca a saída do Mac.",
                  en: "One equalizer per device: on/off, profile and settings are kept per headphone and switch by themselves when you change the Mac's output.",
                  es: "Un ecualizador por dispositivo: encendido o no, perfil y ajustes se guardan por auricular y cambian solos cuando cambias la salida del Mac."),
            .init(kind: .new,
                  pt: "Importação de perfis do AutoEq: baixe o arquivo “EqualizerAPO ParametricEq” do seu fone no autoeq.app e importe pelo botão ou arrastando o arquivo.",
                  en: "AutoEq profile import: download your headphones' “EqualizerAPO ParametricEq” file from autoeq.app and import it with the button or by dragging the file.",
                  es: "Importación de perfiles de AutoEq: descarga el archivo «EqualizerAPO ParametricEq» de tus auriculares en autoeq.app e impórtalo con el botón o arrastrando el archivo."),
            .init(kind: .new,
                  pt: "Fones com fio no P2 e no USB aparecem na lista, com amostragem, formato, latência, microfone, volume e balanço, sem as informações de Bluetooth.",
                  en: "Wired headphones on the 3.5 mm jack and USB show up in the list, with sample rate, format, latency, microphone, volume and balance, without the Bluetooth details.",
                  es: "Los auriculares con cable en el jack de 3,5 mm y por USB aparecen en la lista, con muestreo, formato, latencia, micrófono, volumen y balance, sin la información de Bluetooth."),
            .init(kind: .new,
                  pt: "Troca da taxa de amostragem e do formato (bits) da saída no card Volume e saída, com as opções que cada dispositivo aceita.",
                  en: "Change the output's sample rate and format (bit depth) in the Volume and output card, with the options each device supports.",
                  es: "Cambio de la frecuencia de muestreo y del formato (bits) de la salida en la tarjeta Volumen y salida, con las opciones que admite cada dispositivo."),
            .init(kind: .new,
                  pt: "Versão do Bluetooth do fone (por exemplo, 5.3) no card de Áudio.",
                  en: "The headphones' Bluetooth version (for example, 5.3) in the Audio card.",
                  es: "Versión de Bluetooth de los auriculares (por ejemplo, 5.3) en la tarjeta de Audio."),
            .init(kind: .new,
                  pt: "Aba Atualizações nos Ajustes: avisa quando sai uma versão nova e instala sozinho, depois de conferir o arquivo e a assinatura.",
                  en: "Updates tab in Settings: tells you when a new version is out and installs it by itself after checking the file and its signature.",
                  es: "Pestaña Actualizaciones en Ajustes: avisa cuando sale una versión nueva y la instala sola, tras comprobar el archivo y la firma."),
            .init(kind: .new,
                  pt: "Pop-up de volume no estilo do aviso de conexão: aparece ao aumentar ou diminuir o volume e ao tirar ou devolver o som (pode ser desligado nos Ajustes).",
                  en: "Volume pop-up in the style of the connection alert: it appears when you raise or lower the volume and when you mute or unmute (can be turned off in Settings).",
                  es: "Aviso de volumen con el estilo del aviso de conexión: aparece al subir o bajar el volumen y al silenciar o reactivar el sonido (se puede desactivar en Ajustes)."),
            .init(kind: .new,
                  pt: "Pop-up de música: ao trocar de faixa, pausar ou voltar a tocar no Spotify, Apple Music e outros apps de música, mostra a capa, a música, o artista e o álbum (pode ser desligado nos Ajustes).",
                  en: "Music pop-up: when the track changes, pauses or resumes in Spotify, Apple Music and other music apps, it shows the cover, song, artist and album (can be turned off in Settings).",
                  es: "Aviso de música: al cambiar de pista, pausar o reanudar en Spotify, Apple Music y otras apps de música, muestra la portada, la canción, el artista y el álbum (se puede desactivar en Ajustes)."),
            .init(kind: .new,
                  pt: "Esta janela, com as novidades de cada versão.",
                  en: "This window, with what's new in each version.",
                  es: "Esta ventana, con las novedades de cada versión."),
            .init(kind: .improved,
                  pt: "Abertura bem mais rápida: nome, modo de ruído e versão do Bluetooth aparecem em meio segundo, e codec e bitrate em cerca de 2 segundos (antes levavam uns 8).",
                  en: "Much faster startup: name, noise mode and Bluetooth version appear in half a second, and codec and bitrate in about 2 seconds (it used to take around 8).",
                  es: "Apertura mucho más rápida: nombre, modo de ruido y versión de Bluetooth aparecen en medio segundo, y códec y bitrate en unos 2 segundos (antes tardaban unos 8)."),
            .init(kind: .improved,
                  pt: "O painel da barra de menus mostra só o fone que é a saída de som atual e ganhou um menu para escolher a saída (fones, alto-falantes, monitor…).",
                  en: "The menu bar panel shows only the headphones that are the current sound output and has a menu to choose the output (headphones, speakers, display…).",
                  es: "El panel de la barra de menús muestra solo el auricular que es la salida de sonido actual y tiene un menú para elegir la salida (auriculares, altavoces, monitor…)."),
            .init(kind: .improved,
                  pt: "Uma bolinha verde ao lado do nome mostra por qual dispositivo o som do Mac está saindo, na lista e no painel da barra de menus.",
                  en: "A green dot next to the name shows which device the Mac's sound is playing through, in the list and in the menu bar panel.",
                  es: "Un punto verde junto al nombre muestra por qué dispositivo sale el sonido del Mac, en la lista y en el panel de la barra de menús."),
            .init(kind: .improved,
                  pt: "A bateria continua mostrando a última leitura enquanto o fone está conectado, em vez de sumir.",
                  en: "Battery keeps showing the last reading while the headphones are connected instead of disappearing.",
                  es: "La batería sigue mostrando la última lectura mientras los auriculares están conectados, en lugar de desaparecer."),
            .init(kind: .fixed,
                  pt: "A troca do modo de ruído funciona mesmo sem o ícone de Som na barra de menus (passa pela Central de Controle).",
                  en: "Switching the noise mode works even without the Sound icon in the menu bar (it goes through Control Center).",
                  es: "El cambio de modo de ruido funciona aunque el icono de Sonido no esté en la barra de menús (pasa por el Centro de control)."),
            .init(kind: .fixed,
                  pt: "A porcentagem da bateria aparecia e sumia em fones como o Händz Beatz.",
                  en: "Battery percentage came and went on headphones like the Händz Beatz.",
                  es: "El porcentaje de batería aparecía y desaparecía en auriculares como los Händz Beatz."),
        ]),
    ]

    /// Notas das versões mais novas que `previous`, da mais nova para a mais antiga.
    static func since(_ previous: String) -> [VersionNotes] {
        all.filter { AppVersion.isNewer($0.version, than: previous) }
    }

    static var current: VersionNotes? {
        let current = AppVersion.current
        return all.first { !AppVersion.isNewer($0.version, than: current) && !AppVersion.isNewer(current, than: $0.version) }
    }
}
