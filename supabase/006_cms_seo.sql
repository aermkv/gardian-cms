-- Gardian Website CMS · 006: SEO tab — redirects from the old sites, and SEO settings per sitemap page.
-- Run once in the Supabase SQL editor. Safe to run again (nothing is duplicated, edited rows are kept).
select set_config('cms.actor', 'claude:seo-setup', false);

-- ---- 1. SEO settings on each sitemap page ------------------------------------------------------------------
-- Title and meta description are not stored here: they are the page's copy items <doc>/meta/title and
-- <doc>/meta/description, edited in the Copy tab, so there is one place for them.
alter table cms.pages add column if not exists seo_index boolean not null default true;    -- false: noindex
alter table cms.pages add column if not exists seo_sitemap boolean not null default true;  -- listed in sitemap.xml
alter table cms.pages add column if not exists seo_note text;

update cms.pages set seo_index = false, seo_sitemap = false where id in ('404', 'about') and seo_sitemap;

-- The Ty-Gard Products tab (Overview took /products/ty-gard/ on 2026-12-14)
insert into cms.pages (id, sort, "group", url, h1, status, note, preview_url)
select 'ty-gard-products', p.sort, 'Ty-Gard', '/products/ty-gard/products/', 'Ty-Gard Products', 'built',
       'Products tab (formerly Portfolio); the Overview tab is /products/ty-gard/.',
       'https://aermkv.github.io/gardian-landing-page-preview/products/ty-gard/products/'
  from cms.pages p where p.id = 'ty-gard'
on conflict (id) do nothing;

-- ---- 2. Redirects ---------------------------------------------------------------------------------------------
create table if not exists cms.redirects (
  id bigint generated always as identity primary key,
  from_site text not null,                 -- 'gardian.com', 'ty-gard.com', 'shock-gard.com'
  from_path text not null,                 -- '/how-to-use/', or a pattern ending in * ('/wp-content/uploads/*')
  kind text not null default 'page' check (kind in ('page','post','file','pattern')),
  to_page text references cms.pages(id) on delete set null,   -- a sitemap page …
  to_url text,                             -- … or any other address (a file, an anchor, an external page)
  code int not null default 301 check (code in (301, 302, 410)),   -- 410 = retired on purpose
  decision text not null default 'proposed' check (decision in ('proposed','approved')),
  note text,
  sort int not null default 0,
  updated_at timestamptz not null default now(),
  updated_by text,
  unique (from_site, from_path)
);

create or replace function cms.log_redirect() returns trigger
language plpgsql security definer set search_path = cms, public as $$
declare
  t_old text := case when tg_op = 'INSERT' then null
                     else case when old.code = 410 then 'retired (410)' else coalesce(old.to_page, old.to_url, '(no target)') end || ' · ' || old.decision end;
  t_new text := case when new.code = 410 then 'retired (410)' else coalesce(new.to_page, new.to_url, '(no target)') end || ' · ' || new.decision;
begin
  new.updated_at := now(); new.updated_by := cms.actor();
  if tg_op = 'INSERT' or t_old is distinct from t_new or new.note is distinct from old.note then
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'redirect', 'redirect:' || new.from_site || new.from_path,
              new.from_site || new.from_path || ' · redirect', t_old, t_new || coalesce(' · ' || new.note, ''));
  end if;
  return new;
end $$;
drop trigger if exists redirects_log on cms.redirects;
create trigger redirects_log before insert or update on cms.redirects
  for each row execute function cms.log_redirect();

create or replace function cms.log_redirect_delete() returns trigger
language plpgsql security definer set search_path = cms, public as $$
begin
  insert into history (actor, kind, ref, target, before, after)
    values (cms.actor(), 'redirect', 'redirect:' || old.from_site || old.from_path,
            old.from_site || old.from_path || ' · redirect', coalesce(old.to_page, old.to_url, ''), '(removed)');
  return old;
end $$;
drop trigger if exists redirects_log_delete on cms.redirects;
create trigger redirects_log_delete after delete on cms.redirects
  for each row execute function cms.log_redirect_delete();

-- page SEO switches go in the history too
create or replace function cms.log_page() returns trigger
language plpgsql security definer set search_path = cms, public as $$
begin
  if new.status is distinct from old.status then
    new.updated_at := now(); new.updated_by := cms.actor();
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'page', new.id, new.url||' · status', old.status, new.status);
  end if;
  if new.seo_index is distinct from old.seo_index or new.seo_sitemap is distinct from old.seo_sitemap then
    new.updated_at := now(); new.updated_by := cms.actor();
    insert into history (actor, kind, ref, target, before, after)
      values (cms.actor(), 'page', new.id, new.url||' · SEO',
              case when old.seo_index then 'index' else 'noindex' end || ', ' || case when old.seo_sitemap then 'in sitemap' else 'not in sitemap' end,
              case when new.seo_index then 'index' else 'noindex' end || ', ' || case when new.seo_sitemap then 'in sitemap' else 'not in sitemap' end);
  end if;
  return new;
end $$;

alter table cms.redirects enable row level security;
drop policy if exists redirects_read on cms.redirects;
drop policy if exists redirects_write on cms.redirects;
create policy redirects_read on cms.redirects for select to authenticated using (cms.my_role() in ('admin','editor','viewer'));
create policy redirects_write on cms.redirects for all to authenticated using (cms.my_role() in ('admin','editor')) with check (cms.my_role() in ('admin','editor'));
grant select, insert, update, delete on cms.redirects to authenticated;

do $$ begin
  alter publication supabase_realtime add table cms.redirects;
exception when duplicate_object then null; end $$;

-- a redirect saved in the CMS rebuilds the preview like a copy edit (004)
drop trigger if exists rebuild_preview on cms.redirects;
create trigger rebuild_preview after insert or update or delete on cms.redirects
  for each statement execute function cms.request_preview_build();

-- ---- 3. What the website build reads: + redirects and the SEO switches ---------------------------------------
create or replace function cms.site_content() returns jsonb
language sql stable security definer set search_path = cms, public as $$
  select jsonb_build_object(
    'generated_at', now(),
    'tokens', (select coalesce(jsonb_object_agg(id, value), '{}'::jsonb) from tokens),
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
                'doc', doc, 'section', section, 'item', item, 'text', text,
                'href', href, 'hidden', hidden) order by doc, sort), '[]'::jsonb) from copy_items),
    'pages', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'url', url, 'h1', h1, 'status', status,
                'index', seo_index, 'sitemap', seo_sitemap) order by sort), '[]'::jsonb) from pages),
    'redirects', (select coalesce(jsonb_agg(jsonb_build_object(
                'site', r.from_site, 'from', r.from_path, 'code', r.code,
                'to', case when r.code = 410 then null else coalesce(p.url, r.to_url) end,
                'approved', r.decision = 'approved') order by r.from_site, r.sort, r.from_path), '[]'::jsonb)
              from redirects r left join pages p on p.id = r.to_page)
  );
$$;

-- ---- 4. The redirect map, first draft (Claude, 2026-12-15) ---------------------------------------------------
-- Every page and file the three WordPress sites list (WordPress page/post/media lists and shock-gard.com's
-- sitemap). All rows start as "proposed"; approve them in the SEO tab. Rows already in the table are kept.
insert into cms.redirects (from_site, from_path, kind, to_page, to_url, code, note, sort) values
  -- gardian.com (the same domain as the new site)
  ('gardian.com', '/', 'page', 'home', null, 301, 'Same address on the new site: nothing to redirect, listed for completeness.', 1),
  ('gardian.com', '/about-us/', 'page', 'about-story', null, 301, null, 2),
  ('gardian.com', '/team/', 'page', 'about-team', null, 301, 'Old page title: Leadership.', 3),
  ('gardian.com', '/news/', 'page', 'about-news', null, 301, null, 4),
  ('gardian.com', '/2024/06/14/ty-gard-and-shock-gard-partner-with-somera-private-equity-and-e2p-to-form-gardian-holdings-to-fuel-the-companys-next-phase-of-growth/', 'post', 'about-news', null, 301,
     'The Somera / Gardian Holdings announcement. Best kept as its own article under News once articles exist; until then, News.', 5),
  ('gardian.com', '/contact-us/', 'page', 'contact', null, 301, null, 6),
  ('gardian.com', '/quality/', 'page', 'compliance', null, 301, 'Check: the old Quality page may be about quality systems rather than approvals; if so it needs its own home.', 7),
  ('gardian.com', '/sample-page/', 'page', null, null, 410, 'WordPress placeholder page.', 8),
  ('gardian.com', '/wp-content/uploads/*', 'pattern', null, null, 410, 'Old site images and stock video (67 files). Retired unless Search Console shows links to them.', 99),
  -- ty-gard.com (applies once ty-gard.com forwards to gardian.com)
  ('ty-gard.com', '/', 'page', 'ty-gard', null, 301, null, 1),
  ('ty-gard.com', '/products/', 'page', 'ty-gard-products', null, 301, null, 2),
  ('ty-gard.com', '/how-to-use/', 'page', 'ty-gard-how-to-use', null, 301, null, 3),
  ('ty-gard.com', '/loading-guide/', 'page', 'ty-gard-load-planner', null, 301, null, 4),
  ('ty-gard.com', '/custom-diagram/', 'page', 'ty-gard-load-planner', null, 301, 'The custom load diagram request.', 5),
  ('ty-gard.com', '/see-results/', 'page', 'case-studies', null, 301, null, 6),
  ('ty-gard.com', '/gallery/', 'page', 'gallery', null, 301, null, 7),
  ('ty-gard.com', '/contact/', 'page', 'contact', null, 301, null, 8),
  ('ty-gard.com', '/wp-content/uploads/2018/10/Ty-Gard-DS-brochure-web.pdf', 'file', 'downloads', null, 301,
     'The site links this brochure directly. Better: keep the PDF at a fixed address on the new site and point here.', 20),
  ('ty-gard.com', '/wp-content/uploads/2018/07/Ty-Gard-DS-brochure-web.pdf', 'file', 'downloads', null, 301, 'Older copy of the same brochure.', 21),
  ('ty-gard.com', '/wp-content/uploads/2018/10/mail_10005280.pdf', 'file', 'downloads', null, 301, 'Check what this PDF is before launch.', 22),
  ('ty-gard.com', '/wp-content/uploads/2018/08/Animation-Ty-Gard-07-05-2018.mp4', 'file', 'videos', null, 301, null, 23),
  ('ty-gard.com', '/wp-content/uploads/2018/08/Animation-Ty-Patch-07-05-2018.mp4', 'file', 'videos', null, 301, null, 24),
  ('ty-gard.com', '/wp-content/uploads/2018/07/Ty-Gard-TOOLS.mp4', 'file', 'ty-gard-tools', null, 301, null, 25),
  ('ty-gard.com', '/*', 'pattern', 'ty-gard', null, 301, 'Anything else on ty-gard.com (images, old links) lands on Ty-Gard.', 99),
  -- shock-gard.com (applies once shock-gard.com forwards to gardian.com)
  ('shock-gard.com', '/', 'page', 'shock-gard', null, 301, null, 1),
  ('shock-gard.com', '/product/', 'page', 'shock-gard', null, 301, null, 2),
  ('shock-gard.com', '/how-it-works/', 'page', 'shock-gard-how-it-works', null, 301, null, 3),
  ('shock-gard.com', '/how-its-made/', 'page', 'shock-gard-how-its-made', null, 301, null, 4),
  ('shock-gard.com', '/sustainability/', 'page', 'sustainability', null, 301, 'The new Sustainability page grew out of this one; the Shock-Gard Circular Economy tab is the alternative.', 5),
  ('shock-gard.com', '/loadplans/', 'page', 'load-planner', null, 301, null, 6),
  ('shock-gard.com', '/contact-us/', 'page', 'contact', null, 301, null, 7),
  ('shock-gard.com', '/hello-world/', 'post', null, null, 410, 'WordPress placeholder post.', 8),
  ('shock-gard.com', '/category/uncategorized/', 'page', null, null, 410, 'WordPress placeholder category.', 9),
  ('shock-gard.com', '/wp-content/uploads/2022/08/Atlas-Smartrac.pdf', 'file', 'downloads', null, 301, 'Check what this is and whether it should stay public.', 20),
  ('shock-gard.com', '/wp-content/uploads/2022/08/DIMS4896.pdf', 'file', 'downloads', null, 301, 'Check what this is and whether it should stay public.', 21),
  ('shock-gard.com', '/wp-content/uploads/2022/08/DIMS36108.pdf', 'file', 'downloads', null, 301, 'Check what this is and whether it should stay public.', 22),
  ('shock-gard.com', '/wp-content/uploads/2022/08/Viewbook-Engineering_Technology.pdf', 'file', 'downloads', null, 301, 'Check what this is and whether it should stay public.', 23),
  ('shock-gard.com', '/*', 'pattern', 'shock-gard', null, 301, 'Anything else on shock-gard.com lands on Shock-Gard.', 99)
on conflict (from_site, from_path) do nothing;

select from_site, count(*) from cms.redirects group by 1 order by 1;
