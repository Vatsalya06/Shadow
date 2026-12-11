export default async function handler(req, res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, x-shadow-provision-secret');
  if (req.method === 'OPTIONS') return res.status(200).end();
  if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

  try {
    const requiredSecret = process.env.PROVISION_SECRET || '';
    if (requiredSecret) {
      const got = String(req.headers['x-shadow-provision-secret'] || '');
      if (got !== requiredSecret) return res.status(401).json({ error: 'Unauthorized' });
    }

    const body = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : (req.body || {});
    const email = String(body.email || '').trim().toLowerCase();
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return res.status(400).json({ error: 'Valid email is required' });
    }

    const SUPABASE_URL = (process.env.SUPABASE_URL || '')
      .trim()
      .replace(/\/+$/, '')
      .replace(/\/rest\/v1$/i, '');
    const SERVICE_ROLE = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();
    const ANON_KEY = (process.env.SUPABASE_ANON_KEY || '').trim();
    const BUCKET = (process.env.SUPABASE_BUCKET || 'sos-recordings').trim() || 'sos-recordings';

    if (!SUPABASE_URL || !SERVICE_ROLE || !ANON_KEY) {
      return res.status(500).json({ error: 'Server missing SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY/SUPABASE_ANON_KEY' });
    }

    const adminHeaders = {
      apikey: SERVICE_ROLE,
      Authorization: `Bearer ${SERVICE_ROLE}`,
      'Content-Type': 'application/json',
    };

    let userId = await findUserIdByEmail(SUPABASE_URL, adminHeaders, email);
    if (!userId) {
      const createRes = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
        method: 'POST',
        headers: adminHeaders,
        body: JSON.stringify({
          email,
          email_confirm: true,
          user_metadata: { app: 'shadow_safety', created_via: 'cloud_backup' },
        }),
      });
      if (createRes.ok) {
        const created = await createRes.json();
        userId = created?.id || '';
      } else {
        const text = await createRes.text();
        if (createRes.status === 422 || createRes.status === 400 || text.toLowerCase().includes('already')) {
          userId = await findUserIdByEmail(SUPABASE_URL, adminHeaders, email);
        }
        if (!userId) {
          return res.status(502).json({ error: `Failed to create/verify user: ${text}` });
        }
      }
    }

    await ensureBucket(SUPABASE_URL, adminHeaders, BUCKET);

    return res.status(200).json({
      ok: true,
      supabaseUrl: SUPABASE_URL,
      anonKey: ANON_KEY,
      bucket: BUCKET,
      userId,
      email,
    });
  } catch (err) {
    return res.status(500).json({ error: String(err?.message || err) });
  }
}

async function findUserIdByEmail(baseUrl, headers, email) {
  for (let page = 1; page <= 5; page++) {
    const r = await fetch(`${baseUrl}/auth/v1/admin/users?page=${page}&per_page=200`, { headers });
    if (!r.ok) return '';
    const data = await r.json();
    const users = Array.isArray(data?.users) ? data.users : (Array.isArray(data) ? data : []);
    const found = users.find((u) => String(u?.email || '').toLowerCase() === email);
    if (found?.id) return found.id;
    if (users.length < 200) break;
  }
  return '';
}

async function ensureBucket(baseUrl, headers, bucket) {
  const r = await fetch(`${baseUrl}/storage/v1/bucket`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ id: bucket, name: bucket, public: false, file_size_limit: 52428800 }),
  });
  if (r.ok) return;
  const text = (await r.text()).toLowerCase();
  if (r.status === 400 || r.status === 409 || text.includes('already exists') || text.includes('duplicate')) return;
  console.warn('ensureBucket warning:', r.status, text);
}
