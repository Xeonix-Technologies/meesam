// Checks, before anything is deployed, that every wording a page asks for exists in every language
// (rule 1; the page error of 2 Dec 2026 was a wording asked for and not there). Plain Node, no packages.
//   1. every language file has the same keys as English, each a text;
//   2. the {placeholders} of a wording are the same in every language;
//   3. every key the code asks for with t("…") exists; a key built in part at run time, t(`a.${x}.b`), must
//      fit at least one wording; a key written inside a choice, t(ok ? "a.b" : "a.c"), is checked too.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, dirname, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..");
const dir = join(root, "packages", "i18n", "messages");
const flat = (o, p = "", out = new Map()) => {
  for (const [k, v] of Object.entries(o)) {
    const key = p ? `${p}.${k}` : k;
    if (v && typeof v === "object") flat(v, key, out); else out.set(key, v); // a list is walked by its positions
  }
  return out;
};
const langs = Object.fromEntries(readdirSync(dir).filter((f) => f.endsWith(".json")).map((f) => [f.replace(/\.json$/, ""), flat(JSON.parse(readFileSync(join(dir, f), "utf8")))]));
const en = langs.en;
const problems = [];
const holes = (s) => [...new Set([...String(s).matchAll(/\{([A-Za-z0-9_]+)\}/g)].map((m) => m[1]))].sort().join(",");

for (const [lang, m] of Object.entries(langs)) {
  for (const [k, v] of m) if (typeof v !== "string") problems.push(`${lang}.json: "${k}" is not a text`);
  if (lang === "en") continue;
  for (const k of en.keys()) if (!m.has(k)) problems.push(`${lang}.json: "${k}" is missing (it is in en.json)`);
  for (const k of m.keys()) if (!en.has(k)) problems.push(`en.json: "${k}" is missing (it is in ${lang}.json)`);
  for (const [k, v] of m) if (en.has(k) && typeof v === "string" && typeof en.get(k) === "string" && holes(v) !== holes(en.get(k))) problems.push(`${lang}.json: "${k}" has {${holes(v)}} where en.json has {${holes(en.get(k))}}`);
}

const files = [];
const walk = (d) => {
  for (const f of readdirSync(d)) {
    if (f === "node_modules" || f === ".next" || f === "dist" || f.startsWith(".")) continue;
    const p = join(d, f);
    if (statSync(p).isDirectory()) walk(p); else if (/\.(ts|tsx|mts)$/.test(f) && !f.endsWith(".d.ts")) files.push(p);
  }
};
for (const top of ["apps", "packages"]) walk(join(root, top));

const spaces = new Set([...en.keys()].map((k) => k.split(".")[0]));
const everywhere = (k) => Object.values(langs).every((m) => typeof m.get(k) === "string");
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
let asked = 0;
for (const file of files) {
  const src = readFileSync(file, "utf8");
  const where = (i) => `${relative(root, file)}:${src.slice(0, i).split("\n").length}`;
  for (const m of src.matchAll(/(?<![A-Za-z0-9_$.])t\(\s*/g)) {
    let i = m.index + m[0].length;
    const q = src[i];
    if (q === '"' || q === "'") {
      const end = src.indexOf(q, i + 1);
      const key = src.slice(i + 1, end);
      const after = src.slice(end + 1).match(/^\s*([,)])/);
      if (!after || !/^[A-Za-z0-9_.-]+$/.test(key)) continue; // "a." + x and the like: not a whole key
      asked++;
      if (!everywhere(key)) problems.push(`${where(m.index)}: t("${key}") has no wording in ${Object.entries(langs).filter(([, x]) => typeof x.get(key) !== "string").map(([l]) => l).join(", ")}`);
    } else if (q === "`") {
      // the template, with each ${…} (braces balanced) as "one or more parts"
      let j = i + 1, pat = "", ok = true;
      while (j < src.length && src[j] !== "`") {
        if (src[j] === "$" && src[j + 1] === "{") {
          let depth = 1; j += 2;
          while (j < src.length && depth > 0) { if (src[j] === "{") depth++; else if (src[j] === "}") depth--; else if (src[j] === "`") { ok = false; break; } j++; }
          if (!ok) break;
          pat += "[^]+?";
        } else { pat += esc(src[j]); j++; }
      }
      if (!ok) continue; // a template inside a template: not followed
      asked++;
      const re = new RegExp(`^${pat}$`);
      for (const [lang, x] of Object.entries(langs)) if (![...x.keys()].some((k) => re.test(k) && typeof x.get(k) === "string")) problems.push(`${where(m.index)}: t(\`${src.slice(i + 1, j)}\`) fits no wording in ${lang}`);
    } else {
      // a choice: the keys written inside the first argument
      let depth = 0, j = i;
      for (; j < src.length; j++) { const c = src[j]; if (c === "(" || c === "[" || c === "{") depth++; else if (c === ")" || c === "]" || c === "}") { if (depth === 0) break; depth--; } else if (c === "," && depth === 0) break; }
      for (const s of src.slice(i, j).matchAll(/["']([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_-]+)+)["']/g)) {
        if (!spaces.has(s[1].split(".")[0])) continue;
        asked++;
        if (!everywhere(s[1])) problems.push(`${where(m.index)}: "${s[1]}" (inside a choice) has no wording in every language`);
      }
    }
  }
}

if (problems.length) {
  console.error(`WORDINGS: ${problems.length} problem(s)\n` + problems.map((p) => `  - ${p}`).join("\n"));
  process.exit(1);
}
console.log(`ALL WORDINGS PRESENT: ${en.size} wordings in ${Object.keys(langs).length} languages, ${asked} places in the code checked`);
