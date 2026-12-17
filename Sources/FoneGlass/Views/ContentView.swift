import SwiftUI

struct ContentView: View {
    @Environment(BluetoothStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var store = store
        @Bindable var settings = AppSettings.shared
        let _ = { AppWindows.openWindow = openWindow }()
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            ZStack {
                AmbientBackground(accent: store.selected?.kind.accent ?? .indigo)
                if settings.mainTab == .equalizer {
                    EqualizerView()
                } else if settings.mainTab == .spatial {
                    SpatialAudioView()
                } else if !store.bluetoothOn && store.selected?.isWired != true {
                    EmptyStateView(symbol: "bluetooth.slash", title: L("Bluetooth desligado"),
                                   text: L("Ligue o Bluetooth para ver seus fones."))
                } else if let device = store.selected {
                    DeviceDetailView(device: device)
                        .id(device.id)
                } else {
                    EmptyStateView(symbol: "headphones", title: L("Nenhum fone pareado"),
                                   text: L("Pareie um fone em Ajustes do Sistema › Bluetooth."))
                }
            }
            .overlay(alignment: .bottom) {
                if let message = store.message {
                    Text(message)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glassEffect(.regular.tint(.orange.opacity(0.3)), in: .capsule)
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.bouncy, value: store.message)
        }
        .onChange(of: store.selectedID) { _, _ in
            // Escolher um fone na barra lateral volta para a aba Fones.
            if settings.mainTab != .devices && !store.devices.isEmpty { settings.mainTab = .devices }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L("Seção"), selection: $settings.mainTab) {
                    Label(L("Fones"), systemImage: "headphones").tag(AppSettings.MainTab.devices)
                    Label(L("Equalizador"), systemImage: "slider.vertical.3").tag(AppSettings.MainTab.equalizer)
                    Label(L("Áudio espacial"), systemImage: "rotate.3d").tag(AppSettings.MainTab.spatial)
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $store.showOtherDevices) {
                    Label(L("Mostrar todos os dispositivos"), systemImage: "rectangle.stack")
                }
                .help(L("Mostrar teclados, mouses e outros dispositivos Bluetooth"))

                Button {
                    store.refreshFast()
                    store.probe()
                } label: {
                    Label(L("Atualizar"), systemImage: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: store.isProbing)
                }
                .help(L("Atualizar agora"))

                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { openURL(url) }
                } label: {
                    Label(L("Ajustes de Bluetooth"), systemImage: "dot.radiowaves.left.and.right")
                }
                .help(L("Abrir Ajustes do Sistema › Bluetooth"))

                SettingsLink {
                    Label(L("Ajustes do BTPhone Info"), systemImage: "gearshape")
                }
                .help(L("Ajustes do BTPhone Info (⌘,)"))
            }
        }
    }
}

// MARK: - Barra lateral

struct Sidebar: View {
    @Environment(BluetoothStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selectedID) {
            Section(L("Fones e áudio")) {
                ForEach(store.audioDevices) { device in
                    SidebarRow(device: device).tag(device.id)
                }
            }
            if store.showOtherDevices && !store.otherDevices.isEmpty {
                Section(L("Outros dispositivos")) {
                    ForEach(store.otherDevices) { device in
                        SidebarRow(device: device).tag(device.id)
                    }
                }
            }
            if let c = store.controller {
                Section(L("Este Mac")) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.chipset ?? L("Controlador Bluetooth"))
                            Text([c.bluetoothVersion, c.transport].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "cpu")
                    }
                    .selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct SidebarRow: View {
    let device: HeadphoneDevice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 17))
                .frame(width: 28, height: 28)
                .foregroundStyle(device.isConnected ? device.kind.accent : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(device.name).lineLimit(1)
                    if device.isConnected, device.audio?.isDefaultOutput == true { OutputDot() }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let level = device.battery.summary {
                Text("\(level)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(level <= 20 ? .orange : .secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        guard device.isConnected else { return L("Desconectado") }
        if device.isWired { return L("Conectado · %@", device.connection.label) }
        if let codec = device.displayCodec { return L("Conectado · %@", codec) }
        return L("Conectado")
    }
}

/// Bolinha verde ao lado do dispositivo por onde o som do Mac está saindo.
struct OutputDot: View {
    var body: some View {
        Circle()
            .fill(Color.green.gradient)
            .frame(width: 7, height: 7)
            .shadow(color: .green.opacity(0.6), radius: 2)
            .help(L("Saída de som atual"))
            .accessibilityElement()
            .accessibilityLabel(L("Saída de som atual"))
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 46, weight: .light))
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary)
        }
        .padding(40)
        .appGlass(in: .rect(cornerRadius: 32))
    }
}
