'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const { spawn } = require('node:child_process');
const readline = require('node:readline');
const Sync = require('../web/js/sync.js');

const ROOT = path.resolve(__dirname, '..');

function memoryStorage() {
  const map = new Map();
  return {
    fail: false,
    getItem(k) { return map.has(k) ? map.get(k) : null; },
    setItem(k, v) { if (this.fail) throw new Error('quota'); map.set(k, String(v)); },
    removeItem(k) { if (this.fail) throw new Error('quota'); map.delete(k); }
  };
}

function snapshot(overrides = {}) {
  return {
    day: '2027-01-01', ms: 60000, intention: 'Evening tea', target: 5, scene: 'mist',
    comfort: { motion: 'gentle', theme: 'mist', text_density: 'standard' },
    ...overrides
  };
}

function json(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

function fixture(extra = {}) {
  const f = {
    storage: memoryStorage(), online: true, time: 1000000,
    calls: [], hook: null, snap: snapshot()
  };
  f.fetch = async (url, init) => {
    const call = {
      url, path: new URL(url).pathname, method: init.method,
      key: init.headers && init.headers['Idempotency-Key'],
      body: init.body, init
    };
    f.calls.push(call);
    if (f.hook) {
      const result = await f.hook(call);
      if (result) return result;
    }
    if (call.path === '/api/v1/profiles') return json(201, { id: 7 });
    if (call.method === 'GET') return json(200, { id: Number(call.path.split('/').pop()) });
    return json(200, {});
  };
  f.make = (overrides = {}) => Sync.create({
    storage: f.storage, fetch: f.fetch, isOnline: () => f.online,
    now: () => f.time, auto: false, ...extra, ...overrides
  });
  f.client = f.make();
  f.connect = (config = {}) => f.client.connect({ server: 'https://sync.example.com', ...config }, f.snap);
  f.queue = () => {
    const raw = f.storage.getItem(Sync.STORAGE_KEY);
    return raw ? JSON.parse(raw).queue.map((q) => ({ ...q, parsed: JSON.parse(q.body) })) : [];
  };
  f.sessions = () => f.calls.filter((c) => c.path.endsWith('/sessions'));
  return f;
}

test('sync is off by default and sends nothing', async () => {
  const f = fixture();
  f.client.observe(f.snap, { force: true });
  await f.client.flush();
  await f.client.online();
  assert.equal(f.calls.length, 0);
  assert.equal(f.client.status().phase, 'disabled');
  assert.equal(Sync.describe(f.client.status()).message, 'Saved only in this browser.');
});

test('accepts HTTPS servers and local development servers only', () => {
  assert.equal(Sync.normalizeServer(' https://sync.example.com/glowpond/ '), 'https://sync.example.com/glowpond');
  assert.equal(Sync.normalizeServer('http://localhost:8090'), 'http://localhost:8090');
  assert.equal(Sync.normalizeServer('http://127.0.0.1:8090'), 'http://127.0.0.1:8090');
  assert.equal(Sync.normalizeServer('http://[::1]:8090'), 'http://[::1]:8090');
  for (const bad of ['', 'sync.example.com', 'http://sync.example.com', 'javascript:alert(1)',
    'file:///tmp/pond', 'https://user:pass@sync.example.com', 'https://sync.example.com?x=1',
    'https://sync.example.com/#x']) {
    assert.throws(() => Sync.normalizeServer(bad), Error, bad);
  }
});

test('creates a profile and uploads comfort settings and current lotus time', async () => {
  const f = fixture();
  f.connect();
  await f.client.flush();
  assert.deepEqual(f.calls.map((c) => [c.method, c.path]), [
    ['POST', '/api/v1/profiles'],
    ['PUT', '/api/v1/profiles/7/comfort'],
    ['POST', '/api/v1/profiles/7/sessions']
  ]);
  assert.deepEqual(JSON.parse(f.sessions()[0].body), {
    session_day: '2027-01-01', calm_ms_delta: 60000,
    intention_text: 'Evening tea', target_minutes: 5, scene: 'mist'
  });
  assert.equal(new Set(f.calls.map((c) => c.key)).size, 3);
  for (const c of f.calls) {
    assert.match(c.key, /^[\x21-\x7e]{1,255}$/);
    assert.equal(c.init.credentials, 'omit');
  }
  assert.equal(f.client.status().phase, 'synced');
  assert.equal(f.client.status().profileId, 7);
});

test('records an initial visit even when no calm time has accumulated', async () => {
  const f = fixture();
  f.snap = snapshot({ ms: 0 });
  f.connect();
  await f.client.flush();
  assert.equal(f.sessions().length, 1);
  assert.equal(JSON.parse(f.sessions()[0].body).calm_ms_delta, 0);
});

test('verifies an existing profile before writing to it', async () => {
  const f = fixture();
  f.hook = (c) => c.method === 'GET' ? json(404, { error: 'missing' }) : null;
  f.connect({ profileId: '12' });
  await f.client.flush();
  assert.equal(f.calls.length, 1);
  assert.equal(f.calls[0].path, '/api/v1/profiles/12');
  assert.equal(f.client.status().phase, 'blocked');
  assert.equal(f.client.status().blockedReason, 'not-found');

  const g = fixture();
  g.connect({ profileId: '3' });
  await g.client.flush();
  assert.equal(g.client.status().profileId, 3);
  assert.equal(g.calls.some((c) => c.path === '/api/v1/profiles'), false);

  const h = fixture();
  for (const id of ['0', '-1', '1.5', 'abc', '999999999999999999']) {
    assert.throws(() => h.connect({ profileId: id }));
  }
  assert.equal(h.client.status().enabled, false);
});

test('offline changes persist across reloads and combine unsent updates', async () => {
  const f = fixture();
  f.online = false;
  f.connect();
  await f.client.flush();
  f.client.observe(snapshot({ ms: 120000 }));
  f.client.observe(snapshot({ ms: 120000, scene: 'dusk' }));
  f.client.observe(snapshot({ ms: 120000, scene: 'dusk', comfort: { motion: 'still', theme: 'paper', text_density: 'spacious' } }));
  f.client.observe(snapshot({ ms: 120000, scene: 'dusk', comfort: { motion: 'flowing', theme: 'paper', text_density: 'spacious' } }));
  assert.equal(f.calls.length, 0);
  assert.equal(f.client.status().phase, 'offline');

  const restored = f.make();
  const queue = f.queue();
  assert.equal(queue.filter((q) => q.kind === 'comfort').length, 1);
  assert.equal(queue.filter((q) => q.kind === 'session').length, 1);
  f.online = true;
  await restored.online();
  assert.equal(f.sessions().reduce((n, c) => n + JSON.parse(c.body).calm_ms_delta, 0), 120000);
  const comfort = f.calls.filter((c) => c.method === 'PUT');
  assert.equal(comfort.length, 1);
  assert.deepEqual(JSON.parse(comfort[0].body), { motion: 'flowing', theme: 'paper', text_density: 'spacious' });
  assert.equal(restored.status().pending, 0);
});

test('a lost response is retried after reload with the identical key and body', async () => {
  const f = fixture();
  f.connect();
  await f.client.flush();
  f.calls.length = 0;
  f.hook = (c) => {
    if (c.path.endsWith('/sessions')) throw new Error('connection lost after server saved');
    return null;
  };
  f.client.observe(snapshot({ ms: 120000 }));
  await f.client.flush();
  assert.equal(f.client.status().phase, 'retrying');
  const first = f.sessions()[0];

  f.hook = null;
  const restored = f.make();
  restored.observe(snapshot({ ms: 180000 }));
  assert.equal(restored.status().pending, 2);
  await restored.flush({ manual: true });
  const calls = f.sessions();
  assert.equal(calls.length, 3);
  assert.equal(calls[1].key, first.key);
  assert.equal(calls[1].body, first.body);
  assert.notEqual(calls[2].key, first.key);
  assert.equal(JSON.parse(calls[2].body).calm_ms_delta, 60000);
});

test('lost profile creation response reuses the original key', async () => {
  const f = fixture();
  f.connect();
  f.hook = () => { f.hook = null; throw new Error('lost'); };
  await f.client.flush();
  await f.client.flush({ manual: true });
  assert.equal(f.calls[0].key, f.calls[1].key);
  assert.equal(f.calls[0].body, f.calls[1].body);
  assert.equal(f.client.status().profileId, 7);
});

test('transient HTTP errors back off and manual retry bypasses the delay', async () => {
  for (const code of [408, 409, 425, 429, 500, 503]) {
    const f = fixture();
    f.connect();
    f.hook = () => json(code, {});
    await f.client.flush();
    assert.equal(f.client.status().phase, 'retrying', String(code));
    await f.client.flush();
    assert.equal(f.calls.length, 1);
    f.hook = null;
    f.time += 2000;
    await f.client.flush();
    assert.equal(f.client.status().phase, 'synced');
  }
  const f = fixture();
  f.connect();
  f.hook = () => json(503, {});
  await f.client.flush();
  f.hook = null;
  await f.client.flush({ manual: true });
  assert.equal(f.client.status().phase, 'synced');
});

test('rejected writes pause the queue until the visitor skips them', async () => {
  const f = fixture();
  f.connect();
  f.hook = (c) => c.method === 'PUT' ? json(422, {}) : null;
  await f.client.flush();
  assert.equal(f.client.status().phase, 'blocked');
  assert.equal(f.client.status().canSkip, true);
  const count = f.calls.length;
  await f.client.flush({ manual: true });
  assert.equal(f.calls.length, count);
  assert.equal(f.make().status().phase, 'blocked');
  f.hook = null;
  f.client.skip();
  await f.client.flush();
  assert.equal(f.client.status().phase, 'synced');
  assert.equal(f.sessions().length, 1);
});

test('does not automatically resend an uncertain write after the safe retry window', async () => {
  const f = fixture();
  f.connect();
  await f.client.flush();
  f.calls.length = 0;
  f.hook = () => { throw new Error('lost'); };
  f.client.observe(snapshot({ ms: 120000 }));
  await f.client.flush();
  f.hook = null;
  f.time += 23 * 3600000;
  await f.client.flush({ manual: true });
  assert.equal(f.calls.length, 1);
  assert.equal(f.client.status().blockedReason, 'expired');
});

test('batches passive time, preserves fractional milliseconds, and ignores unrelated saves', async () => {
  const f = fixture();
  f.connect();
  await f.client.flush();
  f.calls.length = 0;
  f.client.observe(snapshot({ ms: 60000 }));
  f.client.observe(snapshot({ ms: 90000.5 }));
  assert.equal(f.client.status().pending, 0);
  f.client.observe(snapshot({ ms: 120000.75 }));
  assert.equal(f.queue()[0].parsed.calm_ms_delta, 60000);
  await f.client.flush();
  f.client.observe(snapshot({ ms: 120001 }), { force: true });
  assert.equal(f.queue()[0].parsed.calm_ms_delta, 1);
});

test('keeps previous-day time separate and handles local resets', async () => {
  const f = fixture();
  f.snap = snapshot({ ms: 10000 });
  f.connect();
  await f.client.flush();
  f.calls.length = 0;

  f.client.observe(snapshot({ ms: 15000 }));
  const restored = f.make();
  restored.observe(snapshot({ day: '2027-01-02', ms: 3000 }));
  await restored.flush();
  assert.deepEqual(f.sessions().map((c) => {
    const b = JSON.parse(c.body);
    return [b.session_day, b.calm_ms_delta];
  }), [['2027-01-01', 5000], ['2027-01-02', 3000]]);

  f.calls.length = 0;
  restored.observe(snapshot({ day: '2027-01-02', ms: 0 }), { reset: true });
  restored.observe(snapshot({ day: '2027-01-02', ms: 2000 }), { force: true });
  await restored.flush();
  assert.equal(JSON.parse(f.sessions()[0].body).calm_ms_delta, 2000);
});

test('concurrent flushes share one request and include changes made in flight', async () => {
  const f = fixture();
  f.connect();
  let release;
  f.hook = async (c) => {
    if (c.path === '/api/v1/profiles') {
      await new Promise((resolve) => { release = resolve; });
    }
    return null;
  };
  const a = f.client.flush();
  const b = f.client.flush();
  assert.equal(a, b);
  await new Promise((resolve) => setImmediate(resolve));
  f.client.observe(snapshot({ ms: 120000 }));
  release();
  await a;
  assert.equal(f.calls.filter((c) => c.path === '/api/v1/profiles').length, 1);
  assert.equal(f.sessions().reduce((n, c) => n + JSON.parse(c.body).calm_ms_delta, 0), 120000);
  assert.equal(f.client.status().phase, 'synced');
});

test('turning sync off aborts requests and ignores late responses', async () => {
  const f = fixture();
  f.connect();
  let release;
  f.hook = async () => {
    await new Promise((resolve) => { release = resolve; });
    return null;
  };
  const running = f.client.flush();
  await new Promise((resolve) => setImmediate(resolve));
  f.client.disconnect();
  assert.equal(f.calls[0].init.signal.aborted, true);
  release();
  await running;
  assert.equal(f.calls.length, 1);
  assert.equal(f.client.status().phase, 'disabled');
  assert.equal(f.storage.getItem(Sync.STORAGE_KEY), null);
});

test('another tab sees a disconnection', async () => {
  const f = fixture();
  f.connect();
  const other = f.make();
  f.client.disconnect();
  await other.flush();
  assert.equal(other.status().enabled, false);
  assert.equal(f.calls.length, 0);
});

test('web locks serialize clients sharing the same storage', async () => {
  const f = fixture();
  let chain = Promise.resolve();
  const locks = {
    request(name, fn) {
      const run = chain.then(fn);
      chain = run.catch(() => {});
      return run;
    }
  };
  const a = f.make({ locks });
  const b = f.make({ locks });
  a.connect({ server: 'https://sync.example.com' }, f.snap);
  await Promise.all([a.flush(), b.flush()]);
  assert.equal(f.calls.length, 3);
});

test('times out stalled requests and keeps the write for retry', async () => {
  const f = fixture({ timeoutMs: 10 });
  f.connect();
  f.hook = () => new Promise(() => {});
  await f.client.flush();
  assert.equal(f.calls[0].init.signal.aborted, true);
  assert.equal(f.client.status().phase, 'retrying');
  assert.equal(f.client.status().pending, 3);
});

test('storage failures prevent sending writes that cannot be saved', async () => {
  const f = fixture();
  f.storage.fail = true;
  assert.throws(() => f.connect(), /cannot store/);
  assert.equal(f.client.status().enabled, false);
  f.storage.fail = false;
  f.connect();
  f.storage.fail = true;
  await f.client.flush();
  assert.equal(f.calls.length, 0);
  assert.equal(f.client.status().storageError, true);
  f.storage.fail = false;
  await f.client.flush({ manual: true });
  assert.equal(f.client.status().phase, 'synced');
});

test('unreadable saved sync data is reported and can be cleared', async () => {
  const f = fixture();
  f.storage.setItem(Sync.STORAGE_KEY, '{broken');
  const c = f.make();
  assert.equal(c.status().blockedReason, 'corrupt');
  await c.flush();
  assert.equal(f.calls.length, 0);
  c.disconnect();
  assert.equal(c.status().phase, 'disabled');
});

test('automatic retries run after the backoff timer', async () => {
  const scheduled = new Map();
  let id = 0;
  const timers = {
    setTimeout(fn, delay) { id += 1; scheduled.set(id, { fn, delay }); return id; },
    clearTimeout(key) { scheduled.delete(key); }
  };
  const f = fixture();
  const c = f.make({ auto: true, timers });
  c.connect({ server: 'https://sync.example.com' }, f.snap);
  f.hook = () => json(503, {});
  await c.flush();
  const retry = [...scheduled.entries()].find(([, t]) => t.delay === 2000);
  assert.ok(retry);
  scheduled.delete(retry[0]);
  f.hook = null;
  f.time += 2000;
  retry[1].fn();
  await c.flush();
  assert.equal(c.status().phase, 'synced');
  c.disconnect();
});

test('synchronizes with the Sanctuary API and safely replays a lost response', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'glowpond-web-sync-'));
  const script = [
    'from sanctuary_api.db import open_connection, bootstrap_database',
    'from sanctuary_api.repository import SanctuaryRepository',
    'from sanctuary_api.server import SanctuaryHTTPServer',
    'import sys',
    'conn = open_connection(sys.argv[1])',
    'bootstrap_database(conn, seed=False)',
    'server = SanctuaryHTTPServer(("127.0.0.1", 0), SanctuaryRepository(conn))',
    'print(server.server_address[1], flush=True)',
    'server.serve_forever()'
  ].join('\n');
  const child = spawn('python3', ['-c', script, path.join(dir, 'test.db')], {
    cwd: ROOT,
    env: { ...process.env, PYTHONPATH: path.join(ROOT, 'services', 'sanctuary-api') },
    stdio: ['ignore', 'pipe', 'pipe']
  });
  let errors = '';
  child.stderr.on('data', (d) => { errors += d; });
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) {
      const exited = new Promise((resolve) => child.once('exit', resolve));
      child.kill();
      await exited;
    }
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const port = await new Promise((resolve, reject) => {
    const lines = readline.createInterface({ input: child.stdout });
    const timer = setTimeout(() => reject(new Error('API did not start: ' + errors)), 10000);
    lines.once('line', (line) => { clearTimeout(timer); resolve(Number(line)); });
    child.once('error', (e) => { clearTimeout(timer); reject(e); });
    child.once('exit', (code) => { clearTimeout(timer); reject(new Error('API exited ' + code + ': ' + errors)); });
  });
  const server = 'http://127.0.0.1:' + port;
  const storage = memoryStorage();
  let drop = true;
  const replays = [];
  const client = Sync.create({
    storage, auto: false,
    fetch: async (url, init) => {
      const response = await fetch(url, init);
      if (url.endsWith('/sessions')) {
        replays.push(response.headers.get('Idempotency-Replayed'));
        if (drop) {
          drop = false;
          await response.text();
          throw new Error('response lost');
        }
      }
      return response;
    }
  });

  const preflight = await fetch(server + '/api/v1/profiles', { method: 'OPTIONS' });
  assert.equal(preflight.status, 204);
  assert.match(preflight.headers.get('Access-Control-Allow-Headers'), /Idempotency-Key/);

  client.connect({ server }, snapshot());
  await client.flush();
  assert.equal(client.status().phase, 'retrying');
  await client.flush({ manual: true });
  assert.equal(client.status().phase, 'synced');
  assert.deepEqual(replays, [null, 'true']);

  const id = client.status().profileId;
  client.observe(snapshot({
    ms: 180000, scene: 'moonlit',
    comfort: { motion: 'still', theme: 'paper', text_density: 'spacious' }
  }));
  await client.flush();
  const profile = await (await fetch(server + '/api/v1/profiles/' + id)).json();
  const sessions = await (await fetch(server + '/api/v1/profiles/' + id + '/sessions')).json();
  assert.equal(profile.comfort.theme, 'paper');
  assert.equal(profile.comfort.motion, 'still');
  assert.equal(profile.comfort.text_density, 'spacious');
  const list = Array.isArray(sessions) ? sessions : sessions.sessions;
  assert.equal(list.length, 1);
  assert.equal(list[0].calm_ms, 180000);
  assert.equal(list[0].scene, 'moonlit');

  const second = Sync.create({ storage: memoryStorage(), auto: false });
  second.connect({ server, profileId: '9999' }, snapshot());
  await second.flush();
  assert.equal(second.status().blockedReason, 'not-found');
});
