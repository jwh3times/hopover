// Tests for site/build.mjs: node --test site/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { build, readRelease, render, REPO } from './build.mjs';

const release = (over = {}) => ({
  tagName: 'v1.2.3',
  publishedAt: '2026-12-16T08:36:57Z',
  url: `${REPO}/releases/tag/v1.2.3`,
  assets: [{ name: 'hopover-1.2.3.zip', size: 780003, url: `${REPO}/releases/download/v1.2.3/hopover-1.2.3.zip` }],
  ...over
});
const scratch = () => fs.mkdtempSync(path.join(os.tmpdir(), 'hopover-site-'));

test('reads the version, zip, size and date from the release', () => {
  const r = readRelease(release());
  assert.equal(r.version, '1.2.3');
  assert.equal(r.zipName, 'hopover-1.2.3.zip');
  assert.equal(r.zipUrl, `${REPO}/releases/download/v1.2.3/hopover-1.2.3.zip`);
  assert.equal(r.zipSize, '780 KB');
  assert.equal(r.date, '16 December 2026');
  assert.equal(r.isoDate, '2026-12-16');
  assert.equal(readRelease(release({ assets: [{ name: 'hopover-1.2.3.zip', size: 2_450_000 }] })).zipSize, '2.5 MB');
});

test('refuses a release it cannot offer', () => {
  assert.throws(() => readRelease(release({ tagName: 'v1.2' })), /not v<major>/);
  assert.throws(() => readRelease(release({ assets: [] })), /has no hopover-1\.2\.3\.zip/);
  assert.throws(() => readRelease(release({ assets: [{ name: 'hopover-1.2.3.zip', size: 1, url: 'https://example.com/x.zip' }] })), /not https:\/\/github\.com/);
  assert.throws(() => readRelease(release({ assets: [{ name: 'hopover-1.2.3.zip', size: 0 }] })), /no size/);
  assert.throws(() => readRelease(release({ publishedAt: undefined })), /no publishedAt/);
});

test('fills placeholders, escapes values and inlines partials', () => {
  assert.equal(render('<a href="{{ url }}">{{name}}</a>{{> mark}}', { url: 'a"b', name: '<x>' }, { mark: ' <svg/>\n' }),
    '<a href="a&#34;b">&#60;x&#62;</a><svg/>');
});

test('fails on a placeholder it has no value for, rather than publish it', () => {
  assert.throws(() => render('{{nope}}', {}), /no value for \{\{nope\}\}/);
  assert.throws(() => render('{{> nope}}', {}, {}), /no partial nope/);
  assert.throws(() => render('{{ not a name }}', {}), /placeholder left/);
});

test('builds the real page with the release in it and every local file it links to', () => {
  const out = scratch();
  try {
    build({ release: release(), out, siteUrl: 'https://hopover.example/' });
    const page = fs.readFileSync(path.join(out, 'index.html'), 'utf8');
    assert.doesNotMatch(page, /\{\{|\}\}/);
    assert.match(page, /href="https:\/\/github\.com\/jwh3times\/hopover\/releases\/download\/v1\.2\.3\/hopover-1\.2\.3\.zip"/);
    assert.match(page, /Download Hopover 1\.2\.3/);
    assert.match(page, /<meta property="og:image" content="https:\/\/hopover\.example\/img\/social-card\.png">/);
    assert.doesNotMatch(page, /<script/i, 'the page runs no script: _headers allows none');
    for (const [, ref] of page.matchAll(/(?:href|src)="(\/[^"#]*)"/g)) {
      const file = ref === '/' ? 'index.html' : ref.slice(1);
      assert.ok(fs.existsSync(path.join(out, file)), `${ref} is in the built site`);
    }
    const css = fs.readFileSync(path.join(out, 'style.css'), 'utf8');
    for (const [, ref] of css.matchAll(/url\("(\/[^"]+)"\)/g)) assert.ok(fs.existsSync(path.join(out, ref.slice(1))), `${ref} is in the built site`);
    for (const f of ['_headers', 'site.webmanifest', 'fonts/OFL-DMSans.txt', 'fonts/OFL-DMMono.txt']) assert.ok(fs.existsSync(path.join(out, f)), f);
    for (const f of ['build.mjs', 'build.test.mjs', 'partials', 'wrangler.jsonc']) assert.ok(!fs.existsSync(path.join(out, f)), `${f} stays out of the site`);
  } finally {
    fs.rmSync(out, { recursive: true, force: true });
  }
});

test('refuses a site URL that is missing or not https', () => {
  const out = path.join(os.tmpdir(), `hopover-site-never-${process.pid}`);
  assert.throws(() => build({ release: release(), out, siteUrl: 'http://hopover.example' }), /not an https:\/\//);
  assert.throws(() => build({ release: release(), out }), /site URL is required/);
  assert.throws(() => build({ release: release(), out, siteUrl: '' }), /site URL is required/);
  assert.ok(!fs.existsSync(out), 'nothing is built');
});

// The Worker serves site/dist: the workflow builds there, inside site/, so a second build must not
// copy the first one into itself.
test('builds into dist inside the site folder, again and again', () => {
  const src = scratch();
  try {
    fs.cpSync(import.meta.dirname, src, { recursive: true, filter: (f) => path.basename(f) !== 'dist' });
    const out = path.join(src, 'dist');
    build({ release: release(), out, siteUrl: 'https://hopover.example', src });
    build({ release: release(), out, siteUrl: 'https://hopover.example', src });
    assert.ok(fs.existsSync(path.join(out, 'index.html')));
    assert.ok(!fs.existsSync(path.join(out, 'dist')), 'the build folder is not copied into itself');
  } finally {
    fs.rmSync(src, { recursive: true, force: true });
  }
});

test('the Worker serves the folder the workflow builds, as static assets only', () => {
  const config = JSON.parse(fs.readFileSync(path.join(import.meta.dirname, 'wrangler.jsonc'), 'utf8')
    .split('\n').filter((line) => !/^\s*\/\//.test(line)).join('\n'));
  assert.equal(path.resolve(import.meta.dirname, config.assets.directory), path.join(import.meta.dirname, 'dist'));
  assert.equal(config.main, undefined, 'assets only: no Worker script');
  assert.equal(config.workers_dev, false, "workers.dev is off: the account's subdomain is personal");
  assert.equal(config.preview_urls, false);
  const domains = config.routes.filter((r) => r.custom_domain).map((r) => r.pattern);
  assert.deepEqual(domains, ['hopover.dev', 'www.hopover.dev']);
  assert.ok(config.routes.every((r) => r.custom_domain), 'only Custom Domains, no routes in front of another origin');
  const readme = fs.readFileSync(path.join(import.meta.dirname, '..', 'README.md'), 'utf8');
  assert.match(readme, /\[Hopover's website\]\(https:\/\/hopover\.dev\)/, "the README's Get Hopover links to the Worker's domain");
  const workflow = fs.readFileSync(path.join(import.meta.dirname, '..', '.github', 'workflows', 'site.yml'), 'utf8');
  assert.match(workflow, /node site\/build\.mjs [^\n]*--out site\/dist\b/);
  assert.match(workflow, /command: deploy --config site\/wrangler\.jsonc\b/);
});

// The mark's one source is ui/favicon.svg; the site keeps its own copies of it.
const repoFile = (f) => path.join(import.meta.dirname, '..', f);
const svgOf = (f) => fs.readFileSync(repoFile(f), 'utf8');
const hare = (svg, cls) => {
  const m = svg.match(new RegExp(`<path${cls ? `[^>]*class=['"]${cls}['"]` : ''}[^>]*\\sd=['"]([^'"]+)['"]`));
  assert.ok(m, `a hare path${cls ? ` of class ${cls}` : ''}`);
  return m[1].match(/[A-Za-z]|-?\d*\.?\d+/g);
};
const corner = (svg) => {
  const m = svg.match(/<rect[^>]*\swidth=['"]([\d.]+)['"][^>]*\srx=['"]([\d.]+)['"]/);
  assert.ok(m, 'a tile with a width and a corner');
  return Number(m[2]) / Number(m[1]);
};
const colours = (svg) =>
  [...svg.matchAll(/#([0-9a-f]{6}|[0-9a-f]{3})\b/gi)]
    .map(([, h]) => (h.length === 3 ? [...h].map((c) => c + c).join('') : h).toLowerCase())
    .sort();

test("the site's mark is ui/favicon.svg's: hare, tile corner and colours", () => {
  const source = svgOf('ui/favicon.svg');
  for (const [file, cls] of [['site/img/favicon.svg', ''], ['site/partials/lockup.svg', 'hare']]) {
    const copy = svgOf(file);
    assert.deepEqual(hare(copy, cls), hare(source, 'f'), `${file}'s hare`);
    assert.equal(corner(copy).toFixed(4), corner(source).toFixed(4), `${file}'s tile corner`);
  }
  assert.deepEqual(colours(svgOf('site/img/favicon.svg')), colours(source), 'favicon colours, light and dark');
});

test("the site's icon renders are ui/icons'", () => {
  for (const [site, ui] of [
    ['favicon.ico', 'favicon.ico'],
    ['apple-touch-icon.png', 'apple-touch-icon.png'],
    ['hopover-192.png', 'icon-192.png'],
    ['hopover-512.png', 'icon-512.png'],
    ['maskable.png', 'icon-maskable-512.png']
  ]) {
    assert.ok(fs.readFileSync(repoFile(`site/img/${site}`)).equals(fs.readFileSync(repoFile(`ui/icons/${ui}`))), `site/img/${site} is ui/icons/${ui}`);
  }
});
