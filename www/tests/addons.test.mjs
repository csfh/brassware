// The addon reader, against a synthetic repository (so it is tested on cases the real one does not have).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { readAddons } = await import('../src/lib/addons.ts');

function repo(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'www-addons-'));
  for (const [file, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), text);
  }
  return root;
}

test('an addon is a folder holding its own .toc, and its fields are read', () => {
  const root = repo({ 'toaster/Toaster/Toaster.toc': '## Title: Toaster\n## Version: 0.4.0\n## Notes: Toasts. And more.\nCore.lua\n' });
  assert.deepEqual(readAddons(root), [
    { pkg: 'toaster', folder: 'Toaster', title: 'Toaster', version: '0.4.0', summary: 'Toasts.', released: false },
  ]);
});

test('game colour codes are removed from the title and the notes', () => {
  const root = repo({ 'x/X/X.toc': '## Title: |cff00ff00Fancy|r X\n## Version: 1.0.0\n## Notes: |cffff0000Red|r words. More.\n' });
  const [addon] = readAddons(root);
  assert.equal(addon.title, 'Fancy X');
  assert.equal(addon.summary, 'Red words.');
});

test('a signed release (secwrap.toml in the package folder) makes an addon installable', () => {
  const root = repo({ 'a/A/A.toc': '## Title: A\n## Version: 1.0.0\n', 'a/secwrap.toml': 'format = 1\n', 'b/B/B.toc': '## Title: B\n## Version: 1.0.0\n' });
  const released = Object.fromEntries(readAddons(root).map((a) => [a.pkg, a.released]));
  assert.deepEqual(released, { a: true, b: false });
});

test('folders that are not addons are ignored: hidden ones, ones without their own .toc, files', () => {
  const root = repo({
    '.hidden/H/H.toc': '## Title: H\n',
    'tools/scripts/run.sh': '#!/bin/sh\n',
    'wam/README.md': 'readme\n',
    'c/C/Other.toc': '## Title: wrong name\n',
    'd/D/D.toc': '## Title: D\n## Version: 2.0.0\n',
  });
  assert.deepEqual(readAddons(root).map((a) => a.pkg), ['d']);
});

test('addons are sorted by title and notes without a full stop are kept whole', () => {
  const root = repo({
    'z/Z/Z.toc': '## Title: Zed\n## Notes: no stop here\n',
    'a/A/A.toc': '## Title: Able\n## Notes: Has one. Two.\n',
  });
  const addons = readAddons(root);
  assert.deepEqual(addons.map((a) => a.title), ['Able', 'Zed']);
  assert.deepEqual(addons.map((a) => a.summary), ['Has one.', 'no stop here']);
});

test('a .toc with CRLF line endings is read the same', () => {
  const root = repo({ 'w/W/W.toc': '## Title: W\r\n## Version: 3.0.0\r\n' });
  const [addon] = readAddons(root);
  assert.equal(addon.title, 'W');
  assert.equal(addon.version, '3.0.0');
});
