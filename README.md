# BTPhone Info

🇺🇸 **English** · 🇧🇷 [Português](README.pt-BR.md)

A native app for macOS 26+ (SwiftUI + Liquid Glass) that shows the information macOS hides about your Bluetooth headphones and lets you control them.

## What it shows

| Area | Data | Source |
|---|---|---|
| Battery | Headphones, left/right/case (AirPods), last known value when disconnected | IOBluetooth (private), `system_profiler` |
| Audio | Actual codec (AAC-LC, SBC, aptX…), actual bitrate in kbps, sample rate, format, A2DP/HFP profile, output latency, jitter buffer | `bluetoothd` log (AuLQ), CoreAudio |
| Connection | RSSI, SNR, noise floor, retransmission rate, band, power mode (Active/Sniff) | IOBluetooth, `bluetoothd` log |
| Controls | Volume, mute, L/R balance, use as output, connect/disconnect, release the microphone (leaves HFP) | CoreAudio, IOBluetooth |
| Settings (⌘,) | Language (Portuguese, English or Spanish); light, dark or automatic mode; glass transparency for the window, panel and pop-up; open at login; turn the connection alert on or off | `NSApp.appearance`, `SMAppService.mainApp` |
| Connection alert | Liquid Glass pop-up at the top of the screen, with battery levels, when headphones connect or disconnect | IOBluetooth connection notifications |
| Noise control | Noise Cancellation / Transparency / Adaptive (and Off, if enabled in the AirPods settings) | Control Center Sound menu, through Accessibility; current mode read from the `bluetoothd` log |
| Technical | Firmware, vendor and product IDs, serial numbers, profiles, the Mac's Bluetooth chip and firmware | `system_profiler` |

There is also a menu bar icon with battery, noise mode and volume.

## Build

Only the Command Line Tools are needed (no Xcode):

```bash
./build.sh
open "build/BTPhone Info.app"
```

On first launch macOS asks for Bluetooth permission. To change the noise mode, turn on BTPhone Info in System Settings › Privacy & Security › Accessibility.

Diagnostics (if a macOS update changes the Sound menu):

```bash
open -W "build/BTPhone Info.app" --args --dump-cc     # writes ~/Library/Caches/btphone-ax.txt
open -W "build/BTPhone Info.app" --args --test-mode 2 # 1 off, 2 noise cancellation, 3 transparency, 4 adaptive
open "build/BTPhone Info.app" --args --test-popup   # shows the connect and disconnect alerts
```

## Limitations

- Noise cancellation on Sony, Bose, JBL and other headphones uses proprietary protocols; macOS has no way to control it.
- The direct noise mode API (`CBController`) requires an Apple-only entitlement, so switching goes through the Sound menu, which must be visible in the menu bar and flashes for a moment.
- Codec and bitrate come from `bluetoothd` diagnostics and only show up while audio is playing.
- Private IOBluetooth properties may change in future macOS versions; the app checks each one before using it.

## Support the project ☕

BTPhone Info is free. If it helps you, [buy me a coffee via PayPal](https://www.paypal.com/donate/?business=ezequiel199912%40live.com) (ezequiel199912@live.com). You can also donate from the **About** tab in the app's Settings.

Found a bug or have an idea? [Open an issue](https://github.com/ezequielang34/btphone-info/issues/new).

## License

[MIT](LICENSE) © Ezequiel
