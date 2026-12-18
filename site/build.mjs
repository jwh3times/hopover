// Builds the Hopover website into a folder that a Cloudflare Worker serves as static assets.
//
//   gh release view --repo jwh3times/hopover --json tagName,publishedAt,url,assets > release.json
//   node site/build.mjs --release release.json --out site/dist --site-url https://<the site's address>
//
// The site's address goes in its canonical and link-preview URLs. It has no default: a wrong one
// sends a shared link's preview to another site.
// The page (site/index.html) is a template: {{name}} placeholders take the latest release's version,
// its zip's address and size, and the release date, so the Download button fetches the zip itself
// with no script on the page and no call to GitHub's API. {{> name}} inlines site/partials/<name>.svg.
// Everything else in site/ is copied beside it, except this script, its tests, the partials, the
// Worker's config and the build folder.
// The build fails rather than publish a page with a placeholder left in it.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const REPO = 'https://github.com/jwh3times/hopover';
const SKIP = new Set(['build.mjs', 'build.test.mjs', 'index.html', 'partials', 'wrangler.jsonc', 'dist']);
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
  'October', 'November', 'December'];

const escape = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);

// The release the page offers, from `gh release view --json tagName,publishedAt,url,assets`.
export function readRelease(release) {
  const tag = String(release.tagName || '');
  const m = /^v(\d+\.\d+\.\d+)$/.exec(tag);
  if (!m) throw new Error(`release tag ${JSON.stringify(tag)} is not v<major>.<minor>.<build>`);
  const version = m[1];
  const name = `hopover-${version}.zip`;
  const zip = (release.assets || []).find(a => a.name === name);
  if (!zip) throw new Error(`release ${tag} has no ${name}`);
  const zipUrl = `${REPO}/releases/download/${tag}/${name}`;
  if (zip.url && zip.url !== zipUrl) throw new Error(`${name} is at ${zip.url}, not ${zipUrl}`);
  if (!(zip.size > 0)) throw new Error(`${name} has no size`);
  const when = new Date(release.publishedAt);
  if (Number.isNaN(when.getTime())) throw new Error(`release ${tag} has no publishedAt date`);
  return {
    version,
    zipName: name,
    zipUrl,
    zipSize: zip.size < 1e6 ? `${Math.max(1, Math.round(zip.size / 1e3))} KB` : `${(zip.size / 1e6).toFixed(1)} MB`,
    date: `${when.getUTCDate()} ${MONTHS[when.getUTCMonth()]} ${when.getUTCFullYear()}`,
    isoDate: when.toISOString().slice(0, 10),
    releaseUrl: `${REPO}/releases/tag/${tag}`
  };
}

// The page with every placeholder filled; throws on one it has no value for.
export function render(template, values, partials = {}) {
  const page = template
    .replace(/\{\{>\s*([a-z-]+)\s*\}\}/g, (_, name) => {
      if (!(name in partials)) throw new Error(`no partial ${name}`);
      return partials[name].trim();
    })
    .replace(/\{\{\s*([A-Za-z]+)\s*\}\}/g, (_, name) => {
      if (!(name in values)) throw new Error(`no value for {{${name}}}`);
      return escape(values[name]);
    });
  const left = page.match(/\{\{[^}]*\}\}/);
  if (left) throw new Error(`placeholder left in the page: ${left[0]}`);
  return page;
}

export function build({ release, out, siteUrl, src = HERE }) {
  if (!siteUrl) throw new Error('the site URL is required: the address the site is served at');
  if (!/^https:\/\/[a-z0-9.-]+(\/[^\s"'<>]*)?$/i.test(siteUrl)) throw new Error(`site URL ${siteUrl} is not an https:// address`);
  const values = { ...readRelease(release), siteUrl: siteUrl.replace(/\/$/, ''), repoUrl: REPO, year: new Date().getUTCFullYear() };
  const partialsDir = path.join(src, 'partials');
  const partials = Object.fromEntries(fs.readdirSync(partialsDir).filter(f => f.endsWith('.svg'))
    .map(f => [f.slice(0, -4), fs.readFileSync(path.join(partialsDir, f), 'utf8')]));
  const page = render(fs.readFileSync(path.join(src, 'index.html'), 'utf8'), values, partials);
  fs.rmSync(out, { recursive: true, force: true });
  fs.mkdirSync(out, { recursive: true });
  for (const entry of fs.readdirSync(src)) {
    if (SKIP.has(entry)) continue;
    fs.cpSync(path.join(src, entry), path.join(out, entry), { recursive: true });
  }
  fs.writeFileSync(path.join(out, 'index.html'), page);
  return values;
}

function args(argv) {
  const a = {};
  for (let i = 0; i < argv.length; i += 2) {
    if (!argv[i].startsWith('--') || argv[i + 1] === undefined) throw new Error(`usage: node site/build.mjs --release <release.json> --out <folder> --site-url <url>`);
    a[argv[i].slice(2)] = argv[i + 1];
  }
  if (!a.release || !a.out || !a['site-url']) throw new Error('--release, --out and --site-url are required');
  return a;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const a = args(process.argv.slice(2));
    const release = JSON.parse(fs.readFileSync(a.release, 'utf8'));
    const v = build({ release, out: a.out, siteUrl: a['site-url'] });
    console.log(`Built the site for Hopover ${v.version} (${v.zipName}, ${v.zipSize}, ${v.date}) in ${a.out}`);
  } catch (e) {
    console.error(`site/build.mjs: ${e.message}`);
    process.exit(1);
  }
}
