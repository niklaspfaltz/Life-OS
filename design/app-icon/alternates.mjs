// Renders the alternate app icons (Settings → Look → App icon) into the asset catalog: for each
// one an app icon set with light, dark and tinted images (1024×1024) and a small preview image
// the picker shows. The glyph is the one of the main icon (light.svg); only the colours change.
// Run from the repository root: node design/app-icon/alternates.mjs   (needs Playwright + Chromium
// and Pillow). The names must match AppIconChoice in StandardCore.
import { execFileSync } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const { chromium } = createRequire(import.meta.url)('playwright');
const catalog = 'ios/App/Resources/Assets.xcassets';

// Light: full-bleed background and glyph. Dark: glyph on a transparent background (iOS draws its
// own dark backdrop). Tinted: the shared grayscale glyph iOS tints.
const variants = {
  Midnight: { top: '#26241F', bottom: '#121210', dot: '#C9A86A', bar: '#F3EEE4', darkDot: '#C9A86A', darkBar: '#F3EEE4' },
  Paper: { top: '#FFFFFF', bottom: '#EFEFEC', dot: '#1F1E1C', bar: '#1F1E1C', darkDot: '#F2F2F0', darkBar: '#F2F2F0' },
  Sage: { top: '#E6ECE1', bottom: '#C7D3BF', dot: '#5B7A55', bar: '#1E2A1D', darkDot: '#9DBB95', darkBar: '#E7EFE3' },
  Ocean: { top: '#25486F', bottom: '#0E223B', dot: '#8FD0FF', bar: '#EEF6FF', darkDot: '#8FD0FF', darkBar: '#EEF6FF' },
  Ember: { top: '#F47B4C', bottom: '#D2452A', dot: '#FFE7C7', bar: '#FFFFFF', darkDot: '#FF9466', darkBar: '#FFE9DD' },
  Lilac: { top: '#EDE7F7', bottom: '#D2C5EA', dot: '#7B5FB4', bar: '#2B2340', darkDot: '#B79CF0', darkBar: '#EEE8FA' },
  Gold: { top: '#1C1B19', bottom: '#0A0A09', dot: '#E7C47E', bar: 'url(#gold)', darkDot: '#E7C47E', darkBar: 'url(#gold)' },
};

const gold = '<linearGradient id="gold" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#F0D08F"/><stop offset="1" stop-color="#A8834A"/></linearGradient>';

function glyph(dot, bar) {
  return `<circle cx="322" cy="330" r="60" fill="${dot}"/>
  <rect x="262" y="470" width="500" height="64" rx="32" fill="${bar}"/>
  <rect x="262" y="594" width="380" height="64" rx="32" fill="${bar}" opacity="0.55"/>
  <rect x="262" y="718" width="250" height="64" rx="32" fill="${bar}" opacity="0.28"/>`;
}

function svg(defs, background, body) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs>${defs}</defs>${background}${body}</svg>`;
}

function light(v) {
  const bg = `<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${v.top}"/><stop offset="1" stop-color="${v.bottom}"/></linearGradient>`;
  return svg(bg + gold, '<rect width="1024" height="1024" fill="url(#bg)"/>', glyph(v.dot, v.bar));
}
const dark = (v) => svg(gold, '', glyph(v.darkDot, v.darkBar));
const tinted = () => svg('', '<rect width="1024" height="1024" fill="#000000"/>', glyph('#BFBFBF', '#FFFFFF'));

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
async function render(markup, path, transparent) {
  await page.setContent(`<html><body style="margin:0;background:transparent">${markup}</body></html>`);
  await page.screenshot({ path, omitBackground: transparent, clip: { x: 0, y: 0, width: 1024, height: 1024 } });
}

const flatten = [];
for (const [name, v] of Object.entries(variants)) {
  const set = `${catalog}/AppIcon-${name}.appiconset`;
  mkdirSync(set, { recursive: true });
  await render(light(v), `${set}/Icon.png`, false);
  await render(dark(v), `${set}/Icon-dark.png`, true);
  await render(tinted(), `${set}/Icon-tinted.png`, false);
  writeFileSync(`${set}/Contents.json`, JSON.stringify({
    images: [
      { filename: 'Icon.png', idiom: 'universal', platform: 'ios', size: '1024x1024' },
      { appearances: [{ appearance: 'luminosity', value: 'dark' }], filename: 'Icon-dark.png', idiom: 'universal', platform: 'ios', size: '1024x1024' },
      { appearances: [{ appearance: 'luminosity', value: 'tinted' }], filename: 'Icon-tinted.png', idiom: 'universal', platform: 'ios', size: '1024x1024' },
    ],
    info: { author: 'xcode', version: 1 },
  }, null, 2) + '\n');
  const preview = `${catalog}/IconPreview-${name}.imageset`;
  mkdirSync(preview, { recursive: true });
  writeFileSync(`${preview}/Contents.json`, JSON.stringify({
    images: [{ filename: 'Preview.png', idiom: 'universal', scale: '3x' }],
    info: { author: 'xcode', version: 1 },
  }, null, 2) + '\n');
  flatten.push([set, preview]);
}
// The main icon's preview, from its own source.
const classic = `${catalog}/IconPreview-Classic.imageset`;
mkdirSync(classic, { recursive: true });
writeFileSync(`${classic}/Contents.json`, JSON.stringify({
  images: [{ filename: 'Preview.png', idiom: 'universal', scale: '3x' }],
  info: { author: 'xcode', version: 1 },
}, null, 2) + '\n');
await browser.close();

// Light icons without alpha (iOS refuses an alpha channel), tinted ones in grayscale, previews at
// 180 × 180 pixels (60 points at 3x).
const script = `
from PIL import Image
import sys
catalog = sys.argv[1]
pairs = [p.split('|') for p in sys.argv[2:]]
for icon_set, preview in pairs:
    Image.open(icon_set + '/Icon.png').convert('RGB').save(icon_set + '/Icon.png', optimize=True)
    Image.open(icon_set + '/Icon-tinted.png').convert('L').save(icon_set + '/Icon-tinted.png', optimize=True)
    Image.open(icon_set + '/Icon-dark.png').save(icon_set + '/Icon-dark.png', optimize=True)
    Image.open(icon_set + '/Icon.png').resize((180, 180), Image.LANCZOS).save(preview + '/Preview.png', optimize=True)
Image.open(catalog + '/AppIcon.appiconset/AppIcon.png').convert('RGB').resize((180, 180), Image.LANCZOS).save(catalog + '/IconPreview-Classic.imageset/Preview.png', optimize=True)
`;
execFileSync('python3', ['-c', script, catalog, ...flatten.map(([s, p]) => `${s}|${p}`)], { stdio: 'inherit' });
console.log(`wrote ${Object.keys(variants).length} alternate icons and ${Object.keys(variants).length + 1} previews`);
