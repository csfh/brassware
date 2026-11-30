// Checks the built site (run `npm test`, which builds first) against the repository itself. The addons are read here again,
// independently of src/lib/addons.ts, so the page cannot agree with a bug in the reader.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import os from 'node:os';

const www = path.resolve(import.meta.dirname, '..');
const root = path.resolve(www, '..');
const dist = path.join(www, 'dist');
const page = (...parts) => fs.readFileSync(path.join(dist, ...parts), 'utf8');

function addonsInRepo() {
  const found = [];
  for (const pkg of fs.readdirSync(root)) {
    const dir = path.join(root, pkg);
    if (pkg.startsWith('.') || !fs.statSync(dir).isDirectory()) continue;
    for (const folder of fs.readdirSync(dir)) {
      const toc = path.join(dir, folder, `${folder}.toc`);
      if (!fs.existsSync(toc)) continue;
      const text = fs.readFileSync(toc, 'utf8');
      const get = (key) => (text.match(new RegExp(`^## ${key}:[ \\t]*(.*?)[ \\t]*$`, 'm')) ?? [])[1] ?? '';
      found.push({ pkg, folder, title: get('Title'), version: get('Version'), released: fs.existsSync(path.join(dir, 'secwrap.toml')) });
    }
  }
  return found;
}

const addons = addonsInRepo();

test('the repository has addons to list (so the other tests mean something)', () => {
  assert.ok(addons.length >= 7, `found ${addons.length}`);
});

test('the front page lists every addon with its version', () => {
  const html = page('index.html');
  for (const a of addons) {
    assert.ok(html.includes(a.title), `${a.title} is listed`);
    assert.ok(html.includes(a.version), `${a.title} ${a.version}`);
  }
});

test('only addons with a signed release get an install command, and each of them does', () => {
  const html = page('index.html') + page('install', 'index.html');
  for (const a of addons) {
    const command = `wam use csfh/brassware:${a.pkg}`;
    assert.equal(html.includes(command), a.released, `${command}: shown only when released`);
  }
});

const group = (fingerprint) => fingerprint.match(/.{1,4}/g).join(' ');

test('the install page shows the key fingerprint, grouped as wam prints it, and where the key is', () => {
  const html = page('install', 'index.html');
  assert.ok(html.includes(group('83120AC689D4B8408E1FD9CD10B192B51F0201B8')));
  assert.ok(html.includes('https://brassware.csfh.dev/.well-known/secwrap/key.asc'));
});

test('the fingerprint on the page is the fingerprint of the key the site serves', (t) => {
  // the page states the fingerprint by hand, so check it against the key itself (needs gpg; skipped without it)
  const gpg = spawnSync('gpg', ['--show-keys', '--with-colons', path.join(www, 'public', '.well-known', 'secwrap', 'key.asc')], { encoding: 'utf8' });
  if (gpg.error || gpg.status !== 0) return t.skip('gpg is not available');
  const primary = gpg.stdout.split('\n').find((line) => line.startsWith('fpr:')).split(':')[9];
  assert.ok(page('install', 'index.html').includes(group(primary)), `the page must show ${group(primary)}`);
});

// The publisher key is pinned here by hash. It is the key wam asks users to trust, so changing it must be a deliberate act:
// when the key is rotated, update public/.well-known/secwrap/key.asc, this hash, and the fingerprint on the install page.
const KEY_SHA256 = 'c308e483e20adb0b8f29042f65a72c953cd692cc9e90c2c012b5cc2b07c369b4';

test('the publisher key is served at its URL, exactly as published, and is public only', () => {
  const served = fs.readFileSync(path.join(dist, '.well-known', 'secwrap', 'key.asc'));
  assert.equal(createHash('sha256').update(served).digest('hex'), KEY_SHA256);
  const text = served.toString('utf8');
  assert.ok(text.startsWith('-----BEGIN PGP PUBLIC KEY BLOCK-----'));
  assert.ok(text.endsWith('-----END PGP PUBLIC KEY BLOCK-----\n'));
  assert.ok(!text.includes('PRIVATE'));
});

test('every page has a title, a language and a main landmark', () => {
  for (const file of [['index.html'], ['install', 'index.html']]) {
    const html = page(...file);
    assert.match(html, /<html lang="en"/);
    assert.match(html, /<title>[^<]+<\/title>/);
    assert.match(html, /<main/);
  }
});

test('with no signed release anywhere, the site offers no install command at all', () => {
  const fake = fs.mkdtempSync(path.join(os.tmpdir(), 'www-norelease-'));
  fs.mkdirSync(path.join(fake, 'a', 'A'), { recursive: true });
  fs.writeFileSync(path.join(fake, 'a', 'A', 'A.toc'), '## Title: Alpha\n## Version: 0.1.0\n## Notes: Not released.\n');
  const out = path.join(fake, 'out');
  const build = spawnSync('npx', ['astro', 'build', '--outDir', out, '--silent'], { cwd: www, env: { ...process.env, BRASSWARE_REPO_ROOT: fake }, encoding: 'utf8' });
  assert.equal(build.status, 0, build.stderr);
  const install = fs.readFileSync(path.join(out, 'install', 'index.html'), 'utf8');
  const front = fs.readFileSync(path.join(out, 'index.html'), 'utf8');
  assert.ok(!install.includes('wam use csfh/brassware:'), 'no install command on the install page');
  assert.ok(!front.includes('wam use csfh/brassware:'), 'none on the front page');
  assert.ok(install.includes('No addon has a signed release yet'));
  assert.ok(front.includes('Alpha') && front.includes('not released yet'));
});

test('with a signed release, that addon (and only that one) gets its install command', () => {
  const fake = fs.mkdtempSync(path.join(os.tmpdir(), 'www-release-'));
  for (const [pkg, title] of [['alpha', 'Alpha'], ['beta', 'Beta']]) {
    fs.mkdirSync(path.join(fake, pkg, title), { recursive: true });
    fs.writeFileSync(path.join(fake, pkg, title, `${title}.toc`), `## Title: ${title}\n## Version: 0.1.0\n## Notes: A test addon.\n`);
  }
  fs.writeFileSync(path.join(fake, 'alpha', 'secwrap.toml'), 'format = 1\n');
  const out = path.join(fake, 'out');
  const build = spawnSync('npx', ['astro', 'build', '--outDir', out, '--silent'], { cwd: www, env: { ...process.env, BRASSWARE_REPO_ROOT: fake }, encoding: 'utf8' });
  assert.equal(build.status, 0, build.stderr);
  const install = fs.readFileSync(path.join(out, 'install', 'index.html'), 'utf8');
  const front = fs.readFileSync(path.join(out, 'index.html'), 'utf8');
  assert.ok(install.includes('wam use csfh/brassware:alpha'), 'the released addon has its command on the install page');
  assert.ok(front.includes('wam use csfh/brassware:alpha'), 'and on the front page');
  assert.ok(!install.includes('csfh/brassware:beta') && !front.includes('csfh/brassware:beta'), 'the unreleased one has none');
  assert.ok(front.includes('Beta') && front.includes('not released yet'));
});

test('the install page says no token is needed and where the archives come from, and no longer calls the repository private', () => {
  const html = page('install', 'index.html');
  assert.ok(!/currently private/i.test(html) && !html.includes('GITHUB_TOKEN'), 'no talk of a private repository or a token');
  assert.ok(html.includes('needs no token'), 'it says no token is needed');
  assert.ok(html.includes('downloads the archive from this site'), 'and that the archive comes from this site');
});
