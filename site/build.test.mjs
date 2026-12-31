// Install first with npm ci --prefix site --ignore-scripts, then run node --test site/.
import { test } from 'node:test';
import { parse } from 'yaml';
import { execFileSync } from 'node:child_process';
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
    assert.deepEqual(fs.readdirSync(out).sort(), ['_headers', 'fonts', 'img', 'index.html', 'site.webmanifest', 'style.css']);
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
    fs.cpSync(import.meta.dirname, src, { recursive: true, filter: (f) => !['dist', 'node_modules', '.cloudflare'].includes(path.basename(f)) });
    fs.mkdirSync(path.join(src, 'node_modules'));
    fs.writeFileSync(path.join(src, 'private-tool.config.ts'), 'never publish this');
    const out = path.join(src, 'dist');
    build({ release: release(), out, siteUrl: 'https://hopover.example', src });
    build({ release: release(), out, siteUrl: 'https://hopover.example', src });
    assert.ok(fs.existsSync(path.join(out, 'index.html')));
    assert.ok(!fs.existsSync(path.join(out, 'dist')), 'the build folder is not copied into itself');
    assert.ok(!fs.existsSync(path.join(out, 'private-tool.config.ts')));
    assert.ok(!fs.existsSync(path.join(out, 'node_modules')));
  } finally {
    fs.rmSync(src, { recursive: true, force: true });
  }
});

test('cf builds and validates the rendered release as static assets without credentials', () => {
  const dir = scratch();
  try {
    for (const file of ['package.json', 'package-lock.json', 'cloudflare.config.ts', 'vite.config.mts', 'index.html']) {
      fs.copyFileSync(path.join(import.meta.dirname, file), path.join(dir, file));
    }
    fs.symlinkSync(path.join(import.meta.dirname, 'node_modules'), path.join(dir, 'node_modules'), 'junction');
    const out = path.join(dir, 'dist');
    build({ release: release(), out, siteUrl: 'https://hopover.example' });
    const env = { ...process.env };
    for (const key of Object.keys(env)) if (/^(CF_|CLOUDFLARE_)/i.test(key)) delete env[key];
    const cf = (...args) => execFileSync(process.execPath, ['node_modules/cf/bin/cf', ...args], { cwd: dir, env, timeout: 90000 });
    cf('build');
    cf('deploy', '--prebuilt', '--dry-run');
    const worker = path.join(dir, '.cloudflare', 'output', 'v1', 'workers', 'default');
    assert.deepEqual(fs.readdirSync(worker).sort(), ['assets', 'worker.config.json']);
    const config = JSON.parse(fs.readFileSync(path.join(worker, 'worker.config.json'), 'utf8'));
    assert.equal(config.name, 'hopover');
    assert.equal(config.workersDev, false);
    assert.equal(config.previewUrls, false);
    assert.deepEqual(config.domains, ['hopover.dev', 'www.hopover.dev']);
    assert.equal(config.assets.htmlHandling, 'auto-trailing-slash');
    assert.equal(config.entrypoint, undefined);
    assert.deepEqual(config.triggers ?? [], [], 'the static site needs no extra triggers');
    const assets = path.join(worker, 'assets');
    const page = fs.readFileSync(path.join(assets, 'index.html'), 'utf8');
    assert.match(page, /780 KB zip/);
    assert.match(page, /<time datetime="2026-12-16">16 December 2026<\/time>/);
    assert.deepEqual(fs.readFileSync(path.join(assets, '_headers')), fs.readFileSync(path.join(import.meta.dirname, '_headers')));
    const files = fs.readdirSync(out, { recursive: true }).sort();
    assert.deepEqual(fs.readdirSync(assets, { recursive: true }).sort(), files);
    for (const file of files) {
      if (fs.statSync(path.join(out, file)).isFile()) {
        assert.ok(fs.readFileSync(path.join(assets, file)).equals(fs.readFileSync(path.join(out, file))), file);
      }
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('only the final deployment receives the Cloudflare token after prebuilt validation', () => {
  const workflow = parse(fs.readFileSync(repoFile('.github/workflows/site.yml'), 'utf8'));
  assert.deepEqual(Object.keys(workflow.on).sort(), ['workflow_call', 'workflow_dispatch']);
  const { steps, environment, concurrency } = workflow.jobs.deploy;
  assert.equal(environment, 'site');
  assert.equal(concurrency.group, 'site-deploy');
  const deploy = steps.find(s => s.id === 'deploy');
  const load = steps.find(s => s.id === 'op');
  const render = steps.find(s => s.run?.includes('node site/build.mjs'));
  const validate = steps.find(s => s.run?.includes('deploy --prebuilt --dry-run'));
  assert.match(render.run, /--out site\/dist\b/);
  assert.doesNotMatch(render.run, /\|\s*tee/, 'report the renderer exit status directly');
  assert.ok(steps.indexOf(render) < steps.indexOf(validate));
  assert.equal(validate['working-directory'], 'site');
  assert.ok(validate && steps.indexOf(validate) < steps.indexOf(load));
  assert.ok(steps.indexOf(load) < steps.indexOf(deploy));
  assert.match(validate.run, /cf build\s+.*cf deploy --prebuilt --dry-run/);
  assert.equal(deploy.run.trim(), './node_modules/.bin/cf deploy --prebuilt');
  assert.equal(deploy['working-directory'], 'site');
  assert.equal(deploy.env.CLOUDFLARE_API_TOKEN, '${{ steps.op.outputs.CLOUDFLARE_API_TOKEN }}');
  assert.equal(deploy.env.CLOUDFLARE_ACCOUNT_ID, '${{ steps.op.outputs.CLOUDFLARE_ACCOUNT_ID }}');
  for (const step of [render, load, validate, deploy]) {
    assert.equal(step.if, "steps.secrets.outputs.ready == 'true'");
    assert.ok(!step['continue-on-error']);
  }
  assert.deepEqual(steps.filter(s => JSON.stringify(s).includes('steps.op.outputs')), [deploy]);
  assert.ok(!workflow.env && !workflow.jobs.deploy.env);
  assert.match(fs.readFileSync(repoFile('README.md'), 'utf8'), /\[Hopover's website\]\(https:\/\/hopover\.dev\)/);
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
