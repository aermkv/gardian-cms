"""Turn seed.json (the CMS artifact's current content) into 002_cms_seed.sql."""
import json, re, sys
from pathlib import Path

here = Path(__file__).parent
d = json.loads((here / 'seed.json').read_text())
PREVIEW = 'https://aermkv.github.io/gardian-landing-page-preview'
HIDDEN = re.compile(r'^(title tag|meta description|image alt|hero alt|.*scene alt|skip link|home link label|menu|viewer labels|layer toggles|preview-link notice|accordion placeholder|demo notice|controls|status line|typing label|handoff spec|status|columns)$', re.I)
LINK = re.compile(r'^(link|links|cta|explore link|tech hub link|load planner link|contact link|homepage link|legal links|.* column)$', re.I)

def q(v):
    if v is None or v == '':
        return 'null'
    return "'" + str(v).replace("'", "''") + "'"

out = ["-- Gardian Website CMS · 002 seed: docs table + current content from the CMS prototype",
       "-- Safe to re-run: every insert updates the row if it exists.",
       "select set_config('cms.actor', 'claude:seed', false);", "",
       "create table if not exists cms.copy_docs (",
       "  id text primary key,",
       "  page_id text references cms.pages(id) on delete set null,",
       "  sort int not null default 0,",
       "  title text not null,",
       "  note text",
       ");",
       "alter table cms.copy_docs enable row level security;",
       "drop policy if exists copy_docs_read on cms.copy_docs;",
       "drop policy if exists copy_docs_write on cms.copy_docs;",
       "create policy copy_docs_read on cms.copy_docs for select to authenticated using (cms.my_role() in ('admin','editor','viewer'));",
       "create policy copy_docs_write on cms.copy_docs for all to authenticated using (cms.my_role() in ('admin','editor')) with check (cms.my_role() in ('admin','editor'));",
       "grant select, insert, update, delete on cms.copy_docs to authenticated;", ""]

rows = []
for p in d['pages']:
    pid, sort, grp, url, h1, status, note, prev, copy = p
    rows.append(f"({q(pid)},{sort},{q(grp)},{q(url)},{q(h1)},{q(status)},{q(note)},{q(PREVIEW + prev if prev else None)},{q(copy)})")
out.append('insert into cms.pages (id, sort, "group", url, h1, status, note, preview_url, copy_doc) values\n  ' + ',\n  '.join(rows) +
           '\non conflict (id) do update set sort=excluded.sort, "group"=excluded."group", url=excluded.url, h1=excluded.h1, status=excluded.status, note=excluded.note, preview_url=excluded.preview_url, copy_doc=excluded.copy_doc;\n')

rows = [f"({q(t[0])},{q(t[1])},{q(t[4])},{q(t[2])},{q(t[3])})" for t in d['tokens']]
out.append('insert into cms.tokens (id, key, value, kind, note) values\n  ' + ',\n  '.join(rows) +
           '\non conflict (id) do update set key=excluded.key, value=excluded.value, kind=excluded.kind, note=excluded.note;\n')

rows = [f"({q(doc[0])},{q(doc[1])},{doc[2]},{q(doc[3])},{q(doc[4])})" for doc in d['docs']]
out.append('insert into cms.copy_docs (id, page_id, sort, title, note) values\n  ' + ',\n  '.join(rows) +
           '\non conflict (id) do update set page_id=excluded.page_id, sort=excluded.sort, title=excluded.title, note=excluded.note;\n')

rows, n = [], 0
for doc, page, _s, _t, _n, sections in d['docs']:
    for si, (sid, slabel, items) in enumerate(sections):
        for ii, (iid, label, text) in enumerate(items):
            key = f'{doc}/{sid}/{iid}'
            href = d['links'].get(key)
            hidden = 'true' if HIDDEN.match(label) else 'false'
            link = 'true' if (href or LINK.match(label)) else 'false'
            rows.append(f"({q(doc)},{q(page)},{q(sid)},{q(slabel)},{q(iid)},{q(label)},'{text.replace(chr(39), chr(39)*2)}',{hidden},{link},{q(href)},{si * 100 + ii})")
            n += 1
out.append('insert into cms.copy_items (doc, page_id, section, section_label, item, label, text, hidden, is_link, href, sort) values\n  ' + ',\n  '.join(rows) +
           '\non conflict (doc, section, item) do update set page_id=excluded.page_id, section_label=excluded.section_label, label=excluded.label, text=excluded.text, hidden=excluded.hidden, is_link=excluded.is_link, href=excluded.href, sort=excluded.sort;\n')

out.append("-- Check: expect 64 pages, 48 tokens, 11 docs, %d items" % n)
out.append("select (select count(*) from cms.pages) pages, (select count(*) from cms.tokens) tokens, (select count(*) from cms.copy_docs) docs, (select count(*) from cms.copy_items) items;")
(here / '002_cms_seed.sql').write_text('\n'.join(out) + '\n')
print(len(d['pages']), 'pages', len(d['tokens']), 'tokens', len(d['docs']), 'docs', n, 'items')
