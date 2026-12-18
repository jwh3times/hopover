// Tests for .github/release-app-key.mjs: node --test .github/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { appJwt, fromOneLine, itemJson, oneLine, REFERENCE } from './release-app-key.mjs';

// A GitHub App key is PKCS#1 RSA, 2048 bits, as GitHub generates it.
const { privateKey, publicKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const pem = privateKey.export({ type: 'pkcs1', format: 'pem' });

test('writes the key on one line that create-github-app-token reads back whole', () => {
  const line = oneLine(pem.replace(/\n/g, '\r\n'));
  assert.ok(!/[\r\n]/.test(line), 'one line');
  assert.equal(fromOneLine(line), pem.trim());
  assert.ok(crypto.createPrivateKey(fromOneLine(line)).equals(privateKey));
  assert.equal(fromOneLine(oneLine(privateKey.export({ type: 'pkcs8', format: 'pem' }))).split('\n')[0], '-----BEGIN PRIVATE KEY-----');
});

test('refuses what is not a private key', () => {
  assert.throws(() => oneLine(publicKey.export({ type: 'spki', format: 'pem' })), /not a PEM private key/);
  assert.throws(() => oneLine('hello'), /not a PEM private key/);
  const cut = pem.trim().split('\n');
  cut.splice(3, 2);
  assert.throws(() => oneLine(cut.join('\n')));
});

test('makes the item the reference names, with the key concealed', () => {
  const item = JSON.parse(itemJson(oneLine(pem)));
  assert.equal(REFERENCE, 'op://Hopover/Release App/credential');
  assert.equal(item.title, 'Release App');
  assert.equal(item.category, 'API_CREDENTIAL');
  assert.deepEqual(item.fields.map((f) => [f.id, f.type, f.label]), [['credential', 'CONCEALED', 'credential']]);
  assert.equal(fromOneLine(item.fields[0].value), pem.trim());
});

test('signs a JWT GitHub accepts from the App: RS256, issued by the client ID, under ten minutes', () => {
  const now = 1_800_000_000;
  const [head, body, sig] = appJwt(privateKey, 'Iv23example', now).split('.');
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'RS256', typ: 'JWT' });
  const claims = JSON.parse(Buffer.from(body, 'base64url'));
  assert.equal(claims.iss, 'Iv23example');
  assert.ok(claims.iat < now && claims.exp > now && claims.exp - claims.iat <= 600);
  assert.ok(crypto.verify('RSA-SHA256', Buffer.from(`${head}.${body}`), publicKey, Buffer.from(sig, 'base64url')));
});
