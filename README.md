<p align="center">
  <img src="assets/logo/wificam-logo-512.png" alt="WifiCam Studio Logo" width="112" />
</p>

<h1 align="center">WifiCam Studio</h1>

<p align="center">
  <strong>Turn your Android phone into a high-quality Windows 11/10 webcam &amp; studio microphone.</strong><br/>
  100% open source · Privacy-first · Zero cloud · Zero accounts · Zero watermarks · Zero telemetry.
</p>

<p align="center">
  <a href="https://github.com/sahuadarsh0/wificam/releases/latest">
    <img src="https://img.shields.io/github/v/release/sahuadarsh0/wificam?style=for-the-badge&color=00B4D8" alt="Latest Release" />
  </a>
  <a href="https://github.com/sahuadarsh0/wificam/actions/workflows/release-windows.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/sahuadarsh0/wificam/release-windows.yml?style=for-the-badge&label=Windows%20Build" alt="Windows Build" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/github/license/sahuadarsh0/wificam?style=for-the-badge&color=22C55E" alt="MIT License" />
  </a>
</p>

---

## Downloads

Get the latest prebuilt installers and companion APK from [**GitHub Releases (Latest)**](https://github.com/sahuadarsh0/wificam/releases/latest):

| Platform | Download | What's Included |
|---|---|---|
| **Windows 11 / 10 Installer (Recommended)** | [Latest Release → `WifiCam-Studio-Setup-*-x64.exe`](https://github.com/sahuadarsh0/wificam/releases/latest) | WinUI 3 Studio Console (single-instance System Tray), Rust core (`pc_core_ffi.dll`), dynamic Windows 11 Virtual Camera (`pc-vcam-mf.dll`), optional 1-click Virtual Mic setup, and private-network firewall rules. |
| **Windows Portable Archive** | [Latest Release → `WifiCam-Studio-*-Windows-x64-portable.zip`](https://github.com/sahuadarsh0/wificam/releases/latest) | Unpacked binaries + `register-vcam.ps1` and `install-virtual-mic.ps1` helpers. |
| **Android Companion App** | [Latest Release → `WifiCam-*-android.apk`](https://github.com/sahuadarsh0/wificam/releases/latest) | Jetpack Compose Material 3 app with Audio-Only centered mic mode, optional Camera2/MediaCodec video, background streaming, C++20 Oboe AAudio JNI, and offline ZXing QR scanner. |

---

## Screenshots

### Windows 11 WinUI 3 Studio Console
Live Mica dark-mode desktop console running on Windows 11 — showing the **Dynamic Virtual Camera** (`MFCreateVirtualCamera`), **Fast Wireless QR Pairing** (`wificam://pair?...` + TOFU fingerprint, automatically hidden while connected), **Broadcast 16-Segment LED VU Meter**, **Studio Audio DSP** (RNNoise AI / DeepFilterNet3 + WebRTC AEC3), **Minimize to System Tray**, and **Privacy Lock Guard (`Win+L`)**:

![WifiCam Studio — Windows 11 WinUI 3 Desktop Console](docs/screenshots/windows-studio-console.png)

---

## Why WifiCam Studio?

| Capability | WifiCam Studio | Typical Proprietary Alternatives |
|---|---|---|
| **Audio-Only & Camera Modes** | Clean **Audio-Only Mode by default** with centered Studio Mic focus and live VU meter; toggle **Camera Mode** anytime to reveal viewfinder & video settings. Remembers your exact saved Camera & Mic state across reconnects and app restarts. | Forces camera on every launch; cluttered UI |
| **Background & System Tray** | **Windows single-instance System Tray** (~0% background UI overhead) + **Android headless background streaming** (Camera2 + 48 kHz Mic stay live when minimized or screen-locked, with instant Stop in notification). | Stops streaming when minimized or spawns duplicate tray icons |
| **Video Quality & Codecs** | 1080p60 / 4K30 hardware **H.264 High Profile / HEVC / AV1** (`MediaCodec` Surface → Windows Media Foundation) with live Android→PC Rotate / Mirror / Flip / Crop sync | Paywalled 720p/1080p, watermarks |
| **Dynamic Virtual Camera** | Native **Windows 11 `MFCreateVirtualCamera`** (session-scoped): appears in Chrome, Meet, Teams, Zoom, OBS, Discord, and Windows Camera *only* while your camera is live and disappears cleanly when camera is turned off or disconnected. | Legacy DirectShow ghost camera stuck showing black when offline |
| **Studio Audio Pipeline** | **48 kHz** Oboe AAudio + `AudioRecord` fallback → PCM16 over USB / **Opus 1.6.1** with FEC & PLC over Wi-Fi → **WebRTC AEC3** + **RNNoise** / DeepFilterNet3 → PI clock-drift servo → MMCSS WASAPI Virtual Mic | Robotic audio, clipping, speaker echo, clock drift |
| **Transports & QR Pairing** | **Instant Local QR Scan** (`wificam://pair?...` via Camera2 + open-source ZXing Core, zero Play Services), remembered 1-tap **Reconnect**, mDNS auto-discovery, and 4-tier USB AOA / ADB / Wi-Fi / BT failover | Manual IP typing or cloud sign-in |
| **Security & Privacy** | **P-256 ECDH + HKDF-SHA256 + AES-256-GCM** with header AAD & replay window; **Win+L** auto-pause/mute lock guard; **0-nit `#000000` OLED Curtain Mode** | Cleartext LAN streams or proprietary cloud relays |

---

## Quick Start

1. **Install on Windows:** Download and run `WifiCam-Studio-Setup-*-x64.exe` from [Latest Releases](https://github.com/sahuadarsh0/wificam/releases/latest).
   - *(For Windows Microphone Input in Meet/Zoom/Chrome/Discord)*: Enable the optional **VB-Audio Virtual Cable** task in the installer (or click **Setup Virtual Mic** inside WifiCam Studio), then pick **`CABLE Output (VB-Audio Virtual Cable)`** as your microphone in your meeting app.
2. **Install on Android:** Download `WifiCam-*-android.apk` from [Latest Releases](https://github.com/sahuadarsh0/wificam/releases/latest) and install it (allow *Install unknown apps* if prompted).
3. **Pair Once via QR:** Launch **WifiCam Studio** on Windows, open **WifiCam** on Android, tap **CONNECT PC**, scan the PC QR code, and tap **Allow & Connect**.
4. **Stream Your Way:**
   - **Audio-Only Mode (Default):** Use your phone as a focused 48 kHz studio microphone with centered mute & VU controls.
   - **Camera + Mic Mode:** Tap the **Camera** icon anytime to reveal the viewfinder, lens picker, Rotate/Mirror/Flip/Crop controls, and resolution/FPS/quality settings. Your last Camera & Mic state is saved automatically for future 1-tap **RECONNECT** sessions.
   - **Background Mode:** Minimize WifiCam Studio to the Windows System Tray or press Home / lock your phone — audio and camera keep streaming smoothly.

---

## Architecture Overview

```text
Android App (Kotlin 2.2 + Jetpack Compose + C++20 Oboe JNI)
 ├── Audio-Only Centered Mic Stage / Optional Camera2 + MediaCodec (H.264 / HEVC / AV1)
 ├── Camera2 Rear 1x Y-plane ──► ZXing Core QR Pairing Scanner (wificam://pair?...)
 ├── Oboe AAudio Exclusive + AudioRecord Fallback (48 kHz mono 10 ms) ──► PCM16 / Opus+FEC
 ├── StreamForegroundService (CAMERA | MICROPHONE) for headless background streaming
 └── 4-Tier Transport: USB AOA | USB ADB | Wi-Fi TCP+UDP (AES-256-GCM) | BT RFCOMM
                                   │
                                   ▼
Windows PC Core (Rust 1.100, Edition 2024 — pc-core + pc-core-ffi)
 ├── Security: P-256 ECDH, HKDF-SHA256, AES-256-GCM AEAD, TOFU Trust Store, QR URI Gen
 ├── Audio DSP: Adaptive Jitter Buffer -> Opus 1.6.1 -> WebRTC AEC3 -> RNNoise/DFN3 -> PI Drift Servo -> rtrb -> MMCSS WASAPI
 ├── Video: Dedicated Worker -> Media Foundation Hardware NV12 Decoder -> Bilinear 720p Preview + Lock-Free Seqlock Framebus
 ├── Privacy: Win32 WTS_SESSION_LOCK (Win+L) Guard + Instant camera_off / disconnect Virtual Camera Teardown
 └── C-ABI DLL (pc_core_ffi.dll)
        ├──► WinUI 3 Desktop Studio Console (pc-ui — .NET 10, Mica, QRCoder, Single-Instance NIF_GUID System Tray)
        └──► Windows 11 Media Foundation Virtual Camera COM DLL (pc-vcam-mf — C++23, dynamic session-scoped)
```

---

## Repository Layout

- `DESIGN.md` — Shared WCAG-validated Google `DESIGN.md` token spec ("WifiCam Studio") used by both Android Compose and Windows 11 WinUI 3.
- `proto/PROTOCOL.md` & `proto/golden_vectors.json` — Wire Protocol v2 specification and cross-language Rust ↔ Kotlin golden byte vectors.
- `pc-core/` — Rust 2024 real-time engine (protocol, P-256/AES-256-GCM security, audio DSP, Media Foundation video decoder, seqlock framebus, 4-tier transports, `StudioEngine`, `SessionLockMonitor`).
- `pc-core-ffi/` — Rust C-ABI `cdylib` (`pc_core_ffi.dll`) bridging `pc-core` into WinUI 3.
- `pc-vcam-mf/` — C++23 Windows 11 Media Foundation Virtual Camera COM source (`IMFActivate` + `IMFMediaSource2` / `MFCreateVirtualCamera`, active only while camera is live).
- `pc-vcam-common/` — Shared C/C++/Rust lock-free seqlock shared-memory framebus header (`framebus_shm.h`).
- `pc-ui/` — Native Windows 11 **WinUI 3** Studio Console (`.NET 10`, Mica backdrop, single-instance `NIF_GUID` System Tray, live `QRCoder` QR pairing code, 16-segment broadcast LED VU meter, DSP & privacy controls).
- `android-app/` — Android Studio Gradle 9.7 / Kotlin 2.2 / Jetpack Compose Material 3 app with C++20 Oboe JNI, Audio-Only centered mic mode, Camera2 + MediaCodec H.264/HEVC/AV1, background foreground service, ZXing Core QR scanner, and 0-nit OLED Curtain Mode.
- `installer/` — Inno Setup 6 production installer (`wificam.iss`), Virtual Camera registration (`register-vcam.ps1`), and 1-click Virtual Mic setup (`install-virtual-mic.ps1`).

---

## Building from Source

### Prerequisites
- **Rust** 1.100+ (`rustup`)
- **Visual Studio Build Tools 2026** (MSVC v145 / Windows 11 SDK `10.0.26100.0`) + **CMake 4.x**
- **.NET 10 SDK** (for WinUI 3 `pc-ui`)
- **Android Studio / OpenJDK 25 + Android SDK 37 + NDK 28.2** (for `android-app`)

### 1. Rust Core + C-ABI DLL & Tests
```bash
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo build --release -p pc-core-ffi
```

### 2. Virtual Camera COM DLL (C++23)
```bash
cmake -S pc-vcam-mf -B pc-vcam-mf/build -G "Visual Studio 18 2026" -A x64
cmake --build pc-vcam-mf/build --config Release
```
Register locally for testing in an elevated PowerShell window:
```powershell
.\installer\register-vcam.ps1
```

### 3. Windows 11 WinUI 3 Desktop Studio App
```bash
dotnet build pc-ui/WifiCam.Desktop.csproj -c Release -p:Platform=x64
```
Run `pc-ui\bin\x64\Release\net10.0-windows10.0.26100.0\win-x64\WifiCam.Desktop.exe`.

### 4. Android App (APK + Unit Tests)
```bash
cd android-app
./gradlew :app:testDebugUnitTest :app:assembleDebug
```
Install on a connected phone:
```bash
adb install -r android-app/app/build/outputs/apk/debug/app-debug.apk
```

---

## License

MIT License — see [LICENSE](LICENSE).
