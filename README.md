# FTP4 - Indoor Cycling Zapp

A lightweight, distraction-free Flutter app for indoor cyclists on FTMS smart trainers. FTP4 bridges structured ERG workouts and real-world GPX routes to your BLE smart bike — clean numbers and real trainer control, without the bulk (or price tag) of the big virtual-riding apps.

The name: holding 4 W/kg at threshold carries the same pride for cyclists as a sub-3 marathon does for runners. FTP4 is the cycling sibling of [Sub3](https://github.com/ganeshapp/sub3-zapp).

## Download

Get the latest build from the [Releases page](https://github.com/ganeshapp/FTP4-zapp/releases).

- **Android**: pick the APK for your architecture (most modern phones use `arm64-v8a`)
- **macOS**: `FTP4-macos.zip`
- **Linux**: `FTP4-linux-x64.tar.gz` (needs BlueZ)
- **iOS**: build from source (no signed distribution)

## Ride Modes

All three modes need your **smart trainer paired before you can start** — it is where speed, power and cadence come from, so a ride without it would record nothing but zeros. Until it connects, the top of the Library asks you to pair it and every start button is greyed out (tap one anyway and it tells you why, with a Pair button). You can still browse everything meanwhile — tapping a workout or a route opens its details as usual, only starting is held back. A heart-rate sensor is always optional and never blocks a ride. Once a ride is running it keeps going regardless: a trainer that drops out is reconnected underneath you, never ends the ride.

### Workout (ERG mode)
Pick a structured workout — the app computes watt targets and drives the trainer's resistance via FTMS `Set Target Power`. Ramps interpolate second-by-second. Optionally attach a GPX route so the saved ride carries a virtual map.

Targets are normally a percentage of your FTP. A block can instead ask for **fixed watts** (`start_power_w` / `end_power_w`), which is what makes the ramp test work: its steps have to climb past the FTP you have not measured yet. Cards for such workouts are labelled `watts`, and their IF/TSS are estimates at your current FTP.

The optional route sits in the workout's start sheet as one row — tap it to open a searchable, full-screen route list with the same thumbnails the Library shows, whether you keep three routes or fifty.

- Zone-colored interval profile with a live progress dot
- Power tile tints green/amber/red as you hold/miss the target
- "Spin faster" / "Ease off" alerts when you drift far from target
- Manual-control toggle to take over resistance at any time

### Free Ride (SIM mode)
Pick a GPX route — the app streams the smoothed gradient to the trainer via FTMS simulation parameters, so climbs actually feel like climbs. Your speed moves you along the route.

- Top-down route map plus a smoothed elevation profile with a red playhead, so you always know what's coming
- **Trainer Difficulty** setting (0–100%) scales the felt gradient, Zwift-style
- Downhills are simulated too (negative grade)

### Race Your Ghost
- Finish a route faster than before and FTP4 keeps the distance trace of that ride.
- Next time you ride the route, a dimmer white dot shows where your best-ever ride was at that exact moment, alongside your red dot.
- A chip under the distance bar reads `0:12 ahead of PR` in green or `0:05 behind PR` in amber — the time difference at the distance you have covered.
- The ghost stops at the finish line when it is done; the chip then says the PR is finished. Routes with no personal best simply have no ghost.

### Just Ride
No file, no control — just record power, cadence, heart rate, and time. It lives as a small button in the corner of the Library, because picking a workout or a route is what you'll usually want.

## Getting Around

Three tabs: **Library / Stats / Settings**, and the Library is home. A single row of chips across the top of it shows your trainer, your heart rate (with a live BPM) and your FTP + W/kg — tap the first two to pair, the last to change your profile.

With no trainer connected that row is replaced by one amber line — *Connect your smart trainer to start a ride* — and a **Pair** button, because there is nothing else worth tapping until it is on. The chips come straight back once it connects.

## Workout & Route Library

- Workouts and routes sync from the public [FTP4 content repo](https://github.com/ganeshapp/FTP4) (SHA-diff cached, instant open)
- Design your own workouts in the [FTP4 Workout Builder](https://www.gapp.in/FTP4/) — %FTP or fixed-watt blocks with ramps, TSS/IF estimates, cadence targets
- Add your own GPX routes via the builder's Routes tab (or commit them to `contents/routes/`)
- Routes without elevation are automatically augmented via the Open-Elevation API
- Completion counts and route PRs tracked locally — a ride only counts when you actually finished it (99% of the route's distance, or 99% of the workout's planned time). Quitting early still saves the ride, it just doesn't earn a badge. A route also keeps your best time and the ghost trace that goes with it.

## Smart Trainer Control

- FTMS (Fitness Machine Service) over BLE: Indoor Bike Data + Control Point
- The trainer has to be connected before a ride can start — mid-handshake doesn't count either; a ride already under way is never interrupted by a dropout
- ERG: `Set Target Power` (0x05) with integer-watt dedupe — commands are sent only when the target changes, never as a keep-alive loop
- SIM: `Set Indoor Bike Simulation Parameters` (0x11) with 0.01% grade resolution, clamped −10%…+20%
- Control Point responses are parsed; "control not permitted" triggers a re-request
- One-shot 300 ms retry on interval transitions for BLE reliability
- Auto-reconnect during rides, with automatic re-subscribe and target re-send
- Coasting detection: 10 s of no pedaling auto-pauses; pedaling again auto-resumes

## Heart Rate

Connect any BLE heart-rate strap or a watch that broadcasts HR (Service 0x180D). HR values are zone-colored using your max HR. If your trainer reports HR, it's used as a fallback.

A heart-rate sensor is **entirely optional** — it never gates a ride, and the app never nags you about it.

- The Pair Devices screen and the Library chip show your **live beats per minute** the moment the sensor starts sending, so you can check it before you clip in
- FTP4 starts listening to the sensor the instant it connects and never stops until you disconnect it — not when you leave the screen, not when a ride starts or ends. Watches like the Garmin Forerunner hang up if nothing is listening, which is why they used to go blank halfway through a workout
- If a sensor does drop out, it is reconnected and re-subscribed automatically, between rides as well as during one

## FTP Management

- Set FTP and weight in Settings — the app shows your W/kg
- After every ride, FTP4 checks your best 20-minute power (× 0.95) and offers to update your FTP if it improved (ramp tests use best 1-minute × 0.75). The dialog shows what the number is based on, e.g. *Best minute 250 W → FTP 188 W*
- It only ever offers to raise your FTP, never to lower it
- %FTP workout targets scale from your current FTP

## Post-Ride & Export

- Summary: duration, distance, avg power, NP, IF, TSS, kJ, HR, cadence, elevation
- Not sure what NP or TSS actually mean? Tiles with a small **(?)** explain themselves in ordinary words — tap anywhere on the tile. The same help is on the live screen and on your FTP and W/kg in Settings
- History shows the workout's or route's real name (not `route1152412195.gpx`), with avg power, TSS and distance
- Full history with TSS totals per week/month/year/lifetime

### Export your rides

Every ride is written in **two formats**, both with watts, cadence, HR, and the virtual GPS track when a route was used:

- **FIT** (recommended) — carries `sport = cycling` + `sub_sport = virtual_activity`, so Strava's "Upload activity → File" lands it as a **Virtual Ride** with no manual editing
- **TCX** — the proven fallback; TCX cannot say "virtual", so Strava imports it as a plain Ride, but it will always work if a FIT upload is ever rejected

From the post-ride summary (FIT buttons first, TCX right below) or any history row (each format's actions appear when its file exists) you can:

- **Save to Downloads** — the file lands in your phone's real `Download` folder (or `~/Downloads` on macOS/Linux), where any file manager can see it
- **Share** — hand the file straight to another app: mail, Drive, Files, a chat

iOS has no user-visible Downloads folder, so there the share sheet is the only way out and the app offers Share alone. Linux is the mirror image: it has no share sheet, so only Save to Downloads is offered there.

Import the file manually wherever you keep your training log — Strava's "Upload activity → File" accepts both as is.

## Building from Source

```
flutter pub get
flutter build apk --split-per-abi --release   # Android
flutter build macos --release                 # macOS
flutter build linux --release                 # Linux (needs ninja-build, libgtk-3-dev)
```

Requires Android 7.0 (API 24)+ / macOS 10.15+.

## Release Signing (Android)

Release APKs are signed with a dedicated keystore so an installed FTP4 always
updates in place — an APK signed with any other key (including a machine's
debug key) cannot update the app and forces an uninstall.

- `android/key.properties` and `android/app/ftp4-release.jks` are gitignored;
  without them a build falls back to debug signing (fine for `flutter run`).
- CI restores the same keystore from repo secrets (`FTP4_KEYSTORE_BASE64`,
  `FTP4_KEYSTORE_PASSWORD`) and refuses to publish an APK signed with
  anything else.

## Tech Stack

- **Framework:** Flutter (Dart), Riverpod state management
- **Bluetooth:** flutter_blue_plus (FTMS 0x1826, Heart Rate 0x180D) — Android, iOS, macOS, Linux
- **Database:** SQLite via sqflite (+ FFI on desktop)
- **Sharing:** share_plus, plus a small MethodChannel for Android's Downloads folder (MediaStore)
- **Protocols:** FTMS opcodes — request control (0x00), target power (0x05), simulation params (0x11), start/stop/pause (0x07/0x08)

## Links

- Workout Builder: https://www.gapp.in/FTP4/
- Content Library: https://github.com/ganeshapp/FTP4
- Developer: https://www.gapp.in
