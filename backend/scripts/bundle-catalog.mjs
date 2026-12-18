// Copies the shared tool catalog next to the compiled code, so a deployment that holds only
// backend/ (Vercel) finds it at dist/tool-catalog.json. Run by `npm run build`.
import { copyFileSync, existsSync } from 'node:fs';

const source = new URL('../../shared/tool-catalog.json', import.meta.url);
const target = new URL('../dist/tool-catalog.json', import.meta.url);
if (!existsSync(source)) {
  console.error('shared/tool-catalog.json not found: build from the repository checkout.');
  process.exit(1);
}
copyFileSync(source, target);
console.log('copied shared/tool-catalog.json to dist/tool-catalog.json');
