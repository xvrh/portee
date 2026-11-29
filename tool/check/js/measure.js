// Measures what Verovio drew: opens each verovio.svg in headless Chrome and
// writes verovio.ink.json next to it, in the vocabulary the Dart adapters
// use (staff spaces, x from the first staff's left end, y down from its top
// line), with the transform the contact sheet needs to draw outlines back.
//
//   node measure.js DATA_DIR [--only=substr]
const fs = require('fs');
const path = require('path');
const puppeteer = require(path.resolve(__dirname, '../node_modules/puppeteer-core'));

const chrome = process.env.CHROME || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');
const data = path.resolve(process.argv[2]);
const only = (process.argv.find((a) => a.startsWith('--only=')) || '').slice(7);
const leipzig = fs.readFileSync(
  require('child_process').execFileSync(path.resolve(__dirname, '../.venv/bin/python'), ['-c', 'import verovio, os; print(os.path.join(os.path.dirname(verovio.__file__), "data", "Leipzig.xml"))']).toString().trim(), 'utf8');
const glyphNames = {};
for (const m of leipzig.matchAll(/<g c="([0-9A-F]+)"[^>]* n="([^"]+)"/g)) glyphNames[m[1]] = m[2];

function pageMeasure(glyphNames) {
  const root = document.documentElement;
  const inv = root.getScreenCTM().inverse();
  const toRoot = (p) => p.matrixTransform(inv);
  const ptsRoot = (el, pts) => {
    const m = el.getScreenCTM();
    return pts.map(([x, y]) => {
      const p = toRoot(new DOMPoint(x, y).matrixTransform(m));
      return [p.x, p.y];
    });
  };
  const scaleOf = (el) => {
    const m = el.getScreenCTM();
    return Math.hypot(m.a, m.b) * Math.hypot(inv.a, inv.b);
  };
  const rectRoot = (el) => {
    const r = el.getBoundingClientRect();
    const a = toRoot(new DOMPoint(r.left, r.top));
    const b = toRoot(new DOMPoint(r.right, r.bottom));
    return [a.x, a.y, b.x, b.y];
  };
  const visible = (el) => !el.closest('.placeholder') && getComputedStyle(el).visibility !== 'hidden';

  const firstStaff = document.querySelector('g.measure g.staff');
  if (!firstStaff) return { error: 'no staff' };
  const lines = [...firstStaff.children].filter((c) => c.tagName === 'path')
    .map((p) => ptsRoot(p, [[p.getPointAtLength(0).x, p.getPointAtLength(0).y]])[0]);
  lines.sort((a, b) => a[1] - b[1]);
  if (lines.length < 1) return { error: 'staff lines not found' };
  const onePath = [...firstStaff.children].find((c) => c.tagName === 'path');
  // Verovio's staff space is 180 units of its definition scale; a one-line
  // staff has no second line to measure it from, and its line is the middle one.
  const spu = lines.length > 1
    ? (lines[lines.length - 1][1] - lines[0][1]) / (lines.length - 1)
    : 180 * scaleOf(onePath);
  const x0 = Math.min(...lines.map((l) => l[0]));
  const y0 = lines.length > 1 ? lines[0][1] : lines[0][1] - 2 * spu;
  const nx = (x) => (x - x0) / spu;
  const ny = (y) => (y - y0) / spu;
  const nbox = (b) => [nx(b[0]), ny(b[1]), nx(b[2]), ny(b[3])];
  const npts = (pts) => pts.map(([x, y]) => [nx(x), ny(y)]);

  const firstMeasure = document.querySelector('g.measure');
  const staffTops = [...firstMeasure.querySelectorAll(':scope > g.staff')].map((s) => {
    const ys = [...s.children].filter((c) => c.tagName === 'path')
      .map((p) => ny(ptsRoot(p, [[p.getPointAtLength(0).x, p.getPointAtLength(0).y]])[0][1]));
    return ys.length > 1 ? Math.min(...ys) : ys[0] - 2;
  });
  const staffOf = (el, box) => {
    const st = el.closest('g.staff');
    if (st) {
      const m = st.parentElement;
      return [...m.querySelectorAll(':scope > g.staff')].indexOf(st);
    }
    if (!box) return null;
    const cy = (box[1] + box[3]) / 2;
    let best = 0;
    staffTops.forEach((t, i) => { if (cy >= t - 3) best = i; });
    return best;
  };
  const ownerOf = (el) => {
    const o = el.closest('g.chord') || el.closest('g.note') || el.closest('g.rest') || el.closest('g.mRest');
    return o ? o.id : null;
  };
  const out = [];
  const push = (k, el, box, extra = {}) => {
    const b = nbox(box);
    if (!b.every(Number.isFinite)) return;
    out.push({ k, b, s: staffOf(el, b), o: ownerOf(el), ...extra });
  };
  const glyphOf = (use) => {
    const href = use.getAttribute('xlink:href') || use.getAttribute('href') || '';
    const code = (href.match(/#([0-9A-F]{4,5})-/) || [])[1];
    return glyphNames[code] || code || null;
  };
  const uses = (sel, kind, extra = () => ({})) => {
    for (const u of document.querySelectorAll(sel)) {
      if (!visible(u)) continue;
      push(typeof kind === 'function' ? kind(u) : kind, u, rectRoot(u), { g: glyphOf(u), ...extra(u) });
    }
  };
  const lineOf = (el, kind, extra = {}) => {
    const len = el.getTotalLength();
    const a = el.getPointAtLength(0), b = el.getPointAtLength(len);
    const pts = ptsRoot(el, [[a.x, a.y], [b.x, b.y]]);
    const w = parseFloat(el.getAttribute('stroke-width') || getComputedStyle(el).strokeWidth || '0') * scaleOf(el);
    const box = [Math.min(pts[0][0], pts[1][0]) - w / 2, Math.min(pts[0][1], pts[1][1]) - w / 2,
      Math.max(pts[0][0], pts[1][0]) + w / 2, Math.max(pts[0][1], pts[1][1]) + w / 2];
    push(kind, el, box, { p: npts(pts), w: w / spu, ...extra });
  };
  const curveOf = (el, kind, extra = {}) => {
    const len = el.getTotalLength();
    const n = 32;
    const local = [];
    for (let i = 0; i <= n; i++) { const p = el.getPointAtLength(len * i / n); local.push([p.x, p.y]); }
    const pts = ptsRoot(el, local);
    const w = parseFloat(el.getAttribute('stroke-width') || '0') * scaleOf(el);
    push(kind, el, rectRoot(el), { p: npts(pts), w: w / spu, ...extra });
  };
  // A slur is drawn as one cubic out along one edge and one back along the
  // other; its centreline is their mean. A dashed one is the centreline.
  const centreOf = (el) => {
    const v = (el.getAttribute('d').match(/-?[\d.]+/g) || []).map(Number);
    const at = (i) => [v[2 * i], v[2 * i + 1]];
    if (v.length < 8) return null;
    const mean = (a, b) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    const c = v.length >= 14 ? [at(0), mean(at(1), at(5)), mean(at(2), at(4)), at(3)] : [at(0), at(1), at(2), at(3)];
    const pts = [];
    for (let i = 0; i <= 32; i++) {
      const t = i / 32, u = 1 - t;
      const w = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t];
      pts.push([0, 1].map((axis) => w.reduce((sum, k, j) => sum + k * c[j][axis], 0)));
    }
    return npts(ptsRoot(el, pts));
  };
  const polyOf = (el, kind, extra = {}) => {
    const pts = [...el.points].map((p) => [p.x, p.y]);
    push(kind, el, rectRoot(el), { p: npts(ptsRoot(el, pts)), ...extra });
  };
  const SMUFL = /Leipzig|Bravura|Leland|Petaluma|Gootville/;
  const texts = (el, kind, extra = {}) => {
    for (const t of el.querySelectorAll('text')) {
      if (!visible(t)) continue;
      const base = ptsRoot(t, [[parseFloat(t.getAttribute('x') || 0), parseFloat(t.getAttribute('y') || 0)]])[0][1];
      const leaves = [...t.querySelectorAll('tspan')].filter((s) => !s.querySelector('tspan') && s.textContent.trim());
      if (!leaves.length) continue;
      let l = Infinity, r = -Infinity, top = Infinity, bottom = -Infinity, str = '';
      for (const s of leaves) {
        const cs = getComputedStyle(s);
        const size = parseFloat(cs.fontSize) * scaleOf(s);
        const rr = rectRoot(s);
        l = Math.min(l, rr[0]); r = Math.max(r, rr[2]);
        const smufl = SMUFL.test(cs.fontFamily);
        top = Math.min(top, base - (smufl ? 0.6 : 0.68) * size);
        bottom = Math.max(bottom, base + (smufl ? 0.1 : 0.18) * size);
        str += s.textContent.trim();
      }
      push(kind, t, [l, top, r, bottom], { t: str, ...extra });
    }
  };

  uses('g.notehead use', 'notehead', (u) => ({ nid: (u.closest('g.note') || {}).id }));
  for (const p of document.querySelectorAll('g.stem path')) lineOf(p, 'stem');
  uses('g.flag use', 'flag');
  uses('g.accid use', 'accidental');
  for (const e of document.querySelectorAll('g.dots ellipse')) push('dot', e, rectRoot(e));
  uses('g.rest use, g.mRest use, g.multiRest use', 'rest');
  for (const p of document.querySelectorAll('g.ledgerLines path')) lineOf(p, 'ledger');
  for (const p of document.querySelectorAll('g.beam polygon, g.beamSpan polygon')) polyOf(p, 'beam');
  for (const st of document.querySelectorAll('g.staff')) {
    for (const p of st.children) if (p.tagName === 'path') lineOf(p, 'staffLine');
  }
  for (const b of document.querySelectorAll('g.barLine')) {
    for (const p of b.querySelectorAll('path')) lineOf(p, 'barline');
    for (const u of b.querySelectorAll('use, ellipse')) push('repeat', u, rectRoot(u), { m: b.id });
  }
  uses('g.clef use', 'clef');
  uses('g.keySig use', 'keySig');
  uses('g.meterSig use', 'timeSig');
  uses('g.artic use', 'articulation');
  uses('g.fermata use', 'fermata');
  uses('g.breath use, g.caesura use', 'breath');
  for (const g of document.querySelectorAll('g.trill, g.mordent, g.turn, g.ornam')) {
    for (const u of g.querySelectorAll('use')) {
      const name = glyphOf(u) || '';
      push(name.startsWith('wiggle') ? 'ornamentLine' : 'ornament', u, rectRoot(u), { g: name, m: g.id });
    }
    for (const p of g.querySelectorAll('path')) lineOf(p, 'ornamentLine');
  }
  for (const g of document.querySelectorAll('g.dynam')) {
    for (const u of g.querySelectorAll('use')) push('dynamics', u, rectRoot(u), { g: glyphOf(u), m: g.id });
    texts(g, 'dynamics', { m: g.id });
  }
  for (const g of document.querySelectorAll('g.hairpin')) {
    for (const p of g.querySelectorAll('polyline, path')) {
      if (p.tagName === 'polyline') polyOf(p, 'hairpin', { m: g.id, w: 0.1 });
      else lineOf(p, 'hairpin', { m: g.id });
    }
  }
  for (const kind of ['slur', 'tie']) {
    for (const g of document.querySelectorAll(`g.${kind}`)) {
      for (const p of g.querySelectorAll('path')) curveOf(p, kind, { m: g.id, cl: centreOf(p) });
    }
  }
  for (const g of document.querySelectorAll('g.syl')) {
    texts(g, 'lyric');
    for (const r of g.querySelectorAll('rect, path, line')) push('lyricLine', r, rectRoot(r));
  }
  for (const g of document.querySelectorAll('g.verse g.label')) texts(g, 'lyricLabel');
  for (const g of document.querySelectorAll('g.label')) if (!g.closest('g.verse')) texts(g, 'label');
  for (const g of document.querySelectorAll('g.harm')) texts(g, 'chordSymbol', { m: g.id });
  for (const g of document.querySelectorAll('g.tempo')) texts(g, 'tempo', { m: g.id });
  for (const g of document.querySelectorAll('g.dir')) {
    texts(g, 'text', { m: g.id });
    for (const p of g.querySelectorAll('path, polyline')) push('other', p, rectRoot(p));
  }
  for (const g of document.querySelectorAll('g.reh')) texts(g, 'navigation', { m: g.id });
  for (const g of document.querySelectorAll('g.ending')) {
    for (const p of g.querySelectorAll('path, polyline')) push('volta', p, rectRoot(p), { m: g.id });
    texts(g, 'volta', { m: g.id });
  }
  for (const g of document.querySelectorAll('g.tuplet')) {
    for (const u of g.querySelectorAll('g.tupletNum use')) push('tuplet', u, rectRoot(u), { m: g.id });
    for (const p of g.querySelectorAll('g.tupletBracket path, g.tupletBracket polyline')) push('tupletBracket', p, rectRoot(p));
  }
  for (const g of document.querySelectorAll('g.grpSym')) push('brace', g, rectRoot(g));
  for (const g of document.querySelectorAll('g.mNum')) texts(g, 'label');

  const vb = root.viewBox.baseVal;
  return { ink: out, xform: [x0, y0, spu], viewBox: [vb.x, vb.y, vb.width, vb.height],
    origin: [nx(vb.x), ny(vb.y)], size: [vb.width / spu, vb.height / spu] };
}

(async () => {
  const browser = await puppeteer.launch({ executablePath: chrome, headless: 'new',
    args: ['--allow-file-access-from-files', '--no-first-run', '--disable-gpu'] });
  const page = await browser.newPage();
  await page.setViewport({ width: 1600, height: 1000 });
  const dirs = [];
  for (const set of fs.readdirSync(data)) {
    for (const piece of fs.readdirSync(path.join(data, set))) {
      if (only && !`${set}/${piece}`.includes(only)) continue;
      if (fs.existsSync(path.join(data, set, piece, 'verovio.svg'))) dirs.push(path.join(data, set, piece));
    }
  }
  const t0 = Date.now();
  for (const dir of dirs.sort()) {
    const t = Date.now();
    let result;
    try {
      await page.goto('file://' + path.join(dir, 'verovio.svg'), { waitUntil: 'load' });
      result = await page.evaluate(pageMeasure, glyphNames);
    } catch (e) {
      result = { error: String(e).slice(0, 500) };
    }
    fs.writeFileSync(path.join(dir, 'verovio.ink.json'), JSON.stringify(result));
    console.log(path.relative(data, dir), result.error || `${result.ink.length} items`, `${Date.now() - t} ms`);
  }
  console.log(`measured ${dirs.length} in ${((Date.now() - t0) / 1000).toFixed(1)} s`);
  await browser.close();
})();
