-- Run in Supabase SQL editor (adjust bucket name if needed).
-- Required so app (anon key) can upload and generate signed view-only links.

insert into storage.buckets (id, name, public)
values ('sos-recordings', 'sos-recordings', false)
on conflict (id) do nothing;

drop policy if exists "shadow_anon_insert_sos" on storage.objects;
create policy "shadow_anon_insert_sos"
on storage.objects for insert to anon
with check (bucket_id = 'sos-recordings');

drop policy if exists "shadow_anon_select_sos" on storage.objects;
create policy "shadow_anon_select_sos"
on storage.objects for select to anon
using (bucket_id = 'sos-recordings');

-- Required by the app's "Manage cloud recordings" screen (delete to free
-- storage). Run this once in the Supabase SQL editor.
drop policy if exists "shadow_anon_delete_sos" on storage.objects;
create policy "shadow_anon_delete_sos"
on storage.objects for delete to anon
using (bucket_id = 'sos-recordings');
