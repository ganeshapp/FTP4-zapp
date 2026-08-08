# Product Requirements Document (PRD): FTP4 — Indoor Cycling Zapp

## 1. Product Overview
**FTP4** is a lightweight Flutter app for indoor smart-bike trainers (tested against an Egojin MTB308A, standard BLE FTMS). It is the cycling sibling of Sub3 (`ganeshapp/sub3-zapp`) and deliberately mirrors its architecture, UX, and code style. The name: an FTP of 4 W/kg carries the same amateur prestige as a sub-3 marathon.

Two ride modes:
1. **Workout (ERG)** — structured %FTP workout JSON drives the trainer's target power via FTMS `Set Target Power`. Optionally attach a GPX route purely for the virtual Strava map.
2. **Free Ride (SIM)** — pick a GPX route; the app streams smoothed gradient to the trainer via FTMS `Set Indoor Bike Simulation Parameters`; the rider controls effort/gearing. A **Trainer Difficulty** setting (0–100%) scales the felt gradient like Zwift.
3. **Just Ride** — no file at all: record power/HR/cadence with zero trainer control. (Cheap to build, very useful.)

Target platforms: **Android, iOS, macOS, Linux** (`flutter create --platforms android,ios,macos,linux`). Identity: `applicationId`/bundle id `com.gapp.ftp4`, label `FTP4`, DB `ftp4.db`, deep-link scheme `ftp4://ftp4.app/callback`.

Content library: public repo `ganeshapp/FTP4` — `contents/workouts/*.json` + `contents/routes/*.gpx`, fetched exactly like Sub3 fetches `ganeshapp/sub3` (Contents API list + `download_url`, SHA-diff cache in SQLite). Workout builder site: `https://www.gapp.in/FTP4/`.

## 2. Tech Stack
Same as sub3-zapp, with desktop additions:
* Flutter (installed: 3.29.3 / Dart 3.7), Riverpod 2 classic (Notifier/AsyncNotifier — no codegen), `google_fonts` (Inter), dark theme only.
* `flutter_blue_plus: ^1.35.2` — supports Android/iOS/macOS/Linux in current versions.
* `sqflite` + **`sqflite_common_ffi`** — in `main()`: on Linux/macOS/Windows call `sqfliteFfiInit(); databaseFactory = databaseFactoryFfi;`.
* `shared_preferences` (settings), `flutter_secure_storage` (Strava tokens), `flutter_dotenv` (+`.env` asset, `.env.example`, gitignored `.env`), `flutter_web_auth_2` (OAuth), `wakelock_plus`, `xml`, `http`, `path_provider`, `path`, `url_launcher`.
* No `gal`/auto-screenshots (mobile-only nicety; dropped for cross-platform cleanliness). No `permission_handler` (sub3 never used it).

Theme: copy `sub3-zapp/lib/theme/app_theme.dart` verbatim but **primary = `Color(0xFF22D3EE)` (electric cyan)** instead of red. Backgrounds identical (`0xFF121212`/`0xFF1E1E1E`/`0xFF2C2C2C`). Progress dots/lines and STOP stay `Colors.red`. Strava = deepOrange. Zone colors (shared const, same hexes as the web builder): Z1 `0xFF6B7280`, Z2 `0xFF3B82F6`, Z3 `0xFF22C55E`, Z4 `0xFFEAB308`, Z5 `0xFFF97316`, Z6 `0xFFEF4444`, Z7 `0xFFA855F7`.

## 3. Data Contracts

### 3.1 Workout JSON (produced by the FTP4 web builder)
```json
{
  "metadata": { "name": "...", "description": "...", "total_duration_seconds": 3180,
                "intensity_factor": 0.84, "tss_estimate": 62, "max_ftp_pct": 100 },
  "intervals": [
    { "id": 1, "type": "warmup", "duration_seconds": 600,
      "start_ftp_pct": 40, "end_ftp_pct": 65, "cadence_target_rpm": null }
  ]
}
```
Parser must be alias-tolerant like Sub3's (`WorkoutParser._parseJson`): `intervals|blocks`; `duration_seconds|duration|time`; `start_ftp_pct|ftp_pct|power_pct`; `end_ftp_pct` optional → flat; `cadence_target_rpm|cadence` optional; `type` default `'active'`; drop zero-duration blocks. `BikeInterval.pctAt(t)` linear lerp exactly like `WorkoutInterval.speedAt`.

### 3.2 GPX
Same minimal flavor as Sub3 (`<trkpt lat lon>` with optional `<ele>`): haversine cumulative distance, centered moving-average elevation smoothing (window 5), Open-Elevation augmentation at library-sync time for files without `<ele>` (copy `elevation_service.dart` + `_augmentGpxWithElevation` as-is). `interpolatePosition`/`interpolateElevation` copied from `workout_file.dart`.

### 3.3 Rider profile (SharedPreferences)
| key | default | range |
|---|---|---|
| `profile_ftp_w` | 200 | 50–500 |
| `profile_weight_kg` | null | 30–200 |
| `profile_max_hr` | null | 100–230 |
| `trainer_difficulty_pct` | 100 | 0–100 |
Expose a `settingsProvider` (Notifier) so live screens react to FTP changes. Settings screen shows computed **W/kg** (`ftp/weight`, 2 dp) prominently — the metric the app is named after.

## 4. BLE Layer (`ble_service.dart` + `ftms_bike_service.dart`)
Copy sub3's `BleService` structure (singleton, role slots, scan filtered by service UUIDs, `classifyDevice`, `connect(autoConnect: false, mtu: null)`, per-role `connectionState` watcher, auto-reconnect 10× progressive backoff `2+i s`). Roles: `trainer` (FTMS `0x1826`) and `heartRate` (`0x180D`).

**Fix sub3's known reconnect gap:** after a successful mid-ride reconnect, re-run `discoverServices()` → `FtmsBikeService.instance.startListening()` → `requestControl()` → reset command dedupe sentinels (force target re-send). Surface a `reconnecting` flag through the connected-devices notifier so the live screen can show a small amber "reconnecting" chip instead of silently freezing.

### 4.1 Indoor Bike Data `0x2AD2` (notify) — full flag-walking parser
Flags uint16 LE, then fields in this exact order when present (all LE, bounds-check every read like sub3 does):
| bit | meaning | field | size/unit |
|---|---|---|---|
| 0 | ==0 → Instantaneous Speed present | uint16 × 0.01 km/h | 2 |
| 1 | Average Speed | uint16 × 0.01 km/h | 2 |
| 2 | Instantaneous Cadence | uint16 × 0.5 rpm | 2 |
| 3 | Average Cadence | uint16 × 0.5 rpm | 2 |
| 4 | Total Distance | uint24 m | 3 |
| 5 | Resistance Level | sint16 | 2 |
| 6 | **Instantaneous Power** | sint16 W | 2 |
| 7 | Average Power | sint16 W | 2 |
| 8 | Expended Energy | uint16 + uint16 + uint8 | 5 |
| 9 | Heart Rate | uint8 bpm | 1 |
| 10 | Metabolic Equivalent | uint8 | 1 |
| 11 | Elapsed Time | uint16 s | 2 |
| 12 | Remaining Time | uint16 s | 2 |
`BikeReading { speedKmh, cadenceRpm, powerW, avgPowerW?, resistanceLevel?, hrBpm?, totalDistanceM? }`. The machine's broadcast is the **source of truth** for telemetry; commanded values are only requests. Distance is integrated app-side (`speed/3600` per 1 s tick), not taken from the bike's odometer. If the bike reports HR (bit 9) and no HRM is paired, use it.

### 4.2 Heart Rate `0x2A37`
Copy sub3's parser (flags bit0 → uint8/uint16), but **drop the bogus RR→cadence formula** — cadence comes from Indoor Bike Data.

### 4.3 Control Point `0x2AD9` (write with response + **indications**)
Opcodes: `[0x00]` Request Control · `[0x01]` Reset · `[0x05, lo, hi]` Set Target Power (sint16 W) · `[0x11, ws_lo, ws_hi, g_lo, g_hi, crr, cw]` Set Indoor Bike Simulation Parameters (wind sint16 ×0.001 m/s = 0; grade sint16 ×0.01%; crr uint8 ×0.0001 = 40 → 0.004; cw uint8 ×0.01 = 51 → 0.51 kg/m) · `[0x07]` Start/Resume · `[0x08,0x01]` Stop · `[0x08,0x02]` Pause.

Improvement over sub3: `setNotifyValue(true)` on the control point and parse indication `[0x80, requestOpcode, resultCode]`; on `0x05` (Control Not Permitted) re-send Request Control once and retry the command once. All writes stay fire-and-forget-with-swallowed-exceptions at call sites (a BLE failure must never kill the ride timer). Grade clamp: −10.0% … +20.0%. Power clamp 0–1000 W (read Supported Power Range `0x2AD8` at connect if present and clamp to it).

Pure-static encoders (`encodeTargetPower(int w)`, `encodeSimGrade(double pct)`) so they're unit-testable — sub3's incline-unit bug (v1.0.7) must be impossible here: **grade 5.0% → payload 500 (0x01F4)**, power 200 W → `[0x05, 0xC8, 0x00]`.

## 5. Ride Engine (`ride_provider.dart`) — the sub3 execution doctrine, adapted
One `Timer.periodic(1 s)` Notifier (`ActiveRideNotifier` / `ActiveRideState?`), phases `countdown(3) → running ⇄ paused → finished`, tick body wrapped in try/catch. Wakelock on start/resume, off on pause/finish. `enableAutoReconnect()` for the ride duration only.

**Command doctrine (from sub3 v1.2.1 — non-negotiable):**
* Never re-send an unchanged target. No periodic keep-alive loops, ever.
* ERG: dedupe on integer watts (`_lastSentPowerW`); SIM: dedupe on grade rounded to 0.1% (`_lastSentGradePct`), send only when the rounded value moves ≥ 0.5% from last sent OR sign changes.
* On interval transition / resume / manual-toggle-back-to-auto: reset sentinels, force re-send, and double-send with a one-shot 300 ms gap.
* Auto-finish paths always send FTMS Stop.

### 5.1 ERG mode
Target watts each tick: `round(interval.pctAt(t) / 100 × ftp)`. Ramps therefore progress ~1 W at a time. Segment advancement identical to sub3. After the countdown: `requestControl → startOrResume → setTargetPower(first)`.
* **Power adherence tinting** (live POWER tile): |actual − target| ≤ 10 W → green tint; actual > target + 10 → red tint; actual < target − 10 → amber tint. Use a 3-second rolling average of power for the tint decision so it doesn't flicker.
* **Spin alerts** (banner over the visualizer, auto-dismiss when resolved): sustained 5 s power > target+25 W → "Ease off — over target"; sustained 5 s power < target−25 W while cadence < 60 → "Spin faster — below target".
* Optional route attachment: `routeFile` carried in state; every tick interpolate lat/lon/ele from integrated distance for telemetry; **no SIM commands are sent**. If the route runs out before the workout ends, hold the last position.
* Manual control toggle (UI): suspends all power commands (amber banner, like sub3); toggling back re-sends.
* Cadence target of current block (if set) shown under TARGET tile.

### 5.2 Free Ride (SIM)
After countdown: `requestControl → startOrResume → first grade`. Each tick: distance += speed/3600; look-ahead **15 m**; compute grade between smoothed-elevation bracketing points (sub3 `_sendGpxIncline` logic, but signed); multiply by `trainer_difficulty/100`; clamp; dedupe; send `0x11`. Route complete (distance ≥ total) → auto-finish. No speed/power commands ever.

### 5.3 Just Ride
No commands at all (skip requestControl). Runs until STOP.

### 5.4 Pedal-stop handling (bike ≠ treadmill)
A cyclist coasting or grabbing a bottle must NOT end the ride. If power ≤ 5 W AND cadence < 5 rpm for **10 consecutive ticks** → auto-**pause** (not finish), flag `autoPaused = true`. While auto-paused, keep polling: if power > 30 W for 2 ticks → auto-resume (with the standard resume re-send). Manual pause never auto-resumes. No deceleration-heuristic physical-control detection (no belt); the manual toggle + ERG's own firmware cover it.

### 5.5 Telemetry (1 Hz, in-memory only)
`RidePoint { elapsedSeconds, powerW, cadenceRpm, speedKmh, heartRate?, gradePct, targetPowerW?, cumulativeDistanceKm, latitude?, longitude?, altitude? }`. Altitude: route rides interpolate raw elevation; ERG-without-route and Just Ride → altitude stays null (flat trainer ride; do NOT synthesize climb from grade in ERG since grade is not simulated). Averages recomputed per tick (avg power over all points including zeros — cycling convention; avg HR over points with HR; NP via 30 s rolling mean of power → 4th power → mean → ^0.25, computed incrementally each tick, shown live as "NP").

## 6. Post-ride
Summary grid (2 columns): Duration, Distance, **Avg Power, NP, IF (NP/FTP), TSS (dur/3600 × IF² × 100)**, Work kJ (Σpower/1000), Avg/Max HR, Avg Cadence, Elevation Gain (sum of positive altitude deltas; 0 for flat rides). Buttons identical to sub3: Upload to Strava / Discard / Save & Exit, `_ensureSaved` idempotent save (+TCX write + `ref.invalidate(statsProvider)`).

**FTP auto-detection (the app "learns" your FTP):** on save, compute best 20-min rolling average power; `estimated = round(best20 × 0.95)`. If workout displayName contains "Ramp Test", instead use `estimated = round(best60s × 0.75)`. If `estimated > current FTP` → dialog: "New FTP detected: NNN W (was MMM). Update profile?" [Not now / Update]. Never auto-lower.

**Completion tracking (fix sub3's dead badges):** on save, `DatabaseService.recordCompletion(fileName, type, elapsedSeconds)` → `completion_count += 1`; for routes also `best_time_seconds = min(old, elapsed)` (only when the route was actually completed). Library badges then work as designed.

## 7. TCX + Strava
`TcxGenerator` copied from sub3 with cycling deltas:
* `Activity Sport="Biking"`, Creator `FTP4 App with barometer`.
* Per trackpoint: Time, Position (when route), AltitudeMeters (when non-null), DistanceMeters, HeartRateBpm, **`<Cadence>` (base TCX element, bike cadence)**, Extensions/TPX (`ActivityExtension/v2`) with `<Speed>` m/s and **`<Watts>`**.
* Same manual ISO-8601-UTC-ms formatter; `startTime = now − elapsedSeconds` (pauses collapsed).
Upload (StravaService, copied): multipart `POST /api/v3/uploads` with `data_type=tcx`, **`sport_type=VirtualRide`**, **`trainer=1`** (sub3 documented but forgot it), name `FTP4 <displayName>`, description `Uploaded from FTP4`. After 201, **poll `GET /uploads/{id}`** up to 5× every 2 s: `error` non-null → surface it; `activity_id` non-null → success; else accept optimistically. OAuth identical to sub3 but scheme `ftp4` / host `ftp4.app`; README documents creating a Strava API app with callback domain `ftp4.app`. On Linux, where custom-scheme callbacks aren't practical, fall back to `FlutterWebAuth2` with an `http://localhost` loopback callback (Strava whitelists localhost redirect URIs); if that fails, show a paste-the-code dialog (auth URL opened via url_launcher with `redirect_uri=http://localhost`). Secrets: `.env` asset with `STRAVA_CLIENT_ID`/`STRAVA_CLIENT_SECRET`, `.env.example` committed, `launchOAuth` throws a helpful message when unset.

## 8. Library & Sync
Copy `github_service.dart` (base `https://api.github.com/repos/ganeshapp/FTP4/contents/contents`, folders `workouts` + `routes`), `library_sync_service.dart` (SHA diff, `_cacheVersion = 1`, metadata + preview extraction, elevation augmentation), `library_provider.dart` (cache-first + incremental background sync), `database_service.dart` (db `ftp4.db` v1: same `library_items` schema; `ride_sessions` table: `id, date, file_name, type ('workout'|'route'|'free'), duration_seconds, distance_km, avg_power, np_power, tss, avg_hr, avg_cadence, avg_speed, elevation_gain, is_uploaded_to_strava`).
Workout metadata cached: name, description, totalDurationSeconds, intensityFactor, tssEstimate, maxFtpPct, intervalCount. Preview points: workouts → `[{d, p, t}]` (duration, avg %FTP, type); routes → downsampled `[lat,lon]` ≤ 80 (same as sub3).

## 9. Screens (mirror sub3 file-for-file)
* `home_shell.dart` — 4 tabs: Library / Dashboard / Stats / Settings.
* `library_screen.dart` — tabs **Workouts / Routes**. Workout cards: zone-colored mini bar chart (`_MiniBarPainter` with zone colors from avg %FTP), duration + IF + TSS + `Nx` completion badge. Route cards: mini route outline, distance, elevation gain, PR badge (best time). Tap workout → bottom sheet: "Start Workout" + "Choose route for virtual map (optional)" (list of downloaded routes + "No route") → live. Tap route → "Start Free Ride" (difficulty shown, link to Settings to change). 
* `dashboard_screen.dart` — trainer + HRM status cards, FTP/W-per-kg tile, **Just Ride** button, hint text.
* `device_pairing_screen.dart` — sub3 clone (roles: Smart Trainer / Heart Rate).
* `live_ride_screen.dart` — countdown ("GET READY" + red digit) → dashboard:
  1. Top row: elapsed timer (amber when paused) · ride name.
  2. **Visualizer (h ≈ 140)**: ERG → zone-colored interval profile (trapezoid ramps!) with red progress dot + a thin white current-position target line; Free Ride → top-down route map (h 90) stacked over **smoothed elevation area chart (h 60) with red playhead** (the "know what's coming" view); Just Ride → simple live power sparkline of the last 5 min.
  3. Free ride: distance progress bar (done red / left / total) — sub3 style.
  4. **3×3 metric grid**: ERG → POWER (adherence-tinted) · TARGET · CADENCE / HR · SPEED · DISTANCE / AVG PW · NP · KJ. Free/Just → POWER · GRADE (or AVG PW) · CADENCE / HR · SPEED · DISTANCE / AVG PW · NP · CLIMB. HR value colored by HR zone (5-zone from max HR: gray <60%, blue 60–70, green 70–80, orange 80–90, red 90+); POWER label small-caps shows current power zone name (colored).
  5. Manual-control toggle (ERG only) · STOP → inline CONFIRM STOP (64 px) + PAUSE/RESUME — sub3 UX verbatim.
* `post_ride_screen.dart`, `stats_screen.dart` (volume cards get distance + time + **TSS** totals; history rows show avg power + TSS + upload badge; Export TCX / Delete), `settings_screen.dart` (Devices / Account: Strava switch / Profile: FTP, Weight, Max HR, Trainer Difficulty slider / About: links to `https://www.gapp.in/FTP4/` builder + developer site), `about_screen.dart` (bike icon, "Indoor Cycling Zapp", version, features, links).

## 10. Platform config
* Android: manifest = sub3's BLE permission block verbatim (minus WRITE_EXTERNAL_STORAGE/gallery), + `ftp4` scheme intent-filter; `minSdk 24`; applicationId `com.gapp.ftp4`; label FTP4. Release signed with debug key (GitHub-release sideloading, like sub3).
* iOS: `NSBluetoothAlwaysUsageDescription`/`NSBluetoothPeripheralUsageDescription` — "FTP4 needs Bluetooth to connect to your smart trainer and heart rate monitor."
* macOS: sandbox entitlements `com.apple.security.device.bluetooth`, `com.apple.security.network.client` (both Debug and Release entitlement files); Info.plist Bluetooth usage string + `CFBundleURLTypes` for `ftp4` scheme.
* Linux: no manifest needed (BlueZ via flutter_blue_plus); README notes `libsecret-1-0`/`gnome-keyring` for token storage and BlueZ requirement.
* `.gitignore`: Flutter template + `.env`, `*.apk`, and (unlike sub3) do NOT ignore `*.json`/`*.gpx` blanketly — instead ignore nothing content-related (the app repo contains no sample files).

## 11. Versioning & release
`pubspec.yaml` `version: 1.0.0+1` and **bump it every release** (sub3 forgot). Tags `vX.Y.Z`, commit style `vX.Y.Z: summary`. Release assets: `ftp4-arm64-v8a.apk`, `ftp4-armeabi-v7a.apk`, `ftp4-x86_64.apk` (via `flutter build apk --split-per-abi --release`), plus CI-built `FTP4-macos.zip` and `FTP4-linux-x64.tar.gz` from `.github/workflows/release.yml` (tag-triggered: ubuntu runner → apk? no — macos runner builds macOS, ubuntu runner builds Linux; Android built on ubuntu runner too as a check). APKs never committed to git.

## 12. Tests (`test/`)
Pure unit tests in sub3 style: model round-trips (BikeInterval lerp, session toMap/fromMap), workout JSON parser (canonical + alias + junk tolerance), FTMS encoders (`encodeTargetPower(200)` → bytes `[0x05, 0xC8, 0x00]`; `encodeSimGrade(5.0)` → grade bytes `0xF4 0x01`; negative grade two's complement; clamps), zone classification boundaries, NP/IF/TSS math on synthetic telemetry, TCX generation (Sport="Biking", `<Watts>`, `<Cadence>`, m/s conversion, ISO timestamps, null-field omission), FTP estimation (20-min best × 0.95, ramp 60 s × 0.75).
