// The release GitHub App's private key, kept in 1Password's Hopover vault for release.yml.
//
//   node .github/release-app-key.mjs store <key.pem>   put a key GitHub gave you in the vault
//   node .github/release-app-key.mjs check             prove the stored key signs in as the App
//
// The vault holds the key on one line, its line breaks written as \n: 1password/load-secrets-action
// keeps a one-line field whole, and actions/create-github-app-token turns each \n back into a line
// break. The key passes from the file to `op` on standard input, and from `op` to the check in
// memory; nothing here prints it or puts it on a command line.
//
// `store` runs `op` as you, through your own 1Password sign-in (the service accounts that read the
// vault only read it). `check` runs `op` as it finds it, under OP_SERVICE_ACCOUNT_TOKEN when that is
// set, and asks GitHub which App the key signs in as, comparing it with the release environment's
// RELEASE_APP_CLIENT_ID (read with `gh`).
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

export const VAULT = 'Hopover';
export const ITEM = 'Release App';
export const REFERENCE = `op://${VAULT}/${ITEM}/credential`;
const REPO = 'jwh3times/hopover';

// A PEM private key, checked, on one line with its line breaks as \n.
export function oneLine(pem) {
  const text = pem.replace(/\r\n/g, '\n').trim();
  if (!/^-----BEGIN (RSA )?PRIVATE KEY-----\n[A-Za-z0-9+/=\n]+\n-----END (RSA )?PRIVATE KEY-----$/.test(text)) {
    throw new Error('not a PEM private key (a GitHub App key starts -----BEGIN RSA PRIVATE KEY-----)');
  }
  crypto.createPrivateKey(text); // throws on a damaged key
  return text.split('\n').join('\\n');
}

// The key as create-github-app-token reads it back.
export const fromOneLine = (line) => line.replace(/\\n/g, '\n');

// The item `op item create` reads on standard input: an API Credential with the key concealed.
export function itemJson(line) {
  return JSON.stringify({
    title: ITEM,
    category: 'API_CREDENTIAL',
    fields: [{ id: 'credential', type: 'CONCEALED', label: 'credential', value: line }]
  });
}

// The JWT a GitHub App signs to call the API as itself, for ten minutes at most.
export function appJwt(key, clientId, now = Math.floor(Date.now() / 1000)) {
  const part = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const body = `${part({ alg: 'RS256', typ: 'JWT' })}.${part({ iat: now - 60, exp: now + 540, iss: clientId })}`;
  return `${body}.${crypto.sign('RSA-SHA256', Buffer.from(body), key).toString('base64url')}`;
}

function op(args, input, env = process.env, stderr = 'inherit') {
  return execFileSync('op', args, { input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', stderr] });
}

function store(file) {
  if (!file) throw new Error('usage: node .github/release-app-key.mjs store <key.pem>');
  const line = oneLine(fs.readFileSync(file, 'utf8'));
  const asYou = { ...process.env };
  delete asYou.OP_SERVICE_ACCOUNT_TOKEN;
  let there = true;
  try {
    op(['item', 'get', ITEM, '--vault', VAULT, '--format', 'json'], '', asYou, 'ignore');
  } catch {
    there = false; // not there (or not signed in, which the create below reports)
  }
  if (there) throw new Error(`"${ITEM}" is already in the ${VAULT} vault: archive it in 1Password first, then store the new key`);
  op(['item', 'create', '--vault', VAULT, '--format', 'json', '-'], itemJson(line), asYou);
  console.log(`Stored the key as ${REFERENCE}. Run "node .github/release-app-key.mjs check" next.`);
}

async function check() {
  const key = crypto.createPrivateKey(fromOneLine(op(['read', '--no-newline', REFERENCE], '').trim()));
  const clientId = execFileSync('gh', ['variable', 'get', 'RELEASE_APP_CLIENT_ID', '--env', 'release', '--repo', REPO], { encoding: 'utf8' }).trim();
  const res = await fetch('https://api.github.com/app', {
    headers: { Authorization: `Bearer ${appJwt(key, clientId)}`, Accept: 'application/vnd.github+json', 'User-Agent': 'hopover-release-key-check' }
  });
  if (!res.ok) throw new Error(`GitHub refused the key for client ID ${clientId}: ${res.status} ${res.statusText}`);
  const app = await res.json();
  if (app.client_id !== clientId) throw new Error(`the key signs in as ${app.slug} (${app.client_id}), not ${clientId}`);
  console.log(`${REFERENCE} signs in as the App "${app.slug}" (client ID ${app.client_id}), the release environment's RELEASE_APP_CLIENT_ID.`);
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [command, file] = process.argv.slice(2);
  try {
    if (command === 'store') store(file);
    else if (command === 'check') await check();
    else throw new Error('usage: node .github/release-app-key.mjs store <key.pem> | check');
  } catch (e) {
    console.error(`release-app-key: ${e.message}`);
    process.exit(1);
  }
}
