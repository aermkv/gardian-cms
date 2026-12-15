# Gardian Website CMS

Copy, tokens and sitemap status for the new gardian.com, edited by the team and read by the website build.

- **App:** static page on GitHub Pages (`index.html`, `src/`). Sign-in is the same as the Load Diagram Tool and Trial Reports (emailed code or Microsoft).
- **Data:** the `cms` schema in the shared Supabase project. Who may edit is the `cms.editors` table (roles: admin, editor, viewer).
- **History:** written by database triggers on every change to copy, tokens, links and page status, with the editor's email and the time. Claude sessions and the site build identify themselves as `claude:<session>` / `build`.
- **Website build:** calls `cms.site_content()` (published copy only, no notes or history) and turns `{{token}}` references into text.
- **SEO tab:** redirects (editable, in the database), page titles & indexing (titles/descriptions are the pages' meta copy items), launch checklist (`data/reference.json`).
- **Reference tabs** (Assets, Legal, Styles) are `data/reference.json` in this repo.

## Database scripts (`supabase/`)
1. `001_cms_schema.sql`: tables, triggers, row-level security, first admin.
2. `002_cms_seed.sql`: content moved over from the CMS prototype (regenerate with `python3 make_seed.py`).
3. `003_cms_live.sql`: live updates (Realtime) and `cms.site_content()` for the build.
4. `004`–`005`: preview rebuild on save; every page's copy.
6. `006_cms_seo.sql`: SEO tab — `cms.redirects` (old ty-gard.com / shock-gard.com / gardian.com addresses → new pages, with history), index/sitemap switches on `cms.pages`, redirects in `cms.site_content()`. The website build writes them to `public/_redirects` (Netlify format).
7. `007_cms_publishes.sql`: History tab — `cms.publishes`, one row per build of the site, written by the website's Preview workflow through `cms.log_publish()` (optional shared secret: Vault `publish_log_secret` = GitHub secret `PUBLISH_LOG_SECRET`).

## Add an editor
```sql
insert into cms.editors (email, role) values ('name@gardian.com', 'editor')
  on conflict (email) do update set role = excluded.role;
```
They also need an account in the Supabase project (the same one the Load Diagram Tool uses).
