-- Gardian Website CMS · schema (run once in the Supabase SQL editor, project ptjzayeynuesvcjrtunb)
-- Separate schema so it never touches the Load Diagram Tool or Trial Reports tables.

create schema if not exists cms;
grant usage on schema cms to anon, authenticated;

-- Who may edit. Add a row per colleague (email must match their Supabase sign-in).
create table cms.editors (
  email text primary key,
  name text,
  role text not null default 'editor' check (role in ('admin','editor','viewer')),
  added_at timestamptz not null default now()
);

create or replace function cms.my_role() returns text
language sql stable security definer set search_path = cms, public as $$
  select coalesce((select role from cms.editors where email = auth.jwt() ->> 'email'), 'none');
$$;

-- Sitemap
create table cms.pages (
  id text primary key,
  sort int not null default 0,
  "group" text not null,
  url text not null unique,
  h1 text not null,
  status text not null default 'not-started'
    check (status in ('built','in-progress','placeholder','not-started','remove')),
  status_source text not null default 'manual' check (status_source in ('manual','build')),
  note text,
  preview_url text,
  copy_doc text,
  updated_at timestamptz not null default now(),
  updated_by text
);

-- Tokens (Ditto-style components): the one place a product name or tagline is spelled
create table cms.tokens (
  id text primary key,
  key text not null,
  value text not null,
  kind text not null check (kind in ('brand','product','tool','tagline','label','link','legal')),
  note text,
  version int not null default 1,
  updated_at timestamptz not null default now(),
  updated_by text
);

-- Page copy, one row per item; text holds {{token-id}} references
create table cms.copy_items (
  id bigint generated always as identity primary key,
  doc text not null,            -- e.g. 'homepage', 'ty-gard'
  page_id text references cms.pages(id) on delete set null,
  section text not null,        -- section id, e.g. 'hero'
  section_label text not null,
  item text not null,           -- item id, e.g. 'heading'
  label text not null,
  text text not null default '',
  hidden boolean not null default false,   -- meta, alt text, interface labels
  is_link boolean not null default false,
  href text,
  sort int not null default 0,
  version int not null default 1,
  updated_at timestamptz not null default now(),
  updated_by text,
  unique (doc, section, item)
);

-- Version history, written by triggers (never by the app)
create table cms.history (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor text not null,          -- editor email, or 'claude:<session>' / 'build' for scripts
  kind text not null,           -- 'copy' | 'token' | 'page' | 'link'
  ref text not null,            -- 'doc/section/item', token id or page id
  target text not null,         -- human label
  before text,
  after text
);
create index on cms.history (ref, at desc);
create index on cms.history (at desc);

-- Scripts (Claude sessions, the build) identify themselves through this setting;
-- interactive edits fall back to the signed-in email.
create or replace function cms.actor() returns text
language sql stable as $$
  select coalesce(nullif(current_setting('cms.actor', true), ''), auth.jwt() ->> 'email', 'unknown');
$$;

create or replace function cms.log_copy() returns trigger
language plpgsql security definer set search_path = cms, public as $$
begin
  if tg_op = 'UPDATE' and new.text is distinct from old.text then
    new.version := old.version + 1; new.updated_at := now(); new.updated_by := cms.actor();
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'copy', new.doc||'/'||new.section||'/'||new.item,
              new.doc||' · '||new.section_label||' · '||new.label, old.text, new.text);
  end if;
  if tg_op = 'UPDATE' and new.href is distinct from old.href then
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'link', new.doc||'/'||new.section||'/'||new.item,
              new.doc||' · '||new.section_label||' · '||new.label||' · link', old.href, coalesce(new.href,'(removed)'));
  end if;
  if tg_op = 'INSERT' then
    new.updated_at := now(); new.updated_by := cms.actor();
  end if;
  return new;
end $$;
create trigger copy_items_log before insert or update on cms.copy_items
  for each row execute function cms.log_copy();

create or replace function cms.log_token() returns trigger
language plpgsql security definer set search_path = cms, public as $$
begin
  if tg_op = 'UPDATE' and new.value is distinct from old.value then
    new.version := old.version + 1; new.updated_at := now(); new.updated_by := cms.actor();
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'token', new.id, 'Token '||new.key, old.value, new.value);
  end if;
  return new;
end $$;
create trigger tokens_log before update on cms.tokens
  for each row execute function cms.log_token();

create or replace function cms.log_page() returns trigger
language plpgsql security definer set search_path = cms, public as $$
begin
  if new.status is distinct from old.status then
    new.updated_at := now(); new.updated_by := cms.actor();
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'page', new.id, new.url||' · status', old.status, new.status);
  end if;
  return new;
end $$;
create trigger pages_log before update on cms.pages
  for each row execute function cms.log_page();

-- Row security: editors read and write; viewers read; nobody else sees anything.
alter table cms.editors enable row level security;
alter table cms.pages enable row level security;
alter table cms.tokens enable row level security;
alter table cms.copy_items enable row level security;
alter table cms.history enable row level security;

create policy editors_self_read on cms.editors for select to authenticated
  using (email = auth.jwt() ->> 'email' or cms.my_role() = 'admin');
create policy editors_admin_write on cms.editors for all to authenticated
  using (cms.my_role() = 'admin') with check (cms.my_role() = 'admin');

do $$ declare t text; begin
  foreach t in array array['pages','tokens','copy_items'] loop
    execute format('create policy %I_read on cms.%I for select to authenticated using (cms.my_role() in (''admin'',''editor'',''viewer''))', t, t);
    execute format('create policy %I_write on cms.%I for all to authenticated using (cms.my_role() in (''admin'',''editor'')) with check (cms.my_role() in (''admin'',''editor''))', t, t);
  end loop;
end $$;
create policy history_read on cms.history for select to authenticated
  using (cms.my_role() in ('admin','editor','viewer'));

grant select, insert, update, delete on all tables in schema cms to authenticated;
grant usage on all sequences in schema cms to authenticated;

-- The site build reads with the service role (bypasses RLS); the CMS app uses the anon key + sign-in.

-- First admin: you.
insert into cms.editors (email, name, role) values ('aermakov@gardian.com', 'Anton Ermakov', 'admin')
  on conflict (email) do nothing;

-- Rebuild-on-save: after this runs, add a Database Webhook in the dashboard
-- (Database → Webhooks → Create): tables cms.copy_items, cms.tokens, cms.pages; events insert/update/delete;
-- type HTTP request, POST https://api.github.com/repos/aermkv/gardian-landing-page-preview/dispatches
-- headers: Authorization: Bearer <GitHub fine-grained token with "Contents: write" on that repo>,
--          Accept: application/vnd.github+json
-- body: {"event_type":"cms-updated"}
-- The GitHub Action in that repo listens for cms-updated, builds the site with the CMS content and deploys.
