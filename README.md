<p align="center">
  <img src="shadow_app/assets/logo.png" alt="SHADOW logo" width="140">
</p>

# SHADOW

**Smart Crime Alert and Personal Safety System**

SHADOW is a personal-safety Android app (Flutter) with a tiny cloud-provision
backend. It is built around digital evidence and rapid guardian alerts:

- One-tap **SOS** with automatic audio/video recording evidence
- Guardian SMS alerts with live location and signed recording links
- **Voice SOS** triggered by your own safe word (voiceprint)
- A crime-risk **safe-route map** (heatmap, safest-route ranking, corridor monitoring)
- Scheduled **fake calls**, periodic **safety check-ins** with anomaly detection
- Optional **app lock** (PIN/password + fingerprint) and **cloud backup** of recordings

## Table of contents

- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Step-by-step: run the app](#step-by-step-run-the-app)
- [Step-by-step: using the app](#step-by-step-using-the-app)
  - [First launch and app lock](#first-launch-and-app-lock)
  - [Set your SOS stop passwords](#set-your-sos-stop-passwords)
  - [Activate an SOS](#activate-an-sos)
  - [Complete or cancel an SOS (safe vs duress password)](#complete-or-cancel-an-sos-safe-vs-duress-password)
  - [Voice SOS](#voice-sos)
  - [Guardians, fake call, and check-ins](#guardians-fake-call-and-check-ins)
  - [Safe Map tab](#safe-map-tab)
  - [Settings and cloud backup](#settings-and-cloud-backup)
- [Cloud backend setup](#cloud-backend-setup)
- [Architecture](#architecture)
- [Bundled risk data](#bundled-risk-data)
- [Development](#development)
- [Troubleshooting](#troubleshooting)
- [Security notes](#security-notes)
- [License](#license)

## Repository layout

```
Shadow/
├── shadow_app/        Flutter app (the mobile application)
│   ├── lib/
│   │   ├── app/       Router, routes, theme
│   │   ├── core/      Auth, session, shared widgets
│   │   ├── data/      SQLitedatabase layer and models
│   │   └── features/  auth, fake_call, guardians, home, map,
│   │                  onboarding, profile, safety, settings, sos, splash
│   ├── assets/        Risk data (JSON/TFLite), sounds, logo.png
│   ├── test/          Flutter test suite (24 test files)
│   └── tool/          generate_app_icons.py (icon regeneration)
├── shadow_backend/    Vercel serverless function: email-only cloud provisioning
│   ├── api/provision.js
│   ├── sql/storage_policies.sql
│   └── .env.example
└── LICENSE            MIT
```

## Prerequisites

- **Flutter** (stable) with Dart SDK `^3.13.2` as declared in
  `shadow_app/pubspec.yaml`, and the **Android SDK** (`flutter doctor` green).
- An **Android phone or emulator** (the app targets Android; it also has
  web/desktop runners from the Flutter template, but Android is the supported
  platform for SOS/recording/maps).
- Optional, only for cloud features: a **Supabase** project and/or a **Vercel**
  deployment of `shadow_backend/` (see [Cloud backend setup](#cloud-backend-setup)).
  The app works fully offline without them — uploads simply stay queued.

## Step-by-step: run the app

```bash
git clone https://github.com/Vatsalya06/Shadow.git
cd Shadow/shadow_app
flutter pub get
flutter devices          # confirm your phone/emulator is listed
flutter run              # installs and launches the debug build
```

Notes:

- First launch asks for Android permissions as features need them
  (location, camera, microphone, notifications, SMS/phone for guardian alerts).
- **Cloud (direct mode, optional):** pass your Supabase project values at
  build/run time:

  ```sh
  flutter run \
    --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
    --dart-define=SUPABASE_ANON_KEY=YOUR_ANON_KEY \
    --dart-define=SUPABASE_BUCKET=sos-recordings
  ```

  Without these defines the app still records and saves evidence to the
  gallery; cloud upload and guardian links stay queued and retry automatically.
- **Cloud (email-only mode, optional):** deploy `shadow_backend/` (below) and
  build with `--dart-define=CLOUD_PROVISION_URL=https://<your-vercel-app>.vercel.app/api/provision`.
  Users then only enter an email in Cloud Backup and the app auto-connects.
- Debug APK: `flutter build apk --debug`. There is no release keystore in the
  repo, so production releases need your own signing config.

## Step-by-step: using the app

### First launch and app lock

1. **Splash** (logo, tagline) → **onboarding** screens.
2. Optionally set an **app lock**: PIN (4–6 digits) or password (6+ characters),
   with optional fingerprint unlock (`Secure SHADOW` screen). Credentials are
   hashed with a random salt on-device (iterated SHA-256) and never uploaded.
3. You land on the home shell with four tabs: **Home**, **Map**, **SOS**, **Profile**.
4. Every cold start with the lock on shows the lock screen first
   (PIN/password or fingerprint). Change or turn it off later in
   **Profile → Settings → App lock**, after entering the current credential.

### Set your SOS stop passwords

Do this before you ever need them — **Profile → Settings → SOS stop passwords**:

- **Safe password** — really stops/unlocks an SOS. Changing it later requires
  the current safe password.
- **Duress password** — must be different from the safe one. It shows a fake
  “SOS off” screen while the real SOS keeps recording in the background
  (for situations where an attacker is forcing you to stop the SOS).
- Both need 4+ characters. Tap the eye icon on either field to check what you
  typed before saving. **There is no recovery** if you forget them.

### Activate an SOS

1. Open the **SOS** tab, optionally type a message, tap **ACTIVATE**
   (location is captured automatically when available).
2. Guardians are alerted immediately (SMS + optional auto-dial; 112 is
   voice-only in India, so it is only texted when “Also text 112” is enabled).
3. Recording rotates into **10-minute segments**; the first segment is
   finalized quickly (5-minute timer) so guardians get a link early.
   Each finished segment is:
   1. published to the phone gallery under `Movies/SHADOW`
      (or `Music/SHADOW` for audio-only fallback) via Android MediaStore;
   2. uploaded to Supabase Storage (when cloud is configured);
   3. shared with guardians by SMS as a signed, view-only link + live location.
4. Upload/SMS failures are persisted in a local SQLite delivery queue and
   retried every 30 seconds by the background monitor and on app resume.
   The temporary staging copy is deleted only after gallery publish, upload,
   and guardian notification all succeed.
5. While active, the SOS tab shows the activation time, location, message,
   recording controls (start/stop & save, front/back camera flip), evidence
   delivery status, and guardian alert status.

### Complete or cancel an SOS (safe vs duress password)

1. Tap **Complete SOS** (or **Cancel SOS** below it).
2. If SOS passwords are set, a password pad opens — enter your password and
   tap **Continue**. Three wrong tries lock the pad for 30 seconds.
   (If no SOS passwords are set, completing/cancelling needs no password.)
3. **Safe password** → the SOS really ends: status is saved as completed/cancelled,
   recording is stopped and delivered, and you get an **SOS completed** panel
   with **Back to Home** (resets the state) or **New SOS**.
4. **Duress password** → a fake **“SOS turned off”** screen appears, but
   recording and alerts secretly continue in the background.
   **To reopen the password pad from that screen, tap the green shield
   icon three times** (quickly), then enter the safe password to truly stop.
5. If the app is closed mid-SOS, reopening restores the still-active SOS
   from the local database (including the fake-off state) instead of
   pretending nothing happened.

### Voice SOS

- Enroll your voiceprint and choose a safe word (SOS → Voice SOS).
- Saying the safe word **twice** in normal speech triggers an SOS with the
  same evidence pipeline — useful when you cannot touch the phone.
- Voice matching thresholds were calibrated on real device audio; work in a
  quiet-ish environment for best results.

### Guardians, fake call, and check-ins

- **Guardians:** add emergency contacts; they receive the SOS SMS, the
  recording link, low-battery warnings (with ETA to your destination pin when
  set), and high-risk-zone alerts. Alerts retry from the offline outbox when
  signal returns.
- **Fake call:** schedule a fake incoming call with a normal ringtone and
  suggested opening lines — useful for exiting uncomfortable situations.
- **Safety check-in:** set periodic check-ins while travelling. The on-device
  anomaly engine watches motion/location patterns; a missed check-in escalates
  to verification and can auto-trigger SOS when unanswered.

### Safe Map tab

The map combines live GPS, crime-risk data, and routing:

1. **Heatmap** (toggle with the blur icon, legend bottom-left): city-level
   risk cells from the IDW interpolator plus a state-level historical baseline
   (real NCRB 2017–2022 district data) underneath. Dark mode toggles tile style.
2. **Destination:** use the search bar (live suggestions), long-press anywhere
   on the map, or do nothing — by default it routes to the nearest “safe hub”
   (Bengaluru, Delhi, Mumbai, Hyderabad, Kolkata) and re-routes as you move.
3. **Routes:** up to 3 OSRM alternatives (profile follows detected travel mode:
   walking < 7 km/h, riding < 35 km/h, driving above) are scored against the
   risk grid — points are sampled every ~1 km and combined into a
   severity-weighted safety score (0–100). Options are ranked **safer first**
   (ties: lower maximum risk, then shorter duration) and listed as tappable
   rows (`R1/R2/R3` with score, distance, duration, max risk). The map fits
   the whole journey.
4. **Corridor monitoring:** while a route is active, your live position is
   compared with the planned route. Leaving the 120 m corridor, or entering a
   High/Critical risk zone, shows a banner on the status card
   (“Entered Critical risk zone … Zone: Critical”) and a snackbar alert
   (cooldown 20s per alert kind). The background high-risk zone monitor also
   warns guardians once per episode when you enter a High/Critical area.
5. **SOS button** (bottom-right FAB) jumps straight to the SOS tab.

### Settings and cloud backup

- Profile → Settings: app lock, SOS stop passwords, cloud backup/recordings,
  safety/travel preferences, and **Reset SHADOW** (clears onboarding and saved
  data — there is no account recovery for forgotten passwords, by design).
- **Cloud Backup / Cloud Recordings** screens (when configured): connect with
  email only (via the provision backend below) or with project defines, then
  browse/upload recordings. Uploads retry automatically when back online.

## Cloud backend setup

Full guide: [`shadow_backend/README.md`](shadow_backend/README.md). Summary:

1. Create a Supabase project; create a **private** bucket `sos-recordings`
   (or let the endpoint create it) and add the storage policies in
   `shadow_backend/sql/storage_policies.sql` (anon `INSERT` + `SELECT` on that
   bucket for signed view-only links).
2. Deploy `shadow_backend/` to Vercel and set env vars
   (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`,
   optional `SUPABASE_BUCKET` — see `shadow_backend/.env.example`).
   The **service-role key lives only on the server**; the endpoint returns
   just `{ supabaseUrl, anonKey, bucket, userId }`.
3. Build the app with
   `--dart-define=CLOUD_PROVISION_URL=https://<your-vercel-app>.vercel.app/api/provision`.
4. Test: `curl -X POST https://<your-vercel-app>.vercel.app/api/provision -H "Content-Type: application/json" -d '{"email":"test@example.com"}'`

## Architecture

```
UI (features/) ──► Singleton services ──► SQLite (sqflite) / Supabase / SMS / OSRM
```

Key parts (`shadow_app/lib/`):

- `app/` — GoRouter shell (Home/Map/SOS/Profile branches), routes, theme.
- `core/auth` — app-lock credential (salted iterated SHA-256), SOS safe/duress
  passwords, biometric unlock; `core/session` — onboarding/preferences.
- `data/` — SQLite database (`database_helper.dart`), models (SOS logs,
  activity log, recordings, outbox, cached risk data, users/guardians…).
- `features/sos` — `SosService` (phase state machine + duress fake-off),
  `RecordingService` (segmented audio/video, native service mode),
  `GuardianAlertService` (SMS/call + offline outbox), `RecordingDeliveryService`
  (gallery → cloud → guardian link), voiceprint DSP/service, low-battery alerts.
- `features/safety/risk` — `RiskDataStore` (IDW interpolator + per-city grid
  lookup), `RouteRiskService` (severity-weighted route scoring, hotspots),
  `CorridorMonitor` (off-route / risk-zone geofence), `HighRiskZoneMonitor`.
- `features/safety` — background `MonitorService`, anomaly engine, check-ins.
- `features/map` — `MapScreen` (flutter_map, search, OSRM routing, scoring UI),
  `HeatmapOverlay` (city + historical state layers), `HeatmapLegend`.

Background duties (Android foreground services, boot/resume receivers) keep
monitoring, outbox flushing, and evidence delivery alive while the UI is away.

## Bundled risk data

`shadow_app/assets/` bundles the offline risk model snapshots used by the map
and monitors:

| File | Contents |
| --- | --- |
| `risk_interpolator.json` | 117 city cells with 168 hour×day risk scores/levels for IDW interpolation at any location |
| `risk_grid.json` | 29 modeled cities × 24 hours × 7 days lookup |
| `historical_risk_grid.json` | State-level baseline, format v2 — real NCRB district data 2017–2022 (34 cells) |
| `labels.json`, `feature_names.json` | Class names/mappings and the 37-dim model feature layout |
| `shadow_risk_model.tflite` | On-device risk classifier (scaler baked in) |
| `logo.png` | App/splash logo master (see Development) |

## Development

```sh
cd shadow_app
flutter pub get
flutter analyze
flutter test            # full suite (24 test files)
flutter test test/sos_stop_password_test.dart   # example: single file
```

To replace the logo: overwrite `assets/logo.png` (keep it 1024×1024), then run
`python tool/generate_app_icons.py` (requires Pillow) to regenerate Android
(legacy + adaptive), iOS, macOS, web, and Windows icons. The splash screen
uses the same file, so no code change is needed.

Known build note: current builds print a non-blocking warning that the
`flutter_timezone` plugin applies the Kotlin Gradle Plugin — expect it to need
attention when upgrading Flutter’s built-in Kotlin support.

## Troubleshooting

- **SOS/clound uploads stuck?** Check Settings → Cloud Recordings and the
  delivery status on the SOS tab. Uploads queue locally and retry every 30s
  and on app resume; gallery copies are kept until delivery succeeds.
- **Location services off?** The map falls back to a default position and
  still routes to the nearest safe hub; guardian messages may lack a live fix.
- **Forgot app-lock or SOS passwords?** By design there is no recovery.
  Reset SHADOW in Settings (after unlocking) clears onboarding and saved data.
- **Map tiles/routes missing?** Tiles and OSRM/Nominatim need network access;
  the heatmap and risk scoring work fully offline from bundled assets.

## Security notes

- The Supabase **service-role key must never ship in the app** — it exists only
  as a server environment variable in `shadow_backend`. The app uses the
  public anon key (via `--dart-define` or provisioned config) with a private
  bucket and signed, view-only URLs for guardian links.
- App-lock and SOS passwords are stored only as salted, iterated hashes on
  the device. The duress password is intentionally covert — be aware anyone
  who learns the gesture (documented above) can reopen the pad from the fake
  screen, so treat this README accordingly if the repo goes public.
- Hardening TODOs (see backend README): rate limiting, CAPTCHA/app
  attestation, and CORS restriction on the provision endpoint.

## License

MIT — see [LICENSE](LICENSE). Copyright © 2026 Vatsalya06.
