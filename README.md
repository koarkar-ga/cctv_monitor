# Hik TPP Monitor (Flutter Desktop — Windows + macOS)

Desktop CCTV Monitoring, Playback, and Real-Time Alert client built for **Hik DeviceGateway V1.8.2** using Hikvision's **Non-Plugin JS Decoder SDK (JSPlugin v1.2.0 WASM)** so it runs natively on both **macOS** and **Windows** without Windows-only ActiveX/EXE browser plugins.

## Features
- **HTTP Digest Authentication (RFC 2617 MD5)** against Hik DeviceGateway.
- **Live Monitoring:** 1×1, 2×2, 3×3 split view via `JSPlugin` (`POST /ISAPI/ContentMgmt/DeviceMgmt/deviceList?format=json` + `POST /ISAPI/System/streamMedia?format=json&devIndex=<uuid>`).
- **Playback:** Recording search (`POST /ISAPI/ContentMgmt/search?format=json&devIndex=<uuid>`) and playback by time (`method: "playback"`), with fast/slow forward, audio, and snapshot.
- **Real-Time Alerts:** Multipart event subscription (`POST /ISAPI/Event/notification/subscribeDeviceMgmt?format=json`) with heartbeat watchdog, auto-reconnect, desktop notifications, and one-click jump to Playback.

## Run
```bash
flutter pub get
flutter run -d macos      # macOS
flutter run -d windows    # Windows (requires WebView2 runtime)
```

Starts in **Demo mode** in Settings. Turn Demo mode off and enter your DeviceGateway HTTP URL, WebSocket URL (`ws://host:7681` or `wss://host:443`), username, and password.
