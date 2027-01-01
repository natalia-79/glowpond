/* GlowPond optional web sync — persistent outbox for a self-hosted Sanctuary API.
 * Nothing is sent until the visitor explicitly turns sync on. */
(function (root, factory) {
  'use strict';
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.GlowPondSync = api;
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  const STORAGE_KEY = 'glowpond-web-sync-v1';
  const DAY_MS = 24 * 3600000;
  const BATCH_MS = 60000;
  const SAFE_RETRY_MS = 23 * 3600000;

  function normalizeServer(input) {
    let url;
    try { url = new URL(String(input || '').trim()); }
    catch (e) { throw new Error('Enter a full server address, such as https://sync.example.com.'); }
    const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
    if (url.protocol !== 'https:' && !(url.protocol === 'http:' && local)) {
      throw new Error('Use a secure https:// address. http:// is only available for a server on this device.');
    }
    if (url.username || url.password || url.search || url.hash) {
      throw new Error('Use a server address without a password, question mark or # fragment.');
    }
    return url.origin + url.pathname.replace(/\/+$/, '');
  }

  function newId() {
    const c = globalThis.crypto;
    if (c && typeof c.randomUUID === 'function') return 'web-' + c.randomUUID();
    const bytes = new Uint8Array(16);
    if (c && typeof c.getRandomValues === 'function') c.getRandomValues(bytes);
    else for (let i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
    return 'web-' + Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  }

  function lotus(s) {
    return {
      day: s.day,
      ms: Math.max(0, Math.min(DAY_MS, Number(s.ms) || 0)),
      intention: String(s.intention || '').slice(0, 40),
      target: Number(s.target),
      scene: s.scene
    };
  }
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

  function create(options) {
    const storage = options.storage;
    const fetchFn = options.fetch || ((...args) => globalThis.fetch(...args));
    const now = options.now || (() => Date.now());
    const isOnline = options.isOnline || (() => true);
    const timers = options.timers || globalThis;
    const locks = options.locks || null;
    const auto = options.auto !== false;
    const timeoutMs = options.timeoutMs || 10000;
    const onChange = options.onChange || (() => {});

    let data = null;
    let lastRaw = null;
    let storageError = false;
    let corrupt = false;
    let active = null;
    let sending = false;
    let controller = null;
    let failures = 0;
    let retryAt = 0;
    let retryTimer = null;
    let debounceTimer = null;
    let generation = 0;

    function refresh() {
      if (storageError) return;
      let raw;
      try { raw = storage ? storage.getItem(STORAGE_KEY) : null; }
      catch (e) { return; }
      if (raw === lastRaw) return;
      const previous = data && data.connection;
      lastRaw = raw;
      corrupt = false;
      data = null;
      if (raw !== null) {
        try {
          const d = JSON.parse(raw);
          if (!d || d.version !== 1 || typeof d.connection !== 'string' ||
              normalizeServer(d.server) !== d.server || !Array.isArray(d.queue) ||
              !d.baseline || !d.observed ||
              !d.queue.every((q) => q && typeof q.key === 'string' && typeof q.body === 'string' &&
                ['create-profile', 'verify-profile', 'comfort', 'session'].includes(q.kind))) {
            throw new Error('invalid');
          }
          data = d;
        } catch (e) { corrupt = true; data = null; }
      }
      if ((data && data.connection) !== previous) {
        generation += 1;
        if (controller) controller.abort();
        clearRetries();
      }
    }

    function persist() {
      try {
        if (!storage) throw new Error('Storage unavailable');
        if (data) {
          const raw = JSON.stringify(data);
          storage.setItem(STORAGE_KEY, raw);
          lastRaw = raw;
        } else {
          storage.removeItem(STORAGE_KEY);
          lastRaw = null;
        }
        storageError = false;
        return true;
      } catch (e) {
        storageError = true;
        return false;
      }
    }

    function clearRetries() {
      if (retryTimer !== null) timers.clearTimeout(retryTimer);
      retryTimer = null;
      retryAt = 0;
      failures = 0;
    }

    function status() {
      refresh();
      if (!data) {
        return {
          enabled: corrupt, phase: corrupt ? 'blocked' : 'disabled', pending: 0,
          profileId: null, server: null, storageError, canSkip: false,
          blockedReason: corrupt ? 'corrupt' : null
        };
      }
      let phase = 'synced';
      if (data.blocked) phase = 'blocked';
      else if (!isOnline()) phase = 'offline';
      else if (sending) phase = 'syncing';
      else if (data.queue.length && failures) phase = 'retrying';
      else if (data.queue.length) phase = 'pending';
      const head = data.queue[0];
      return {
        enabled: true, phase, pending: data.queue.length,
        profileId: data.profileId, server: data.server, storageError,
        lastSyncedAt: data.lastSyncedAt,
        blockedReason: data.blocked || null,
        canSkip: !!data.blocked && !!head && (head.kind === 'comfort' || head.kind === 'session')
      };
    }
    function emit() { onChange(status()); }

    function entry(kind, value) {
      return { key: newId(), kind, body: JSON.stringify(value || {}), attempted: false, firstAttemptAt: null };
    }

    function enqueueComfort(c) {
      const previous = data.queue.findIndex((q) => q.kind === 'comfort' && !q.attempted);
      if (previous !== -1) data.queue.splice(previous, 1);
      data.queue.push(entry('comfort', c));
    }

    function captureLotus(s, force, recordVisit) {
      const b = data.baseline;
      const changed = b.intention !== s.intention || b.target !== s.target || b.scene !== s.scene;
      const delta = Math.max(0, s.ms - b.ms);
      const whole = Math.floor(delta);
      if (!recordVisit && !changed && whole < BATCH_MS && !(force && whole > 0)) return false;

      const payload = {
        session_day: s.day,
        calm_ms_delta: Math.min(DAY_MS, whole),
        intention_text: s.intention,
        target_minutes: s.target,
        scene: s.scene
      };
      const tail = data.queue[data.queue.length - 1];
      if (tail && tail.kind === 'session' && !tail.attempted &&
          JSON.parse(tail.body).session_day === s.day) {
        payload.calm_ms_delta = Math.min(DAY_MS, JSON.parse(tail.body).calm_ms_delta + payload.calm_ms_delta);
        data.queue[data.queue.length - 1] = entry('session', payload);
      } else {
        data.queue.push(entry('session', payload));
      }
      data.baseline = { ...s, ms: b.ms + whole };
      return true;
    }

    function schedule() {
      if (!auto || !data || !data.queue.length || data.blocked) return;
      if (retryAt > now() || debounceTimer !== null) return;
      debounceTimer = timers.setTimeout(() => {
        debounceTimer = null;
        flush();
      }, 1200);
    }

    function observe(snapshot, opts = {}) {
      refresh();
      if (!data || corrupt) return;
      const current = lotus(snapshot);
      let queued = false;
      let changed = false;

      if (current.day !== data.baseline.day) {
        queued = captureLotus(data.observed, true, false) || queued;
        data.baseline = { ...current, ms: 0 };
        queued = captureLotus(current, true, true) || queued;
      } else {
        if (opts.reset) {
          queued = captureLotus(data.observed, true, false) || queued;
          data.baseline.ms = 0;
        }
        queued = captureLotus(current, !!opts.force, false) || queued;
      }
      if (!same(data.observed, current)) {
        data.observed = current;
        changed = true;
      }
      const c = {
        motion: snapshot.comfort.motion,
        theme: snapshot.comfort.theme,
        text_density: snapshot.comfort.text_density
      };
      if (!same(data.comfort, c)) {
        data.comfort = c;
        enqueueComfort(c);
        queued = true;
      }
      if (queued || changed) persist();
      if (queued) { schedule(); emit(); }
    }

    function connect(config, snapshot) {
      refresh();
      if (data || corrupt) throw new Error('Turn off the current sync connection first.');
      const server = normalizeServer(config.server);
      const profileText = String(config.profileId == null ? '' : config.profileId).trim();
      let profileId = null;
      if (profileText) {
        if (!/^[1-9][0-9]*$/.test(profileText) || !Number.isSafeInteger(Number(profileText))) {
          throw new Error('Enter an existing profile number, or leave it blank to create a new profile.');
        }
        profileId = Number(profileText);
      }
      const current = lotus(snapshot);
      const previousError = storageError;
      data = {
        version: 1, connection: newId(), server, profileId: null,
        queue: [], baseline: { ...current, ms: 0 }, observed: current,
        comfort: {
          motion: snapshot.comfort.motion,
          theme: snapshot.comfort.theme,
          text_density: snapshot.comfort.text_density
        },
        blocked: null, lastSyncedAt: null
      };
      if (profileId) {
        data.queue.push(entry('verify-profile', { profile_id: profileId }));
      } else {
        data.queue.push(entry('create-profile', {
          display_name: 'My lotus pond',
          preferred_scene: current.scene,
          daily_target_minutes: current.target,
          welcomed: true
        }));
      }
      enqueueComfort(data.comfort);
      captureLotus(current, true, true);
      if (!persist()) {
        data = null;
        storageError = previousError;
        emit();
        throw new Error('This browser cannot store changes for syncing. Your lotus still works on this device.');
      }
      generation += 1;
      schedule();
      emit();
    }

    function disconnect() {
      refresh();
      const previous = data;
      data = null;
      if (!persist()) {
        data = previous;
        emit();
        throw new Error('Could not turn off sync because this browser could not save the change. Please try again.');
      }
      corrupt = false;
      generation += 1;
      if (controller) controller.abort();
      clearRetries();
      if (debounceTimer !== null) { timers.clearTimeout(debounceTimer); debounceTimer = null; }
      emit();
    }

    function retryLater() {
      failures += 1;
      const delay = Math.min(60000, 2000 * Math.pow(2, Math.min(failures - 1, 5)));
      retryAt = now() + delay;
      if (retryTimer !== null) timers.clearTimeout(retryTimer);
      retryTimer = null;
      if (auto) {
        retryTimer = timers.setTimeout(() => {
          retryTimer = null;
          retryAt = 0;
          flush();
        }, delay);
      }
    }

    async function send(item) {
      const server = data.server;
      let path;
      let method = 'POST';
      if (item.kind === 'create-profile') path = '/api/v1/profiles';
      else if (item.kind === 'verify-profile') {
        path = '/api/v1/profiles/' + JSON.parse(item.body).profile_id;
        method = 'GET';
      } else {
        const base = '/api/v1/profiles/' + data.profileId;
        if (item.kind === 'comfort') { path = base + '/comfort'; method = 'PUT'; }
        else path = base + '/sessions';
      }
      const ctrl = new AbortController();
      controller = ctrl;
      let timer;
      const timeout = new Promise((_, reject) => {
        timer = timers.setTimeout(() => {
          ctrl.abort();
          reject(new Error('Sync request timed out'));
        }, timeoutMs);
      });
      const request = (async () => {
        const init = { method, signal: ctrl.signal, credentials: 'omit', redirect: 'error', cache: 'no-store' };
        if (method !== 'GET') {
          init.headers = { 'Content-Type': 'application/json', 'Idempotency-Key': item.key };
          init.body = item.body;
        }
        const response = await fetchFn(server + path, init);
        const profile = response.ok && (item.kind === 'create-profile' || item.kind === 'verify-profile')
          ? await response.json() : null;
        return { response, profile };
      })();
      try {
        return await Promise.race([request, timeout]);
      } finally {
        timers.clearTimeout(timer);
        if (controller === ctrl) controller = null;
      }
    }

    async function drain(manual) {
      refresh();
      if (!data || corrupt || !isOnline()) return;
      if (manual && !data.blocked) clearRetries();
      if (!manual && retryAt > now()) return;
      const connection = data.connection;
      const gen = generation;
      const alive = () => {
        refresh();
        return !!data && data.connection === connection && generation === gen;
      };

      while (alive() && data.queue.length && !data.blocked && isOnline()) {
        const item = data.queue[0];
        if (item.attempted && item.kind !== 'verify-profile' &&
            now() - item.firstAttemptAt >= SAFE_RETRY_MS) {
          data.blocked = 'expired';
          persist();
          break;
        }
        item.attempted = true;
        if (item.firstAttemptAt == null) item.firstAttemptAt = now();
        if (!persist()) break;
        sending = true;
        emit();

        let result;
        try {
          result = await send(item);
        } catch (e) {
          sending = false;
          if (!alive()) break;
          if (isOnline()) retryLater();
          break;
        }
        sending = false;
        if (!alive()) break;
        const code = result.response.status;
        if (result.response.ok) {
          if (item.kind === 'create-profile' || item.kind === 'verify-profile') {
            const id = result.profile && result.profile.id;
            if (!Number.isSafeInteger(id) || id < 1 ||
                (item.kind === 'verify-profile' && id !== JSON.parse(item.body).profile_id)) {
              retryLater();
              break;
            }
            data.profileId = id;
          }
          const index = data.queue.findIndex((q) => q.key === item.key);
          if (index !== -1) data.queue.splice(index, 1);
          data.lastSyncedAt = now();
          clearRetries();
          if (!persist()) break;
        } else if (code === 408 || code === 409 || code === 425 || code === 429 || code >= 500) {
          retryLater();
          break;
        } else {
          data.blocked = code === 404 ? 'not-found' : 'rejected';
          persist();
          break;
        }
        emit();
      }
      sending = false;
    }

    function flush(opts = {}) {
      if (active) return active;
      if (debounceTimer !== null) { timers.clearTimeout(debounceTimer); debounceTimer = null; }
      const startedGeneration = generation;
      active = (async () => {
        try {
          refresh();
          if (!data || corrupt) return;
          if (locks && typeof locks.request === 'function') {
            await locks.request('glowpond-web-sync-flush', () => drain(!!opts.manual));
          } else {
            await drain(!!opts.manual);
          }
        } finally {
          sending = false;
        }
      })().then(() => {
        active = null;
        emit();
        if (generation !== startedGeneration && data && data.queue.length) schedule();
      });
      return active;
    }

    function skip() {
      refresh();
      if (!data || !status().canSkip) return;
      data.queue.shift();
      data.blocked = null;
      clearRetries();
      persist();
      emit();
      schedule();
    }

    function online() {
      refresh();
      if (!data) return;
      if (active) return active;
      clearRetries();
      emit();
      return flush({ manual: true });
    }

    function offline() { emit(); }

    refresh();
    schedule();
    return { connect, disconnect, observe, flush, skip, status, online, offline, refreshStatus: emit };
  }

  function describe(s) {
    const count = s.pending === 1 ? '1 change' : s.pending + ' changes';
    const waiting = s.pending ? ' ' + count + ' waiting.' : '';
    let label;
    let message;
    switch (s.phase) {
      case 'disabled':
        label = 'Off'; message = 'Saved only in this browser.'; break;
      case 'syncing':
        label = 'Syncing'; message = 'Sending changes to your sync server…'; break;
      case 'offline':
        label = 'Offline'; message = 'You are offline. Your changes stay in this browser and will sync when you reconnect.' + waiting; break;
      case 'retrying':
        label = 'Waiting'; message = 'Your sync server cannot be reached right now. GlowPond will try again quietly.' + waiting; break;
      case 'pending':
        label = 'Waiting'; message = 'Saved in this browser. Waiting to sync.' + waiting; break;
      case 'blocked':
        label = 'Needs attention';
        if (s.blockedReason === 'expired') message = 'A change has waited too long to resend safely. Your data is still saved in this browser.';
        else if (s.blockedReason === 'not-found') message = 'The sync server could not find this profile or resource. You can turn off sync and connect again with the correct details.';
        else if (s.blockedReason === 'corrupt') message = 'Saved sync information could not be read. Turn off sync and connect again. Your lotus is still saved in this browser.';
        else message = 'Your sync server could not accept a change. Everything is still saved in this browser.';
        if (s.canSkip) message += ' You can skip this change to send the rest.';
        else if (s.blockedReason !== 'not-found' && s.blockedReason !== 'corrupt') message += ' Turn off sync to start a new connection.';
        break;
      default:
        label = 'Synced'; message = 'Synced. Your changes have been copied to your sync server.';
    }
    if (s.storageError) {
      message += ' This browser could not save sync information. Check that browser storage is available, then choose Sync now.';
    }
    return { label, message };
  }

  return { create, normalizeServer, describe, STORAGE_KEY };
});
