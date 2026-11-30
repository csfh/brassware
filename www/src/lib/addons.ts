// The addons, read from the repository itself at build time so the site cannot disagree with it: every folder
// `<package>/<Name>/<Name>.toc` is an addon, and a package that has a `secwrap.toml` has a signed release wam can install.
import fs from 'node:fs';
import path from 'node:path';

export interface Addon {
  /** The package name: the folder at the repository root (`toaster`), as in `csfh/brassware:toaster`. */
  pkg: string;
  /** The addon folder inside it (`Toaster`). */
  folder: string;
  title: string;
  version: string;
  /** The first sentence of the TOC's Notes. */
  summary: string;
  /** Whether a signed release exists, i.e. whether `wam use` can install it. */
  released: boolean;
}

/** The repository root: the build runs from www/. BRASSWARE_REPO_ROOT points it elsewhere (the tests build against a made-up one). */
export const repoRoot = process.env.BRASSWARE_REPO_ROOT ? path.resolve(process.env.BRASSWARE_REPO_ROOT) : path.resolve(process.cwd(), '..');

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
    const packageDir = path.join(root, entry.name);
    for (const inner of fs.readdirSync(packageDir, { withFileTypes: true })) {
      if (!inner.isDirectory()) continue;
      const tocPath = path.join(packageDir, inner.name, `${inner.name}.toc`);
      if (!fs.existsSync(tocPath)) continue;
      const toc = fs.readFileSync(tocPath, 'utf8');
      addons.push({
        pkg: entry.name,
        folder: inner.name,
        title: plain(field(toc, 'Title')) || inner.name,
        version: field(toc, 'Version'),
        summary: firstSentence(plain(field(toc, 'Notes'))),
        released: fs.existsSync(path.join(packageDir, 'secwrap.toml')),
      });
    }
  }
  return addons.sort((a, b) => a.title.localeCompare(b.title));
}
