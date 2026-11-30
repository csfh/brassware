// The addons, read from their repositories at build time so the site cannot disagree with them: the repositories sit
// side by side in wow/ (wow/almanac, wow/atelier, wow/brassware, ...), and every `<repository>/src/<Name>.toc` is an addon.
import fs from 'node:fs';
import path from 'node:path';

export interface Addon {
  /** The addon's repository (`toaster`), which is also its name on GitHub. */
  pkg: string;
  /** The addon's folder name in the game's AddOns folder (`Toaster`): the name of its .toc. */
  folder: string;
  title: string;
  version: string;
  /** The first sentence of the TOC's Notes. */
  summary: string;
}

/** The folder the repositories sit in: the build runs from brassware/site/www/, so it is three levels up. BRASSWARE_REPO_ROOT points it elsewhere (the tests build against a made-up one). */
export const repoRoot = process.env.BRASSWARE_REPO_ROOT ? path.resolve(process.env.BRASSWARE_REPO_ROOT) : path.resolve(process.cwd(), '..', '..', '..');

function field(toc: string, name: string): string {
  const match = toc.match(new RegExp(`^## ${name}:[ \\t]*(.*?)[ \\t]*$`, 'm'));
  return match ? match[1] : '';
}

/** Colour codes (`|cffRRGGBB ... |r`) are for the game, not for a web page. */
function plain(text: string): string {
  return text.replace(/\|c[0-9a-fA-F]{8}/g, '').replace(/\|r/g, '');
}

function firstSentence(text: string): string {
  const cut = text.search(/\.(\s|$)/);
  return cut === -1 ? text : text.slice(0, cut + 1);
}

export function readAddons(root: string = repoRoot): Addon[] {
  const addons: Addon[] = [];
  for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
    if (!entry.isDirectory() || entry.name.startsWith('.')) continue;
    const srcDir = path.join(root, entry.name, 'src');
    if (!fs.existsSync(srcDir) || !fs.statSync(srcDir).isDirectory()) continue;
    for (const file of fs.readdirSync(srcDir)) {
      if (!file.endsWith('.toc')) continue;
      const toc = fs.readFileSync(path.join(srcDir, file), 'utf8');
      const folder = file.slice(0, -'.toc'.length);
      addons.push({
        pkg: entry.name,
        folder,
        title: plain(field(toc, 'Title')) || folder,
        version: field(toc, 'Version'),
        summary: firstSentence(plain(field(toc, 'Notes'))),
      });
    }
  }
  return addons.sort((a, b) => a.title.localeCompare(b.title));
}
