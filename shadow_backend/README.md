# SHADOW cloud provision backend

This tiny backend lets the app use **email only**. It holds Supabase admin secrets and returns only public storage config.

## What it does
- `POST /api/provision` with `{ "email": "user@example.com" }`
- Verifies/creates the Supabase Auth user (admin API, server-side)
- Ensures a private bucket exists (`sos-recordings`)
- Returns: `{ supabaseUrl, anonKey, bucket, userId }` (NO service role key)

## 1) Supabase setup (one-time)
1. Create Supabase project.
2. In Storage, create bucket `sos-recordings` (private) OR let endpoint create it.
3. In Storage Policies for `storage.objects` add:
   - INSERT for role `anon` on bucket `sos-recordings`
   - SELECT for role `anon` on bucket `sos-recordings`
   (needed for upload + signed view-only link)
4. Copy keys:
   - Project URL
   - `anon` public key
   - `service_role` key (server only)

SQL (Storage policies) is in `sql/storage_policies.sql`.

## 2) Deploy to Vercel (recommended, free/simple)
From `shadow_backend/`:

```bash
npm i -g vercel
vercel login
vercel
vercel env add SUPABASE_URL
vercel env add SUPABASE_SERVICE_ROLE_KEY
vercel env add SUPABASE_ANON_KEY
vercel env add SUPABASE_BUCKET   # optional, default sos-recordings
vercel --prod
```

Your endpoint becomes:
`https://<your-vercel-app>.vercel.app/api/provision`

## 3) Build the app to use the backend
```bash
cd shadow_app
flutter build apk --dart-define=CLOUD_PROVISION_URL=https://<your-vercel-app>.vercel.app/api/provision
```

After this, user enters only email in Cloud Backup and app auto-connects.

## 4) Test endpoint
```bash
curl -X POST https://<your-vercel-app>.vercel.app/api/provision \
  -H "Content-Type: application/json" \
  -d '{"email":"test@example.com"}'
```

## Security notes
- Never put `service_role` key in the Flutter app.
- Keep bucket private; app uses signed view-only URLs.
- For production hardening: add rate limiting, CAPTCHA/app attestation, and restrict CORS.
