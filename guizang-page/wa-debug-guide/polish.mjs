import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const dir = import.meta.dirname;
const modules = 'C:/Users/noipn/.dsh/profiles/desktop/node_modules';
const skills = `${modules}/dsh-guizang-design/skills/guizang-page-skill`;

const subsetModule = await import(pathToFileURL(`${modules}/subset-font/index.js`).href);
const subsetFont = subsetModule.default;
const { visibleText, BASE_CHARS } = await import(pathToFileURL(`${skills}/scripts/gz-fonts.mjs`).href);

const file = join(dir, 'index.html');
let html = readFileSync(file, 'utf8');
if (html.includes('data-local-fonts="embedded"')) throw new Error('index.html is already polished. Re-render before polishing again.');

const text = visibleText(html);
const chars = [...new Set(Array.from(BASE_CHARS + text + '…—×⁹¹⁸'))].join('');
console.log(`Subsetting local fonts for ${chars.length} distinct characters.`);

const faces = [
  { family: 'GZ Serif', file: 'C:/Windows/Fonts/STSONG.TTF', weight: '400', style: 'normal' },
  { family: 'GZ Sans', file: 'C:/Windows/Fonts/Deng.ttf', weight: '400', style: 'normal' },
  { family: 'GZ Sans', file: 'C:/Windows/Fonts/Dengb.ttf', weight: '700', style: 'normal' },
  { family: 'GZ Mono', file: 'C:/Windows/Fonts/consola.ttf', weight: '400', style: 'normal' },
  { family: 'GZ Mono', file: 'C:/Windows/Fonts/consolab.ttf', weight: '700', style: 'normal' },
];
const rules = [];
for (const face of faces) {
  const source = readFileSync(face.file);
  const woff2 = await subsetFont(source, chars, { targetFormat: 'woff2' });
  console.log(`  ${face.family} ${face.weight}: ${(woff2.length / 1024).toFixed(1)} KB from ${(source.length / 1024 / 1024).toFixed(1)} MB`);
  rules.push(`@font-face{font-family:'${face.family}';font-style:${face.style};font-weight:${face.weight};font-display:block;src:url(data:font/woff2;base64,${woff2.toString('base64')}) format('woff2')}`);
}

const localCss = `
${rules.join('\n')}

/* The host cannot reach Google Fonts. Embedded local subsets keep the page self-contained. */
:root,
:root:lang(zh) {
  --font-display: 'GZ Serif', 'STSong', Georgia, serif;
  --font-serif: 'GZ Serif', 'STSong', Georgia, serif;
  --font-serif-zh: 'GZ Serif', 'STSong', Georgia, serif;
  --font-sans: 'GZ Sans', 'Microsoft YaHei', sans-serif;
  --font-mono: 'GZ Mono', Consolas, monospace;
}

/* One typographic scale at every viewport width. */
@media (max-width: 640px) {
  .doc-chrome.doc-line { font-size: var(--fs-label) !important; line-height: 1.8; }
  .hero h1 { font-size: var(--fs-display); }
  .pullquote p { font-size: var(--fs-quote); }
}
`;

const remoteFontLink = /<link\b[^>]*data-gz-fonts="[^"]*"[^>]*>\s*/i;
if (!remoteFontLink.test(html)) throw new Error('No data-gz-fonts link found; render.mjs output changed.');
html = html.replace(remoteFontLink, '');
html = html.replace(/<link\b[^>]*rel="preconnect"[^>]*>\s*/g, '');
html = html.replace('</head>', `<style data-local-fonts="embedded">\n${localCss}</style>\n</head>`);
if (/<link\b[^>]*href="https:\/\/fonts\.(?:googleapis|gstatic)\.com[^>]*>/i.test(html)) throw new Error('A remote font link is still active.');
writeFileSync(file, html, 'utf8');
console.log(`✓ Embedded fonts and unified sizes → index.html (${(Buffer.byteLength(html) / 1024 / 1024).toFixed(2)} MB)`);
