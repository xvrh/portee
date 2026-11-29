// The web side of the benchmark: serves the built pages on the loopback,
// cross-origin isolated and uncached, and visits each build in a new browser
// context of headless Chrome. Prints the visits and the download sizes.
//
//   node web.mjs BUILD_DIR PIECES_JSON [--visits=5] [--budget=300]
//
// BUILD_DIR holds js/{main,empty}.dart.js and wasm/{main,empty}.{mjs,wasm}.
// PIECES_JSON maps each piece name to its path.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';
import puppeteer from 'puppeteer-core';

const here = path.dirname(fileURLToPath(import.meta.url));
const [build, piecesFile] = process.argv.slice(2).map((a) => path.resolve(a));
const option = (name, fallback) => {
  const found = process.argv.find((a) => a.startsWith(`--${name}=`));
  return found ? Number(found.slice(name.length + 3)) : fallback;
};
const visits = option('visits', 5);
const budget = option('budget', 300);
const pieces = JSON.parse(fs.readFileSync(piecesFile));
const verovio = path.join(here, '../node_modules/verovio/dist');
const chrome = process.env.CHROME || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');

const types = {
  '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript',
  '.wasm': 'application/wasm', '.musicxml': 'text/plain',
};

function fileFor(url) {
  const [, root, ...rest] = url.pathname.split('/');
  if (root === 'index.html') return path.join(here, 'index.html');
  if (root === 'pieces') return pieces[rest[0]];
  if (root === 'verovio') return path.join(verovio, rest[0]);
  return path.join(build, root, ...rest);
}

const server = http.createServer((request, response) => {
  const file = fileFor(new URL(request.url, 'http://localhost'));
  if (!file || !fs.existsSync(file)) {
    response.writeHead(404).end();
    return;
  }
  response.writeHead(200, {
    'Content-Type': types[path.extname(file)] ?? 'application/octet-stream',
    'Cross-Origin-Opener-Policy': 'same-origin',
    'Cross-Origin-Embedder-Policy': 'require-corp',
    'Cross-Origin-Resource-Policy': 'same-origin',
    'Cache-Control': 'no-store',
  });
  fs.createReadStream(file).pipe(response);
});

const brotli = (...files) => files.reduce((sum, file) => sum + zlib.brotliCompressSync(
  fs.readFileSync(file),
  { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 11 } },
).length, 0);

const sizes = () => {
  const of = (dir, name, ...extensions) => brotli(...extensions.map((e) => path.join(build, dir, `${name}.${e}`)));
  const js = of('js', 'main', 'dart.js');
  const wasm = of('wasm', 'main', 'wasm', 'mjs');
  return {
    js: { download: js, added: js - of('js', 'empty', 'dart.js') },
    wasm: { download: wasm, added: wasm - of('wasm', 'empty', 'wasm', 'mjs') },
    verovio: { download: brotli(path.join(verovio, 'verovio-module.mjs'), path.join(verovio, 'verovio.mjs')) },
  };
};

const median = (values) => [...values].sort((a, b) => a - b)[values.length >> 1];

// The same shape as the visits, each number the median over them.
const medians = (all) => typeof all[0] === 'number'
  ? median(all)
  : Object.fromEntries(Object.keys(all[0]).map((key) => [key, medians(all.map((one) => one[key]))]));

async function main() {
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  const browser = await puppeteer.launch({ executablePath: chrome, headless: true, protocolTimeout: 0 });
  const results = { sizes: sizes() };
  try {
    for (const kind of ['js', 'wasm', 'verovio']) {
      const runs = [];
      for (let visit = 0; visit < visits; visit++) {
        const context = await browser.createBrowserContext();
        const page = await context.newPage();
        await page.setCacheEnabled(false);
        const errors = [];
        page.on('pageerror', (error) => errors.push(String(error)));
        page.on('console', (message) => message.type() === 'error' && errors.push(message.text()));
        await page.goto(`${origin}/index.html?kind=${kind}&budget=${budget}&names=${Object.keys(pieces)}`);
        await page.waitForFunction('window.benchResult || window.benchError', { timeout: 0, polling: 500 });
        const { result, error, isolated } = await page.evaluate(() => ({
          result: window.benchResult, error: window.benchError, isolated: crossOriginIsolated,
        }));
        await context.close();
        if (error || !isolated) {
          throw new Error(`${kind}: ${error ?? 'not cross-origin isolated'} ${errors.join('; ')}`);
        }
        runs.push(result);
      }
      results[kind] = medians(runs);
    }
  } finally {
    await browser.close();
    server.close();
  }
  console.log(JSON.stringify(results));
}

await main();
