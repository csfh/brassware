import { manifest } from '../../lib/releases';

// downloads/index.json: every published download and its SHA-256, for scripts/deploy.sh (see lib/releases.ts).
export function GET() {
  return new Response(JSON.stringify({ files: manifest() }, null, 2) + '\n', {
    headers: { 'Content-Type': 'application/json' },
  });
}
