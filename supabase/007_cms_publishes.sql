-- Gardian Website CMS · 007: History tab — a log of every build of the site (preview now, production later).
-- Each run of the website's "Preview" GitHub Action reports itself here as its last step: why it ran (a CMS save,
-- a code push, by hand), the commits it built, what the code-vs-CMS check found, and whether it published.
-- The CMS edits that went out with each build come from cms.history (between one build's CMS snapshot and the next).
-- Run once in the Supabase SQL editor. Safe to run again.

create table if not exists cms.publishes (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  run_id text unique,                          -- GitHub Actions run id (one row per run)
  target text not null default 'preview' check (target in ('preview','production')),
  trigger text not null check (trigger in ('cms','push','manual')),
  actor text,                                  -- GitHub user for pushes and manual runs
  branch text,
  commit_sha text,
  commit_message text,
  commits jsonb not null default '[]'::jsonb,  -- [{sha, message, author, url}] in a push
  status text not null check (status in ('published','no-change','failed','conflict')),
  checks jsonb,                                -- the code-vs-CMS check: {editorEdits, codeChanges, newItems, conflicts}
  cms_snapshot timestamptz,                    -- when the build pulled the CMS copy
  run_url text,
  site_url text
);
create index if not exists publishes_at on cms.publishes (at desc);

alter table cms.publishes enable row level security;
drop policy if exists publishes_read on cms.publishes;
create policy publishes_read on cms.publishes for select to authenticated using (cms.my_role() in ('admin','editor','viewer'));
grant select on cms.publishes to authenticated;

do $$ begin
  alter publication supabase_realtime add table cms.publishes;
exception when duplicate_object then null; end $$;

-- The build calls this with the public key. If a secret named publish_log_secret is in Vault, the call must carry
-- it (add the same value as the GitHub secret PUBLISH_LOG_SECRET on aermkv/gardian-website); without one in Vault,
-- any call is accepted, which is fine while the log is only informational.
create or replace function cms.log_publish(payload jsonb, secret text default null) returns bigint
language plpgsql security definer set search_path = cms, public as $$
declare expected text; new_id bigint;
begin
  begin
    select decrypted_secret into expected from vault.decrypted_secrets where name = 'publish_log_secret' limit 1;
  exception when others then expected := null; end;
  if expected is not null and secret is distinct from expected then
    raise exception 'log_publish: wrong secret';
  end if;
  insert into publishes (run_id, target, trigger, actor, branch, commit_sha, commit_message, commits, status, checks, cms_snapshot, run_url, site_url)
  values (
    left(payload->>'run_id', 40),
    coalesce(payload->>'target', 'preview'),
    payload->>'trigger',
    left(payload->>'actor', 100),
    left(payload->>'branch', 100),
    left(payload->>'commit_sha', 40),
    left(payload->>'commit_message', 2000),
    coalesce(payload->'commits', '[]'::jsonb),
    payload->>'status',
    payload->'checks',
    nullif(payload->>'cms_snapshot', '')::timestamptz,
    left(payload->>'run_url', 300),
    left(payload->>'site_url', 300)
  )
  on conflict (run_id) do update set status = excluded.status, checks = excluded.checks, at = now()
  returning id into new_id;
  return new_id;
end $$;
revoke all on function cms.log_publish(jsonb, text) from public;
grant execute on function cms.log_publish(jsonb, text) to anon, authenticated;

select count(*) as publishes_logged from cms.publishes;
