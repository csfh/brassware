// The published wam downloads, read from public/downloads/wam/<version>/ at build time: every version folder holds the archives,
// SHA256SUMS and its signature (written by scripts/package-wam.sh, committed so that every deploy carries all releases).
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';

export interface DownloadFile {
  name: string;
  platform: string;
  sha256: string;
  bytes: number;
  /** Where the site serves it. */
  url: string;
}

export interface WamRelease {
  version: string;
  files: DownloadFile[];
  /** Whether SHA256SUMS.asc is there. A version without it would be unverifiable and is not offered as a download. */
  signed: boolean;
}

/** public/: the build runs from www/. WWW_PUBLIC_DIR points it elsewhere (the tests build a made-up site); astro.config.mjs reads it too. */
export const publicDir = process.env.WWW_PUBLIC_DIR ? path.resolve(process.env.WWW_PUBLIC_DIR) : path.resolve(process.cwd(), 'public');
export const downloadsRoot = path.join(publicDir, 'downloads', 'wam');

const PLATFORMS: Record<string, string> = {
  'x86_64-linux': 'Linux (x86_64)',
  'aarch64-linux': 'Linux (arm64)',
  'x86_64-windows': 'Windows (x86_64)',
};

export function platformOf(file: string, version: string): string {
  const match = file.match(new RegExp(`^wam-${version.replace(/\./g, '\\.')}-([a-z0-9_]+-[a-z]+)\\.(tar\\.gz|zip)$`));
  return (match && PLATFORMS[match[1]]) || match?.[1] || file;
}

function compareVersions(a: string, b: string): number {
  const x = a.split('.').map(Number);
  const y = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] - y[i];
  return 0;
}

/** `sha256sum` output: "<64 hex>  <name>" per line. */
export function parseSums(text: string): Map<string, string> {
  const sums = new Map<string, string>();
  for (const line of text.split('\n')) {
    const match = line.match(/^([0-9a-f]{64}) [ *](\S+)$/);
    if (match) sums.set(match[2], match[1]);
  }
  return sums;
}

/** Newest first. A version that is not complete (no sums, or no signature) is left out: it could not be verified. */
export function readReleases(root: string = downloadsRoot): WamRelease[] {
  if (!fs.existsSync(root)) return [];
  const releases: WamRelease[] = [];
  for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
    if (!entry.isDirectory() || !/^\d+\.\d+\.\d+$/.test(entry.name)) continue;
    const dir = path.join(root, entry.name);
    const sumsPath = path.join(dir, 'SHA256SUMS');
    if (!fs.existsSync(sumsPath)) continue;
    const signed = fs.existsSync(path.join(dir, 'SHA256SUMS.asc'));
    if (!signed) continue;
    const files: DownloadFile[] = [];
    for (const [name, sha256] of parseSums(fs.readFileSync(sumsPath, 'utf8'))) {
      const file = path.join(dir, name);
      if (!fs.existsSync(file)) throw new Error(`${name} is listed in ${entry.name}/SHA256SUMS but is not there`);
      files.push({ name, platform: platformOf(name, entry.name), sha256, bytes: fs.statSync(file).size, url: `/downloads/wam/${entry.name}/${name}` });
    }
    files.sort((a, b) => a.platform.localeCompare(b.platform));
    releases.push({ version: entry.name, files, signed });
  }
  return releases.sort((a, b) => compareVersions(b.version, a.version));
}

/**
 * Every file served under downloads/ (wam's releases, the addons' archives: whatever is committed there) with its SHA-256,
 * as downloads/index.json. The deploy script reads the live copy of it and refuses a deploy that would drop or change any
 * file listed there: a deploy replaces the whole site, and a published file is never rewritten. It lists what is served,
 * not what the pages offer, so a half-published version is protected too.
 */
export function manifest(root: string = path.join(publicDir, 'downloads')): Record<string, string> {
  const files: Record<string, string> = {};
  const walk = (dir: string, prefix: string) => {
    if (!fs.existsSync(dir)) return;
    for (const entry of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const name = `${prefix}/${entry.name}`;
      if (entry.isDirectory()) walk(path.join(dir, entry.name), name);
      else if (entry.isFile()) files[name] = createHash('sha256').update(fs.readFileSync(path.join(dir, entry.name))).digest('hex');
    }
  };
  walk(root, 'downloads');
  return files;
}
