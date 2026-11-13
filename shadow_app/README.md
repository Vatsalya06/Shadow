# SHADOW safety app

Flutter client for the SHADOW personal-safety system: SOS with automatic
audio/video evidence, guardian alerts, safe-route risk map, check-ins, fake
calls and voice SOS.

## SOS evidence pipeline

During an active SOS, recording rotates into 10-minute segments. Each finished
segment is:

1. published to the public gallery under `Movies/SHADOW` (or `Music/SHADOW` for
   audio-only fallback) through Android MediaStore;
2. uploaded to Supabase Storage;
3. shared with guardians by SMS as a signed link plus the live location.

Upload and SMS failures are persisted in the local SQLite delivery queue and
retried every 30 seconds by `MonitorService` and on app resume. The temporary
staging copy is removed only after gallery publish, cloud upload and guardian
notification succeed.

## Cloud configuration

Create a **private** Supabase Storage bucket (default name `sos-recordings`)
and add a storage policy that allows the app's anon role to insert objects and
create signed URLs. Then run with:

```sh
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_ANON_KEY \
  --dart-define=SUPABASE_BUCKET=sos-recordings
```

Without these defines the app still records and saves to the gallery; cloud
upload and guardian links stay queued and are retried automatically. 112 is
voice-only in India: it receives an SMS only when "Also text 112" is enabled,
and the dial action remains the primary emergency path.

## Development

```sh
flutter pub get
flutter analyze
flutter test
```

