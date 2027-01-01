// Drives ui/index.html in headless Edge over the DevTools protocol, against a scratch Hopover.ps1
// that Start-PageServer.ps1 starts with the API tests' stand-ins and a fixture Backup. Clicks only
// by the text a user sees, and fails on any script error the page throws. On a failure it saves a
// screenshot and the page's text to HOPOVER_PAGE_ARTIFACTS (default: hopover-page in the temp
// folder), and the server's side in <name>-server there: GET /api/state as state.json, every
// job's record and events, the copy markers, todo.json and the logs. Windows only; skipped where
// there's no Edge, except in CI, where that fails.
//   node --test tests/page/
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const edgePath = [
  process.env.HOPOVER_EDGE,
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
].find(p => p && fs.existsSync(p));
const skip = process.platform !== 'win32' ? 'the page test runs on Windows'
  : !edgePath && !process.env.CI ? 'no Microsoft Edge on this PC' : false;
const artifacts = process.env.HOPOVER_PAGE_ARTIFACTS || path.join(os.tmpdir(), 'hopover-page');
const PASSWORD = 'correct horse battery';
const sleep = ms => new Promise(r => setTimeout(r, ms));

let dir, server, edge, ws, msgId = 0;
const waiting = new Map();
const pageErrors = [];

// One DevTools command, answered, failed, or given up on after 30 seconds or when Edge goes.
function send(method, params = {}) {
  return new Promise((resolve, reject) => {
    const n = ++msgId;
    const timer = setTimeout(() => { waiting.delete(n); reject(new Error(`${method}: no answer in 30s`)); }, 30000);
    waiting.set(n, m => {
      clearTimeout(timer);
      if (m.error) reject(new Error(`${method}: ${m.error.message}`)); else resolve(m.result);
    });
    ws.send(JSON.stringify({ id: n, method, params }));
  });
}
async function js(expression) {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (r.exceptionDetails) throw new Error(`page script failed: ${r.exceptionDetails.exception?.description || r.exceptionDetails.text}`);
  return r.result.value;
}
const text = () => js('document.body.innerText');
// Waits for a condition the page can answer, or fails naming what it waited for. A question
// asked while the page loads can fail; it is asked again.
async function until(what, expression, ms = 30000) {
  let last = '';
  for (let t = 0; t < ms; t += 200) {
    try {
      if (await js(expression)) return;
    } catch (e) { last = ` (last: ${e.message})`; }
    await sleep(200);
  }
  assert.fail(`waited ${ms / 1000}s for ${what}${last}`);
}
const shows = s => `document.body.innerText.includes(${JSON.stringify(s)})`;
// Clicks the visible button whose text, or whose bold title (a home card), is exactly $label.
async function click(label) {
  const r = await js(`(() => {
    const want = ${JSON.stringify(label)};
    const b = [...document.querySelectorAll('button')].filter(b => b.offsetParent !== null && !b.disabled)
      .find(b => b.innerText.trim() === want || b.querySelector('strong')?.innerText.trim() === want);
    if (!b) return false;
    b.click();
    return true;
  })()`);
  assert.ok(r, `no button "${label}" to click`);
}
// Picks the row of a list (a Backup to restore) whose name is exactly $name.
async function pick(name) {
  const r = await js(`(() => {
    const row = [...document.querySelectorAll('.group-row')].filter(r => r.offsetParent !== null)
      .find(r => r.querySelector('.body > div')?.innerText.trim() === ${JSON.stringify(name)});
    if (!row) return false;
    row.click();
    return true;
  })()`);
  assert.ok(r, `no "${name}" to pick`);
}
// Types into the visible field with this accessible label.
async function type(label, value) {
  const r = await js(`(() => {
    const i = [...document.querySelectorAll('input')].find(i => i.offsetParent !== null && i.getAttribute('aria-label') === ${JSON.stringify(label)});
    if (!i) return false;
    i.value = ${JSON.stringify(value)};
    i.dispatchEvent(new Event('input', { bubbles: true }));
    return true;
  })()`);
  assert.ok(r, `no field "${label}" to type in`);
}
// Opens the page afresh: the same address again would only change its #, and not reload it.
async function home() {
  await send('Page.navigate', { url: 'about:blank' });
  await until('a blank page', `location.href === 'about:blank'`);
  await send('Page.navigate', { url: server.url });
  await until('the home page', shows('What would you like to do?'));
}

before(async () => {
  if (skip) return;
  assert.ok(edgePath, 'Microsoft Edge is needed in CI');
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'hopover-page-'));
  // Windows PowerShell 5.1, as a fresh install has it, without a PowerShell 7 module path.
  const env = { ...process.env };
  for (const k of Object.keys(env)) if (k.toLowerCase() === 'psmodulepath') delete env[k];
  // Started in the scratch folder, where any module cache 5.1 leaves is removed with it.
  const start = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    path.join(here, 'Start-PageServer.ps1'), '-Dir', dir], { env, cwd: dir, encoding: 'utf8', timeout: 180000 });
  const line = (start.stdout || '').trim().split(/\r?\n/).pop();
  assert.equal(start.status, 0, `Start-PageServer.ps1 failed:\n${start.stdout}\n${start.stderr}`);
  server = JSON.parse(line);

  // Edge picks a free port and writes it to DevToolsActivePort in its own profile, so this is
  // always this Edge and never another one on the PC.
  const profile = path.join(dir, 'edge');
  edge = spawn(edgePath, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    '--no-first-run', '--window-size=1200,1400', 'about:blank'], { stdio: 'ignore' });
  let target;
  for (let i = 0; i < 150 && !target; i++) {
    await sleep(200);
    try {
      const port = fs.readFileSync(path.join(profile, 'DevToolsActivePort'), 'utf8').split(/\r?\n/)[0];
      target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === 'page');
    } catch { /* not up yet */ }
  }
  assert.ok(target, 'headless Edge did not start');
  ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { ws.addEventListener('open', resolve); ws.addEventListener('error', reject); });
  // Edge gone: every command still waiting fails at once.
  ws.addEventListener('close', () => {
    for (const [n, answer] of waiting) { waiting.delete(n); answer({ error: { message: 'Edge closed the connection' } }); }
  });
  ws.addEventListener('message', e => {
    const m = JSON.parse(e.data);
    if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); }
    if (m.method === 'Runtime.exceptionThrown') pageErrors.push(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
    if (m.method === 'Runtime.consoleAPICalled' && m.params.type === 'error') pageErrors.push(m.params.args.map(a => a.value ?? a.description).join(' '));
    // The page never asks; a dialog would hang the test, so it is answered and counted.
    if (m.method === 'Page.javascriptDialogOpening') {
      pageErrors.push(`a dialog opened: ${m.params.message}`);
      send('Page.handleJavaScriptDialog', { accept: true });
    }
  });
  await send('Runtime.enable');
  await send('Page.enable');
}, { timeout: 240000 });

after(async () => {
  if (ws) { try { await send('Browser.close'); } catch { /* gone */ } ws.close(); }
  // Edge and every process it started, which would otherwise keep its profile locked.
  if (edge) spawnSync('taskkill', ['/PID', String(edge.pid), '/T', '/F'], { stdio: 'ignore' });
  if (server) {
    spawnSync('taskkill', ['/PID', String(server.pid), '/T', '/F'], { stdio: 'ignore' });
    spawnSync('reg', ['delete', server.runOnce.replace(/^HKCU:\\/, 'HKCU\\').replace(/\\RunOnce$/, ''), '/f'], { stdio: 'ignore' });
  }
  if (dir) {
    for (let i = 0; i < 10; i++) {
      try { fs.rmSync(dir, { recursive: true, force: true }); break; } catch { await sleep(500); }
    }
  }
}, { timeout: 60000 });

// The server's side of a failure: what GET /api/state answers, and every job's record and events,
// every copy's marker and the to-do list, from the scratch folders. Never the fixture Backup.
async function saveServerSide(name) {
  const out = path.join(artifacts, `${name}-server`);
  fs.mkdirSync(out, { recursive: true });
  try { fs.writeFileSync(path.join(out, 'state.json'), await js(`api('/api/state').then(r => r.text())`)); } catch { /* the page may be gone */ }
  const keep = new Set(['job.json', 'events.jsonl', '.hopover-unpacked.json', 'todo.json', 'restore-user.log', 'admin-steps.log']);
  const walk = (folder, rel) => {
    let entries = [];
    try { entries = fs.readdirSync(folder, { withFileTypes: true }); } catch { return; }
    for (const e of entries) {
      const full = path.join(folder, e.name);
      const here = rel ? `${rel}__${e.name}` : e.name;
      if (e.isDirectory()) { if (e.name !== 'data' && e.name !== 'extras') walk(full, here); }
      else if (keep.has(e.name)) fs.copyFileSync(full, path.join(out, here));
    }
  };
  walk(path.join(dir, 'appdata', 'Hopover'), '');
}

// Runs a flow; on a failure, saves what the page showed and the server's side, then fails with
// the reason.
async function flow(name, body) {
  pageErrors.length = 0;
  try {
    await body();
    assert.deepEqual(pageErrors.splice(0), [], 'the page threw');
  } catch (e) {
    try {
      fs.mkdirSync(artifacts, { recursive: true });
      const shot = await send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
      fs.writeFileSync(path.join(artifacts, `${name}.png`), Buffer.from(shot.data, 'base64'));
      fs.writeFileSync(path.join(artifacts, `${name}.txt`), await text());
      await saveServerSide(name);
    } catch { /* the reason below matters more */ }
    throw e;
  }
}

test('Choose polls only its own picker and keeps the folder on cancel or failure', { skip, timeout: 120000 }, () => flow('picker', async () => {
  await home();
  await click('Back up');
  await until('the suggested places', `document.querySelectorAll('.places button').length > 0`);
  const field = `document.querySelector('input[aria-label="Where to save it"]')`;
  await js(`(() => {
    const original = window.fetch;
    window.polls = 0;
    window.starts = [];
    window.fetch = async (url, options) => {
      if (url === '/api/pick-folder') {
        starts.push(JSON.parse(options.body).start);
        return Response.json({pending:'folder-' + starts.length}, {status:202});
      }
      if (url === '/api/pickers/folder-' + starts.length && options.headers['X-Token']) {
        polls++;
        if (polls === 1) return Response.json({pending:'folder-1'}, {status:202});
        if (polls === 4) return Response.json({error:'picker-missing'}, {status:404});
        return Response.json({picker:true, path:polls === 3 ? null : 'selected-' + polls});
      }
      return original(url, options);
    };
  })()`);
  for (const n of [2, 3, 4, 5]) {
    await click('Choose…');
    await until('picker finishes and allows retry', `window.polls === ${n} && [...document.querySelectorAll('button')].some(b => b.innerText.trim() === 'Choose…' && !b.disabled && b.offsetParent)`, 5000);
    assert.equal(await js(`${field}.value`), n === 5 ? 'selected-5' : 'selected-2');
  }
  assert.deepEqual(await js('window.starts.slice(1)'), ['selected-2', 'selected-2', 'selected-2']);
    await click('Choose…');
    await js(`${field}.value = 'typed while choosing'`);
    await until('the late choice arrives', 'window.polls === 6', 5000);
    assert.equal(await js(`${field}.value`), 'typed while choosing');
}));

test('Back up lists the suggested places in order, and a copy gets a field of its own', { skip, timeout: 240000 }, () => flow('back-up', async () => {
  await home();
  await click('Back up');
  await until('the suggested places', `document.querySelectorAll('.places button').length > 0`);
  const visiblePlaces = `[...document.querySelectorAll('.places button')].filter(b => b.offsetParent !== null).map(b => b.title)`;
  assert.deepEqual(await js(visiblePlaces), server.places, 'a USB stick, then the synced folder, then the other drive');
  assert.ok(await js(shows('saved in 4 GB pieces (FAT32)')), 'the FAT32 stick says it takes pieces');
  const copyField = `document.querySelector('input[aria-label="Where to save the copy"]').offsetParent !== null`;
  assert.equal(await js(copyField), false, 'no field for the copy before the box is ticked');
  await js(`(() => { const c = [...document.querySelectorAll('label.tick')].find(l => l.innerText.trim() === 'Also save a copy to').querySelector('input'); c.click(); return true; })()`);
  assert.equal(await js(copyField), true, 'a field for the copy once it is ticked');
  assert.deepEqual(await js(visiblePlaces), [...server.places, ...server.places], 'the copy offers the same places');
  await js(`[...document.querySelectorAll('.places button')].find(b => b.offsetParent !== null).click()`);
  assert.equal(await js(`document.querySelector('input[aria-label="Where to save it"]').value`), server.places[0], 'a place fills in Where to save it');
}));

test('Stop says which Backup stays while the second copy is running', { skip, timeout: 240000 }, () => flow('stop-copy', async () => {
  await home();
  // Hold a Back up at the two points where Stop has different consequences.
  await js(`(() => {
    const job = { id: 'fixture', kind: 'backup', name: 'Saved PC', status: 'running' };
    const details = { path: 'USB/Saved PC.hopover.7z.001', copyTo: 'Other' };
    const queue = [{ type: 'step-started', step: 'pack' }];
    window.finishPacking = () => queue.push({ type: 'step-finished', step: 'pack', ok: true, details }, { type: 'step-started', step: 'copy' });
    const fetchPage = window.fetch;
    window.fetch = (url, options) => {
      if (!url.startsWith('/api/jobs/fixture/')) return fetchPage(url, options);
      if (url.endsWith('/stop')) {
        job.status = 'stopped';
        queue.push({ type: 'job-finished', code: 'job-stopped', ok: false, details });
        return Promise.resolve(Response.json({ job }));
      }
      return Promise.resolve(Response.json({ job, events: queue.splice(0), next: 1 }));
    };
    followJob(job);
  })()`);
  await until('packing', shows('Packing and encrypting'));
  await click('Stop…');
  assert.ok(await js(shows("The Backup won't be made")));
  await js('window.finishPacking()');
  await until('copying', shows('Copying the Backup'));
  assert.equal(await js(shows("The Backup won't be made")), false);
  assert.ok(await js(shows('USB/Saved PC.hopover.7z.001')));
  assert.ok(await js(shows('second copy')));
  await click('Stop it');
  await until('stopped', shows('Stopped.'));
  assert.ok(await js(shows('USB/Saved PC.hopover.7z.001')));
  assert.ok(await js(shows('second copy')));
  assert.equal(await js(shows('No Backup was made')), false);
}));

test('Back up explains why Linux places are wiped and still accepts typing', { skip, timeout: 240000 }, () => flow('wiped-places', async () => {
  await home();
  // Give the shared page the Linux server's destinations, including a Dropbox on the system disk.
  await js(`(() => {
    const fetchPage = window.fetch;
    const places = [
      { path: '/mnt/data', kind: 'drive', wiped: true, wipeReason: 'system' },
      { path: '/mnt/old', kind: 'drive', wiped: true, wipeReason: 'marked' },
      { path: '/mnt/unidentified', kind: 'drive', wiped: true, wipeReason: 'unknown' },
      { path: '/home/me/Dropbox/Hopover Backups', kind: 'synced', service: 'dropbox', wiped: false }
    ];
    window.fetch = (url, options) => url === '/api/destinations'
      ? Promise.resolve(Response.json({ places })) : fetchPage(url, options);
  })()`);
  await click('Back up');
  await until('the Linux places', `document.querySelector('.places button[title="/mnt/data"]') !== null`);
  const places = await js(`[...document.querySelectorAll('.places button')].map(b => [b.disabled, b.textContent])`);
  assert.equal(places.length, 8, 'the same choices for the Backup and its second copy');
  assert.deepEqual(places.slice(4), places.slice(0, 4));
  assert.deepEqual(places.slice(0, 4).map(([disabled]) => disabled), [true, true, true, false]);
  assert.match(places[0][1], /a reinstall wipes this drive/);
  assert.match(places[1][1], /you said you'll wipe this/);
  assert.match(places[2][1], /can't tell whether this drive will survive/);
  assert.ok(await js(`(() => {
    const input = document.querySelector('input[aria-label="Where to save it"]');
    input.value = '/mnt/data';
    return !input.disabled && !input.readOnly && input.checkValidity();
  })()`));
}));

test('Back up warns only for selected Docker volumes of unknown size', { skip, timeout: 240000 }, () => flow('docker-room', async () => {
  await home();
  await click('Back up');
  await until('the Docker group', shows('Developer tools'));
  const warning = shows('The space estimate leaves out 1 Docker volume');
  assert.ok(await js(warning), 'the empty volume and measured volume both have sizes');
  await pick('Developer tools');
  await until('the warning to disappear', `!${warning}`);
  await pick('Developer tools');
  await until('the warning to return', warning);
}));

test('Back up explains missing Docker volumes and Wi-Fi networks until a fresh scan succeeds', { skip, timeout: 240000 }, () => flow('docker-warning', async () => {
  await home();
  await js(`(() => {
    const fetchPage = window.fetch;
    window.fetch = async (url, options) => {
      const response = await fetchPage(url, options);
      if (!url.includes('/events?since=')) return response;
      const batch = await response.json();
      if (batch.job.status === 'finished') {
        batch.events.unshift({type: 'message', step: 'extras', code: 'docker-volumes-left-out', details: {reason: 'stopped'}});
        batch.events.unshift({type: 'message', step: 'extras', code: 'wifi-export-failed'});
        window.fetch = fetchPage;
      }
      return new Response(JSON.stringify(batch));
    };
  })()`);
  await click('Back up');
  await until('the scan results', shows('Developer tools'));
  const warning = shows('Docker volumes were left out because Docker is not running.');
  assert.ok(await js(warning));
  assert.ok(await js(shows('Start Docker, then choose Look again.')));
  const wifiWarning = shows('Windows could not list all your saved Wi-Fi networks.');
  assert.ok(await js(wifiWarning));
  await click('Look again');
  await until('fresh scan results', `${shows('Developer tools')} && !${warning} && !${wifiWarning}`);
}));

test('Back up waits for the catalog and warns if it cannot show the estimate', { skip, timeout: 240000 }, () => flow('catalog-error', async () => {
  await home();
  // Hold only the catalog request, then simulate a connection failure.
  await js(`(() => {
    const fetchPage = window.fetch;
    window.fetch = (url, options) => url === '/api/data'
      ? new Promise((resolve, reject) => { window.failCatalog = () => reject(new Error('Catalog unavailable')); })
      : fetchPage(url, options);
  })()`);
  await click('Back up');
  await until('the catalog request', '!!window.failCatalog');
  const disabled = `[...document.querySelectorAll('button')].find(b => b.innerText.trim() === 'Back up' && b.offsetParent !== null).disabled`;
  assert.equal(await js(disabled), true);
  await js('window.failCatalog()');
  await until('the catalog error', shows('Catalog unavailable'));
  assert.ok(await js(shows('The space estimate may leave out Docker volumes')));
  assert.equal(await js(disabled), false);
}));

test('Customize from Back up goes back to Back up and saves as it goes', { skip, timeout: 240000 }, () => flow('customize', async () => {
  await home();
  await click('Back up');
  await until('the groups', `document.querySelectorAll('.group-row').length > 0`);
  await click('Customize…');
  await until('Customize', `document.getElementById('planView').style.display === '' && ${shows('How this works')}`);
  assert.equal(await js(`document.getElementById('btnBack').innerText.trim()`), 'Back to Back up');
  assert.equal(await js(`document.getElementById('btnSave').offsetParent === null`), true, 'no Save plan over Back up');
  assert.equal(await js(`document.getElementById('dirty').offsetParent === null`), true, 'no Unsaved changes over Back up');
  await click('Back to Back up');
  await until('Back up again', shows('Where to save it'));
}));

test('Restore opens the Backup, offers its choices, and restores from it without the password again', { skip, timeout: 240000 }, () => flow('restore', async () => {
  await home();
  await click('Restore');
  await until('the fixture Backup', shows('Fixture PC'));
  await pick('Fixture PC');
  await type('Password', PASSWORD);
  await click('Open');
  await until('the choices over the Backup', `${shows('is open. Choose what comes back')} && document.querySelectorAll('.group-row').length > 0`, 120000);
  await click('Customize…');
  await until('Customize over the Backup', `document.getElementById('planView').style.display === '' && ${shows('How this works')}`);
  assert.equal(await js(`document.getElementById('btnBack').innerText.trim()`), 'Back to Restore');
  await click('Back to Restore');
  await until('the choices again', shows('is open. Choose what comes back'));
  await click('Restore');
  // The #55 message ends the wait at once: the Restore never starts after it.
  await until('the Restore to finish', `${shows('Back to the start')} || ${shows('Choose the Backup to restore.')}`, 180000);
  const page = await text();
  assert.ok(!page.includes('Choose the Backup to restore.'), 'Restore after Open knew the open Backup (#55)');
  assert.equal(await js(`document.querySelectorAll('.error').length`), 0, `no error: ${page}`);
  assert.ok(page.includes('Restored from "Fixture PC".'), `the page says it restored: ${page}`);
  assert.ok(fs.existsSync(server.restored), 'the fixture app data came back');
}));

test('Manual apps stay actionable after deleting the unpacked copy', { skip }, () => flow('manual-apps', async () => {
  const root = path.join(dir, 'appdata', 'Hopover');
  const copy = path.join(root, 'restore', 'Manual');
  const file = path.join(copy, 'data', 'Installed-Apps-Catalog.md');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(path.join(copy, '.hopover-unpacked.json'), '{}');
  fs.writeFileSync(file, '## Not Available via winget');
  fs.writeFileSync(path.join(root, 'todo.json'), JSON.stringify({
    backup: { name: 'Manual', path: path.join(dir, 'Manual.7z') }, copy, copyBytes: 100,
    items: [
      { id: 'drivers', code: 'todo-drivers', done: true },
      { id: 'apps', code: 'todo-apps-by-hand', details: { file }, done: false },
    ],
  }));
  await home();
  await until('the local catalog', shows(file));
  await click("I'm done");
  await until('cleanup', shows('The unpacked copy has been deleted.'));
  assert.ok(!fs.existsSync(copy));
  const immediate = await text();
  await home();
  await until('the remaining task', shows('Still to do after your restore'));
  for (const page of [immediate, await text()]) {
    assert.ok(!page.includes(file), 'the instruction still points at the deleted file');
    assert.ok(page.includes('7-Zip') && page.includes('data\\Installed-Apps-Catalog.md'));
    assert.ok(page.includes('Not Available via winget'));
  }
}));


test("Check I'm ready opens on its first view", { skip, timeout: 240000 }, () => flow('ready', async () => {
  await home();
  await click("Check I'm ready");
  await until('its first view', shows('Hopover checks that the Backup will survive the wipe'));
}));

test('Check on Linux offers both copies, browses and marks whole disks by ID', { skip, timeout: 240000 }, () => flow('ready-linux', async () => {
  await home();
  await js(`(() => {
    const copies = ['/mnt/data/PC.7z', '/media/usb/PC.7z'];
    const drives = [
      { id: 'os', name: 'System SSD, 500 GB', system: true, wiped: true, removable: true },
      { id: 'data', name: 'Second SSD, 1 TB', volumes: [{ label: 'Work', folder: '/mnt/data', fileSystem: 'ext4' }] },
      { id: 'usb', name: 'Stick, 32 GB', removable: true }
    ];
    const view = { lastBackup: { copies, path: copies[0], made: '2026-11-02' }, drives,
      check: { ready: true, copies: [], checked: '2026-11-01', confirm: [],
        results: [{ status: 'info', rule: 'survives-wipe', code: 'unplug-drive', details: { drive: 'Stick, 32 GB' } }] } };
    const fetchPage = window.fetch;
    window.fetch = async (url, options) => {
      if (url === '/api/state') return Response.json({ os: 'linux' });
      if (url === '/api/backups') return Response.json({ backups: [] });
      if (url === '/api/ready') return Response.json(view);
      if (url === '/api/pick-file') return Response.json({ picker: false });
      if (url.startsWith('/api/browse?')) return Response.json({ folders: [], path: '/mnt/data',
        backups: [{ name: 'Spare', path: '/mnt/data/Spare.7z' }] });
      if (url === '/api/ready/drive') {
        const { id, wiped } = JSON.parse(options.body);
        drives.find(d => d.id === id).wiped = wiped;
        return Response.json(view);
      }
      return fetchPage(url, options);
    };
    return startHome();
  })()`);
  assert.doesNotMatch(await text(), /Check I'm ready come/);
  await click("Check I'm ready");
  await until('the second disk', shows('Second SSD, 1 TB'));
  assert.match(await text(), /Ready to wipe\./);
  assert.doesNotMatch(await text(), /null/);
  assert.match(await text(), /Work.*\/mnt\/data.*ext4/);
  assert.match(await text(), /Stick, 32 GB holds the Backup/);
  assert.doesNotMatch(await text(), /Windows' own drive/);
  const boxes = `[...document.querySelectorAll('.group-row input')].map(b => [b.disabled, b.checked])`;
  assert.deepEqual(await js(boxes), [[false, true], [false, true], [true, true], [false, false]]);
  await pick('Second SSD, 1 TB');
  await until('the saved mark', `(${boxes})[3].join() === 'false,true'`);
  await click('Choose file…');
  await until('the folder browser', shows('Spare'));
  assert.doesNotMatch(await text(), /Choose the Backup to restore/);
  await pick('Spare');
  assert.equal(await js(`document.querySelector('input[aria-label="Spare"]').checked`), true);
}));
