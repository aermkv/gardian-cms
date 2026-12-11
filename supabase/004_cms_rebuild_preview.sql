-- Gardian Website CMS · 004: rebuild the preview site whenever the CMS content changes.
-- Before running: store the GitHub token in Vault under the name github_preview_token
-- (Integrations → Vault → Add new secret).

create extension if not exists pg_net;

create or replace function cms.request_preview_build() returns trigger
language plpgsql security definer set search_path = cms, public as $$
declare tok text;
begin
  select decrypted_secret into tok from vault.decrypted_secrets where name = 'github_preview_token' limit 1;
  if tok is null then return null; end if;  -- no token yet: saving still works, nothing is rebuilt
  perform net.http_post(
    url := 'https://api.github.com/repos/aermkv/gardian-website/dispatches',
    body := jsonb_build_object('event_type', 'cms-updated', 'client_payload', jsonb_build_object('table', tg_table_name)),
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || tok,
      'Accept', 'application/vnd.github+json',
      'User-Agent', 'gardian-cms'
    )
  );
  return null;
end $$;

-- Once per save (statement), not once per row; the GitHub workflow drops older queued builds itself.
drop trigger if exists rebuild_preview on cms.copy_items;
drop trigger if exists rebuild_preview on cms.tokens;
create trigger rebuild_preview after insert or update or delete on cms.copy_items
  for each statement execute function cms.request_preview_build();
create trigger rebuild_preview after insert or update or delete on cms.tokens
  for each statement execute function cms.request_preview_build();

-- Check the last few calls (status 204 = GitHub accepted it):
-- select id, status_code, content, created from net._http_response order by id desc limit 5;
