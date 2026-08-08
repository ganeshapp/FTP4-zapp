# FTP4 - Indoor Cycling Zapp

A lightweight, distraction-free Flutter app for indoor cyclists on FTMS smart trainers. FTP4 bridges structured ERG workouts and real-world GPX routes to your BLE smart bike — clean numbers, smart trainer control, and Strava upload, without the bulk (or price tag) of the big virtual-riding apps.

The name: holding 4 W/kg at threshold carries the same pride for cyclists as a sub-3 marathon does for runners. FTP4 is the cycling sibling of [Sub3](https://github.com/ganeshapp/sub3-zapp).

## Download

Get the latest build from the [Releases page](https://github.com/ganeshapp/FTP4-zapp/releases).

- **Android**: pick the APK for your architecture (most modern phones use `arm64-v8a`)
- **macOS**: `FTP4-macos.zip`
- **Linux**: `FTP4-linux-x64.tar.gz` (needs BlueZ; `libsecret`/keyring for Strava token storage)
- **iOS**: build from source (no signed distribution)

## Ride Modes

### Workout (ERG mode)
Pick a structured %FTP workout — the app computes watt targets from your FTP and drives the trainer's resistance via FTMS `Set Target Power`. Ramps interpolate second-by-second. Optionally attach a GPX route so your Strava upload gets a virtual map.

- Zone-colored interval profile with a live progress dot
- Power tile tints green/amber/red as you hold/miss the target
- "Spin faster" / "Ease off" alerts when you drift far from target
- Manual-control toggle to take over resistance at any time

### Free Ride (SIM mode)
Pick a GPX route — the app streams the smoothed gradient to the trainer via FTMS simulation parameters, so climbs actually feel like climbs. Your speed moves you along the route.

- Top-down route map plus a smoothed elevation profile with a red playhead, so you always know what's coming
- **Trainer Difficulty** setting (0–100%) scales the felt gradient, Zwift-style
- Downhills are simulated too (negative grade)

### Just Ride
No file, no control — just record power, cadence, heart rate, and time.

## Workout & Route Library

- Workouts and routes sync from the public [FTP4 content repo](https://github.com/ganeshapp/FTP4) (SHA-diff cached, instant open)
- Design your own workouts in the [FTP4 Workout Builder](https://www.gapp.in/FTP4/) — %FTP blocks with ramps, TSS/IF estimates, cadence targets
- Add your own GPX routes via the builder's Routes tab (or commit them to `contents/routes/`)
- Routes without elevation are automatically augmented via the Open-Elevation API
- Completion counts and route PRs tracked locally

## Smart Trainer Control

- FTMS (Fitness Machine Service) over BLE: Indoor Bike Data + Control Point
- ERG: `Set Target Power` (0x05) with integer-watt dedupe — commands are sent only when the target changes, never as a keep-alive loop
- SIM: `Set Indoor Bike Simulation Parameters` (0x11) with 0.01% grade resolution, clamped −10%…+20%
- Control Point responses are parsed; "control not permitted" triggers a re-request
- One-shot 300 ms retry on interval transitions for BLE reliability
- Auto-reconnect during rides, with automatic re-subscribe and target re-send
- Coasting detection: 10 s of no pedaling auto-pauses; pedaling again auto-resumes

## Heart Rate

Connect any BLE heart-rate strap or a watch that broadcasts HR (Service 0x180D). HR values are zone-colored using your max HR. If your trainer reports HR, it's used as a fallback.

## FTP Management

- Set FTP and weight in Settings — the app shows your W/kg
- After every ride, FTP4 checks your best 20-minute power (× 0.95) and offers to update your FTP if it improved (ramp tests use best 1-minute × 0.75)
- All workout targets scale from your current FTP

## Post-Ride & Strava

- Summary: duration, distance, avg power, NP, IF, TSS, kJ, HR, cadence, elevation
- Upload as **Virtual Ride** (TCX with watts, cadence, HR, and virtual GPS track when a route was used; `trainer=1`)
- OAuth with secure token storage; upload status is polled so errors actually surface
- Full history with TSS totals per week/month/year/lifetime; export any ride as TCX

## Setup (Strava)

You need your own (free) Strava API application:

1. Create one at https://www.strava.com/settings/api
2. Set the Authorization Callback Domain to `ftp4.app`
3. Create a `.env` file in the project root:

```
STRAVA_CLIENT_ID=your_client_id_here
STRAVA_CLIENT_SECRET=your_client_secret_here
```

The `.env` file is gitignored. See `.env.example`.

## Building from Source

```
flutter pub get
flutter build apk --split-per-abi --release   # Android
flutter build macos --release                 # macOS
flutter build linux --release                 # Linux (needs ninja-build, libgtk-3-dev, libsecret-1-dev)
```

Requires Android 7.0 (API 24)+ / macOS 10.15+. A `.env` file must exist (an empty one is fine if you skip Strava).

## Tech Stack

- **Framework:** Flutter (Dart), Riverpod state management
- **Bluetooth:** flutter_blue_plus (FTMS 0x1826, Heart Rate 0x180D) — Android, iOS, macOS, Linux
- **Database:** SQLite via sqflite (+ FFI on desktop)
- **Auth:** flutter_web_auth_2 + flutter_secure_storage
- **Protocols:** FTMS opcodes — request control (0x00), target power (0x05), simulation params (0x11), start/stop/pause (0x07/0x08)

## Links

- Workout Builder: https://www.gapp.in/FTP4/
- Content Library: https://github.com/ganeshapp/FTP4
- Developer: https://www.gapp.in
