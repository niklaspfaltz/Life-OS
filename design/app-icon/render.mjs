// Renders the app icon SVGs to the asset catalog (1024×1024 PNG).
// Run from the repository root: node design/app-icon/render.mjs   (needs Playwright + Chromium)
// Afterwards flatten the light icon to RGB (the App Store refuses an alpha channel) and the
// tinted one to grayscale, e.g. with Pillow (see the command printed at the end).
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const { chromium } = createRequire(import.meta.url)('playwright');
const out = 'ios/App/Resources/Assets.xcassets/AppIcon.appiconset';
const files = { light: 'AppIcon.png', dark: 'AppIcon-dark.png', tinted: 'AppIcon-tinted.png' };

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
for (const [variant, file] of Object.entries(files)) {
  const svg = readFileSync(new URL(`./${variant}.svg`, import.meta.url), 'utf8');
  await page.setContent(`<html><body style="margin:0;background:transparent">${svg}</body></html>`);
  // Dark keeps a transparent background: iOS draws its own dark backdrop behind it.
  await page.screenshot({ path: `${out}/${file}`, omitBackground: variant === 'dark', clip: { x: 0, y: 0, width: 1024, height: 1024 } });
}
await browser.close();
console.log(`wrote ${Object.values(files).join(', ')}. Now flatten:
python3 -c "from PIL import Image; d='${out}/'; Image.open(d+'AppIcon.png').convert('RGB').save(d+'AppIcon.png'); Image.open(d+'AppIcon-tinted.png').convert('L').save(d+'AppIcon-tinted.png')"`);
