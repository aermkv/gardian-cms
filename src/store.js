// Gardian Website CMS · data layer. Supabase project shared with the Load Diagram Tool and
// Trial Reports; everything lives in the `cms` schema behind row-level security
// (cms.editors decides who reads and writes). Version history is written by database
// triggers, never by this app, so it can't be skipped or faked from the browser.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.112.3";
import { SUPABASE_URL, SUPABASE_ANON_KEY } from "./config.js";

const sb = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
const cms = sb.schema("cms");
const cleanUrl = () => window.location.origin + window.location.pathname;
const fail = (r) => { if (r.error) throw new Error(r.error.message || String(r.error)); return r.data; };

function readRedirectError() {
  const hash = new URLSearchParams(window.location.hash.replace(/^#/, ""));
  const query = new URLSearchParams(window.location.search);
  const description = hash.get("error_description") || query.get("error_description");
  const code = hash.get("error_code") || query.get("error_code") || hash.get("error") || query.get("error");
  if (!description && !code) return null;
  window.history.replaceState(null, "", window.location.pathname);
  const text = `${code || ""} ${description || ""}`;
  if (/signup|not allowed/i.test(text)) return "This Microsoft account isn't registered in Gardian's tools. Ask Anton to add you.";
  if (/access_denied|cancel/i.test(text)) return "Microsoft sign-in was cancelled.";
  return `Microsoft sign-in didn't work${description ? `: ${description}` : "."} Try the email code instead.`;
}

// Shape the tables into what the page renders.
function shape(rows) {
  const pages = {}, tokens = {}, copy = {}, links = {};
  for (const p of rows.pages) pages[p.id] = { id: p.id, order: p.sort, group: p.group, url: p.url, h1: p.h1, status: p.status, statusSource: p.status_source, note: p.note || "", preview: p.preview_url || "", copy: p.copy_doc || "", updatedAt: p.updated_at, updatedBy: p.updated_by, seoIndex: p.seo_index !== false, seoSitemap: p.seo_sitemap !== false, seoNote: p.seo_note || "" };
  for (const t of rows.tokens) tokens[t.id] = { id: t.id, key: t.key, value: t.value, kind: t.kind, note: t.note || "", v: t.version, updatedAt: t.updated_at, updatedBy: t.updated_by };
  for (const d of rows.docs) copy[d.id] = { id: d.id, page: d.page_id, order: d.sort, title: d.title, note: d.note || "", sections: [] };
  for (const it of rows.items.sort((a, b) => a.sort - b.sort)) {
    const doc = copy[it.doc] || (copy[it.doc] = { id: it.doc, page: it.page_id, order: 999, title: it.doc, note: "", sections: [] });
    let s = doc.sections.find((x) => x.id === it.section);
    if (!s) doc.sections.push((s = { id: it.section, label: it.section_label, items: [] }));
    s.items.push({ id: it.item, label: it.label, text: it.text, hidden: it.hidden, link: it.is_link, onSite: it.on_site !== false, v: it.version, updatedAt: it.updated_at, updatedBy: it.updated_by });
    if (it.href) links[`${it.doc}/${it.section}/${it.item}`] = { key: `${it.doc}/${it.section}/${it.item}`, href: it.href };
  }
  const history = rows.history.map((h) => ({ id: h.id, ts: Date.parse(h.at), user: h.actor, kind: h.kind, target: h.target, before: h.before || "", after: h.after || "", ref: h.ref, page: h.ref.split("/")[0] }));
  const redirects = (rows.redirects || []).map((r) => ({ id: r.id, site: r.from_site, from: r.from_path, kind: r.kind, toPage: r.to_page || "", toUrl: r.to_url || "", code: r.code, decision: r.decision, note: r.note || "", order: r.sort, updatedAt: r.updated_at, updatedBy: r.updated_by }));
  const publishes = (rows.publishes || []).map((b) => ({ id: b.id, ts: Date.parse(b.at), runId: b.run_id, target: b.target, trigger: b.trigger, actor: b.actor || "", branch: b.branch || "", sha: b.commit_sha || "", message: b.commit_message || "", commits: b.commits || [], status: b.status, checks: b.checks || null, snapshot: b.cms_snapshot ? Date.parse(b.cms_snapshot) : null, runUrl: b.run_url || "", siteUrl: b.site_url || "" }));
  return { pages, tokens, copy, links, history, redirects, publishes };
}

async function loadAll() {
  const [pages, tokens, docs, items, history, redirects, publishes] = await Promise.all([
    cms.from("pages").select("*"),
    cms.from("tokens").select("*"),
    cms.from("copy_docs").select("*"),
    cms.from("copy_items").select("*"),
    cms.from("history").select("*").order("at", { ascending: false }).limit(500),
    cms.from("redirects").select("*"),
    cms.from("publishes").select("*").order("at", { ascending: false }).limit(200),
  ]);
  return shape({ pages: fail(pages), tokens: fail(tokens), docs: fail(docs), items: fail(items), history: fail(history), redirects: redirects.error ? [] : redirects.data, publishes: publishes.error ? [] : publishes.data });
}

const splitRef = (ref) => { const [doc, section, item] = ref.split("/"); return { doc, section, item }; };

export const store = {
  redirectError: readRedirectError(),
  onAuth(cb) { sb.auth.onAuthStateChange((_e, session) => cb(session)); },
  async sendCode(email) {
    const { error } = await sb.auth.signInWithOtp({ email, options: { emailRedirectTo: cleanUrl(), shouldCreateUser: false } });
    if (error) {
      if (/signups? not allowed|user not found/i.test(error.message)) throw new Error("This email isn't registered in Gardian's tools. Ask Anton to add you.");
      throw error;
    }
  },
  async verifyCode(email, token) { const { error } = await sb.auth.verifyOtp({ email, token, type: "email" }); if (error) throw error; },
  async signInMicrosoft() { const { error } = await sb.auth.signInWithOAuth({ provider: "azure", options: { scopes: "email", redirectTo: cleanUrl() } }); if (error) throw error; },
  async signOut() { await sb.auth.signOut(); },

  async me() {
    const { data } = await sb.auth.getUser();
    if (!data.user) return null;
    const role = fail(await cms.rpc("my_role"));
    return { email: data.user.email, role };
  },
  load: loadAll,

  // Reload on any change by anyone (Realtime; needs 003_cms_realtime.sql). Debounced.
  subscribe(onChange) {
    let t;
    const kick = () => { clearTimeout(t); t = setTimeout(onChange, 250); };
    const ch = sb.channel("cms-all");
    for (const table of ["pages", "tokens", "copy_items", "copy_docs", "history", "redirects", "publishes"]) ch.on("postgres_changes", { event: "*", schema: "cms", table }, kick);
    ch.subscribe();
    return () => sb.removeChannel(ch);
  },

  async setPageStatus(id, status) { fail(await cms.from("pages").update({ status, status_source: "manual" }).eq("id", id)); },
  async updateToken(id, patch) { fail(await cms.from("tokens").update(patch).eq("id", id)); },
  async createToken(row) { fail(await cms.from("tokens").insert(row)); },
  async setPageSeo(id, patch) { fail(await cms.from("pages").update(patch).eq("id", id)); },
  async updateRedirect(id, patch) { fail(await cms.from("redirects").update(patch).eq("id", id)); },
  async createRedirect(row) { fail(await cms.from("redirects").insert(row)); },
  async deleteRedirect(id) { fail(await cms.from("redirects").delete().eq("id", id)); },
  async updateItem(ref, patch) {
    const { doc, section, item } = splitRef(ref);
    fail(await cms.from("copy_items").update(patch).match({ doc, section, item }));
  },
};
