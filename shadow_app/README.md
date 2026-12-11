# SHADOW safety app

Flutter client for the SHADOW personal-safety system: SOS with automatic
audio/video evidence, guardian alerts, safe-route risk map, check-ins, fake
calls and voice SOS.

**Full project documentation** (setup, step-by-step usage, architecture,
cloud backend, development) lives in the repository root README:

👉 [`../README.md`](../README.md)

## Quick start

```sh
flutter pub get
flutter run      # add --dart-define=SUPABASE_URL=... for cloud features
flutter analyze
flutter test
```

Cloud storage uses a private Supabase bucket (`sos-recordings` by default).
Without cloud defines the app still records and saves evidence to the
gallery; uploads and guardian links stay queued and retry automatically.
See the root README’s “Cloud backend setup” section for details.
