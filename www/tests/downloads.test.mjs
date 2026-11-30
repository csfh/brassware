// The published wam downloads: the reader against made-up version folders, and the built pages and manifest against a made-up
// site (WWW_PUBLIC_DIR), so that real files land in dist and every link and checksum can be followed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';

const www = path.resolve(import.meta.dirname, '..');
const { readReleases, parseSums, platformOf, manifest } = await import('../src/lib/releases.ts');
const sha = (data) => createHash('sha256').update(data).digest('hex');

/** A made-up public/ with the given versions: { '0.1.0': { signed: true, files: ['x86_64-linux.tar.gz', ...] } }. */
function site(versions) {
  const pub = fs.mkdtempSync(path.join(os.tmpdir(), 'www-dl-'));
  for (const [version, { signed = true, files = [], missing = [] }] of Object.entries(versions)) {
    const dir = path.join(pub, 'downloads', 'wam', version);
    fs.mkdirSync(dir, { recursive: true });
    const sums = [];
    for (const suffix of files) {
      const name = `wam-${version}-${suffix}`;
      const content = `binary ${version} ${suffix}`;
      fs.writeFileSync(path.join(dir, name), content);
      sums.push(`${sha(content)}  ${name}`);
    }
    for (const suffix of missing) sums.push(`${sha('x')}  wam-${version}-${suffix}`);
    fs.writeFileSync(path.join(dir, 'SHA256SUMS'), sums.join('\n') + '\n');
    if (signed) fs.writeFileSync(path.join(dir, 'SHA256SUMS.asc'), '-----BEGIN PGP SIGNATURE-----\nfake\n-----END PGP SIGNATURE-----\n');
    fs.writeFileSync(path.join(dir, 'BUILD-INFO.txt'), `wam ${version}\n`);
  }
  return pub;
}

function build(pub) {
  const out = path.join(pub, '..', path.basename(pub) + '-dist');
  const result = spawnSync('npx', ['astro', 'build', '--outDir', out, '--silent'], {
    cwd: www,
    env: { ...process.env, WWW_PUBLIC_DIR: pub },
    encoding: 'utf8',
  });
  assert.equal(result.status, 0, result.stderr);
  return out;
}

test('sha256sum lines are parsed, and other lines are ignored', () => {
  const a = 'a'.repeat(64);
  const sums = parseSums(`${a}  wam-0.1.0-x86_64-linux.tar.gz\n${'b'.repeat(64)} *wam-0.1.0-x86_64-windows.zip\nnot a sum line\n${'c'.repeat(10)}  short\n`);
  assert.deepEqual([...sums], [['wam-0.1.0-x86_64-linux.tar.gz', a], ['wam-0.1.0-x86_64-windows.zip', 'b'.repeat(64)]]);
});

test('platforms are named from the file name', () => {
  assert.equal(platformOf('wam-0.1.0-x86_64-linux.tar.gz', '0.1.0'), 'Linux (x86_64)');
  assert.equal(platformOf('wam-0.1.0-aarch64-linux.tar.gz', '0.1.0'), 'Linux (arm64)');
  assert.equal(platformOf('wam-0.1.0-x86_64-windows.zip', '0.1.0'), 'Windows (x86_64)');
  assert.equal(platformOf('wam-0.1.0-riscv64-linux.tar.gz', '0.1.0'), 'riscv64-linux', 'an unknown platform is named by its file');
});

test('versions come newest first, compared as numbers (0.10.0 is later than 0.9.0)', () => {
  const pub = site({ '0.9.0': { files: ['x86_64-linux.tar.gz'] }, '0.10.0': { files: ['x86_64-linux.tar.gz'] }, '0.2.1': { files: ['x86_64-linux.tar.gz'] } });
  assert.deepEqual(readReleases(path.join(pub, 'downloads', 'wam')).map((r) => r.version), ['0.10.0', '0.9.0', '0.2.1']);
});

test('a version without a signature is not offered, and a listed file that is missing is an error', () => {
  const pub = site({ '0.1.0': { files: ['x86_64-linux.tar.gz'] }, '0.2.0': { signed: false, files: ['x86_64-linux.tar.gz'] } });
  assert.deepEqual(readReleases(path.join(pub, 'downloads', 'wam')).map((r) => r.version), ['0.1.0']);
  const broken = site({ '0.3.0': { files: ['x86_64-linux.tar.gz'], missing: ['x86_64-windows.zip'] } });
  assert.throws(() => readReleases(path.join(broken, 'downloads', 'wam')), /x86_64-windows.zip is listed in 0.3.0\/SHA256SUMS but is not there/);
});

test('folders that are not versions, and a missing downloads folder, are ignored', () => {
  const pub = site({ '0.1.0': { files: ['x86_64-linux.tar.gz'] } });
  fs.mkdirSync(path.join(pub, 'downloads', 'wam', 'latest'));
  fs.mkdirSync(path.join(pub, 'downloads', 'wam', '1.0'));
  assert.deepEqual(readReleases(path.join(pub, 'downloads', 'wam')).map((r) => r.version), ['0.1.0']);
  assert.deepEqual(readReleases(path.join(pub, 'nothing-here')), []);
});

test('the manifest lists every file served under downloads/, wam releases and addon archives alike, with its real hash', () => {
  const pub = site({ '0.1.0': { files: ['x86_64-linux.tar.gz'] }, '0.2.0': { signed: false, files: ['x86_64-linux.tar.gz'] } });
  const addon = path.join(pub, 'downloads', 'addons', 'toaster', '0.4.0');
  fs.mkdirSync(addon, { recursive: true });
  fs.writeFileSync(path.join(addon, 'toaster-0.4.0.zip'), 'an addon archive');
  const files = manifest(path.join(pub, 'downloads'));
  assert.deepEqual(Object.keys(files).sort(), [
    'downloads/addons/toaster/0.4.0/toaster-0.4.0.zip',
    'downloads/wam/0.1.0/BUILD-INFO.txt',
    'downloads/wam/0.1.0/SHA256SUMS',
    'downloads/wam/0.1.0/SHA256SUMS.asc',
    'downloads/wam/0.1.0/wam-0.1.0-x86_64-linux.tar.gz',
    // not offered on the page, but served, so a deploy must not drop it
    'downloads/wam/0.2.0/BUILD-INFO.txt',
    'downloads/wam/0.2.0/SHA256SUMS',
    'downloads/wam/0.2.0/wam-0.2.0-x86_64-linux.tar.gz',
  ]);
  assert.equal(files['downloads/wam/0.1.0/wam-0.1.0-x86_64-linux.tar.gz'], sha('binary 0.1.0 x86_64-linux.tar.gz'));
  assert.equal(files['downloads/addons/toaster/0.4.0/toaster-0.4.0.zip'], sha('an addon archive'));
});

test('an empty or missing downloads folder gives an empty manifest', () => {
  const pub = site({});
  assert.deepEqual(manifest(path.join(pub, 'downloads')), {});
  assert.deepEqual(manifest(path.join(pub, 'nothing-here')), {});
});

test('the built download page offers the newest version with working links and the real checksums', () => {
  const pub = site({
    '0.1.0': { files: ['x86_64-linux.tar.gz'] },
    '0.2.0': { files: ['x86_64-linux.tar.gz', 'aarch64-linux.tar.gz', 'x86_64-windows.zip'] },
  });
  const dist = build(pub);
  const html = fs.readFileSync(path.join(dist, 'download', 'index.html'), 'utf8');
  assert.ok(html.includes('wam 0.2.0'));
  for (const suffix of ['x86_64-linux.tar.gz', 'aarch64-linux.tar.gz', 'x86_64-windows.zip']) {
    const name = `wam-0.2.0-${suffix}`;
    const href = `/downloads/wam/0.2.0/${name}`;
    assert.ok(html.includes(`href="${href}"`), `${name} is linked`);
    const served = fs.readFileSync(path.join(dist, href));
    assert.ok(html.includes(sha(served)), `${name}: the page shows the hash of the file that is served`);
  }
  assert.ok(html.includes('Linux (arm64)') && html.includes('Windows (x86_64)'));
  assert.ok(html.includes('gpg --verify SHA256SUMS.asc SHA256SUMS'));
  assert.ok(html.includes('curl -LO https://brassware.csfh.dev/downloads/wam/0.2.0/wam-0.2.0-x86_64-linux.tar.gz\n'), 'the example downloads the x86_64 Linux archive it says it does, not whichever sorts first');
  assert.ok(html.includes('8312 0AC6 89D4 B840 8E1F D9CD 10B1 92B5 1F02 01B8'), 'the fingerprint, grouped as gpg and wam show it');
  assert.ok(html.includes('0.1.0') && html.includes('Older versions'), 'the older version is still listed');
  assert.ok(html.includes('not code-signed'), 'the page says what the signature does not cover');
  assert.ok(html.includes('same host'), 'and that key, binaries and page share a host');
});

test('every file the built manifest lists is in dist, with that hash, and so is every link on the download page', () => {
  const pub = site({ '0.1.0': { files: ['x86_64-linux.tar.gz', 'x86_64-windows.zip'] } });
  const dist = build(pub);
  const listed = JSON.parse(fs.readFileSync(path.join(dist, 'downloads', 'index.json'), 'utf8')).files;
  assert.ok(Object.keys(listed).length >= 4);
  for (const [file, hash] of Object.entries(listed)) assert.equal(sha(fs.readFileSync(path.join(dist, file))), hash, file);
  const html = fs.readFileSync(path.join(dist, 'download', 'index.html'), 'utf8');
  for (const [, href] of html.matchAll(/href="(\/downloads\/[^"]+)"/g)) assert.ok(fs.existsSync(path.join(dist, href)), `${href} resolves`);
});

test('with no release the download page says so and offers no download, and the install page tells how to build', () => {
  const pub = site({});
  fs.mkdirSync(path.join(pub, '.well-known'), { recursive: true });
  const dist = build(pub);
  const html = fs.readFileSync(path.join(dist, 'download', 'index.html'), 'utf8');
  assert.ok(html.includes('There is no release to download yet'));
  assert.ok(!html.includes('/downloads/wam/'));
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dist, 'downloads', 'index.json'), 'utf8')), { files: {} });
  const install = fs.readFileSync(path.join(dist, 'install', 'index.html'), 'utf8');
  assert.ok(install.includes('There are no downloads yet'));
});

test('with a release, the install page points to the download page', () => {
  const pub = site({ '0.1.0': { files: ['x86_64-linux.tar.gz'] } });
  const install = fs.readFileSync(path.join(build(pub), 'install', 'index.html'), 'utf8');
  assert.ok(install.includes('href="/download/"') && install.includes('Download wam 0.1.0'));
  assert.ok(!install.includes('There are no downloads yet'));
});

test('the navigation links to the download page', () => {
  const html = fs.readFileSync(path.join(build(site({})), 'index.html'), 'utf8');
  assert.ok(html.includes('href="/download/"'));
});
