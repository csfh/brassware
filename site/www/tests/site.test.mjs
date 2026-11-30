// Checks the built site (run `npm test`, which builds first) against the repository itself. The addons are read here again,
// independently of src/lib/addons.ts, so the page cannot agree with a bug in the reader.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const www = path.resolve(import.meta.dirname, '..');
const root = path.resolve(www, '..', '..', '..');
const dist = path.join(www, 'dist');
const page = (...parts) => fs.readFileSync(path.join(dist, ...parts), 'utf8');

function addonsInRepo() {
  const found = [];
  for (const pkg of fs.readdirSync(root)) {
    const src = path.join(root, pkg, 'src');
    if (pkg.startsWith('.') || !fs.existsSync(src) || !fs.statSync(src).isDirectory()) continue;
    for (const file of fs.readdirSync(src)) {
      if (!file.endsWith('.toc')) continue;
      const folder = file.slice(0, -4);
      const text = fs.readFileSync(path.join(src, file), 'utf8');
      const get = (key) => (text.match(new RegExp(`^## ${key}:[ \\t]*(.*?)[ \\t]*$`, 'm')) ?? [])[1] ?? '';
      found.push({ pkg, folder, title: get('Title'), version: get('Version') });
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

test('every addon links to its source', () => {
  const html = page('index.html');
  for (const a of addons) {
    assert.ok(html.includes(`https://github.com/csfh/${a.pkg}`), `${a.title} links to its repository`);
  }
});

test('every addon links to its latest release, which holds the zip', () => {
  const html = page('index.html');
  for (const a of addons) {
    assert.ok(html.includes(`https://github.com/csfh/${a.pkg}/releases/latest`), `${a.title} links to its release`);
  }
});

test('the site names no install tool and no key: a download is unzipped into the AddOns folder', () => {
  const html = page('index.html');
  assert.ok(!/\bwam\b/i.test(html) && !html.includes('secwrap'), 'no wam or secwrap');
  assert.ok(html.includes('Interface/AddOns'), 'it says where addons go');
});

test('every page has a title, a language and a main landmark', () => {
  const html = page('index.html');
  assert.match(html, /<html lang="en"/);
  assert.match(html, /<title>[^<]+<\/title>/);
  assert.match(html, /<main/);
});
