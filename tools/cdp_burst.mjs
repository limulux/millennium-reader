// 抓取抽出动画的逐帧画面 + 关闭阅读器后的书架状态。
//
// 用法：node tools/cdp_burst.mjs [url] [width] [height]
// 产物：tools/out/burst_XX.png（按时间顺序）、tools/out/after_close.png
//
// 为什么用 screencast：Page.captureScreenshot 一次要 100ms+，
// 抓不到 200ms 的抽出动画；Page.startScreencast 由浏览器在每次提交时推帧。

import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

const EDGE = 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const PORT = 9222;
const URL = process.argv[2] || 'http://127.0.0.1:8765/';
const W = Number(process.argv[3] || 1280);
const H = Number(process.argv[4] || 900);
const OUT = 'tools/out';

mkdirSync(OUT, { recursive: true });

const proc = spawn(
  EDGE,
  [
    '--headless=new',
    `--remote-debugging-port=${PORT}`,
    `--user-data-dir=${process.cwd()}/.edge-profile`,
    `--window-size=${W},${H}`,
    '--use-gl=swiftshader',
    '--enable-unsafe-swiftshader',
    '--no-first-run',
    '--disable-extensions',
    'about:blank',
  ],
  { stdio: 'ignore' },
);

async function findTarget() {
  for (let i = 0; i < 60; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
      const t = list.find((x) => x.type === 'page');
      if (t) return t;
    } catch {
      /* 端口还没起来 */
    }
    await sleep(250);
  }
  return null;
}

const target = await findTarget();
if (!target) {
  console.error('CDP 未就绪');
  proc.kill();
  process.exit(1);
}

const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((res, rej) => {
  ws.onopen = res;
  ws.onerror = rej;
});

let seq = 0;
const pending = new Map();
const logs = [];
const frames = [];
let recording = false;

const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const id = ++seq;
    pending.set(id, { resolve, reject });
    ws.send(JSON.stringify({ id, method, params }));
  });

ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    const { resolve, reject } = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) reject(new Error(JSON.stringify(msg.error)));
    else resolve(msg.result);
    return;
  }
  if (msg.method === 'Page.screencastFrame') {
    if (recording) frames.push(msg.params.data);
    send('Page.screencastFrameAck', { sessionId: msg.params.sessionId }).catch(() => {});
    return;
  }
  if (msg.method === 'Runtime.consoleAPICalled') {
    const text = msg.params.args.map((a) => a.value ?? a.description ?? '').join(' ');
    logs.push(`[console.${msg.params.type}] ${text}`);
  } else if (msg.method === 'Runtime.exceptionThrown') {
    const d = msg.params.exceptionDetails;
    logs.push(`[exception] ${d.exception?.description || d.text}`);
  } else if (msg.method === 'Log.entryAdded') {
    const e = msg.params.entry;
    if (e.level === 'error') logs.push(`[log.error] ${e.text} ${e.url || ''}`);
  }
};

async function shot(name) {
  const { data } = await send('Page.captureScreenshot', { format: 'png' });
  writeFileSync(`${OUT}/${name}`, Buffer.from(data, 'base64'));
  console.log('shot', name);
}

async function click(x, y) {
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  await send('Input.dispatchMouseEvent', {
    type: 'mousePressed',
    x,
    y,
    button: 'left',
    clickCount: 1,
  });
  await sleep(60);
  await send('Input.dispatchMouseEvent', {
    type: 'mouseReleased',
    x,
    y,
    button: 'left',
    clickCount: 1,
  });
}

await send('Page.enable');
await send('Runtime.enable');
await send('Log.enable');
await send('Emulation.setDeviceMetricsOverride', {
  width: W,
  height: H,
  deviceScaleFactor: 1,
  mobile: false,
});

await send('Page.navigate', { url: URL });
await sleep(9000);
await shot('burst_shelf_before.png');

// 第一本书的书脊中心（按视口比例估算，与 cdp_drive 的 89,630 @1280x900 一致）
const bx = Math.round(89 * (W / 1280));
const by = Math.round(630 * (H / 900));

await send('Page.startScreencast', { format: 'png', everyNthFrame: 1 });
recording = true;
await click(bx, by);
await sleep(1600);
recording = false;
await send('Page.stopScreencast');

frames.forEach((b64, i) => {
  writeFileSync(`${OUT}/burst_${String(i).padStart(2, '0')}.png`, Buffer.from(b64, 'base64'));
});
console.log(`frames: ${frames.length}`);

// 关闭阅读器（左上角返回箭头）→ 看书架是否恢复原状
await click(28, 26);
await sleep(1500);
await shot('after_close.png');

console.log('--- console / errors ---');
console.log(logs.length ? logs.join('\n') : '(none)');

ws.close();
proc.kill();
process.exit(0);
