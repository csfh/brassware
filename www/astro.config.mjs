import { defineConfig } from 'astro/config';

// A static site: it is deployed as plain files (Cloudflare Pages), and must keep serving the publisher key at
// /.well-known/secwrap/key.asc, which lives in public/.
export default defineConfig({
  site: 'https://brassware.csfh.dev',
  output: 'static',
  // WWW_PUBLIC_DIR: the tests build a made-up site (see src/lib/releases.ts)
  publicDir: process.env.WWW_PUBLIC_DIR ?? './public',
});
