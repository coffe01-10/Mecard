import assert from 'node:assert/strict';
import { mkdtemp, writeFile, unlink, rmdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { createPreviewServer } from '../tool/preview.mjs';

test('preview serves SQLite and its worker even when incremental build omits their copies', async () => {
  const buildRoot = await mkdtemp(join(tmpdir(), 'mecard-preview-'));
  const index = join(buildRoot, 'index.html');
  await writeFile(index, '<!doctype html><title>preview</title>');
  const server = createPreviewServer({ buildRoot, publicRoot: resolve('web') });
  try {
    await new Promise((ready) => server.listen(0, '127.0.0.1', ready));
    const base = `http://127.0.0.1:${server.address().port}`;
    const wasm = await fetch(`${base}/sqlite3.wasm`);
    assert.equal(wasm.status, 200);
    assert.equal(wasm.headers.get('content-type'), 'application/wasm');
    await WebAssembly.compile(await wasm.arrayBuffer());
    const worker = await fetch(`${base}/drift_worker.dart.js`);
    assert.equal(worker.status, 200);
    assert.match(worker.headers.get('content-type'), /javascript/);
    await worker.text();
  } finally {
    await new Promise((done) => { server.close(done); server.closeAllConnections(); });
    await unlink(index);
    await rmdir(buildRoot);
  }
});
