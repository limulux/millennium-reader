// 真实浏览器驱动（Edge DevTools Protocol，无需安装任何依赖）。
//
// 用法：node tools/cdp_drive.mjs [url]
// 作用：启动无头 Edge → 打开页面 → 截图 → 点击第一本书 → 截图 → 输出控制台报错。
// 产物：tools/out/*.png
//
// 为什么需要它：headless --screenshot 只能看静态画面、点不了按钮，
// 交互链路（抽出 → 进阅读器 → 翻页）必须用能派发鼠标事件的驱动来验。

import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

const EDGE = 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const PORT = 9222;
const URL = process.argv[2] || 'http://127.0.0.1:8765/';
const OUT = 'tools/out';

mkdirSync(OUT, { recursive: true });

const proc = spawn(
  EDGE,
  [
    '--headless=new',
    `--remote-debugging-port=${PORT}`,
    `--user-data-dir=${process.cwd()}/.edge-profile`,
    '--window-size=1280,900',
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

ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    const { resolve, reject } = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) reject(new Error(JSON.stringify(msg.error)));
    else resolve(msg.result);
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

const send = (method, params = {}) =>
  new Promise((resolve, reject) => {
    const id = ++seq;
    pending.set(id, { resolve, reject });
    ws.send(JSON.stringify({ id, method, params }));
  });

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
  await sleep(80);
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
  width: 1280,
  height: 900,
  deviceScaleFactor: 1,
  mobile: false,
});

await send('Page.navigate', { url: URL });
await sleep(8000);
await shot('01_shelf.png');

// 点第一本书（书脊中心，坐标取自 widget 测试实测的 tile rect）
await click(89, 630);
await sleep(350);
await shot('02_pulling.png');
await sleep(1800);
await shot('03_after_click.png');

// 若已进入阅读器：点右侧 1/3 翻页
await click(1100, 500);
await sleep(1200);
await shot('04_after_tap_turn.png');

console.log('--- console / errors ---');
console.log(logs.length ? logs.join('\n') : '(none)');

ws.close();
proc.kill();
process.exit(0);
