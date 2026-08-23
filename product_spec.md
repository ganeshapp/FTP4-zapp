# Product Requirements Document (PRD): FTP4 — Indoor Cycling Zapp

## 1. Product Overview
**FTP4** is a lightweight Flutter app for indoor smart-bike trainers (tested against an Egojin MTB308A, standard BLE FTMS). It is the cycling sibling of Sub3 (`ganeshapp/sub3-zapp`) and deliberately mirrors its architecture, UX, and code style. The name: an FTP of 4 W/kg carries the same amateur prestige as a sub-3 marathon.

Two ride modes:
1. **Workout (ERG)** — structured workout JSON drives the trainer's target power via FTMS `Set Target Power`. Targets are %FTP, or **absolute watts** when a block carries them (§3.1). Optionally attach a GPX route purely for the virtual map and the exported GPS track.
2. **Free Ride (SIM)** — pick a GPX route; the app streams smoothed gradient to the trainer via FTMS `Set Indoor Bike Simulation Parameters`; the rider controls effort/gearing. A **Trainer Difficulty** setting (0–100%) scales the felt gradient like Zwift. Ridden a route before? Your best ride comes along as a **ghost** to race (§5.2, §9).
3. **Just Ride** — no file at all: record power/HR/cadence with zero trainer control. (Cheap to build, very useful.)

**The smart trainer must be paired before any of the three can start** (§4, §5): it is the only source of speed, power and cadence, so a session without it records nothing but zeros. The heart-rate sensor is optional throughout and never blocks a start.

Target platforms: **Android, iOS, macOS, Linux** (`flutter create --platforms android,ios,macos,linux`). Identity: `applicationId`/bundle id `com.gapp.ftp4`, label `FTP4`, DB `ftp4.db`. No deep-link scheme — nothing calls back into the app.

Content library: public repo `ganeshapp/FTP4` — `contents/workouts/*.json` + `contents/routes/*.gpx`, fetched exactly like Sub3 fetches `ganeshapp/sub3` (Contents API list + `download_url`, SHA-diff cache in SQLite). Workout builder site: `https://www.gapp.in/FTP4/`.

## 2. Tech Stack
Same as sub3-zapp, with desktop additions:
* Flutter (installed: 3.29.3 / Dart 3.7), Riverpod 2 classic (Notifier/AsyncNotifier — no codegen), `google_fonts` (Inter), dark theme only.
* `flutter_blue_plus: ^1.35.2` — supports Android/iOS/macOS/Linux in current versions.
* `sqflite` + **`sqflite_common_ffi`** — in `main()`: on Linux/macOS/Windows call `sqfliteFfiInit(); databaseFactory = databaseFactoryFfi;`.
* `shared_preferences` (settings), `share_plus` (share sheet for FIT/TCX exports), `fit_tool` (binary FIT encoding), `wakelock_plus`, `xml`, `http`, `path_provider`, `path`, `url_launcher`. No auth/secret packages: the app talks to nothing that needs a login.
* No `gal`/auto-screenshots (mobile-only nicety; dropped for cross-platform cleanliness). No `permission_handler` (sub3 never used it).

Theme: copy `sub3-zapp/lib/theme/app_theme.dart` verbatim but **primary = `Color(0xFF22D3EE)` (electric cyan)** instead of red. Backgrounds identical (`0xFF121212`/`0xFF1E1E1E`/`0xFF2C2C2C`). Progress dots/lines and STOP stay `Colors.red`. Zone colors (shared const, same hexes as the web builder): Z1 `0xFF6B7280`, Z2 `0xFF3B82F6`, Z3 `0xFF22C55E`, Z4 `0xFFEAB308`, Z5 `0xFFF97316`, Z6 `0xFFEF4444`, Z7 `0xFFA855F7`.

## 3. Data Contracts

### 3.1 Workout JSON (produced by the FTP4 web builder)
```json
{
  "metadata": { "name": "...", "description": "...", "total_duration_seconds": 3180,
                "intensity_factor": 0.84, "tss_estimate": 62, "max_ftp_pct": 100,
                "has_absolute_targets": false },
  "intervals": [
    { "id": 1, "type": "warmup", "duration_seconds": 600,
      "start_ftp_pct": 40, "end_ftp_pct": 65, "cadence_target_rpm": null },
    { "id": 2, "type": "active", "duration_seconds": 60,
      "start_power_w": 120, "end_power_w": 140 }
  ]
}
```
Parser must be alias-tolerant like Sub3's (`WorkoutParser._parseJson`): `intervals|blocks`; `duration_seconds|duration|time`; `start_ftp_pct|ftp_pct|power_pct`; `end_ftp_pct` optional → flat; `cadence_target_rpm|cadence` optional; `type` default `'active'`; drop zero-duration blocks.

**Absolute watt targets.** A block may carry `start_power_w` / `end_power_w` (aliases `power_w`, `watts`) *instead of* the %FTP pair; `end_power_w` alone is ignored. The two shapes may be mixed freely in one file. This exists for the ramp test, whose top step must be able to climb past the FTP the rider has not measured yet.
* `BikeInterval` holds nullable `startPowerW`/`endPowerW`; `targetWattsAt(t, ftp)` prefers absolute watts and otherwise returns `round(pctAt(t)/100 × ftp)`. The engine sends only this.
* `pctAt(t, {ftp})` still drives display and zone colour: an absolute block derives its % from the rider's FTP (0% when no FTP is supplied — never NaN, never a crash). `avgPct({ftp})`/`maxPct({ftp})` follow.
* Library metadata: `hasAbsoluteTargets` is true when the file's metadata says so or any block is absolute; for such workouts `intensityFactor`, `tssEstimate` and `maxFtpPct` are cached as null and computed at display time via `WorkoutStats.forIntervals(blocks, ftp)` (exact ramp mean-square `(a²+ac+c²)/3`, identical to the web builder), with the card chip labelled `watts`. A missing `max_ftp_pct` is never an error.
* Preview points (`library_items.preview_points`) carry `{d, p, t, p0, p1}` plus `w0`/`w1` for absolute blocks, so cards can be rebuilt into `BikeInterval`s (`toPreviewPoint`/`fromPreviewPoint`) without re-reading the file. `_cacheVersion = 2`.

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

**Fix sub3's known reconnect gap:** after a successful reconnect, re-run `discoverServices()` and re-subscribe the notifications for that role — trainer: `startTrainerListening()` → `requestControl()` → reset command dedupe sentinels (force target re-send); HR: `startHrListening()`. Characteristic handles die with the connection, so a device that reconnects without re-subscribing comes back mute. Surface a `reconnecting` flag through the connected-devices notifier so the live screen can show a small amber "reconnecting" chip instead of silently freezing.

**Heart-rate link ownership.** A watch (Garmin Forerunner) drops the BLE link within seconds if nobody is subscribed to its HR Measurement characteristic; a chest strap keeps notifying regardless. So the HR subscription is owned by the *connection*, not by the ride:
* `BleService.connectDevice(heartRate)` calls `FtmsBikeService.startHrListening()` as soon as the sensor connects, and the subscription then lives for the whole app session — navigation, ride start and ride end never touch it. `startRide` only tops it up when `isHrListening` is false; `_finishRide` calls `stopTrainerListening()` (trainer data + control point only).
* `stopHrListening()` is called from two places: `disconnectDevice(heartRate)`, and `_attemptReconnect` when it runs out of attempts — otherwise `isHrListening` would keep claiming a subscription that died with the link, and the next ride's top-up would skip re-subscribing.
* **A frozen reading is not a reading.** Keeping the subscription alive means nothing clears `_lastHr` at ride end, so a strap whose battery dies mid-ride would otherwise have its last BPM recorded into every `RidePoint`, into avg/max HR and into the TCX for the rest of the ride — and the ride after. Every packet therefore (re)arms a `hrMaxAge` (10 s) timer; when it fires the reading drops to 0 and that zero is published on `hrStream`, so the ride records no HR and the chips fall back to `-- bpm`. `effectiveHrBpm`'s bike-HR fallback is gated on `isBikeStale()` for the same reason.
* `willAutoReconnect(role)` is true for `heartRate` unconditionally and for `trainer` only while a ride is running — a watch that drops out between rides has to be back before the next one starts. Because HR now reconnects whatever the app is doing, each retry also checks `_stillPaired(device, role)`: an explicit disconnect empties the role's slot, and an in-flight loop stops rather than dragging the sensor back seconds after the user unpaired it.
* Every decoded packet is pushed onto `FtmsBikeService.hrStream` (broadcast, replays the current reading to each new listener). `liveHeartRateProvider` maps it to `int?` so the Pair Devices card and the Library status chip show a red heart + `146 bpm`, and `-- bpm` until the first packet arrives.

**The trainer gate.** `canStartSessionProvider` (a `Provider<bool>` beside the other BLE providers) is the single source of truth for "can a session start?": true only when the trainer's connection state is `connected`. A device that is *connecting* or *reconnecting* is not ready — starting mid-handshake gives the same empty session. **The HR sensor is not consulted at all**: it is optional, and it must never block, gate or warn. Everything that can start a ride reads this provider — the Library's device strip, the card play buttons, both bottom-sheet start buttons, the Just Ride FAB — and the ride engine re-checks it itself (§5). Nothing about a ride *in progress* changes: a trainer that drops mid-ride still auto-reconnects behind the amber chip and the ride carries on.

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

**No trainer, no ride.** `startRide(...)` returns `Future<bool>` and refuses outright when `canStartSessionProvider` (§4) is false — returning early *before* the wakelock, auto-reconnect, BLE subscriptions or state are touched, so a refused start leaves absolutely no trace. Callers `await` it and, on `false`, show the refusal message instead of navigating to the live screen. The UI (§9) means it should never fire; it exists so no future call site can quietly create a zero-filled session. A start that clears the gate can still be refused one line later: a trainer that has been switched off keeps its GATT link until the supervision timeout, so `canStartSessionProvider` can still read true while the radio is dead, and the failure surfaces as `startTrainerListening()` throwing. That throw returns `false` too — before the wakelock, auto-reconnect or state are touched — instead of being swallowed into a ride that records zeros. The heart-rate top-up that follows is the one subscription allowed to fail quietly, because HR is optional. The gate is a *start* rule only — it is never re-checked mid-ride, so a dropout can never abort a ride in progress.

**Command doctrine (from sub3 v1.2.1 — non-negotiable):**
* Never re-send an unchanged target. No periodic keep-alive loops, ever.
* ERG: dedupe on integer watts (`_lastSentPowerW`); SIM: dedupe on grade rounded to 0.1% (`_lastSentGradePct`), send only when the rounded value moves ≥ 0.5% from last sent OR sign changes.
* On interval transition / resume / manual-toggle-back-to-auto: reset sentinels, force re-send, and double-send with a one-shot 300 ms gap.
* Auto-finish paths always send FTMS Stop.

### 5.1 ERG mode
Target watts each tick: `interval.targetWattsAt(t, ftp)` — absolute watts when the block has them, else `round(pctAt(t) / 100 × ftp)`. Ramps therefore progress ~1 W at a time. Segment advancement identical to sub3. After the countdown: `requestControl → startOrResume → setTargetPower(first)`.
* **Power adherence tinting** (live POWER tile): |actual − target| ≤ 10 W → green tint; actual > target + 10 → red tint; actual < target − 10 → amber tint. Use a 3-second rolling average of power for the tint decision so it doesn't flicker.
* **Spin alerts** (banner over the visualizer, auto-dismiss when resolved): sustained 5 s power > target+25 W → "Ease off — over target"; sustained 5 s power < target−25 W while cadence < 60 → "Spin faster — below target".
* Optional route attachment: `routeFile` carried in state; every tick interpolate lat/lon/ele from integrated distance for telemetry; **no SIM commands are sent**. If the route runs out before the workout ends, hold the last position.
* Manual control toggle (UI): suspends all power commands (amber banner, like sub3); toggling back re-sends.
* Cadence target of current block (if set) shown under TARGET tile.

### 5.2 Free Ride (SIM)
After countdown: `requestControl → startOrResume → first grade`. Each tick: distance += speed/3600; look-ahead **15 m**; compute grade between smoothed-elevation bracketing points (sub3 `_sendGpxIncline` logic, but signed); multiply by `trainer_difficulty/100`; clamp; dedupe; send `0x11`. Route complete (distance ≥ total) → auto-finish. No speed/power commands ever.

**Ghost racing (§9, routes only).** `startRide` takes an optional `GhostTrace` decoded from the route's `pr_trace`; it is armed for SIM rides only (never for a workout, nor for a route merely attached to an ERG ride for its map) and carried through `copyWith` for the whole ride. `ActiveRideState` exposes three read-only derivations, all null/false without a ghost so a missing trace changes nothing:
* `ghostProgress` — `ghost.distanceAt(elapsed) / route distance`, clamped 0–1, for the second map dot. Null when the route has no distance.
* `ghostDeltaSeconds` — `ghost.deltaAt(elapsed, distance)` rounded: **the time difference at equal distance** (when the ghost passed the metre you are on now), positive ahead / negative behind. Null once you are further along than the ghost ever got.
* `ghostFinished` — the ghost has run out of trace and is standing at the line.

The engine itself is untouched: the ghost is pure state read by the UI, so a short, corrupt or missing trace can never affect commands or end a ride.

### 5.3 Just Ride
No commands at all (skip requestControl). Runs until STOP. It still needs the trainer paired — recording its power is the entire point of the mode.

### 5.4 Pedal-stop handling (bike ≠ treadmill)
A cyclist coasting or grabbing a bottle must NOT end the ride. If power ≤ 5 W AND cadence < 5 rpm for **10 consecutive ticks** → auto-**pause** (not finish), flag `autoPaused = true`. While auto-paused, keep polling: if power > 30 W for 2 ticks → auto-resume (with the standard resume re-send). Manual pause never auto-resumes. No deceleration-heuristic physical-control detection (no belt); the manual toggle + ERG's own firmware cover it.

### 5.5 Telemetry (1 Hz, in-memory only)
`RidePoint { elapsedSeconds, powerW, cadenceRpm, speedKmh, heartRate?, gradePct, targetPowerW?, cumulativeDistanceKm, latitude?, longitude?, altitude? }`. Altitude: route rides interpolate raw elevation; ERG-without-route and Just Ride → altitude stays null (flat trainer ride; do NOT synthesize climb from grade in ERG since grade is not simulated). Averages recomputed per tick (avg power over all points including zeros — cycling convention; avg HR over points with HR; NP via 30 s rolling mean of power → 4th power → mean → ^0.25, computed incrementally each tick, shown live as "NP").

## 6. Post-ride
Summary grid (2 columns): Duration, Distance, **Avg Power, NP, IF (NP/FTP), TSS (dur/3600 × IF² × 100)**, Work kJ (Σpower/1000), Avg/Max HR, Avg Cadence, Elevation Gain (sum of positive altitude deltas; 0 for flat rides). Title = the ride's display name.

**"What does this mean?" help.** Nobody is born knowing what NP, IF or TSS are, so every tile with an entry in the shared glossary (`lib/widgets/metric_info.dart`) carries a small `(?)` next to its label and opens a plain-language dialog when tapped anywhere — the whole tile is the tap target, the `(?)` is only the cue. `MetricInfo.glossary` is a `Map<String, (String title, String body)>` + `showMetricInfo(context, key)`; `MetricInfo.has(key)` lets a tile take a nullable key and decide for itself. Entries: Average Power, NP, IF, TSS, Work (kJ), FTP, W/kg, Cadence, Elev. Gain, Avg/Max HR. The same widget is reused by the live 3×3 grid (AVG PW · NP · WORK · CLIMB · CADENCE · HR — the cue is skipped on POWER/TARGET/SPEED/DISTANCE/GRADE, which have no entry) and by the Settings FTP/W-per-kg hero card. Wording is pinned by `metric_info_test.dart`. Buttons: **Save FIT to Downloads** + **Share FIT** (the primary export row — FIT is what Strava tags Virtual Ride), then **Save TCX to Downloads** + **Share TCX** (the fallback row, outlined so it reads as secondary but never hidden), then Discard / Save & Exit, `_ensureSaved` idempotent save (+TCX write, +best-effort FIT write + `ref.invalidate(statsProvider)`). All export actions save the session first, so Discard deletes it again. iOS has no Downloads folder: there each row is a single **Share FIT File** / **Share TCX File** button.

**FTP auto-detection (the app "learns" your FTP):** on save, compute best 20-min rolling average power; `estimated = round(best20 × 0.95)`. If workout displayName contains "Ramp Test", instead use `estimated = round(best60s × 0.75)`. If `estimated > current FTP` → dialog. The dialog states its basis, not just a number: `Best minute 250 W → FTP 188 W (was 111 W).` plus a plain-language line explaining the 75%/95% rule, then "Update your profile?" [Not now / Update]. `RideMath.estimateFtp` returns an `FtpEstimate { ftpW, bestAvgPowerW, windowSeconds }` carrying `basis`/`explanation`. Never auto-lower.

**Completion tracking:** a completion is only earned by a ride that actually finished — `ActiveRideState.earnsCompletion`:
* route (SIM): covered distance ≥ **99%** of the route distance (`routeCompleted`);
* workout (ERG): elapsed ≥ **99%** of the planned duration (`workoutCompleted`);
* Just Ride: never — there is nothing to complete.

Only then does save call `DatabaseService.recordCompletion(fileName, type, elapsedSeconds, prTrace)` → `completion_count += 1`, and for routes `best_time_seconds = min(old, elapsed)`. A quit-early ride still saves to history, it just earns no badge and can never set a PR. Discard reverts the bump via `restoreCompletion`.

**PR trace (§9):** a finished route ride also hands `recordCompletion` its own distance trace (`GhostTrace.fromDistances([0, ...telemetry cumulative metres]).toJson()`). It is written **only when the ride sets a new best** — `DatabaseService.isNewBest(type, elapsedSeconds, currentBestSeconds)`, the same rule the best time follows — so the ghost always belongs to the current PR. Discard restores the previous count, best time and trace together.

## 7. FIT + TCX + Export
Every finished ride is stored in **two formats**, side by side:
* **FIT (primary)** — the only format whose `sport = cycling` + `sub_sport = virtual_activity` pair makes Strava's manual "Upload activity → File" land the ride as a **Virtual Ride** (the web Edit page's sport dropdown does not offer the virtual types, and the upload API's `sport_type` parameter is paywalled).
* **TCX (fallback)** — the proven, battle-tested path. Its Sport enum (Running|Biking|Other) cannot say "virtual", so it imports as a plain Ride, but if the FIT encoder ever produces a file Strava rejects the rider loses nothing. TCX generation is unchanged.

`TcxGenerator` copied from sub3 with cycling deltas:
* `Activity Sport="Biking"`, Creator `FTP4 App with barometer` (kept: the files are still importable by hand, and the barometer string makes elevation trusted).
* Per trackpoint: Time, Position (when route), AltitudeMeters (when non-null), DistanceMeters, HeartRateBpm, **`<Cadence>` (base TCX element, bike cadence)**, Extensions/TPX (`ActivityExtension/v2`) with `<Speed>` m/s and **`<Watts>`**.
* Same manual ISO-8601-UTC-ms formatter; `startTime = now − elapsedSeconds` (pauses collapsed).

`FitGenerator` (`lib/services/fit_generator.dart`, same shape: one static `generate(...)` → `Uint8List`) encodes with the `fit_tool` package — no hand-rolled binary. Message order: FileId (activity, manufacturer `development`, serial `'FTP4'` in ASCII) → DeviceInfo (`productName: FTP4`) → Event timer/start → one Record per telemetry point → Event timer/stopAll → Lap → Session (**`sport: cycling`, `subSport: virtualActivity`**, `totalAscent` = elevation gain, `firstLapIndex 0`, `numLaps 1`) → Activity (`localTimestamp` = end shifted by the device's UTC offset — the one timestamp fit_tool does not convert). Records carry timestamp, distance m, speed m/s (km/h ÷ 3.6), power W, cadence rpm, plus position/altitude when a route was attached and HR when a strap reported. fit_tool's setters take real-world units — ms-since-Unix-epoch, **degrees** — and apply the FIT profile scale/offset (FIT-epoch seconds, semicircles) internally. Lap/session aggregates: power averaged over every second, cadence over pedalling seconds, HR over recorded seconds. FIT generation at save time is **best-effort**: a failure never blocks the session or its TCX — that session simply shows no FIT actions (exactly like legacy sessions saved before FIT existed).

**There is no upload integration.** Rides leave the app as files, from the post-ride summary and from every history row (3-dot menu + long-press sheet, four export entries — `Save FIT to Downloads`, `Share FIT`, `Save TCX to Downloads`, `Share TCX` — each shown only when that file exists on disk):
* `TcxFileManager` (name kept; it now manages both formats: `<docs>/tcx/<id>.tcx` + `<docs>/fit/<id>.fit`, `hasTcx`/`hasFit` gate the UI, `saveFit`/`readFit`/`exportFitToDownloads`/`shareFit` mirror the TCX methods; a single `delete` removes whichever of the two files exist at session deletion).
* `exportTcxToDownloads` / `exportFitToDownloads` → the short display path (`Download/FTP4_Ride_2026-08-12.fit`), shown in a snackbar as `Saved to <path>`; never an absolute path.
  * **Android** — MethodChannel `com.gapp.ftp4/exports`, method `saveToDownloads(fileName, mimeType, bytes)` in `MainActivity.kt` — the payload is a **ByteArray** so the binary FIT survives intact; Dart UTF-8-encodes the TCX onto the same path, byte-for-byte what the old String argument produced. API 29+ inserts into `MediaStore.Downloads` with `RELATIVE_PATH = DIRECTORY_DOWNLOADS` and `IS_PENDING`, then reports the name MediaStore actually stored (it de-duplicates as `file (1).tcx`); below 29 it writes into `getExternalStoragePublicDirectory(DIRECTORY_DOWNLOADS)`, de-duplicates itself, and calls `MediaScannerConnection.scanFile`. `WRITE_EXTERNAL_STORAGE` is declared with `maxSdkVersion="28"` and requested at runtime on those devices; failures come back as a `PlatformException` with a readable message. MIME: `.tcx` `application/vnd.garmin.tcx+xml`, `.fit` `application/octet-stream`.
  * **Desktop** — `getDownloadsDirectory()` (documents dir if null), appending ` (1)`, ` (2)` … on collision (`uniqueFileName`). macOS needs the `com.apple.security.files.downloads.read-write` entitlement to reach the real `~/Downloads`.
  * **iOS** — no Downloads folder: `supportsDownloads` is false, the Save actions are not offered, and the UI says the share sheet is how a file is kept.
* `shareTcx` / `shareFit` stage a copy under the readable export name — in `getTemporaryDirectory()`, **never** `Directory.systemTemp`, which on Android is the hard-coded `/data/local/tmp` an app UID cannot write to — and hand it to `share_plus` (with a `sharePositionOrigin` so iPad's popover has an anchor).
* `TcxFileManager.supportsShare` is false on Linux, where `share_plus` has only a dart-only stub whose `shareXFiles` throws `UnimplementedError`. The released Linux tarball therefore shows Save to Downloads alone; every other platform shows both.
* Export file name: `FTP4_<display name>_<yyyy-MM-dd>.fit` / `.tcx`, sanitised.
* **Verification** — the FIT bytes are proven against an independent decoder, not just fit_tool's own reader: `fit_decode_test.dart` runs `/tmp/fitenv/bin/python` + `fitparse` (which validates header + CRC on parse) over generated ERG-with-route, SIM and no-position Just-Ride files and asserts sport/sub_sport, per-record values (lat/lon within 1e-5°, speed within 0.01 m/s, power/cadence/HR exact) and lap/session totals; the test skips with a clear message when that environment is missing so CI still passes.

## 8. Library & Sync
Copy `github_service.dart` (base `https://api.github.com/repos/ganeshapp/FTP4/contents/contents`, folders `workouts` + `routes`), `library_sync_service.dart` (SHA diff, `_cacheVersion = 2`, metadata + preview extraction, elevation augmentation; `completion_count`, `best_time_seconds` and `pr_trace` are carried across the replace-upsert), `library_provider.dart` (cache-first + incremental background sync), `database_service.dart`.

**DB `ftp4.db`, version 2.**
* `library_items`: `id, name, type, file_path, completion_count, best_time_seconds, sha, metadata_json, preview_points, pr_trace`.
* `pr_trace` (§9) holds the best-ride distance trace the ghost is raced against. Format: `{"v":1,"step":<seconds between samples>,"total":<PR seconds>,"m":[<cumulative metres>, ...]}` — one sample per second, thinned by keeping every `step`-th second so a trace never exceeds 1800 points (a few kB even for a long ride); the last sample is always the true finish and `total` times the final segment. A bare JSON array is also accepted and read as one sample per second. `GhostTrace.decode` returns null for a missing, corrupt or too-short value — a bad trace means no ghost, never a crash.
* `ride_sessions`: `id, date, file_name, display_name, type ('workout'|'route'|'free'), duration_seconds, distance_km, avg_power, np_power, tss, avg_hr, avg_cadence, avg_speed, elevation_gain, is_uploaded_to_strava`.
* `is_uploaded_to_strava` is dead: never read, never written, kept only so upgraded and fresh installs share one schema (the table is never rebuilt).
* Migration v1 → v2 (`DatabaseService.migrate`, one `ALTER TABLE ... ADD COLUMN` each): `ride_sessions.display_name`, `library_items.pr_trace`.
* `display_name` (§2) is written with every new session from the parsed name the Library shows. Rows saved before the column existed are back-filled at read time from `library_items` by file name (`applyDisplayNames`); anything still missing falls back to `RideSession.title`, which strips the extension and turns `_` into a space (`just_ride` → `Just Ride`). It is used in history rows, export file names and the post-ride title.

Workout metadata cached: name, description, totalDurationSeconds, intensityFactor, tssEstimate, maxFtpPct, hasAbsoluteTargets, intervalCount (see §3.1 for what absolute-watt workouts cache instead). Preview points: workouts → `BikeInterval.toPreviewPoint()` per block; routes → downsampled `[lat,lon]` ≤ 80 (same as sub3).

## 9. Screens (mirror sub3 file-for-file)
* `home_shell.dart` — **3 tabs: Library / Stats / Settings**, Library first and the default. There is no Dashboard tab: it could not do anything (pairing lives in Settings), so its useful parts moved onto the Library. Tab indices come from `HomeTab` (`library` 0 / `stats` 1 / `settings` 2) in `navigation_provider.dart` — no literal indices at jump sites.
* `library_screen.dart` — a compact **status strip** above the tabs (one row, three chips): trainer (name) · heart rate (live `146 bpm`, `-- bpm` before the first packet) — both tap → Pair Devices — and FTP + W/kg, tap → Settings. **With no trainer connected the strip is not a passive chip row at all**: it becomes a single amber attention banner (amber, not error red — nothing is broken) reading `Connect your smart trainer to start a ride`, with a prominent **Pair** button that pushes `DevicePairingScreen`; while the trainer is shaking hands the same banner reads `Connecting...` / `Reconnecting...` and is still not startable. The chips come back exactly as they are the moment it connects. The banner and the start affordances read the *same* provider, so the strip can never show green above a screen of dead buttons. Every start affordance — the card play icons, both sheets' start buttons and the Just Ride FAB — is visibly disabled (`onPressed: null` styling, never hidden) while `canStartSessionProvider` (§4) is false. **Browsing is never gated, only starting is**: a card still opens its sheet with no trainer paired, so the description, the duration/IF/TSS chips, the route attachment row (and the route picker behind it) and the difficulty readout all stay readable, and the refusal is said by the disabled start button inside. A tap on a disabled start — either sheet's, or Just Ride — is caught and answered with a SnackBar: `Connect your smart trainer first — there is nothing to record without it.` plus a `Pair` action that opens `DevicePairingScreen`. It *replaces* the current SnackBar rather than queueing behind it, and its `Pair` action holds the `NavigatorState` it was built with, so it still works after the card that raised it has scrolled out of the list. The engine's own refusal (§5) shows the same sentence. **Just Ride** sits on this screen as a clearly secondary action: a small outlined extended FAB bottom-right (the list carries 84 px of bottom padding so it never covers a card); picking a workout or a route stays the primary flow. Then tabs **Workouts / Routes**. Workout cards: zone-colored mini bar chart (`_MiniBarPainter`, zone colors from each block's avg %FTP — derived from the rider's FTP for absolute-watt blocks), duration + IF + TSS + `Nx` completion badge, plus a `watts` chip when the workout uses absolute targets (its sheet then notes that IF/TSS are estimates at the current FTP). Route cards: mini route outline, distance, elevation gain, PR badge (best time — which also signals that a ghost is available). Tap workout → bottom sheet: "Start Workout" + **one** "VIRTUAL MAP ROUTE (OPTIONAL)" row showing the chosen route (thumbnail, name, `12.4 km · 210 m gain`, chevron) or "No route"; tapping it opens the route picker. Tap route → "Start Free Ride" (difficulty shown, link to Settings to change).
* `route_picker_screen.dart` — the full-screen route chooser behind that row. A radio list is pleasant with three routes and unusable with fifty, so: a search field (case-insensitive substring of the *display* name — riders search "Hillview", never `route1152412195.gpx`), **"No route" pinned above the list** so clearing the attachment never means scrolling, then the matches as rows with the Library's own mini-map thumbnail, distance + climb, and a cyan tick on the current choice. Picking pops a `RoutePick`; backing out pops nothing and leaves the choice alone. The thumbnail, the `preview_points` decode and the `12.4 km · 210 m gain` line live in `lib/widgets/route_thumbnail.dart` so the cards, the sheet row and the picker all draw the same thing.
* `device_pairing_screen.dart` — sub3 clone (roles: Smart Trainer / Heart Rate). The connected HR card shows a red heart + live BPM beside the sensor name (`-- bpm` until the first packet), so you can watch the strap or watch working before you start.
* `live_ride_screen.dart` — countdown ("GET READY" + red digit) → dashboard:
  1. Top row: elapsed timer (amber when paused) · ride name.
  2. **Visualizer (h ≈ 140)**: ERG → zone-colored interval profile (trapezoid ramps!) with red progress dot + a thin white current-position target line; Free Ride → top-down route map (h 90) stacked over **smoothed elevation area chart (h 60) with red playhead** (the "know what's coming" view); Just Ride → simple live power sparkline of the last 5 min. On a route with a ghost the map also carries a **second, dimmer dot** (white at 55% with a soft glow, drawn under the red "you" dot so the two are never confused) at `ghostProgress`.
  3. Free ride: distance progress bar (done red / left / total) — sub3 style. Directly under it, when and only when a ghost is armed, the **delta chip**: `▲ 0:12 ahead of PR` in green, `▼ 0:05 behind PR` in amber, `PR finished` in grey once you are past the ghost's furthest point, plus a `· ghost finished` tail once the ghost's own trace has run out. Same wording and colours as sub3.
  4. **3×3 metric grid**: ERG → POWER (adherence-tinted) · TARGET · CADENCE / HR · SPEED · DISTANCE / AVG PW · NP · KJ. Free/Just → POWER · GRADE (or AVG PW) · CADENCE / HR · SPEED · DISTANCE / AVG PW · NP · CLIMB. HR value colored by HR zone (5-zone from max HR: gray <60%, blue 60–70, green 70–80, orange 80–90, red 90+); POWER label small-caps shows current power zone name (colored). Tiles with a glossary entry carry the same `(?)` cue as the summary (§6).
  5. Manual-control toggle (ERG only) · STOP → inline CONFIRM STOP (64 px) + PAUSE/RESUME — sub3 UX verbatim.
* `post_ride_screen.dart`, `stats_screen.dart` (volume cards get distance + time + **TSS** totals; history rows show the ride's display name with avg power + TSS + distance; row menu / long-press sheet: Save to Downloads · Share · Delete), `settings_screen.dart` (FTP/W-per-kg hero card — each half tappable for its plain-language explanation — then Devices / Profile: FTP, Weight, Max HR, Trainer Difficulty slider / About: links to `https://www.gapp.in/FTP4/` builder + developer site), `about_screen.dart` (bike icon, "Indoor Cycling Zapp", version, features, links).

## 10. Platform config
* Android: manifest = sub3's BLE permission block verbatim, plus `WRITE_EXTERNAL_STORAGE` with `android:maxSdkVersion="28"` for the pre-MediaStore Downloads write (§7). No deep-link intent-filter. `minSdk 24`; applicationId `com.gapp.ftp4`; label FTP4. `MainActivity.kt` hosts the `com.gapp.ftp4/exports` MethodChannel. Release signed with debug key (GitHub-release sideloading, like sub3).
* iOS: `NSBluetoothAlwaysUsageDescription`/`NSBluetoothPeripheralUsageDescription` — "FTP4 needs Bluetooth to connect to your smart trainer and heart rate monitor."
* macOS: sandbox entitlements `com.apple.security.device.bluetooth`, `com.apple.security.network.client`, `com.apple.security.files.downloads.read-write` (both Debug and Release entitlement files — without the last one a sandboxed build writes into its container instead of the real `~/Downloads`); Info.plist Bluetooth usage string. No `CFBundleURLTypes`.
* Linux: no manifest needed (BlueZ via flutter_blue_plus); README notes the BlueZ requirement. CI needs only `ninja-build` + `libgtk-3-dev`.
* `.gitignore`: Flutter template + `*.apk`, and (unlike sub3) do NOT ignore `*.json`/`*.gpx` blanketly — instead ignore nothing content-related (the app repo contains no sample files).

## 11. Versioning & release
`pubspec.yaml` `version: 1.0.0+1` and **bump it every release** (sub3 forgot). Tags `vX.Y.Z`, commit style `vX.Y.Z: summary`. Release assets: `ftp4-arm64-v8a.apk`, `ftp4-armeabi-v7a.apk`, `ftp4-x86_64.apk` (via `flutter build apk --split-per-abi --release`), plus CI-built `FTP4-macos.zip` and `FTP4-linux-x64.tar.gz` from `.github/workflows/release.yml` (tag-triggered: ubuntu runner → apk? no — macos runner builds macOS, ubuntu runner builds Linux; Android built on ubuntu runner too as a check). APKs never committed to git.

## 12. Tests (`test/`)
Pure unit tests in sub3 style:
* `models_test.dart` — BikeInterval lerp, absolute-watt targets and the preview-point round-trip, `WorkoutStats` (IF/TSS incl. exact ramp mean-square, absolute blocks scored at the rider's FTP), session/library round-trips and display-name fallbacks.
* `workout_parser_test.dart` — canonical + alias + junk tolerance, absolute watts (`start_power_w`/`end_power_w`/`power_w`/`watts`, mixed files, `end_power_w` alone ignored), GPX + smoothing.
* `completion_test.dart` — the 99% route/workout completion rules, Just Ride never counting.
* `database_test.dart` — the v1 → v2 migration against the real v1 schema (columns added, rows kept, Strava column untouched, re-run is a no-op), the display-name back-fill, and `isNewBest` (first finish takes the PR, only a faster one takes it again, workouts and zero-length rides never do).
* `ghost_trace_test.dart` — the §9 ghost: building a trace (one sample per second, ≤ 1800 points with the true finish kept, nothing at all from a ride too short), JSON round-trip and the never-throw decode (null, empty, junk, missing/short/non-numeric `m`, step 0, bare array), `distanceAt` interpolation including a two-point trace and freezing past the end, `timeAtDistance` including a stalled ghost and being null past the ghost's furthest point, the ahead/behind delta, and the state getters (no ghost → nothing shown, progress fraction, freeze at the line, whole-second delta, never armed for a workout or a route without points, and surviving `copyWith`).
* `route_picker_test.dart` — the picker's search (empty query keeps the order, case-insensitive substring of the display name, no match ⇒ empty list, file names are not searchable) and the `12.4 km · 1036 m gain` row line.
* `tcx_export_test.dart` — export file naming/sanitising and desktop ` (1)`, ` (2)` collision handling.
* `fit_export_test.dart` — FIT export naming, byte-intact share staging (mime `application/octet-stream`), `hasTcx`/`hasFit` gating and `delete` removing both files.
* `ftms_bike_service_test.dart` — encoders (`encodeTargetPower(200)` → `[0x05, 0xC8, 0x00]`; `encodeSimGrade(5.0)` → grade bytes `0xF4 0x01`; negative grade two's complement; clamps).
* `session_gate_test.dart` — the §4/§5 trainer gate: `canStartSessionProvider`'s truth table (connected ⇒ startable; nothing paired, connecting and reconnecting ⇒ not, including a reconnect in flight over a stale connected flag; the HR sensor never decides anything either way), and the engine guard — every `RideMode` refused with no trainer, `startRide` returning false and leaving no state, no wakelock toggle (its pigeon channel is mocked and counted), no auto-reconnect, no reconnect hook and no HR subscription — then a normal start once the trainer is connected. It also drives the real `LibraryScreen` at 375×667 for the §9 half, which nothing else protects: unpaired ⇒ the amber call to action and a `Just Ride` with `onPressed: null`; a trainer connected *and* `isConnectingTrainer` ⇒ `Connecting...`, not the green chip (the strip and the buttons read one provider); a tap on the greyed Just Ride ⇒ exactly one SnackBar carrying `trainerRequiredMessage` and a `Pair` action; three taps ⇒ still one message, drained in under 8 s rather than three queued 4 s ones; a card tap ⇒ the sheet opens with its description and route row intact and only `Start Workout` disabled; `Pair` still pushes `DevicePairingScreen` after the card that raised the SnackBar has been flung out of the list; and flipping the notifier to connected mid-test re-enables everything. The disabled-but-tappable trick rests on a disabled `InkResponse` entering no gesture arena — Material's implementation detail — so these are what would catch a future Flutter or an `AbsorbPointer` refactor turning every refusal silent.
* `hr_lifecycle_test.dart` — the §4 heart-rate rules: a packet reaches `lastHr`/`effectiveHrBpm`/`hrStream`, `stopTrainerListening()` (what ending a ride calls) leaves the reading alone, only `stopHrListening()` clears it, a malformed packet keeps the last good one, and `willAutoReconnect` is always true for HR but ride-scoped for the trainer. `receiveHrPacketForTest` is the `@visibleForTesting` seam that stands in for the radio.
* `metric_info_test.dart` — the glossary covers exactly the metrics the tiles explain, `has()` rejects null/unknown keys, and the agreed plain-language copy is pinned verbatim.
* `navigation_test.dart` — three tabs, distinct in-range indices, Library is the default, and the Library→Settings jump lands on Settings.
* `zones_test.dart`, `ride_math_test.dart` (NP/IF/TSS on synthetic telemetry, FTP estimation 20-min × 0.95 / ramp 60 s × 0.75 and the estimate's stated basis), `tcx_generator_test.dart` (Sport="Biking", `<Watts>`, `<Cadence>`, m/s conversion, ISO timestamps, null-field omission), `fit_generator_test.dart` (message order/values through fit_tool's reader, cycling + virtualActivity, degrees→semicircles handled by fit_tool, km/h→m/s helper), `fit_decode_test.dart` (the independent fitparse decode, §7).
