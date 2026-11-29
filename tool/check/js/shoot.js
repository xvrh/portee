// Rasterises every ribbon at the same staff size, with its lint hits
// outlined, into PNG tiles: OUT/<set>/<piece>/<engine>_<n>.png. Also writes
// zoomed crops for a list of hits when given --crops=FILE (JSON list of
// {set, piece, engine, box:[l,t,r,b] in staff spaces, out}).
//
//   node shoot.js DATA_DIR OUT_DIR [--only=substr] [--engines=portee,verovio] [--px=12]
const fs = require('fs');
const path = require('path');
const puppeteer = require(path.resolve(__dirname, '../node_modules/puppeteer-core'));

const chrome = process.env.CHROME || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');
const data = path.resolve(process.argv[2]);
const out = path.resolve(process.argv[3]);
const opt = (name, def) => {
  const a = process.argv.find((x) => x.startsWith(`--${name}=`));
  return a ? a.slice(name.length + 3) : def;
};
const only = opt('only', '');
const engines = opt('engines', 'portee,verovio').split(',');
const PX = parseFloat(opt('px', '12'));
const TILE = 6000;
const cropsFile = opt('crops', '');

const COLORS = {
  'text-note': '#e6194b', 'text-text': '#f58231', 'text-barline': '#911eb4', 'dynamics-note': '#3cb44b',
  'accidental-prev': '#4363d8', 'dot-next': '#42d4f4', 'mark-beam': '#f032e6', 'curve-note': '#bfef45',
  'hairpin-text': '#9a6324', 'head-head': '#808000', 'rest-head': '#800000',
};

function prepare({ hits, colors, px, vrv }) {
  const ns = 'http://www.w3.org/2000/svg';
  const root = document.documentElement;
  let layer;
  let toPx;
  if (vrv) {
    const [x0, y0, spu] = vrv.xform;
    const vb = root.viewBox.baseVal;
    root.setAttribute('width', (vb.width / spu) * px);
    root.setAttribute('height', (vb.height / spu) * px);
    layer = document.createElementNS(ns, 'g');
    layer.setAttribute('transform', `translate(${x0} ${y0}) scale(${spu})`);
    root.appendChild(layer);
    toPx = (x, y) => [((x * spu + x0) - vb.x) / spu * px, ((y * spu + y0) - vb.y) / spu * px];
  } else {
    const vb = root.viewBox.baseVal;
    root.setAttribute('width', vb.width * px);
    root.setAttribute('height', vb.height * px);
    layer = document.getElementById('lint');
    toPx = (x, y) => [(x - vb.x) * px, (y - vb.y) * px];
  }
  for (const h of hits) {
    const b = [Math.min(h.abox[0], h.bbox[0]), Math.min(h.abox[1], h.bbox[1]),
      Math.max(h.abox[2], h.bbox[2]), Math.max(h.abox[3], h.bbox[3])];
    const r = document.createElementNS(ns, 'rect');
    r.setAttribute('x', b[0] - 0.25);
    r.setAttribute('y', b[1] - 0.25);
    r.setAttribute('width', b[2] - b[0] + 0.5);
    r.setAttribute('height', b[3] - b[1] + 0.5);
    r.setAttribute('fill', colors[h.rule] || '#e6194b');
    r.setAttribute('fill-opacity', '0.12');
    r.setAttribute('stroke', colors[h.rule] || '#e6194b');
    r.setAttribute('stroke-width', '0.18');
    r.setAttribute('style', 'stroke:' + (colors[h.rule] || '#e6194b'));
    layer.appendChild(r);
  }
  const bb = root.getBoundingClientRect();
  return { width: Math.ceil(bb.width), height: Math.ceil(bb.height), toPxProbe: toPx(0, 0) };
}

async function render(page, svgPath, hits, vrv, px) {
  await page.goto('file://' + svgPath, { waitUntil: 'load' });
  await page.evaluate(() => document.fonts && document.fonts.ready);
  const size = await page.evaluate(prepare, { hits, colors: COLORS, px, vrv });
  await page.evaluate(() => document.fonts && document.fonts.ready);
  return size;
}

(async () => {
  const browser = await puppeteer.launch({ executablePath: chrome, headless: 'new',
    args: ['--allow-file-access-from-files', '--no-first-run', '--disable-gpu', '--force-device-scale-factor=1'] });
  const page = await browser.newPage();
  await page.setViewport({ width: 1600, height: 1200, deviceScaleFactor: 1 });
  const t0 = Date.now();
  const manifest = {};
  if (cropsFile) {
    const crops = JSON.parse(fs.readFileSync(cropsFile, 'utf8'));
    for (const c of crops) {
      const dir = path.join(data, c.set, c.piece);
      const svg = path.join(dir, c.engine === 'verovio' ? 'verovio.svg' : `${c.engine}.svg`);
      const hits = c.hits || [];
      const vrv = c.engine === 'verovio' ? JSON.parse(fs.readFileSync(path.join(dir, 'verovio.ink.json'), 'utf8')) : null;
      const px = c.px || 24;
      await render(page, svg, hits, vrv, px);
      const origin = vrv ? vrv.origin : JSON.parse(fs.readFileSync(path.join(dir, `${c.engine}.json`), 'utf8')).origin;
      const x = Math.max(0, (c.box[0] - origin[0]) * px);
      const y = Math.max(0, (c.box[1] - origin[1]) * px);
      const w = (c.box[2] - c.box[0]) * px, h = (c.box[3] - c.box[1]) * px;
      fs.mkdirSync(path.dirname(c.out), { recursive: true });
      await page.screenshot({ path: c.out, clip: { x, y, width: w, height: h }, captureBeyondViewport: true });
      console.log('crop', c.out);
    }
    await browser.close();
    return;
  }
  for (const set of fs.readdirSync(data).sort()) {
    for (const piece of fs.readdirSync(path.join(data, set)).sort()) {
      if (only && !`${set}/${piece}`.includes(only)) continue;
      const dir = path.join(data, set, piece);
      const odir = path.join(out, set, piece);
      fs.mkdirSync(odir, { recursive: true });
      for (const old of fs.readdirSync(odir)) if (old.endsWith('.png')) fs.unlinkSync(path.join(odir, old));
      manifest[`${set}/${piece}`] = {};
      for (const engine of engines) {
        const svg = path.join(dir, `${engine}.svg`);
        if (!fs.existsSync(svg)) continue;
        let hits = [];
        try { hits = JSON.parse(fs.readFileSync(path.join(dir, `lint.${engine}.json`), 'utf8')); } catch (e) { /* none */ }
        let vrv = null;
        if (engine === 'verovio') {
          vrv = JSON.parse(fs.readFileSync(path.join(dir, 'verovio.ink.json'), 'utf8'));
          if (vrv.error) continue;
        }
        try {
          const size = await render(page, svg, hits, vrv, PX);
          const tiles = [];
          for (let x = 0, i = 0; x < size.width; x += TILE, i++) {
            const w = Math.min(TILE, size.width - x);
            const file = path.join(odir, `${engine}_${i}.png`);
            await page.screenshot({ path: file, clip: { x, y: 0, width: w, height: size.height }, captureBeyondViewport: true });
            tiles.push({ file: path.relative(out, file), w, h: size.height });
          }
          manifest[`${set}/${piece}`][engine] = tiles;
        } catch (e) {
          console.log(set, piece, engine, 'failed', String(e).slice(0, 200));
        }
      }
      console.log(`${set}/${piece}`);
    }
  }
  const mf = path.join(out, 'manifest.json');
  let prev = {};
  if (only && fs.existsSync(mf)) prev = JSON.parse(fs.readFileSync(mf, 'utf8'));
  fs.writeFileSync(mf, JSON.stringify({ ...prev, ...manifest, _px: PX }, null, 1));
  console.log(`shot in ${((Date.now() - t0) / 1000).toFixed(1)} s`);
  await browser.close();
})();
