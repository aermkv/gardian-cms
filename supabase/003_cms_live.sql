-- Gardian Website CMS · 003: live updates in the CMS + read access for the website build

-- 1. Live updates: when one person saves, everyone with the CMS open sees it.
--    Realtime still respects row-level security, so only CMS editors/viewers receive changes.
alter publication supabase_realtime add table cms.pages, cms.tokens, cms.copy_docs, cms.copy_items, cms.history;

-- 2. What the website build reads: published copy only (no notes, no history, no editor emails).
--    It is the same text that appears on the public site, so the build needs no secret key.
create or replace function cms.site_content() returns jsonb
language sql stable security definer set search_path = cms, public as $$
  select jsonb_build_object(
    'generated_at', now(),
    'tokens', (select coalesce(jsonb_object_agg(id, value), '{}'::jsonb) from tokens),
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
                'doc', doc, 'section', section, 'item', item, 'text', text,
                'href', href, 'hidden', hidden) order by doc, sort), '[]'::jsonb) from copy_items),
    'pages', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'url', url, 'h1', h1, 'status', status) order by sort), '[]'::jsonb) from pages)
  );
$$;
revoke all on function cms.site_content() from public;
grant execute on function cms.site_content() to anon, authenticated;
grant execute on function cms.my_role() to authenticated;
