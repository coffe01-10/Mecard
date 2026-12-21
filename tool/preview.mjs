// Local-only preview of a completed Flutter web build. No dependencies required.
import http from 'node:http';
import { createReadStream, existsSync, statSync } from 'node:fs';
import { resolve, extname, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.ico': 'image/x-icon', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.otf': 'font/otf', '.frag': 'text/plain; charset=utf-8', '.txt': 'text/plain; charset=utf-8', '.bin': 'application/octet-stream' };

export function createPreviewServer({ buildRoot = resolve('build/web'), publicRoot = resolve('web') } = {}) {
  // Flutter's incremental bundle can omit these unchanged files after a rebuild.
  // Serve the same public sources directly so SQLite stays available in preview.
  const databaseAssets = new Map([
    ['/sqlite3.wasm', resolve(publicRoot, 'sqlite3.wasm')],
    ['/drift_worker.dart.js', resolve(publicRoot, 'drift_worker.dart.js')],
  ]);
  return http.createServer((request, response) => {
    const url = new URL(request.url, 'http://localhost');
    if (url.pathname === '/reset') {
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.setHeader('Cache-Control', 'no-store');
      response.end(`<!doctype html><meta charset="utf-8"><link rel="icon" type="image/png" href="/favicon.png"><title>刷新预览</title><p>正在清掉旧的预览缓存…</p><script>
        (async () => {
          if ('serviceWorker' in navigator) {
            const regs = await navigator.serviceWorker.getRegistrations();
            await Promise.all(regs.map((reg) => reg.unregister()));
          }
          if (window.caches) {
            const keys = await caches.keys();
            await Promise.all(keys.map((key) => caches.delete(key)));
          }
          location.replace('/phone');
        })();
      </script>`);
      return;
    }
    if (url.pathname === '/tablet') {
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.setHeader('Cache-Control', 'no-store');
      response.end(`<!doctype html><meta charset="utf-8"><link rel="icon" type="image/png" href="/favicon.png"><title>Mecard · 平板预览</title>
        <style>body{margin:0;background:#e6e9ef;color:#344767;font:14px system-ui;display:flex;align-items:center;flex-direction:column;min-height:100vh}nav{display:flex;align-items:center;gap:12px;height:48px;flex-shrink:0}button{border:1px solid #cbd2e0;border-radius:20px;padding:7px 14px;background:#fff;color:inherit;cursor:pointer}button[aria-pressed=true]{background:#d8e2fc}#device{position:relative;flex-shrink:0}iframe{position:absolute;left:0;top:0;border:0;border-radius:24px;background:white;box-shadow:0 12px 48px #16243b25;transform-origin:top left}</style>
        <nav><button id="landscape" aria-pressed="true">横屏</button><button id="portrait" aria-pressed="false">竖屏</button><span id="size">1280 × 800</span></nav>
        <div id="device"><iframe src="/" title="Mecard 平板界面"></iframe></div>
        <script>
          const frame=document.querySelector('iframe'),device=document.querySelector('#device');
          let width=1280,height=800;
          function fit(){const scale=Math.min(1,(innerWidth-24)/width,(innerHeight-64)/height);frame.style.width=width+'px';frame.style.height=height+'px';frame.style.transform='scale('+scale+')';device.style.width=width*scale+'px';device.style.height=height*scale+'px';}
          for(const mode of ['landscape','portrait'])document.getElementById(mode).onclick=()=>{width=mode==='landscape'?1280:800;height=mode==='landscape'?800:1100;document.getElementById('size').textContent=width+' × '+height;for(const id of ['landscape','portrait'])document.getElementById(id).setAttribute('aria-pressed',String(id===mode));fit();};
          addEventListener('resize',fit);fit();
        </script>`);
      return;
    }
    if (url.pathname === '/phone') {
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.setHeader('Cache-Control', 'no-store');
      response.end('<!doctype html><meta charset="utf-8"><link rel="icon" type="image/png" href="/favicon.png"><title>Mecard · 手机预览</title><style>body{margin:0;background:#e6e9ef;display:grid;place-items:center;min-height:100vh}iframe{border:0;border-radius:28px;box-shadow:0 12px 60px #16243b25;background:#fff;width:390px;height:844px;max-width:100vw;max-height:100vh}</style><iframe src="/" title="Mecard 手机界面"></iframe>');
      return;
    }
    const databaseAsset = databaseAssets.get(url.pathname);
    const path = databaseAsset ?? resolve(buildRoot, '.' + decodeURIComponent(url.pathname === '/' ? '/index.html' : url.pathname));
    if ((!databaseAsset && !path.startsWith(buildRoot + sep)) || !existsSync(path) || !statSync(path).isFile()) {
      response.writeHead(404); response.end('Not found'); return;
    }
    response.setHeader('Content-Type', types[extname(path)] ?? 'application/octet-stream');
    response.setHeader('Cache-Control', 'no-store');
    if (request.method === 'HEAD') {
      response.end();
      return;
    }
    createReadStream(path).pipe(response);
  });
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  createPreviewServer().listen(5127, '127.0.0.1', () => console.log('mecard preview: http://127.0.0.1:5127 (phone: /phone)'));
}
