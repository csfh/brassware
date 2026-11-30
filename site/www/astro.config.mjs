import { defineConfig } from 'astro/config';

// A static site: it is deployed as plain files (Cloudflare Pages).
export default defineConfig({
  site: 'https://brassware.csfh.dev',
  output: 'static',
});
