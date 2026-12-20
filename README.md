# BTPhone Info

🇺🇸 **English** · 🇧🇷 [Português](README.pt-BR.md)

A native app for macOS 26+ (SwiftUI + Liquid Glass) that shows the information macOS hides about your Bluetooth headphones and lets you control them.

**[⬇︎ Download the latest version](https://github.com/ezequielang34/btphone-info/releases/latest)** · [🌐 Website](https://ezequielang34.github.io/btphone-info/) · macOS 26+ · Apple Silicon and Intel

<p align="center">
  <img src="docs/screenshots/main-en.png" width="820" alt="BTPhone Info main window">
</p>

<p align="center">
  <img src="docs/screenshots/equalizer-en.png" width="820" alt="Equalizer tab">
</p>

<p align="center">
  <img src="docs/screenshots/spatial-en.png" width="820" alt="Spatial Audio tab">
</p>

<table align="center">
  <tr>
    <td align="center"><img src="docs/screenshots/panel-en.png" width="330"><br><sub>Menu bar panel</sub></td>
    <td align="center"><img src="docs/screenshots/popup-en.png" width="330"><br><sub>Connection pop-up</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/settings-en.png" width="330"><br><sub>Settings</sub></td>
    <td align="center"><img src="docs/screenshots/updates-en.png" width="330"><br><sub>Updates</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/whatsnew-en.png" width="330"><br><sub>What's new after an update</sub></td>
    <td align="center"><img src="docs/screenshots/about-tab-en.png" width="330"><br><sub>About and donations</sub></td>
  </tr>
</table>

## What it shows

| Area | Data | Source |
|---|---|---|
| Battery | Headphones, left/right/case (AirPods), last known value when disconnected | IOBluetooth (private), `system_profiler` |
| Audio | Actual codec (AAC-LC, SBC, aptX…), actual bitrate in kbps, sample rate, format, A2DP/HFP profile, output latency, jitter buffer | `bluetoothd` log (AuLQ), CoreAudio |
| Connection | RSSI, SNR, noise floor, retransmission rate, band, power mode (Active/Sniff) | IOBluetooth, `bluetoothd` log |
| Controls | Volume, mute, L/R balance, use as output, connect/disconnect, release the microphone (leaves HFP) | CoreAudio, IOBluetooth |
| Settings (⌘,) | Language (Portuguese, English or Spanish); light, dark or automatic mode; one glass transparency for the whole app (window, settings, menu bar panel and pop-ups), from nearly opaque to pure Liquid Glass; open at login; turn the connection, volume and music alerts on or off | `NSApp.appearance`, `SMAppService.mainApp` |
| Connection alert | Liquid Glass pop-up at the top of the screen, with battery levels, when headphones connect or disconnect | IOBluetooth connection notifications |
| Volume alert | Pop-up in the same style when the volume of the current output goes up or down, or when it is muted or unmuted (keyboard, Control Center or any app). While it's on, the volume and mute keys don't show the macOS pop-up | Core Audio property listeners; event tap on the volume keys (needs Accessibility) |
| Music alert | Pop-up with the cover, song, artist and album when the track changes, pauses or resumes, only for Spotify, Apple Music and other music apps (browsers, video and podcasts are ignored) | Now Playing info read by a small bundled bridge run through the system `perl`, since macOS 15.4 only answers Apple processes; nothing is saved or sent |
| Noise control | Noise Cancellation / Transparency / Adaptive (and Off, if enabled in the AirPods settings) | Control Center Sound menu, through Accessibility; current mode read from the `bluetoothd` log |
| Technical | Firmware, vendor and product IDs, serial numbers, profiles, the Mac's Bluetooth chip and firmware | `system_profiler` |
| Equalizer | 30-band parametric EQ (1/3 octave, 25 Hz to 20 kHz; peak, low shelf, high shelf; frequency, gain and Q per band) for all Mac audio or only the apps you choose, with separate settings for each output device (they switch automatically with the Mac's output), a draggable response curve, 11 presets, preamp, saved profiles and import of [AutoEq](https://autoeq.app) ParametricEQ files | Core Audio process tap (macOS 14.2+) |
| Spatial Audio | Spatial audio in any app you choose (Spotify, browsers, Discord…), not only the ones macOS supports, with separate settings for each output device (they switch automatically with the Mac's output). Optional head tracking with AirPods, with your head shown live (turn, tilt, lean); it recenters when the app opens and after your head stays still for 5 seconds. The equalizer still applies, and the spatial audio delay is added to the output latency | Core Audio process tap + Apple's `AUSpatialMixer`, CoreMotion (`CMHeadphoneMotionManager`) |
| Wired headphones | Headphones on the 3.5 mm jack or USB appear alongside the Bluetooth ones, with sample rate, format, latency, microphone, volume, balance and the connect/disconnect pop-up, plus a sample-rate and bit-depth picker; Bluetooth-only details (battery, codec, signal) are hidden | CoreAudio (transport and terminal type) |
| Updates | Checks the project's GitHub releases when the app opens and every 6 hours; when there's a new version it offers to download it now or later, and installs it by itself after checking the file's SHA-256 and signature | GitHub Releases API |

There is also a menu bar icon, the same size as the system icons, that changes with the current sound output. Its panel, in the same glass as the pop-ups, has a list to choose the sound output (paired headphones that are not connected show up too, and choosing one connects it) and shows the headphones that are the current output, with battery, noise mode and volume. Closing the window keeps the app running there, out of the Dock; use **Quit** in that panel to exit.

## Install

1. Download `BTPhone-Info-<version>.zip` from [Releases](https://github.com/ezequielang34/btphone-info/releases/latest) and unzip it.
2. Move **BTPhone Info.app** to the Applications folder.
3. The app is not notarized by Apple (that needs a paid developer account), so macOS blocks it the first time. Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.
4. When the app asks for Bluetooth access, click **Allow**.
5. To switch AirPods noise modes, turn on BTPhone Info in **System Settings › Privacy & Security › Accessibility**. Everything else works without it.
6. The first time you turn on the equalizer or spatial audio, macOS asks for **System Audio Recording** permission. Without it everything else still works.
7. To see head tracking, allow **Motion & Fitness** when asked (AirPods Pro, AirPods 3rd generation or newer, AirPods Max).

All of these appear in **Settings › Permissions**, with their status and a button to allow each one. macOS keeps them after updates.

Requires macOS 26 or later, on Apple Silicon or Intel.

### Uninstall

Drag **BTPhone Info.app** to the Trash and remove it from **Privacy & Security › Accessibility**. To also erase its settings:

```bash
defaults delete app.foneglass.FoneGlass
```

## Privacy

- Nothing about you leaves your Mac. The only network access is the update check, which reads the project's latest release from `api.github.com` (and, if you choose to install, downloads its zip from GitHub); it can be turned off in **Settings › Updates**. The only links it opens, in your browser, are the PayPal and GitHub buttons in the About tab and the autoeq.app button in the Equalizer tab.
- The equalizer and spatial audio only pass the sound through their filters in memory and send it straight back to the current output; nothing is recorded or saved. Head movement from the AirPods is only used on screen and for the sound, never saved.
- Each device's equalizer settings are stored under its name and connection type, never its Bluetooth address.
- Bluetooth addresses and serial numbers are only shown on screen and never saved to disk.
- The app saves only its settings and the last noise mode seen for each headphone **model** (for example, AirPods Pro), not for each device.

## Build

Only the Command Line Tools are needed (no Xcode):

```bash
./build.sh          # local build
./build.sh debug    # includes the diagnostic modes below
./build.sh dist     # universal app + zip for a release
open "build/BTPhone Info.app"
```

All builds (local and `dist`) are signed with a code signing certificate named **BTPhone Info Local Signing** if your keychain has one, so the permissions carry over to new builds and updates; `Scripts/make_signing_cert.sh` creates it once (keep a backup). Without it they are ad-hoc signed and macOS asks again after each build.

The permissions are the same as in [Install](#install).

Diagnostics, only in `./build.sh debug` builds (if a macOS update changes the Sound menu):

```bash
open -W "build/BTPhone Info.app" --args --dump-cc     # writes ~/Library/Caches/btphone-ax.txt
open -W "build/BTPhone Info.app" --args --test-mode 2 # 1 off, 2 noise cancellation, 3 transparency, 4 adaptive
open "build/BTPhone Info.app" --args --test-popup AirPods  # shows the connect and disconnect alerts for that headphone
```

## Limitations

- Noise cancellation on Sony, Bose, JBL and other headphones uses proprietary protocols; macOS has no way to control it.
- The direct noise mode API (`CBController`) requires an Apple-only entitlement, so switching goes through the Sound menu, which flashes for a moment: the Sound icon in the menu bar if it is there, otherwise Control Center's Sound module.
- Codec, bitrate and signal readings come from `bluetoothd` diagnostics, so they only show up while the headphones are the audio output and something is playing. Otherwise the app shows that there is no reading instead of zeros.
- Private IOBluetooth properties may change in future macOS versions; the app checks each one before using it.

## Changes

- **1.2.1 (build 19):** the equalizer's curve and sound now match the gain set on each band; neighboring bands no longer add up (imported AutoEq profiles keep their original sound). **Build 18:** the equalizer can apply to the whole system or only to the apps you choose, per device; the equalizer and spatial audio no longer add the headphones' latency twice (163 to about 15 ms for the equalizer on the Bluetooth headphones tested), and the latency shown is now the real one.
- **1.2.0 (build 17):** with the volume alert on, the volume and mute keys no longer show the macOS volume pop-up. **Build 16:** Permissions tab in Settings (Bluetooth, Accessibility, System Audio Recording, Motion) with live status; releases now have a fixed signature, so macOS keeps the permissions after updates. **Build 15:** spatial audio settings for each device (on/off, apps and head tracking), switching automatically with the Mac's output. **Build 14:** new Spatial Audio tab: spatial audio in any app, with optional AirPods head tracking shown live, automatic recentering and its delay added to the output latency; fixed a crash on launch while registering Bluetooth notifications.
- **1.1.1 (build 13):** the music pop-up no longer appears when the browser stops playing or a tab closes. **Build 12:** the pop-up shadow is no longer cut off at the top. **Build 11:** flat white background (#F6F6F6) in the light theme. **Build 10:** real Liquid Glass across the app, with one transparency setting for the window, panel and pop-ups; rebuilt menu bar panel with an output list that updates by itself and connects paired headphones; sharp menu bar icon that follows the sound output; pop-up and panel shadows fixed; new builds of the same version are offered as updates; the equalizer delay is measured on every audio cycle.
- **1.1 (build 5):** wired headphones (3.5 mm jack and USB), sample rate and format picker, 30-band parametric equalizer per device with AutoEq import, the headphones' Bluetooth version in the Audio card, steadier battery readings, and automatic updates (Settings › Updates). Version 1.0 has no updater, so install 1.1 by hand once.
- **1.0 (build 4):** closing the window keeps the app in the menu bar, out of the Dock.
- **1.0 (build 3):** headphones that are connected but not playing no longer show zeroed readings (0 kbps, 0 dBm "Excellent") as if they were real.
- **1.0 (build 2):** first release.

## Support the project ☕

BTPhone Info is free. If it helps you, [buy me a coffee via PayPal](https://www.paypal.com/donate/?business=ezequiel199912%40live.com) (ezequiel199912@live.com). You can also donate from the **About** tab in the app's Settings.

Found a bug or have an idea? [Open an issue](https://github.com/ezequielang34/btphone-info/issues/new).

## License

[MIT](LICENSE) © Ezequiel
