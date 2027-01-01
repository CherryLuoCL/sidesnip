// Records real pages in a separate, private Chrome and compares the long picture with the page as Chrome itself renders it.
//   node web.mjs <Sidesnip test app> <folder for results> [page names...]
import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs'; import path from 'node:path'; import os from 'node:os';
const [app, out, ...only] = process.argv.slice(2), here = import.meta.dirname, sleep = ms => new Promise(r => setTimeout(r, ms));
fs.mkdirSync(out, { recursive: true });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'sidesnip-web-')), bin = path.join(app, 'Contents/MacOS/Sidesnip');
const pages = {
  local: { url: 'file://' + path.join(here, 'page.html'), left: 180, top: 70 },
  mdn: { url: 'https://developer.mozilla.org/en-US/docs/Web/CSS/position', left: 245, right: 315, top: 165, bottom: 40, skip: [1390, 1970] },
  wiki: { url: 'https://en.wikipedia.org/wiki/Screenshot', left: 20, top: 0, bottom: 140 },
};
// The flag alone no longer keeps the translate bubble away, which lies over the page and is recorded with it.
fs.mkdirSync(path.join(profile, 'Default'), { recursive: true });
fs.writeFileSync(path.join(profile, 'Default', 'Preferences'), JSON.stringify({ translate: { enabled: false } }));
// In the background: whoever is working at the computer keeps the focus, and only this browser is ever recorded.
execFileSync('/usr/bin/open', ['-n', '-g', '-a', 'Google Chrome', '--args', '--incognito', '--no-first-run', '--no-default-browser-check', '--disable-sync', '--use-mock-keychain',
  '--password-store=basic', '--disable-extensions', '--disable-backgrounding-occluded-windows', '--disable-renderer-backgrounding', '--disable-background-timer-throttling',
  '--disable-features=Translate,MacWebContentsOcclusion,CalculateNativeWinOcclusion', `--user-data-dir=${profile}`, '--remote-debugging-port=0', '--window-position=60,50', '--window-size=1100,820', 'about:blank']);
let pid = 0;
let bad = 0; const check = (ok, s) => { console.log((ok ? '  通过 ' : '  失败 ') + s); if (!ok) bad++; };
try {
  const portFile = path.join(profile, 'DevToolsActivePort');
  for (let i = 0; i < 100 && !fs.existsSync(portFile); i++) await sleep(100);
  await sleep(300);
  pid = Number(execFileSync('/usr/bin/pgrep', ['-f', `Chrome --incognito.*${path.basename(profile)}`]).toString().trim().split('\n')[0]);
  const port = fs.readFileSync(portFile, 'utf8').split('\n')[0];
  let target; for (let i = 0; i < 50 && !target; i++) { target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === 'page'); await sleep(100); }
  const ws = new WebSocket(target.webSocketDebuggerUrl); await new Promise(r => ws.onopen = r);
  let id = 0; const waiting = new Map();
  ws.onmessage = m => { const d = JSON.parse(m.data); if (waiting.has(d.id)) { const [y, n] = waiting.get(d.id); waiting.delete(d.id); d.error ? n(new Error(d.error.message)) : y(d.result); } };
  const cdp = (method, params = {}) => new Promise((y, n) => { waiting.set(++id, [y, n]); ws.send(JSON.stringify({ id, method, params })); });
  const js = async e => (await cdp('Runtime.evaluate', { expression: e, awaitPromise: true, returnByValue: true })).result.value;
  await cdp('Page.enable');

  async function record(name, region, during) {
    const dir = fs.mkdtempSync(path.join(out, 'run-'));
    fs.writeFileSync(path.join(dir, 'region.json'), JSON.stringify({ region, pid }));
    execFileSync('/usr/bin/open', ['-n', '-g', app, '--args', dir]);
    const until = async (n, s) => { for (let i = 0; i < s * 50; i++) { if (fs.existsSync(path.join(dir, n))) return true; if (fs.existsSync(path.join(dir, 'stats.json'))) return false; await sleep(20); } return false; };
    if (!await until('ready', 8)) { console.log('  没有开始：', fs.existsSync(path.join(dir, 'stats.json')) ? fs.readFileSync(path.join(dir, 'stats.json'), 'utf8') : '超时'); fs.writeFileSync(path.join(dir, 'stop'), ''); return null; }
    await during();
    await sleep(150);
    fs.writeFileSync(path.join(dir, 'stop'), '');
    for (let i = 0; i < 500 && !fs.existsSync(path.join(dir, 'stats.json')); i++) await sleep(20);
    const stats = JSON.parse(fs.readFileSync(path.join(dir, 'stats.json'), 'utf8')), png = path.join(out, `${name}.png`);
    fs.copyFileSync(path.join(dir, 'long.png'), png); if (stats.lost) { fs.renameSync(dir, path.join(out, `trace-${name}`)); } else fs.rmSync(dir, { recursive: true });
    return { ...stats, png };
  }

  for (const [name, p] of Object.entries(pages)) {
    if (only.length && !only.includes(name)) continue;
    console.log(`网页 ${name}`);
    await cdp('Page.navigate', { url: p.url });
    for (let i = 0; i < 100; i++) { await sleep(100); if (await js('document.readyState') === 'complete') break; }
    await js(`document.head.insertAdjacentHTML('beforeend','<style>::-webkit-scrollbar{display:none}</style>')`);     // the reference has none either
    // Blinking dots look different at every moment, in the reference too. The local page has no such thing.
    if (name !== 'local') await js(`document.head.insertAdjacentHTML('beforeend','<style>*,*::before,*::after{animation:none!important;transition:none!important}</style>')`);
    await sleep(1200);
    const g = await js(`({x:screenX,y:screenY+outerHeight-innerHeight,w:innerWidth,h:innerHeight,dpr:devicePixelRatio,full:document.documentElement.scrollHeight})`);
    const region = [g.x, g.y, g.w, g.h], depth = Math.min(g.full - g.h, 4000);
    const wheel = async d => { await cdp('Input.synthesizeScrollGesture', { x: g.w / 2, y: g.h / 2, yDistance: -d, speed: 3000, gestureSourceType: 'mouse', preventFling: true }); await sleep(250); let y = -1; for (let i = 0; i < 40; i++) { const n = await js('scrollY'); if (n === y) break; y = n; await sleep(60); } return y; };
    // Look at everything once, so that pictures are loaded in the reference as well.
    await js(`(async()=>{for(let y=0;y<=${depth + g.h};y+=400){scrollTo(0,y);await new Promise(r=>setTimeout(r,40))}scrollTo(0,0)})()`); await sleep(400);
    const shot = await cdp('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true, clip: { x: 0, y: 0, width: g.w, height: g.full, scale: 1 } });
    const truth = path.join(out, `${name}-truth.png`); fs.writeFileSync(truth, Buffer.from(shot.data, 'base64'));
    if (name === 'local') { await cdp('Page.reload'); await sleep(800); await js(`document.head.insertAdjacentHTML('beforeend','<style>::-webkit-scrollbar{display:none}</style>')`); await sleep(400); }
    for (const [way, start, moves] of [['向下', 0, [depth]], ['向上', depth, [-depth]], ['来回', Math.round(depth / 2), [-depth * .3, depth * .8, -depth]]]) {
      await js(`scrollTo({top:${start},behavior:'instant'})`); await sleep(400);
      const seen = [await js('scrollY')];
      const r = await record(`${name}-${way}`, region, async () => { for (const d of moves) seen.push(await wheel(d)); await sleep(200); seen.push(await js('scrollY')); });
      if (!r) { bad++; continue; }
      const low = Math.min(...seen), high = Math.max(...seen), want = depth === g.full - g.h && low === 0 ? g.full * g.dpr : Math.round((high - low + g.h) * g.dpr);
      console.log(`        滚动 ${low} 到 ${high}，${r.captured} 帧，丢失 ${r.lost}，拼一帧 ${r.joinMs.toFixed(1)} 毫秒，首帧 ${r.firstFrameMs.toFixed(0)} 毫秒`);
      check(r.lost === 0 && Math.abs(r.rows - want) <= 2, `${way}：${r.rows} 行，应为 ${want}`);
      if (low === 0) {
        const c = JSON.parse(execFileSync(bin, ['compare', r.png, truth, ...[p.left ?? 0, p.right ?? 24, p.top ?? 0, p.bottom ?? 12].map(v => String(Math.round(v * g.dpr)))]));
        if (p.skip) { c.runs = c.runs.filter(([at, n]) => at < p.skip[0] || at + n > p.skip[1]); c.longestBad = Math.max(0, ...c.runs.map(q => q[1])); c.badRows = c.runs.reduce((a, q) => a + q[1], 0); }     // a demo with its own scroll bars
        check(c.longestBad <= 6, `${way}：与浏览器导出的整页图一致，不同的行 ${c.badRows}${c.badRows ? '，位置 [行, 行数, 左, 右] ' + JSON.stringify(c.runs) : ''}`);
      }
    }
  }
} catch (e) { console.log('出错', e); bad++; }
finally { if (pid) process.kill(pid); await sleep(800); fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5 }); }
console.log(bad ? `${bad} 项失败` : '全部通过'); process.exit(bad ? 1 : 0);
