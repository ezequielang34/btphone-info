import Foundation

/// Idiomas do app. O texto em português é a chave das traduções.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case ptBR = "pt-BR", enUS = "en-US", esES = "es-ES"

    var id: String { rawValue }

    /// Nome do idioma escrito nele mesmo.
    var nativeName: String {
        switch self {
        case .ptBR: "Português (Brasil)"
        case .enUS: "English (US)"
        case .esES: "Español (España)"
        }
    }

    var flag: String {
        switch self {
        case .ptBR: "🇧🇷"
        case .enUS: "🇺🇸"
        case .esES: "🇪🇸"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Primeiro idioma do macOS que o app conhece; senão, português.
    static var preferred: AppLanguage {
        for code in Locale.preferredLanguages {
            if code.hasPrefix("en") { return .enUS }
            if code.hasPrefix("es") { return .esES }
            if code.hasPrefix("pt") { return .ptBR }
        }
        return .ptBR
    }
}

/// Idioma atual, legível de qualquer thread (os erros da Central de Controle
/// são montados fora da thread principal).
enum Localizer {
    nonisolated(unsafe) static var current: AppLanguage =
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .preferred
}

/// Traduz um texto escrito em português. Com argumentos, o texto é um formato (`%@`).
func L(_ pt: String, _ args: CVarArg...) -> String {
    // Na thread principal, lê o ajuste observável para a tela se redesenhar
    // quando o idioma mudar.
    if Thread.isMainThread {
        MainActor.assumeIsolated { _ = AppSettings.shared.language }
    }
    let text: String
    switch Localizer.current {
    case .ptBR: text = pt
    case .enUS: text = translations[pt]?.0 ?? pt
    case .esES: text = translations[pt]?.1 ?? pt
    }
    return args.isEmpty ? text : String(format: text, arguments: args)
}

// MARK: - Tabela: português → (inglês, espanhol)

private let translations: [String: (String, String)] = [
    // Aparência e ajustes
    "Automático": ("Automatic", "Automático"),
    "Claro": ("Light", "Claro"),
    "Escuro": ("Dark", "Oscuro"),
    "Não foi possível mudar: %@": ("Couldn't change it: %@", "No se pudo cambiar: %@"),
    "Aparência": ("Appearance", "Apariencia"),
    "Automático segue o modo claro ou escuro do macOS.":
        ("Automatic follows the macOS light or dark mode.", "Automático sigue el modo claro u oscuro de macOS."),
    "Painel, pop-up e janela": ("Panel, pop-up and window", "Panel, aviso y ventana"),
    "Prévia do vidro": ("Glass preview", "Vista previa del cristal"),
    "O mesmo vidro em todo o app: janela, ajustes, painel e menu da barra de menus e pop-ups. No padrão, é o Liquid Glass do sistema.": ("The same glass across the app: window, settings, menu bar panel and menu, and pop-ups. At the default, it is the system's Liquid Glass.", "El mismo vidrio en toda la app: ventana, ajustes, panel y menú de la barra de menús y ventanas emergentes. En el valor predeterminado, es el Liquid Glass del sistema."),
    "Padrão": ("Default", "Predeterminado"),
    "Geral": ("General", "General"),
    "Iniciar junto com o sistema": ("Open at login", "Abrir al iniciar sesión"),
    "Abre o BTPhone Info na barra de menus ao entrar no Mac.":
        ("Opens BTPhone Info in the menu bar when you log in to your Mac.",
         "Abre BTPhone Info en la barra de menús al iniciar sesión en el Mac."),
    "Aguardando aprovação em Itens de Início.":
        ("Waiting for approval in Login Items.", "Esperando aprobación en Ítems de inicio."),
    "Abrir Ajustes": ("Open Settings", "Abrir Ajustes"),
    "Aviso ao conectar e desconectar": ("Connect and disconnect alert", "Aviso al conectar y desconectar"),
    "Mostra o pop-up no alto da tela quando um fone conecta ou desconecta.":
        ("Shows the pop-up at the top of the screen when headphones connect or disconnect.",
         "Muestra el aviso en la parte superior de la pantalla cuando unos auriculares se conectan o desconectan."),
    "Idioma": ("Language", "Idioma"),
    "Menus do sistema, como Sair e Ajustes…, mudam de idioma ao reabrir o app.":
        ("System menus, like Quit and Settings…, switch language after you reopen the app.",
         "Los menús del sistema, como Salir y Ajustes…, cambian de idioma al volver a abrir la app."),

    // Mensagens
    "Não foi possível conectar (erro %@).": ("Couldn't connect (error %@).", "No se pudo conectar (error %@)."),
    "Permita o BTPhone Info em Acessibilidade para trocar o modo.":
        ("Allow BTPhone Info in Accessibility to change the mode.",
         "Permite BTPhone Info en Accesibilidad para cambiar el modo."),
    "Permita o BTPhone Info em Ajustes › Privacidade e Segurança › Acessibilidade.":
        ("Allow BTPhone Info in System Settings › Privacy & Security › Accessibility.",
         "Permite BTPhone Info en Ajustes del Sistema › Privacidad y seguridad › Accesibilidad."),
    "A Central de Controle não está respondendo.":
        ("Control Center isn't responding.", "El Centro de control no responde."),
    "Mostre o ícone de Som na barra de menus (Ajustes › Central de Controle › Som).":
        ("Show the Sound icon in the menu bar (System Settings › Control Center › Sound).",
         "Muestra el icono de Sonido en la barra de menús (Ajustes del Sistema › Centro de control › Sonido)."),
    "A opção “%@” não apareceu no menu de Som. Os AirPods precisam ser a saída de áudio atual.":
        ("The “%@” option didn't show up in the Sound menu. The AirPods must be the current audio output.",
         "La opción «%@» no apareció en el menú Sonido. Los AirPods deben ser la salida de audio actual."),

    // Tipos de dispositivo e modos
    "Fone de ouvido": ("Headphones", "Auriculares"),
    "Headset": ("Headset", "Auriculares con micrófono"),
    "Alto-falante": ("Speaker", "Altavoz"),
    "Telefone": ("Phone", "Teléfono"),
    "Computador": ("Computer", "Ordenador"),
    "Teclado": ("Keyboard", "Teclado"),
    "Mouse": ("Mouse", "Ratón"),
    "Controle": ("Controller", "Mando"),
    "Dispositivo": ("Device", "Dispositivo"),
    "Desligado": ("Off", "Desactivado"),
    "Cancelamento": ("Noise Cancellation", "Cancelación de ruido"),
    "Transparência": ("Transparency", "Transparencia"),
    "Adaptativo": ("Adaptive", "Adaptativo"),
    "HFP (chamada)": ("HFP (call)", "HFP (llamada)"),
    "A2DP (alta qualidade)": ("A2DP (high quality)", "A2DP (alta calidad)"),
    "SCO (voz)": ("SCO (voice)", "SCO (voz)"),
    "ACL (dados/A2DP)": ("ACL (data/A2DP)", "ACL (datos/A2DP)"),
    "eSCO (voz estendida)": ("eSCO (extended voice)", "eSCO (voz extendida)"),
    "Ativada (AES-CCM)": ("On (AES-CCM)", "Activado (AES-CCM)"),
    "Ativada": ("On", "Activado"),

    // Qualidade do sinal
    "Excelente": ("Excellent", "Excelente"),
    "Bom": ("Good", "Buena"),
    "Razoável": ("Fair", "Aceptable"),
    "Fraco": ("Weak", "Débil"),
    "Sem leitura": ("No reading", "Sin lectura"),

    // Pop-up e bateria
    "Conectado": ("Connected", "Conectado"),
    "Desconectado": ("Disconnected", "Desconectado"),
    "Esquerdo": ("Left", "Izquierdo"),
    "Direito": ("Right", "Derecho"),
    "Estojo": ("Case", "Estuche"),
    "Bateria": ("Battery", "Batería"),
    "Lendo bateria…": ("Reading battery…", "Leyendo batería…"),

    // Janela principal
    "Bluetooth desligado": ("Bluetooth is off", "Bluetooth desactivado"),
    "Ligue o Bluetooth para ver seus fones.": ("Turn on Bluetooth to see your headphones.",
                                               "Activa el Bluetooth para ver tus auriculares."),
    "Nenhum fone pareado": ("No paired headphones", "No hay auriculares enlazados"),
    "Pareie um fone em Ajustes do Sistema › Bluetooth.":
        ("Pair headphones in System Settings › Bluetooth.", "Enlaza unos auriculares en Ajustes del Sistema › Bluetooth."),
    "Mostrar todos os dispositivos": ("Show all devices", "Mostrar todos los dispositivos"),
    "Mostrar teclados, mouses e outros dispositivos Bluetooth":
        ("Show keyboards, mice and other Bluetooth devices", "Mostrar teclados, ratones y otros dispositivos Bluetooth"),
    "Atualizar": ("Refresh", "Actualizar"),
    "Atualizar agora": ("Refresh now", "Actualizar ahora"),
    "Ajustes de Bluetooth": ("Bluetooth Settings", "Ajustes de Bluetooth"),
    "Abrir Ajustes do Sistema › Bluetooth": ("Open System Settings › Bluetooth", "Abrir Ajustes del Sistema › Bluetooth"),
    "Ajustes do BTPhone Info": ("BTPhone Info Settings", "Ajustes de BTPhone Info"),
    "Ajustes do BTPhone Info (⌘,)": ("BTPhone Info Settings (⌘,)", "Ajustes de BTPhone Info (⌘,)"),
    "Fones e áudio": ("Headphones & audio", "Auriculares y audio"),
    "Outros dispositivos": ("Other devices", "Otros dispositivos"),
    "Este Mac": ("This Mac", "Este Mac"),
    "Controlador Bluetooth": ("Bluetooth controller", "Controlador Bluetooth"),
    "Conectado · %@": ("Connected · %@", "Conectado · %@"),

    // Detalhes do fone
    "Tocando": ("Playing", "Reproduciendo"),
    "Usar como saída": ("Use as output", "Usar como salida"),
    "Desconectar": ("Disconnect", "Desconectar"),
    "Conectando…": ("Connecting…", "Conectando…"),
    "Conectar": ("Connect", "Conectar"),
    "saída de áudio atual": ("current audio output", "salida de audio actual"),
    "Saída de som atual": ("Current sound output", "Salida de sonido actual"),
    "Saída de som": ("Sound output", "Salida de sonido"),
    "Saída": ("Output", "Salida"),
    "Escolha por onde o som do Mac sai": ("Choose where the Mac's sound plays", "Elige por dónde sale el sonido del Mac"),
    "Nenhum fone é a saída de som agora.": ("None of your headphones is the sound output right now.", "Ningún auricular es la salida de sonido ahora."),
    "Pausado": ("Paused", "En pausa"),
    "Aviso de música": ("Music alert", "Aviso de música"),
    "Mostra a capa, a música, o artista e o álbum ao trocar de faixa, pausar ou voltar a tocar no Spotify, Apple Music e outros apps de música.": ("Shows the cover, song, artist and album when the track changes, pauses or resumes in Spotify, Apple Music and other music apps.", "Muestra la portada, la canción, el artista y el álbum al cambiar de pista, pausar o reanudar en Spotify, Apple Music y otras apps de música."),
    "(%@ ms com EQ)": ("(%@ ms with EQ)", "(%@ ms con EQ)"),
    "%@ (build %@)": ("%@ (build %@)", "%@ (build %@)"),
    "Latência": ("Latency", "Latencia"),
    "%@ amostras (%@ ms)": ("%@ samples (%@ ms)", "%@ muestras (%@ ms)"),
    "Menos amostras = menos atraso; mais amostras = mais folga contra estalos": ("Fewer samples = less delay; more samples = more headroom against clicks", "Menos muestras = menos retardo; más muestras = más margen contra chasquidos"),
    "Vale quando o equalizador está ligado. Valores baixos podem causar estalos; se ouvir algum, aumente.": ("Applies while the equalizer is on. Low values can cause clicks; if you hear any, raise it.", "Se aplica con el ecualizador encendido. Valores bajos pueden causar chasquidos; si oyes alguno, auméntalo."),
    "Em uso: %@ amostras, o mínimo que esta saída aceita. Atraso do equalizador: cerca de %@ ms.": ("In use: %@ samples, the minimum this output accepts. Equalizer delay: about %@ ms.", "En uso: %@ muestras, el mínimo que acepta esta salida. Retardo del ecualizador: unos %@ ms."),
    "Em uso: %@ amostras. Atraso do equalizador: cerca de %@ ms.": ("In use: %@ samples. Equalizer delay: about %@ ms.", "En uso: %@ muestras. Retardo del ecualizador: unos %@ ms."),
    "Sem som": ("Muted", "Silenciado"),
    "Aviso de volume": ("Volume alert", "Aviso de volumen"),
    "Mostra um pop-up no alto da tela ao mudar o volume ou ao tirar e devolver o som.": ("Shows a pop-up at the top of the screen when the volume changes or the sound is muted or unmuted.", "Muestra un aviso en la parte superior de la pantalla al cambiar el volumen o al silenciar y reactivar el sonido."),
    "Este fone não informa a bateria ao macOS. Muitos modelos de terceiros só enviam esse dado pelo app do fabricante ou quando o perfil de chamada (HFP) está ativo.":
        ("These headphones don't report their battery to macOS. Many third-party models only send it through the maker's app or while the call profile (HFP) is active.",
         "Estos auriculares no informan la batería a macOS. Muchos modelos de terceros solo envían ese dato desde la app del fabricante o cuando el perfil de llamada (HFP) está activo."),
    "Fone": ("Headphone", "Auricular"),
    "Último valor conhecido": ("Last known value", "Último valor conocido"),
    "Principal": ("Primary", "Principal"),
    "Secundário": ("Secondary", "Secundario"),
    "%@: no ouvido": ("%@: in ear", "%@: en el oído"),
    "%@: fora": ("%@: out", "%@: fuera"),
    "Controle de ruído": ("Noise control", "Control de ruido"),
    "Modo atual: %@": ("Current mode: %@", "Modo actual: %@"),
    "Modo atual desconhecido": ("Current mode unknown", "Modo actual desconocido"),
    "Não disponível para este fone": ("Not available for these headphones", "No disponible para estos auriculares"),
    "O macOS só controla cancelamento de ruído em AirPods e Beats. Sony, Bose, JBL e outros usam protocolos proprietários que só os apps deles conhecem — use os botões do próprio fone.":
        ("macOS only controls noise cancellation on AirPods and Beats. Sony, Bose, JBL and others use proprietary protocols only their own apps know — use the buttons on the headphones.",
         "macOS solo controla la cancelación de ruido en AirPods y Beats. Sony, Bose, JBL y otros usan protocolos propietarios que solo conocen sus apps: usa los botones de los auriculares."),
    "Áudio": ("Audio", "Audio"),
    "Aguardando áudio…": ("Waiting for audio…", "Esperando audio…"),
    "Bitrate real": ("Actual bitrate", "Bitrate real"),
    "Amostragem": ("Sample rate", "Muestreo"),
    "Formato": ("Format", "Formato"),
    "Perfil": ("Profile", "Perfil"),
    "Latência de saída": ("Output latency", "Latencia de salida"),
    "Buffer de jitter": ("Jitter buffer", "Búfer de jitter"),
    "Versão do Bluetooth": ("Bluetooth version", "Versión de Bluetooth"),
    // Fones com fio
    "P2 (3,5 mm)": ("3.5 mm jack", "Jack de 3,5 mm"),
    "Fone de ouvido com fio": ("Wired headphones", "Auriculares con cable"),
    "Fone USB": ("USB headphones", "Auriculares USB"),
    "Conectado por %@": ("Connected via %@", "Conectado por %@"),
    "Microfone": ("Microphone", "Micrófono"),
    "Sim": ("Yes", "Sí"),
    "Não": ("No", "No"),
    "Amostragem do microfone": ("Microphone sample rate", "Muestreo del micrófono"),
    "Microfone em uso": ("Microphone in use", "Micrófono en uso"),
    "Tocando agora": ("Playing now", "Reproduciendo ahora"),
    "Sem áudio tocando no momento": ("Nothing playing right now", "No se reproduce audio en este momento"),
    "Nome": ("Name", "Nombre"),
    "Fones no P2 não mandam dados ao Mac: o macOS só sabe que há algo na saída de fone. Bateria, codec e sinal são coisas do Bluetooth.": ("Headphones on the 3.5 mm jack send no data to the Mac: macOS only knows something is plugged into the headphone output. Battery, codec and signal are Bluetooth things.", "Los auriculares en el jack de 3,5 mm no envían datos al Mac: macOS solo sabe que hay algo en la salida de auriculares. Batería, códec y señal son cosas del Bluetooth."),
    "Fones USB aparecem para o macOS como uma placa de som. Bateria, codec e sinal são coisas do Bluetooth.": ("USB headphones show up in macOS as a sound card. Battery, codec and signal are Bluetooth things.", "Los auriculares USB aparecen en macOS como una tarjeta de sonido. Batería, códec y señal son cosas del Bluetooth."),
    // Taxa e formato
    "O dispositivo não aceitou %@ kHz.": ("The device didn't accept %@ kHz.", "El dispositivo no aceptó %@ kHz."),
    "O dispositivo não aceitou o formato %@.": ("The device didn't accept the %@ format.", "El dispositivo no aceptó el formato %@."),
    "Taxa de amostragem": ("Sample rate", "Frecuencia de muestreo"),
    "Este dispositivo só trabalha nesta taxa e neste formato.": ("This device only works at this rate and format.", "Este dispositivo solo funciona con esta frecuencia y este formato."),
    "Nesta taxa, o dispositivo só oferece este formato.": ("At this rate, the device only offers this format.", "Con esta frecuencia, el dispositivo solo ofrece este formato."),
    "No Bluetooth, a taxa e o formato vêm do codec que o fone negocia; o macOS não deixa escolher.": ("Over Bluetooth, the rate and format come from the codec the headphones negotiate; macOS doesn't let you choose.", "Por Bluetooth, la frecuencia y el formato vienen del códec que negocian los auriculares; macOS no permite elegirlos."),
    "No Bluetooth, taxas de 32 kHz ou menos são do modo de chamada e não aparecem aqui.": ("Over Bluetooth, rates of 32 kHz or less belong to call mode and aren't shown here.", "Por Bluetooth, las frecuencias de 32 kHz o menos son del modo de llamada y no aparecen aquí."),
    // Equalizador por dispositivo
    "Conectados": ("Connected", "Conectados"),
    "%@ (saída atual)": ("%@ (current output)", "%@ (salida actual)"),
    "Desconectados": ("Disconnected", "Desconectados"),
    "Cada dispositivo tem o seu equalizador. Escolha qual ajustar.": ("Each device has its own equalizer. Choose which one to adjust.", "Cada dispositivo tiene su propio ecualizador. Elige cuál ajustar."),
    "Voltar à saída atual": ("Back to current output", "Volver a la salida actual"),
    "Esquecer": ("Forget", "Olvidar"),
    "Apaga os ajustes guardados deste dispositivo": ("Deletes this device's saved settings", "Borra los ajustes guardados de este dispositivo"),
    "Nenhuma saída": ("No output", "Ninguna salida"),
    "Cada dispositivo tem o seu equalizador (ligado ou não, perfil e ajustes). Ao trocar a saída do Mac, o app aplica os ajustes do novo dispositivo. Na primeira vez, o macOS pede a permissão de Gravação de Áudio do Sistema: o som só passa pelos filtros e volta para o fone, nada é gravado.": ("Each device has its own equalizer (on or off, profile and settings). When the Mac's output changes, the app applies the new device's settings. The first time, macOS asks for System Audio Recording permission: audio only passes through the filters and goes back to your headphones; nothing is recorded.", "Cada dispositivo tiene su propio ecualizador (encendido o no, perfil y ajustes). Al cambiar la salida del Mac, la app aplica los ajustes del nuevo dispositivo. La primera vez, macOS pide el permiso de Grabación de audio del sistema: el sonido solo pasa por los filtros y vuelve a los auriculares; no se graba nada."),
    "Ligado para %@: vale quando ele for a saída do Mac.": ("On for %@: applies when it's the Mac's output.", "Encendido para %@: se aplica cuando sea la salida del Mac."),
    "Desligado para %@.": ("Off for %@.", "Apagado para %@."),
    // Atualizações
    "Novidades do BTPhone Info": ("What's New in BTPhone Info", "Novedades de BTPhone Info"),
    "Versão %@ (build %@)": ("Version %@ (build %@)", "Versión %@ (compilación %@)"),
    "Versão %@": ("Version %@", "Versión %@"),
    "Continuar": ("Continue", "Continuar"),
    "Novidades": ("New", "Novedades"),
    "Melhorias": ("Improved", "Mejoras"),
    "Correções": ("Fixed", "Correcciones"),
    "Ver as novidades desta versão": ("See what's new in this version", "Ver las novedades de esta versión"),
    "O GitHub respondeu com erro (%@). Tente de novo mais tarde.": ("GitHub returned an error (%@). Try again later.", "GitHub respondió con un error (%@). Inténtalo de nuevo más tarde."),
    "A release mais nova não tem o arquivo do app.": ("The latest release doesn't include the app file.", "La versión más reciente no incluye el archivo de la app."),
    "O download não terminou. Confira a internet e tente de novo.": ("The download didn't finish. Check your internet connection and try again.", "La descarga no terminó. Revisa tu conexión a internet e inténtalo de nuevo."),
    "O arquivo baixado não confere com o publicado no GitHub. Nada foi instalado.": ("The downloaded file doesn't match the one published on GitHub. Nothing was installed.", "El archivo descargado no coincide con el publicado en GitHub. No se instaló nada."),
    "Não foi possível abrir o arquivo baixado.": ("Couldn't open the downloaded file.", "No se pudo abrir el archivo descargado."),
    "O arquivo baixado não é uma versão mais nova do BTPhone Info. Nada foi instalado.": ("The downloaded file isn't a newer version of BTPhone Info. Nothing was installed.", "El archivo descargado no es una versión más nueva de BTPhone Info. No se instaló nada."),
    "A assinatura do app baixado não é válida. Nada foi instalado.": ("The downloaded app's signature isn't valid. Nothing was installed.", "La firma de la app descargada no es válida. No se instaló nada."),
    "Sem permissão para trocar o app em “%@”. Mova o BTPhone Info para a pasta Aplicativos e tente de novo.": ("No permission to replace the app in “%@”. Move BTPhone Info to the Applications folder and try again.", "Sin permiso para reemplazar la app en «%@». Mueve BTPhone Info a la carpeta Aplicaciones e inténtalo de nuevo."),
    "Atualização do BTPhone Info": ("BTPhone Info Update", "Actualización de BTPhone Info"),
    "Nova versão disponível": ("New version available", "Nueva versión disponible"),
    "O BTPhone Info %@ já pode ser instalado. Você está com a versão %@.": ("BTPhone Info %@ is ready to install. You have version %@.", "BTPhone Info %@ ya se puede instalar. Tienes la versión %@."),
    "Baixando a atualização…": ("Downloading the update…", "Descargando la actualización…"),
    "Instalando… o BTPhone Info vai fechar e abrir de novo sozinho.": ("Installing… BTPhone Info will quit and reopen by itself.", "Instalando… BTPhone Info se cerrará y volverá a abrirse solo."),
    "Deixar para depois": ("Later", "Más tarde"),
    "Baixar e instalar": ("Download and Install", "Descargar e instalar"),
    "Build %@": ("Build %@", "Compilación %@"),
    "Verificar agora": ("Check Now", "Buscar ahora"),
    "Novidades da versão %@": ("What's new in %@", "Novedades de la versión %@"),
    "Publicada em %@": ("Published %@", "Publicada el %@"),
    "Ver a release no GitHub": ("View the release on GitHub", "Ver la versión en GitHub"),
    "Procurar atualizações automaticamente": ("Check for updates automatically", "Buscar actualizaciones automáticamente"),
    "Ao abrir o app e a cada 6 horas. Quando houver uma versão nova, aparece um aviso para baixar agora ou depois.": ("When the app opens and every 6 hours. When there's a new version, a notice lets you download it now or later.", "Al abrir la app y cada 6 horas. Cuando haya una versión nueva, aparece un aviso para descargarla ahora o más tarde."),
    "O app só consulta a página de releases do projeto no GitHub; nenhum dado seu é enviado. Antes de instalar, ele confere se o arquivo é o mesmo publicado e se a assinatura é válida.": ("The app only reads the project's releases page on GitHub; none of your data is sent. Before installing, it checks that the file matches the published one and that the signature is valid.", "La app solo consulta la página de versiones del proyecto en GitHub; no se envía ningún dato tuyo. Antes de instalar, comprueba que el archivo sea el publicado y que la firma sea válida."),
    "Depois de atualizar, o macOS pode pedir de novo as permissões de Bluetooth, Acessibilidade e Gravação de Áudio do Sistema.": ("After updating, macOS may ask again for Bluetooth, Accessibility and System Audio Recording permissions.", "Después de actualizar, macOS puede volver a pedir los permisos de Bluetooth, Accesibilidad y Grabación de audio del sistema."),
    "Procurando atualizações…": ("Checking for updates…", "Buscando actualizaciones…"),
    "A versão %@ está disponível.": ("Version %@ is available.", "La versión %@ está disponible."),
    "Você está com a versão mais recente.": ("You're up to date.", "Tienes la versión más reciente."),
    "Última verificação: %@": ("Last checked: %@", "Última comprobación: %@"),
    "Atualizações": ("Updates", "Actualizaciones"),
    "Versão %@ disponível": ("Version %@ available", "Versión %@ disponible"),
    // Equalizador
    "O arquivo não tem filtros que o equalizador entenda. Use o formato ParametricEQ do AutoEq.": ("The file has no filters the equalizer understands. Use AutoEq's ParametricEQ format.", "El archivo no tiene filtros que el ecualizador entienda. Usa el formato ParametricEQ de AutoEq."),
    "O arquivo tem %@ filtros, e o equalizador tem 30 bandas.": ("The file has %@ filters, and the equalizer has 30 bands.", "El archivo tiene %@ filtros y el ecualizador tiene 30 bandas."),
    "Perfil importado": ("Profile imported", "Perfil importado"),
    "Importar perfil do AutoEq": ("Import AutoEq profile", "Importar perfil de AutoEq"),
    "Escolha o arquivo ParametricEQ.txt baixado do autoeq.app.": ("Choose the ParametricEQ.txt file downloaded from autoeq.app.", "Elige el archivo ParametricEQ.txt descargado de autoeq.app."),
    "não foi possível ler o arquivo.": ("couldn't read the file.", "no se pudo leer el archivo."),
    "“%@”: %@ filtros": ("“%@”: %@ filters", "«%@»: %@ filtros"),
    "(%@ ignorados)": ("(%@ skipped)", "(%@ omitidos)"),
    "Não foi possível importar": ("Couldn't import", "No se pudo importar"),
    "Importar do AutoEq…": ("Import from AutoEq…", "Importar de AutoEq…"),
    "Importa um arquivo ParametricEQ.txt do autoeq.app. Também dá para arrastar o arquivo para esta aba.": ("Imports a ParametricEQ.txt file from autoeq.app. You can also drag the file onto this tab.", "Importa un archivo ParametricEQ.txt de autoeq.app. También puedes arrastrar el archivo a esta pestaña."),
    "Abrir autoeq.app": ("Open autoeq.app", "Abrir autoeq.app"),
    "Procure o seu fone, escolha “EqualizerAPO ParametricEq” e baixe o arquivo.": ("Find your headphones, choose “EqualizerAPO ParametricEq” and download the file.", "Busca tus auriculares, elige «EqualizerAPO ParametricEq» y descarga el archivo."),
    "No autoeq.app, procure o seu fone e, em “Select equalizer app”, escolha **EqualizerAPO ParametricEq**. Depois baixe o arquivo e importe aqui.": ("On autoeq.app, find your headphones and, under “Select equalizer app”, choose **EqualizerAPO ParametricEq**. Then download the file and import it here.", "En autoeq.app, busca tus auriculares y, en «Select equalizer app», elige **EqualizerAPO ParametricEq**. Luego descarga el archivo e impórtalo aquí."),
    "Pico": ("Peak", "Pico"),
    "Prateleira de graves": ("Low shelf", "Estante de graves"),
    "Prateleira de agudos": ("High shelf", "Estante de agudos"),
    "Salvar perfil": ("Save profile", "Guardar perfil"),
    "Nome do perfil": ("Profile name", "Nombre del perfil"),
    "Salvar": ("Save", "Guardar"),
    "Cancelar": ("Cancel", "Cancelar"),
    "Se já existir um perfil com esse nome, ele será substituído.": ("If a profile with this name already exists, it will be replaced.", "Si ya existe un perfil con ese nombre, se reemplazará."),
    "Excluir o perfil “%@”?": ("Delete the “%@” profile?", "¿Eliminar el perfil «%@»?"),
    "Excluir": ("Delete", "Eliminar"),
    "Equalizador": ("Equalizer", "Ecualizador"),
    "Equalizador paramétrico de 30 bandas": ("30-band parametric equalizer", "Ecualizador paramétrico de 30 bandas"),
    "Ligado": ("On", "Activado"),
    "Abrir Ajustes de Privacidade": ("Open Privacy Settings", "Abrir ajustes de privacidad"),
    "Vale para todo o som do Mac, na saída atual. Na primeira vez, o macOS pede a permissão de Gravação de Áudio do Sistema: o som só passa pelos filtros e volta para o fone, nada é gravado.": ("Applies to all Mac audio on the current output. The first time, macOS asks for System Audio Recording permission: the sound only passes through the filters and goes back to your headphones, nothing is recorded.", "Se aplica a todo el sonido del Mac en la salida actual. La primera vez, macOS pide el permiso de Grabación de audio del sistema: el sonido solo pasa por los filtros y vuelve a los auriculares, no se graba nada."),
    "Desligado: o som sai sem alteração.": ("Off: audio plays unchanged.", "Desactivado: el sonido sale sin cambios."),
    "Aguardando a permissão de Gravação de Áudio do Sistema…": ("Waiting for System Audio Recording permission…", "Esperando el permiso de Grabación de audio del sistema…"),
    "Sem permissão. Ative o BTPhone Info em Privacidade e Segurança › Gravação de Tela e Áudio do Sistema.": ("No permission. Turn on BTPhone Info in Privacy & Security › Screen & System Audio Recording.", "Sin permiso. Activa BTPhone Info en Privacidad y seguridad › Grabación de pantalla y audio del sistema."),
    "Aplicando em: %@": ("Applying to: %@", "Aplicando en: %@"),
    "Pré-definições": ("Presets", "Preajustes"),
    "Meus perfis": ("My profiles", "Mis perfiles"),
    "Personalizado": ("Custom", "Personalizado"),
    "editado": ("edited", "editado"),
    "Desfazer": ("Revert", "Deshacer"),
    "Salva as alterações neste perfil": ("Saves the changes to this profile", "Guarda los cambios en este perfil"),
    "Salvar como…": ("Save As…", "Guardar como…"),
    "Excluir este perfil": ("Delete this profile", "Eliminar este perfil"),
    "Pré-amplificação": ("Preamp", "Preamplificación"),
    "Abaixa o volume na medida do maior reforço, para não distorcer": ("Lowers the level by the largest boost so it doesn't distort", "Baja el nivel según el mayor refuerzo para que no distorsione"),
    "Curva": ("Curve", "Curva"),
    "Arraste um ponto para mudar a frequência e o ganho da banda. Dois cliques num ponto ou numa barra restauram a banda.": ("Drag a point to change the band's frequency and gain. Double-click a point or a slider to reset the band.", "Arrastra un punto para cambiar la frecuencia y la ganancia de la banda. Doble clic en un punto o una barra restaura la banda."),
    "Bandas": ("Bands", "Bandas"),
    "Clique duas vezes num controle para zerar a banda.": ("Double-click a slider to reset the band to 0.", "Haz doble clic en un control para poner la banda a 0."),
    "Banda %@": ("Band %@", "Banda %@"),
    "Restaurar banda": ("Reset band", "Restablecer banda"),
    "Frequência": ("Frequency", "Frecuencia"),
    "Ganho": ("Gain", "Ganancia"),
    "Largura (Q)": ("Width (Q)", "Ancho (Q)"),
    "Q baixo afeta uma faixa larga de frequências; Q alto, uma faixa estreita.": ("A low Q affects a wide range of frequencies; a high Q, a narrow one.", "Una Q baja afecta a un rango amplio de frecuencias; una Q alta, a uno estrecho."),
    "Nenhuma saída de áudio encontrada.": ("No audio output found.", "No se encontró ninguna salida de audio."),
    "Saída atual": ("Current output", "Salida actual"),
    "Não foi possível capturar o áudio do sistema": ("Couldn't capture system audio", "No se pudo capturar el audio del sistema"),
    "Não foi possível criar a saída do equalizador": ("Couldn't create the equalizer output", "No se pudo crear la salida del ecualizador"),
    "Não foi possível iniciar o equalizador": ("Couldn't start the equalizer", "No se pudo iniciar el ecualizador"),
    "Seção": ("Section", "Sección"),
    "Fones": ("Headphones", "Auriculares"),
    "Plano": ("Flat", "Plano"),
    "Reforço de graves": ("Bass boost", "Refuerzo de graves"),
    "Menos graves": ("Bass reducer", "Menos graves"),
    "Reforço de agudos": ("Treble boost", "Refuerzo de agudos"),
    "Voz": ("Vocal", "Voz"),
    "Podcast e fala": ("Podcast and speech", "Pódcast y voz"),
    "Rock": ("Rock", "Rock"),
    "Eletrônica": ("Electronic", "Electrónica"),
    "Clássica": ("Classical", "Clásica"),
    "Loudness": ("Loudness", "Loudness"),
    "Menos sibilância": ("Less sibilance", "Menos sibilancia"),
    "A versão é lida quando o fone conecta com o BTPhone Info aberto. Desconecte e conecte de novo para ver.": ("The version is read when the headphones connect while BTPhone Info is open. Disconnect and reconnect to see it.", "La versión se lee cuando los auriculares se conectan con BTPhone Info abierto. Desconéctalos y vuelve a conectarlos para verla."),
    "O microfone do fone está em uso, então o Bluetooth caiu para o perfil de chamada (qualidade baixa, mono).":
        ("The headphone microphone is in use, so Bluetooth dropped to the call profile (low quality, mono).",
         "El micrófono de los auriculares está en uso, así que el Bluetooth bajó al perfil de llamada (baja calidad, mono)."),
    "Usar o microfone do Mac": ("Use the Mac's microphone", "Usar el micrófono del Mac"),
    "Bitrate, codec e jitter vêm do diagnóstico do bluetoothd e aparecem enquanto há áudio tocando.":
        ("Bitrate, codec and jitter come from bluetoothd diagnostics and show up while audio is playing.",
         "El bitrate, el códec y el jitter vienen del diagnóstico de bluetoothd y aparecen mientras suena audio."),
    "mono": ("mono", "mono"),
    "estéreo": ("stereo", "estéreo"),
    "Conexão": ("Connection", "Conexión"),
    "Sinal (RSSI)": ("Signal (RSSI)", "Señal (RSSI)"),
    "Relação sinal/ruído": ("Signal-to-noise", "Relación señal/ruido"),
    "Piso de ruído": ("Noise floor", "Ruido de fondo"),
    "Retransmissões": ("Retransmissions", "Retransmisiones"),
    "Banda": ("Band", "Banda"),
    "Link": ("Link", "Enlace"),
    "Criptografia": ("Encryption", "Cifrado"),
    "Energia": ("Power", "Energía"),
    "Ativo": ("Active", "Activo"),
    "Sniff (economia)": ("Sniff (power saving)", "Sniff (ahorro)"),
    "2,4 GHz": ("2.4 GHz", "2,4 GHz"),
    "Volume e saída": ("Volume & output", "Volumen y salida"),
    "Volume": ("Volume", "Volumen"),
    "Reativar som": ("Unmute", "Activar sonido"),
    "Silenciar": ("Mute", "Silenciar"),
    "Balanço": ("Balance", "Balance"),
    "Saída de áudio do Mac": ("Mac audio output", "Salida de audio del Mac"),
    "Não é a saída atual": ("Not the current output", "No es la salida actual"),
    "Usar agora": ("Use now", "Usar ahora"),
    "O macOS ainda não criou uma saída de áudio para este fone.":
        ("macOS hasn't created an audio output for these headphones yet.",
         "macOS aún no ha creado una salida de audio para estos auriculares."),
    "Centro": ("Center", "Centro"),
    "E %@%%": ("L %@%%", "I %@%%"),
    "D %@%%": ("R %@%%", "D %@%%"),
    "Sinal ao vivo": ("Live signal", "Señal en vivo"),
    "Coletando amostras…": ("Collecting samples…", "Recopilando muestras…"),
    "Informações técnicas": ("Technical details", "Información técnica"),
    "Endereço": ("Address", "Dirección"),
    "Fabricante": ("Manufacturer", "Fabricante"),
    "ID do produto": ("Product ID", "ID de producto"),
    "Firmware do estojo": ("Case firmware", "Firmware del estuche"),
    "Tipo": ("Type", "Tipo"),
    "Classe (CoD)": ("Class (CoD)", "Clase (CoD)"),
    "Perfis": ("Profiles", "Perfiles"),
    "Nº de série": ("Serial number", "Nº de serie"),
    "Série esquerdo": ("Left serial", "Serie izquierdo"),
    "Série direito": ("Right serial", "Serie derecho"),
    "Último acesso": ("Last seen", "Último acceso"),
    "Bluetooth do Mac": ("Mac Bluetooth", "Bluetooth del Mac"),
    "Versão": ("Version", "Versión"),
    "Barramento": ("Bus", "Bus"),
    "Diagnóstico atualizado %@": ("Diagnostics updated %@", "Diagnóstico actualizado %@"),
    "Permissão necessária": ("Permission required", "Permiso necesario"),
    "A troca de modo é feita pelo menu de Som da Central de Controle. Permita o BTPhone Info em Ajustes › Privacidade e Segurança › Acessibilidade.":
        ("The mode is changed through the Control Center Sound menu. Allow BTPhone Info in System Settings › Privacy & Security › Accessibility.",
         "El modo se cambia desde el menú Sonido del Centro de control. Permite BTPhone Info en Ajustes del Sistema › Privacidad y seguridad › Accesibilidad."),
    "Permitir controle": ("Allow control", "Permitir control"),

    // Abas e Sobre
    "Ajustes": ("Settings", "Ajustes"),
    "Sobre": ("About", "Acerca de"),
    "Versão %@ (%@)": ("Version %@ (%@)", "Versión %@ (%@)"),
    "Feito por %@": ("Made by %@", "Hecho por %@"),
    "Mostra o que o macOS esconde sobre seus fones Bluetooth: codec, bitrate real, bateria de cada peça, sinal e modo de ruído, com o visual Liquid Glass.":
        ("Shows what macOS hides about your Bluetooth headphones: codec, actual bitrate, battery for each part, signal and noise mode, with the Liquid Glass look.",
         "Muestra lo que macOS oculta de tus auriculares Bluetooth: códec, bitrate real, batería de cada pieza, señal y modo de ruido, con el aspecto Liquid Glass."),
    "Apoie o projeto": ("Support the project", "Apoya el proyecto"),
    "Me pague um café": ("Buy me a coffee", "Invítame a un café"),
    "Um café para o BTPhone Info": ("A coffee for BTPhone Info", "Un café para BTPhone Info"),
    "O BTPhone Info é gratuito. Se ele te ajuda, um café pelo PayPal mantém o projeto vivo e ganhando novidades.":
        ("BTPhone Info is free. If it helps you, a coffee through PayPal keeps the project alive and getting new features.",
         "BTPhone Info es gratis. Si te ayuda, un café por PayPal mantiene vivo el proyecto y con novedades."),
    "Abre a página de doação do PayPal no navegador": ("Opens the PayPal donation page in your browser",
                                                        "Abre la página de donación de PayPal en el navegador"),
    "PayPal": ("PayPal", "PayPal"),
    "Copiar": ("Copy", "Copiar"),
    "Copiado": ("Copied", "Copiado"),
    "Obrigado pelo apoio! 💛": ("Thanks for the support! 💛", "¡Gracias por el apoyo! 💛"),
    "Perfil no GitHub": ("GitHub profile", "Perfil de GitHub"),
    "O código do BTPhone Info é aberto. Veja, sugira melhorias ou relate problemas.":
        ("BTPhone Info is open source. Browse the code, suggest improvements or report issues.",
         "El código de BTPhone Info es abierto. Míralo, sugiere mejoras o informa problemas."),
    "Repositório": ("Repository", "Repositorio"),
    "Relatar problema": ("Report issue", "Informar problema"),
    "Dar estrela": ("Star", "Dar estrella"),
    "Abrir perfil": ("Open profile", "Abrir perfil"),

    // Painel da barra de menus
    "Nenhum fone conectado": ("No headphones connected", "No hay auriculares conectados"),
    "Abrir BTPhone Info": ("Open BTPhone Info", "Abrir BTPhone Info"),
    "Sair": ("Quit", "Salir"),
    // Áudio espacial
    "Áudio espacial": ("Spatial Audio", "Audio espacial"),
    "Som em volta de você, em qualquer app": ("Sound all around you, in any app", "Sonido a tu alrededor, en cualquier app"),
    "O som dos apps escolhidos abaixo passa pelo áudio espacial da Apple, como no Apple Music, e volta para o seu fone. Funciona melhor com AirPods e outros fones.": ("Sound from the apps chosen below goes through Apple's spatial audio, as in Apple Music, and back to your headphones. Works best with AirPods and other headphones.", "El sonido de las apps elegidas abajo pasa por el audio espacial de Apple, como en Apple Music, y vuelve a tus auriculares. Funciona mejor con AirPods y otros auriculares."),
    "Abrir Ajustes do Sistema": ("Open System Settings", "Abrir Ajustes del Sistema"),
    "Desligado.": ("Off.", "Desactivado."),
    "Esperando a permissão de Gravação de Áudio do Sistema…": ("Waiting for System Audio Recording permission…", "Esperando el permiso de Grabación de Audio del Sistema…"),
    "Sem permissão para capturar o som dos apps. Permita o BTPhone Info em Privacidade e Segurança › Gravação de Áudio do Sistema.": ("No permission to capture app sound. Allow BTPhone Info in Privacy & Security › System Audio Recording.", "Sin permiso para capturar el sonido de las apps. Permite BTPhone Info en Privacidad y Seguridad › Grabación de Audio del Sistema."),
    "Ligado. Escolha abaixo os apps que devem ter áudio espacial.": ("On. Choose below the apps that should get spatial audio.", "Activado. Elige abajo las apps que deben tener audio espacial."),
    "Ligado. Esperando um dos apps escolhidos tocar algum som.": ("On. Waiting for one of the chosen apps to play something.", "Activado. Esperando que una de las apps elegidas reproduzca algo."),
    "Espacializando 1 app em %@.": ("Spatializing 1 app on %@.", "Espacializando 1 app en %@."),
    "Espacializando %@ apps em %@.": ("Spatializing %@ apps on %@.", "Espacializando %@ apps en %@."),
    "Rastreamento de cabeça": ("Head tracking", "Seguimiento de la cabeza"),
    "Rastrear a cabeça": ("Track my head", "Seguir la cabeza"),
    "O som fica preso à frente do Mac: ao virar a cabeça, ele continua no mesmo lugar.": ("The sound stays in front of the Mac: when you turn your head, it stays in place.", "El sonido se queda frente al Mac: al girar la cabeza, sigue en el mismo lugar."),
    "Fixo: o som acompanha a cabeça, sempre à sua frente.": ("Fixed: the sound follows your head, always in front of you.", "Fijo: el sonido sigue a tu cabeza, siempre delante de ti."),
    "Centralizar": ("Recenter", "Centrar"),
    "A posição atual da cabeça passa a ser a de frente.": ("Your current head position becomes straight ahead.", "La posición actual de la cabeza pasa a ser la de frente."),
    "Virar": ("Turn", "Girar"),
    "Inclinar": ("Tilt", "Inclinar"),
    "Tombar": ("Lean", "Ladear"),
    "O macOS não deixou ler o movimento da cabeça. Permita o BTPhone Info em Ajustes do Sistema › Privacidade e Segurança › Movimento e Condicionamento.": ("macOS didn't allow reading head movement. Allow BTPhone Info in System Settings › Privacy & Security › Motion & Fitness.", "macOS no permitió leer el movimiento de la cabeza. Permite BTPhone Info en Ajustes del Sistema › Privacidad y Seguridad › Movimiento y forma física."),
    "Coloque nos ouvidos AirPods com sensor de movimento (AirPods Pro, AirPods 3ª geração ou mais novos, AirPods Max) para ver a cabeça se mexer aqui.": ("Put in AirPods with motion sensors (AirPods Pro, AirPods 3rd generation or newer, AirPods Max) to see your head move here.", "Ponte unos AirPods con sensor de movimiento (AirPods Pro, AirPods de 3.ª generación o posteriores, AirPods Max) para ver tu cabeza moverse aquí."),
    "Apps com áudio espacial": ("Apps with spatial audio", "Apps con audio espacial"),
    "Marque os apps que devem ter áudio espacial. A lista mostra os apps que estão tocando som ou tocaram há pouco; os que você marcou ficam guardados.": ("Check the apps that should get spatial audio. The list shows apps playing sound now or recently; the ones you check are remembered.", "Marca las apps que deben tener audio espacial. La lista muestra las apps que reproducen sonido o lo hicieron hace poco; las marcadas se guardan."),
    "Nenhum app tocando som agora. Dê play em algo e ele aparece aqui.": ("No app is playing sound now. Play something and it shows up here.", "Ninguna app está reproduciendo sonido. Reproduce algo y aparecerá aquí."),
    "O Apple Music e outros apps compatíveis já têm o próprio áudio espacial (na Central de Controle). Marcar um deles aqui usa o deste app no lugar.": ("Apple Music and other compatible apps already have their own spatial audio (in Control Center). Checking one here uses this app's instead.", "Apple Music y otras apps compatibles ya tienen su propio audio espacial (en el Centro de control). Marcar una aquí usa el de esta app en su lugar."),
    "Tocando som": ("Playing sound", "Reproduciendo sonido"),
    "Sem som agora": ("No sound now", "Sin sonido ahora"),
    "Não foi possível capturar o som dos apps": ("Couldn't capture the apps' sound", "No se pudo capturar el sonido de las apps"),
    "Não foi possível criar a saída do áudio espacial": ("Couldn't create the spatial audio output", "No se pudo crear la salida del audio espacial"),
    "Não foi possível iniciar o misturador espacial": ("Couldn't start the spatial mixer", "No se pudo iniciar el mezclador espacial"),
    "Não foi possível iniciar o áudio espacial": ("Couldn't start spatial audio", "No se pudo iniciar el audio espacial"),
    "Centraliza sozinho quando a cabeça fica parada por 5 segundos fora do centro.": ("Recenters by itself when your head stays still off-center for 5 seconds.", "Se centra solo cuando la cabeza se queda quieta fuera del centro durante 5 segundos."),
    "%@° à esquerda": ("%@° left", "%@° a la izquierda"),
    "%@° à direita": ("%@° right", "%@° a la derecha"),
    "(%@ ms com EQ · %@ ms com áudio espacial)": ("(%@ ms with EQ · %@ ms with Spatial Audio)", "(%@ ms con EQ · %@ ms con audio espacial)"),
    "(%@ ms com áudio espacial)": ("(%@ ms with Spatial Audio)", "(%@ ms con audio espacial)"),
    "Estes ajustes valem quando %@ for a saída de som do Mac.": ("These settings apply when %@ is the Mac's sound output.", "Estos ajustes se aplican cuando %@ sea la salida de sonido del Mac."),
    "Cada dispositivo tem o seu áudio espacial, com os seus apps. Escolha qual ajustar.": ("Each device has its own spatial audio, with its own apps. Choose which one to adjust.", "Cada dispositivo tiene su propio audio espacial, con sus apps. Elige cuál ajustar."),
    "Permissões": ("Permissions", "Permisos"),
    "O que o BTPhone Info pede ao macOS para funcionar. Cada uma liga uma parte do app; sem ela, o resto continua funcionando.": ("What BTPhone Info asks macOS for in order to work. Each one turns on part of the app; without it, everything else still works.", "Lo que BTPhone Info pide a macOS para funcionar. Cada uno activa una parte de la app; sin él, el resto sigue funcionando."),
    "Depois de atualizar": ("After updating", "Después de actualizar"),
    "Este app tem assinatura fixa: o macOS guarda as permissões e elas continuam valendo depois de cada atualização.": ("This app has a fixed signature: macOS keeps the permissions and they still apply after every update.", "Esta app tiene firma fija: macOS guarda los permisos y siguen valiendo después de cada actualización."),
    "Este build tem assinatura temporária: o macOS pode pedir as permissões de novo depois de atualizar.": ("This build has a temporary signature: macOS may ask for the permissions again after updating.", "Esta compilación tiene firma temporal: macOS puede volver a pedir los permisos después de actualizar."),
    "Quem guarda as permissões é o próprio macOS, em Ajustes do Sistema › Privacidade e Segurança. Lá você também pode tirá-las quando quiser.": ("macOS itself keeps the permissions, in System Settings › Privacy & Security. You can also remove them there whenever you want.", "Es el propio macOS quien guarda los permisos, en Ajustes del Sistema › Privacidad y Seguridad. Ahí también puedes quitarlos cuando quieras."),
    "Permitir": ("Allow", "Permitir"),
    "Bluetooth": ("Bluetooth", "Bluetooth"),
    "Acessibilidade": ("Accessibility", "Accesibilidad"),
    "Gravação de Áudio do Sistema": ("System Audio Recording", "Grabación de Audio del Sistema"),
    "Movimento e Condicionamento": ("Motion & Fitness", "Movimiento y forma física"),
    "Ler bateria, sinal, codec e conexão dos fones Bluetooth, e conectar ou desconectar.": ("Read the battery, signal, codec and connection of Bluetooth headphones, and connect or disconnect them.", "Leer la batería, la señal, el códec y la conexión de los auriculares Bluetooth, y conectarlos o desconectarlos."),
    "Trocar o modo de ruído dos AirPods (Cancelamento, Transparência, Adaptativo) pelo menu de Som.": ("Switch the AirPods noise mode (Noise Cancellation, Transparency, Adaptive) through the Sound menu.", "Cambiar el modo de ruido de los AirPods (Cancelación, Transparencia, Adaptativo) desde el menú de Sonido."),
    "Passar o som pelo equalizador e pelo áudio espacial. Nada é gravado.": ("Run the sound through the equalizer and spatial audio. Nothing is recorded.", "Pasar el sonido por el ecualizador y el audio espacial. No se graba nada."),
    "Ler o movimento da cabeça pelos AirPods para o rastreamento do áudio espacial.": ("Read head movement through the AirPods for spatial audio head tracking.", "Leer el movimiento de la cabeza con los AirPods para el seguimiento del audio espacial."),
    "Permitido": ("Allowed", "Permitido"),
    "Não permitido": ("Not allowed", "No permitido"),
    "Negado": ("Denied", "Denegado"),
    "Ainda não pedido": ("Not asked yet", "Aún no solicitado"),
    "Esconder o pop-up do macOS": ("Hide the macOS pop-up", "Ocultar el aviso de macOS"),
    "As teclas de volume e de mudo mostram só o aviso do app, sem o pop-up de volume do sistema.": ("The volume and mute keys show only the app's pop-up, without the system volume pop-up.", "Las teclas de volumen y silencio muestran solo el aviso de la app, sin el aviso de volumen del sistema."),
    "Precisa da permissão de Acessibilidade (aba Permissões). Até lá, o pop-up do macOS continua aparecendo.": ("Needs the Accessibility permission (Permissions tab). Until then, the macOS pop-up keeps showing.", "Necesita el permiso de Accesibilidad (pestaña Permisos). Hasta entonces, el aviso de macOS sigue apareciendo."),
    "Trocar o modo de ruído dos AirPods pelo menu de Som e esconder o pop-up de volume do macOS.": ("Switch the AirPods noise mode through the Sound menu and hide the macOS volume pop-up.", "Cambiar el modo de ruido de los AirPods desde el menú de Sonido y ocultar el aviso de volumen de macOS."),
    "Onde aplicar": ("Where to apply", "Dónde aplicar"),
    "Sistema todo": ("Whole system", "Todo el sistema"),
    "Só nos apps escolhidos": ("Only in chosen apps", "Solo en las apps elegidas"),
    "O equalizador vale para todo o som do Mac.": ("The equalizer applies to all Mac audio.", "El ecualizador se aplica a todo el sonido del Mac."),
    "Marque os apps que devem passar pelo equalizador; os outros tocam sem alteração. A lista mostra os apps que estão tocando som ou tocaram há pouco; os que você marcou ficam guardados.": ("Check the apps that should go through the equalizer; the others play unchanged. The list shows apps that are playing sound or played recently; the ones you checked are remembered.", "Marca las apps que deben pasar por el ecualizador; las demás suenan sin cambios. La lista muestra las apps que están reproduciendo sonido o lo hicieron hace poco; las que marcaste se guardan."),
    "Ligado. Escolha abaixo os apps que devem passar pelo equalizador.": ("On. Choose below the apps that should go through the equalizer.", "Activado. Elige abajo las apps que deben pasar por el ecualizador."),
    "Equalizando 1 app em %@.": ("Equalizing 1 app on %@.", "Ecualizando 1 app en %@."),
    "Equalizando %@ apps em %@.": ("Equalizing %@ apps on %@.", "Ecualizando %@ apps en %@."),
    "Perfil importado: os filtros se somam, como no arquivo original, então a curva pode não passar pelos pontos. A linha tracejada é só a banda selecionada.": ("Imported profile: the filters add up, as in the original file, so the curve may not pass through the points. The dashed line is the selected band alone.", "Perfil importado: los filtros se suman, como en el archivo original, así que la curva puede no pasar por los puntos. La línea discontinua es solo la banda seleccionada."),
]
