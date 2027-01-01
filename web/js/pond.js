/* GlowPond — a calm, human-centered lotus sanctuary
 * Soft painterly pond, My Lotus gentle goals, guided breathing,
 * optional quiet sounds, and Comfort settings for motion, colours and text. */
(() => {
  'use strict';

  const $ = (id) => document.getElementById(id);
  const root = document.documentElement;
  const canvas = $('pond');
  const ctx = canvas.getContext('2d');
  const motionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');

  /* ------------------------------------------------------------------ */
  /* Storage & state                                                     */
  /* ------------------------------------------------------------------ */
  const KEY = 'glowpond-lotus-v2';
  const COMFORT_KEY = 'glowpond-comfort-v1';
  const SCENES = [
    { id: 'mist', label: 'Soft Mist' },
    { id: 'dawn', label: 'Warm Dawn' },
    { id: 'dusk', label: 'Quiet Dusk' },
    { id: 'moonlit', label: 'Moonlit Stillness' }
  ];
  const STAGES = ['Resting Bud', 'Awakening', 'Unfurling', 'Blooming', 'Full Bloom', 'Radiant'];
  const TARGETS = [2, 5, 10, 15, 20];
  const MOTIONS = ['still', 'gentle', 'flowing'];
  const THEMES = ['mist', 'paper', 'contrast'];
  const TEXTS = ['standard', 'spacious'];

  function localDate(d = new Date()) {
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
  }

  function readJSON(key) {
    try { return JSON.parse(localStorage.getItem(key) || 'null'); } catch (e) { return null; }
  }
  function writeJSON(key, value) {
    try { localStorage.setItem(key, JSON.stringify(value)); } catch (e) { /* storage unavailable */ }
  }

  const state = (() => {
    const s = {
      intention: '', target: 5, day: localDate(), todayMs: 0, completedDay: null,
      daysVisited: 0, lastVisit: null, scene: 'mist', welcomed: false,
      volumes: { pad: 40, water: 30, chime: 20 }
    };
    const raw = readJSON(KEY);
    if (raw && typeof raw === 'object') {
      Object.assign(s, raw);
      s.volumes = Object.assign({ pad: 40, water: 30, chime: 20 }, raw.volumes || {});
      if (!raw.daysVisited && raw.streak) s.daysVisited = Number(raw.streak) || 0;
      // earlier scene list included video scenes; map anything unknown to Soft Mist
      if (typeof raw.scene === 'number') s.scene = ['mist', 'mist', 'mist', 'mist', 'dawn', 'mist', 'dusk', 'moonlit'][raw.scene] || 'mist';
      if (!raw.daysVisited && !TARGETS.includes(Number(raw.target))) s.target = 5;
    } else {
      const legacy = parseFloat(localStorage.getItem('glowpond-minutes') || '0');
      if (legacy > 0) s.todayMs = Math.min(legacy, 240) * 60000;
    }
    s.target = TARGETS.includes(Number(s.target)) ? Number(s.target) : 5;
    s.intention = String(s.intention || '').slice(0, 40);
    s.todayMs = Math.max(0, Number(s.todayMs) || 0);
    s.daysVisited = Math.max(0, Math.floor(Number(s.daysVisited) || 0));
    if (!SCENES.some((x) => x.id === s.scene)) s.scene = 'mist';
    return s;
  })();

  const comfort = (() => {
    const raw = readJSON(COMFORT_KEY);
    const c = { motion: motionQuery.matches ? 'still' : 'gentle', theme: 'mist', text: 'standard' };
    if (raw && typeof raw === 'object') {
      if (MOTIONS.includes(raw.motion)) c.motion = raw.motion;
      if (THEMES.includes(raw.theme)) c.theme = raw.theme;
      if (TEXTS.includes(raw.text)) c.text = raw.text;
    }
    return c;
  })();

  const saveState = () => {
    writeJSON(KEY, state);
    if (webSync) webSync.observe(syncSnapshot());
  };
  const saveComfort = () => {
    writeJSON(COMFORT_KEY, comfort);
    if (webSync) webSync.observe(syncSnapshot());
  };

  // Count today as a visit. Days visited only ever grows; a break never takes anything away.
  function recordVisit() {
    const today = localDate();
    if (webSync && state.day !== today) webSync.observe(syncSnapshot(), { force: true });
    if (state.lastVisit !== today) {
      state.daysVisited += 1;
      state.lastVisit = today;
    }
    if (state.day !== today) {
      state.day = today;
      state.todayMs = 0;
    }
    celebratedToday = state.completedDay === today;
    saveState();
  }

  function rollover() {
    const today = localDate();
    if (state.day === today && state.lastVisit === today) return;
    recordVisit();
    updateUI();
  }

  /* ------------------------------------------------------------------ */
  /* Optional server sync                                                */
  /* ------------------------------------------------------------------ */
  let webSync = null;

  function syncSnapshot() {
    return {
      day: state.day, ms: state.todayMs, intention: state.intention,
      target: state.target, scene: state.scene,
      comfort: { motion: comfort.motion, theme: comfort.theme, text_density: comfort.text }
    };
  }

  function startWebSync() {
    if (!window.GlowPondSync) return;
    let storage = null;
    try { storage = window.localStorage; } catch (e) { /* storage unavailable */ }

    const errorBox = $('sync-error');
    function showError(e) { errorBox.textContent = e && e.message ? e.message : 'Something went wrong. Please try again.'; }

    function render(s) {
      const text = window.GlowPondSync.describe(s);
      const label = $('sync-label');
      label.textContent = text.label;
      label.dataset.phase = s.phase;
      const status = $('sync-status');
      if (status.textContent !== text.message) status.textContent = text.message;
      $('sync-form').hidden = s.enabled;
      $('sync-connected').hidden = !s.enabled;
      $('sync-destination').textContent = s.server
        ? s.server + (s.profileId ? ' · Profile ' + s.profileId : ' · Waiting for a profile')
        : '';
      const nowButton = $('sync-now');
      nowButton.hidden = s.phase === 'blocked';
      const skipButton = $('sync-skip');
      const focused = document.activeElement;
      skipButton.hidden = !s.canSkip;
      if (!$('comfort-panel').hidden && ((focused === skipButton && skipButton.hidden) || (focused === nowButton && nowButton.hidden))) {
        $('sync-off').focus({ preventScroll: true });
      }
      const lotusStatus = $('lotus-sync-status');
      lotusStatus.hidden = !s.enabled;
      const lotusText = 'Sync: ' + text.label + (s.pending ? ' · ' + s.pending + (s.pending === 1 ? ' change' : ' changes') + ' waiting' : '') + '. Manage sync in Comfort.';
      if (lotusStatus.textContent !== lotusText) lotusStatus.textContent = lotusText;
    }

    if (['localhost', '127.0.0.1', '[::1]'].includes(window.location.hostname)) {
      $('sync-server').placeholder = 'http://localhost:8090';
    }

    webSync = window.GlowPondSync.create({
      storage,
      isOnline: () => navigator.onLine !== false,
      locks: navigator.locks || null,
      onChange: render
    });
    webSync.observe(syncSnapshot(), { force: true });
    render(webSync.status());

    $('sync-form').addEventListener('submit', (e) => {
      e.preventDefault();
      errorBox.textContent = '';
      try {
        rollover();
        webSync.connect({ server: $('sync-server').value, profileId: $('sync-profile').value }, syncSnapshot());
        $('sync-now').focus({ preventScroll: true });
      } catch (err) { showError(err); }
    });
    $('sync-now').addEventListener('click', () => {
      errorBox.textContent = '';
      rollover();
      webSync.observe(syncSnapshot(), { force: true });
      webSync.flush({ manual: true });
    });
    $('sync-skip').addEventListener('click', () => {
      errorBox.textContent = '';
      webSync.skip();
    });
    $('sync-off').addEventListener('click', () => {
      errorBox.textContent = '';
      try {
        webSync.disconnect();
        $('sync-server').focus({ preventScroll: true });
      } catch (err) { showError(err); }
    });
    window.addEventListener('online', () => {
      webSync.observe(syncSnapshot(), { force: true });
      webSync.online();
    });
    window.addEventListener('offline', () => webSync.offline());
    window.addEventListener('storage', (e) => {
      if (e.key === window.GlowPondSync.STORAGE_KEY || e.key === null) webSync.refreshStatus();
    });
  }

  /* ------------------------------------------------------------------ */
  /* Goal logic                                                          */
  /* ------------------------------------------------------------------ */
  let celebratedToday = false;
  let sessionMs = 0;
  const targetMs = () => state.target * 60000;
  const progress = () => Math.min(1, state.todayMs / targetMs());
  function stageIndex() {
    const p = progress();
    if (p >= 1) return 5;
    if (p >= 0.8) return 4;
    if (p >= 0.55) return 3;
    if (p >= 0.3) return 2;
    if (p > 0.001) return 1;
    return 0;
  }
  const fmtMin = (ms) => String(Math.floor(ms / 60000 + 1e-6));

  function checkCompletion() {
    if (progress() >= 1 && state.completedDay !== state.day) {
      state.completedDay = state.day;
      celebrate();
    }
    saveState();
    updateUI();
  }
  function addCalm(ms) {
    rollover();
    state.todayMs = Math.min(state.todayMs + ms, 24 * 3600000);
    checkCompletion();
  }

  /* ------------------------------------------------------------------ */
  /* Elements                                                            */
  /* ------------------------------------------------------------------ */
  const els = {
    pill: $('lotus-pill'), pillText: $('pill-text'),
    goal: $('goal-panel'), sounds: $('sounds-panel'), comfort: $('comfort-panel'), scrim: $('scrim'),
    intention: $('intention'), today: $('today-text'), stage: $('stage-text'),
    bar: $('progress-bar'), fill: $('progress-fill'),
    session: $('session-text'), visits: $('visits-text'), note: $('goal-note'),
    breathCue: $('breath-cue'), breathLabel: $('breath-label'), breathCount: $('breath-count'),
    breathFill: $('breath-fill'), breathPattern: $('breath-pattern'),
    welcome: $('welcome'), toast: $('toast'), sceneLabel: $('scene-label')
  };

  let pendingTarget = state.target;

  function updateUI() {
    const p = progress();
    const mins = fmtMin(state.todayMs);
    const stage = STAGES[stageIndex()];
    const name = state.intention ? state.intention : 'My Lotus';
    els.pillText.textContent = name + ' · ' + mins + ' / ' + state.target + ' min · ' + stage;
    els.pill.setAttribute('aria-label', 'My Lotus: ' + name + ', ' + mins + ' of ' + state.target + ' minutes today, ' + stage + '. Open to set your goal.');
    els.today.textContent = 'Today · ' + mins + ' / ' + state.target + ' min';
    els.stage.textContent = stage;
    const pct = Math.round(p * 100);
    els.fill.style.width = pct + '%';
    els.bar.setAttribute('aria-valuenow', String(pct));
    const s = Math.floor(sessionMs / 1000);
    els.session.textContent = 'This visit · ' + Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
    els.visits.textContent = 'Days visited · ' + state.daysVisited;
    els.note.textContent = p >= 1
      ? 'Your lotus is radiant today. Well done for making time for yourself.'
      : 'No rush. Your lotus waits warmly, even if you take a break.';
    document.querySelectorAll('.target').forEach((b) => b.setAttribute('aria-checked', String(Number(b.dataset.target) === pendingTarget)));
    document.querySelectorAll('.chip').forEach((c) => {
      const on = c.dataset.intention === els.intention.value.trim();
      c.setAttribute('aria-pressed', String(on));
    });
  }

  let toastTimer = 0;
  function toast(msg, ms = 3600) {
    els.toast.textContent = msg;
    els.toast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { els.toast.hidden = true; }, ms);
  }

  /* ------------------------------------------------------------------ */
  /* Panels: one at a time                                               */
  /* ------------------------------------------------------------------ */
  const panels = {
    goal: { el: els.goal, buttons: ['my-lotus', 'lotus-pill'] },
    sounds: { el: els.sounds, buttons: ['sounds'] },
    comfort: { el: els.comfort, buttons: ['comfort'] }
  };
  let openPanel = null;
  let lastFocus = null;

  function setExpanded(name, on) {
    panels[name].buttons.forEach((id) => $(id).setAttribute('aria-expanded', String(on)));
  }

  function closePanels(restoreFocus = true) {
    if (!openPanel) return;
    const prev = openPanel;
    panels[prev].el.hidden = true;
    setExpanded(prev, false);
    openPanel = null;
    els.scrim.hidden = true;
    document.body.classList.remove('panel-open');
    if (restoreFocus && lastFocus && document.contains(lastFocus)) lastFocus.focus({ preventScroll: true });
  }

  function showPanel(name) {
    if (openPanel === name) { closePanels(); return; }
    lastFocus = document.activeElement;
    closePanels(false);
    panels[name].el.hidden = false;
    panels[name].el.scrollTop = 0;
    setExpanded(name, true);
    openPanel = name;
    els.scrim.hidden = false;
    document.body.classList.add('panel-open');
    dismissWelcome();
    const closeBtn = panels[name].el.querySelector('.icon-btn');
    if (closeBtn) setTimeout(() => closeBtn.focus({ preventScroll: true }), 30);
  }

  els.scrim.addEventListener('click', () => closePanels());
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      if (openPanel) closePanels();
      else dismissWelcome();
    }
    // keep keyboard focus inside the open panel
    if (e.key === 'Tab' && openPanel) {
      const f = panels[openPanel].el.querySelectorAll('button, input, summary, [href], [tabindex]:not([tabindex="-1"])');
      const visible = Array.from(f).filter((el) => !el.disabled && el.getClientRects().length > 0);

      if (!visible.length) return;
      const first = visible[0], last = visible[visible.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    }
  });

  let welcomeGone = false;
  function dismissWelcome() {
    if (welcomeGone) return;
    welcomeGone = true;
    state.welcomed = true;
    saveState();
    if (!els.welcome.hidden) {
      els.welcome.classList.add('fading');
      setTimeout(() => { els.welcome.hidden = true; }, 600);
    }
  }

  /* ------------------------------------------------------------------ */
  /* Comfort settings                                                    */
  /* ------------------------------------------------------------------ */
  const THEME_COLORS = { mist: '#1c2b29', paper: '#e9e2d3', contrast: '#070d0c' };
  function applyComfort(announce) {
    root.dataset.motion = comfort.motion;
    root.dataset.theme = comfort.theme;
    root.dataset.text = comfort.text;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', THEME_COLORS[comfort.theme]);
    document.querySelectorAll('[data-motion]').forEach((b) => { if (b !== root) b.setAttribute('aria-checked', String(b.dataset.motion === comfort.motion)); });
    document.querySelectorAll('button[data-theme]').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.theme === comfort.theme)));
    document.querySelectorAll('button[data-text]').forEach((b) => b.setAttribute('aria-checked', String(b.dataset.text === comfort.text)));
    if (announce) {
      const motionName = { still: 'Still', gentle: 'Gentle', flowing: 'Flowing' }[comfort.motion];
      const themeName = { mist: 'Soft Mist', paper: 'Warm Paper', contrast: 'Clear Contrast' }[comfort.theme];
      const textName = { standard: 'Standard', spacious: 'Extra Spacious' }[comfort.text];
      $('comfort-status').textContent = 'Saved: ' + motionName + ' motion · ' + themeName + ' colours · ' + textName + ' text.';
    }
  }

  document.querySelectorAll('button[data-motion]').forEach((b) => b.addEventListener('click', () => {
    comfort.motion = b.dataset.motion; saveComfort(); applyComfort(true);
  }));
  document.querySelectorAll('button[data-theme]').forEach((b) => b.addEventListener('click', () => {
    comfort.theme = b.dataset.theme; saveComfort(); applyComfort(true);
  }));
  document.querySelectorAll('button[data-text]').forEach((b) => b.addEventListener('click', () => {
    comfort.text = b.dataset.text; saveComfort(); applyComfort(true);
  }));
  motionQuery.addEventListener?.('change', (e) => {
    if (e.matches && !readJSON(COMFORT_KEY)) { comfort.motion = 'still'; applyComfort(false); }
  });

  /* ------------------------------------------------------------------ */
  /* Scenes                                                              */
  /* ------------------------------------------------------------------ */
  function applyScene(showLabel) {
    if (showLabel) {
      const sc = SCENES.find((x) => x.id === state.scene);
      els.sceneLabel.textContent = 'Scene: ' + sc.label;
      els.sceneLabel.hidden = false;
      clearTimeout(applyScene.t);
      applyScene.t = setTimeout(() => { els.sceneLabel.hidden = true; }, 2000);
    }
  }
  $('scene').addEventListener('click', () => {
    const i = SCENES.findIndex((x) => x.id === state.scene);
    state.scene = SCENES[(i + 1) % SCENES.length].id;
    saveState();
    applyScene(true);
    dismissWelcome();
  });

  /* ------------------------------------------------------------------ */
  /* Canvas                                                              */
  /* ------------------------------------------------------------------ */
  let W = 0, H = 0;
  const rnd = (a, b) => a + Math.random() * (b - a);

  const PADS = [
    { x: 0.15, y: 0.64, r: 0.12, rot: 0.5, tone: 0 },
    { x: 0.85, y: 0.60, r: 0.13, rot: 2.4, tone: 1 },
    { x: 0.29, y: 0.86, r: 0.15, rot: 1.2, tone: 1 },
    { x: 0.73, y: 0.87, r: 0.15, rot: 4.0, tone: 0 },
    { x: 0.50, y: 0.72, r: 0.19, rot: 5.3, tone: 0 },
    { x: 0.07, y: 0.91, r: 0.11, rot: 3.3, tone: 1 },
    { x: 0.94, y: 0.82, r: 0.11, rot: 0.9, tone: 0 }
  ];
  const FRIENDS = [
    { x: 0.16, y: 0.60, s: 0.5, hue: 0, phase: 0.4 },
    { x: 0.84, y: 0.57, s: 0.55, hue: 1, phase: 2.1 },
    { x: 0.30, y: 0.82, s: 0.64, hue: 1, phase: 3.7 },
    { x: 0.72, y: 0.83, s: 0.6, hue: 0, phase: 5.0 }
  ];
  const personal = { x: 0.5, y: 0.66 };

  let fireflies = [];
  let ripples = [];
  let sparks = [];

  const PALETTES = {
    mist: {
      mist:    { top: '#2a3b39', mid: '#233331', bot: '#1a2826', light: 'rgba(226, 222, 206, 0.12)', lp: [0.5, 0.12] },
      dawn:    { top: '#333f3c', mid: '#293634', bot: '#1d2a28', light: 'rgba(244, 206, 178, 0.16)', lp: [0.28, 0.14] },
      dusk:    { top: '#313836', mid: '#28312f', bot: '#1b2523', light: 'rgba(232, 184, 138, 0.15)', lp: [0.72, 0.14] },
      moonlit: { top: '#22302f', mid: '#1c2927', bot: '#141f1e', light: 'rgba(196, 212, 210, 0.10)', lp: [0.7, 0.12] },
      pad: [['#3f6354', '#345446', '#2b463b'], ['#3a5c4e', '#304e41', '#284237']],
      padEdge: 'rgba(226, 222, 206, 0.10)', vein: 'rgba(210, 224, 208, 0.08)', shadow: 'rgba(6, 12, 11, 0.18)',
      outer: ['#e3b3ad', '#f6e6dc'], outer2: ['#dcaeA8', '#f1dcd2'], mid: ['#d9a09c', '#f3ddd5'], inner: ['#e8bcb5', '#fbf1e8'],
      centre: ['#f4dcA6', '#dcb16e'], stamen: 'rgba(236, 203, 146, 0.75)', halo: 'rgba(236, 206, 156, ',
      ring: 'rgba(236, 228, 216, 0.18)', ringA: '#ecc3bd', ringB: '#e6c592', tip: '#fbf1e0', label: 'rgba(240, 232, 220, 0.8)',
      ripple: 'rgba(232, 222, 202, ', firefly: 'rgba(246, 222, 170, ', vignette: 'rgba(10, 16, 15, 0.32)', bands: 'rgba(214, 224, 214, '
    },
    paper: {
      mist:    { top: '#e6e2d4', mid: '#d9dfd2', bot: '#c9d4c7', light: 'rgba(255, 250, 238, 0.55)', lp: [0.5, 0.1] },
      dawn:    { top: '#ece1d3', mid: '#dde0d2', bot: '#cad4c6', light: 'rgba(255, 236, 214, 0.6)', lp: [0.28, 0.12] },
      dusk:    { top: '#e7dccc', mid: '#d8dccd', bot: '#c4cfc1', light: 'rgba(250, 222, 190, 0.5)', lp: [0.72, 0.12] },
      moonlit: { top: '#dcdfd8', mid: '#d0d8d0', bot: '#c0ccc4', light: 'rgba(246, 248, 244, 0.5)', lp: [0.7, 0.1] },
      pad: [['#8fae97', '#7d9d87', '#6d8d78'], ['#88a792', '#779783', '#688874']],
      padEdge: 'rgba(70, 92, 78, 0.18)', vein: 'rgba(60, 84, 70, 0.10)', shadow: 'rgba(70, 80, 66, 0.12)',
      outer: ['#e2a9a4', '#fbf1e8'], outer2: ['#dca39e', '#f6e7dd'], mid: ['#d8999a', '#f7e3da'], inner: ['#e6b1aa', '#fdf5ec'],
      centre: ['#f2d59a', '#d6a862'], stamen: 'rgba(190, 146, 80, 0.7)', halo: 'rgba(255, 246, 226, ',
      ring: 'rgba(70, 90, 78, 0.22)', ringA: '#c98a88', ringB: '#b58c4e', tip: '#fff8ea', label: 'rgba(47, 58, 52, 0.82)',
      ripple: 'rgba(90, 110, 96, ', firefly: 'rgba(255, 244, 214, ', vignette: 'rgba(120, 116, 96, 0.12)', bands: 'rgba(255, 252, 244, '
    },
    contrast: {
      mist:    { top: '#14201f', mid: '#0f1918', bot: '#080f0e', light: 'rgba(226, 222, 206, 0.10)', lp: [0.5, 0.12] },
      dawn:    { top: '#1a2422', mid: '#121b1a', bot: '#090f0e', light: 'rgba(244, 206, 178, 0.12)', lp: [0.28, 0.14] },
      dusk:    { top: '#1a1f1e', mid: '#121817', bot: '#080d0c', light: 'rgba(232, 184, 138, 0.12)', lp: [0.72, 0.14] },
      moonlit: { top: '#101918', mid: '#0c1312', bot: '#060a0a', light: 'rgba(196, 212, 210, 0.09)', lp: [0.7, 0.12] },
      pad: [['#345446', '#2a463a', '#21382e'], ['#304e41', '#274237', '#1f352c']],
      padEdge: 'rgba(255, 255, 255, 0.16)', vein: 'rgba(220, 234, 220, 0.10)', shadow: 'rgba(0, 0, 0, 0.3)',
      outer: ['#e8b4ae', '#fdf1e8'], outer2: ['#e0aaa5', '#f8e6dc'], mid: ['#e0a3a0', '#f8e2da'], inner: ['#edc0b9', '#fff6ee'],
      centre: ['#f8e0a8', '#e2b46c'], stamen: 'rgba(255, 224, 160, 0.85)', halo: 'rgba(255, 222, 160, ',
      ring: 'rgba(255, 255, 255, 0.3)', ringA: '#ffd1cb', ringB: '#ffd98a', tip: '#ffffff', label: 'rgba(255, 255, 255, 0.92)',
      ripple: 'rgba(255, 246, 226, ', firefly: 'rgba(255, 232, 180, ', vignette: 'rgba(0, 0, 0, 0.4)', bands: 'rgba(220, 230, 220, '
    }
  };
  const pal = () => PALETTES[comfort.theme] || PALETTES.mist;

  function resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    W = window.innerWidth;
    H = window.innerHeight;
    canvas.width = Math.floor(W * dpr);
    canvas.height = Math.floor(H * dpr);
    canvas.style.width = W + 'px';
    canvas.style.height = H + 'px';
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    personal.y = W < 600 ? 0.62 : 0.66;
    if (!fireflies.length) {
      // few, slow, softly glowing motes
      const n = Math.round(Math.min(16, Math.max(8, W / 110)));
      fireflies = Array.from({ length: n }, () => ({
        x: Math.random() * W, y: rnd(H * 0.18, H * 0.98),
        vx: rnd(-0.025, 0.025), vy: rnd(-0.035, -0.008),
        r: rnd(1.2, 2.2), ph: Math.random() * Math.PI * 2, sp: rnd(0.12, 0.28)
      }));
    }
  }
  window.addEventListener('resize', resize);

  const motionScale = () => (comfort.motion === 'still' ? 0 : comfort.motion === 'flowing' ? 1.8 : 1);

  function drawWater(t) {
    const P = pal();
    const m = P[state.scene] || P.mist;
    const g = ctx.createLinearGradient(0, 0, 0, H);
    g.addColorStop(0, m.top);
    g.addColorStop(0.5, m.mid);
    g.addColorStop(1, m.bot);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, W, H);

    // very gentle diffuse light
    const lg = ctx.createRadialGradient(W * m.lp[0], H * m.lp[1], 0, W * m.lp[0], H * m.lp[1], Math.max(W, H) * 0.85);
    lg.addColorStop(0, m.light);
    lg.addColorStop(1, 'rgba(0,0,0,0)');
    ctx.fillStyle = lg;
    ctx.fillRect(0, 0, W, H);

    // faint, slow water bands
    ctx.save();
    ctx.globalAlpha = 0.035;
    ctx.strokeStyle = P.bands.replace(/[\d.]+\)$/, '1)');
    for (let i = 0; i < 6; i++) {
      const y = H * (0.34 + i * 0.11);
      ctx.beginPath();
      ctx.moveTo(0, y);
      for (let x = 0; x <= W; x += 32) ctx.lineTo(x, y + Math.sin(x * 0.006 + t * 0.00006 + i) * 5);
      ctx.lineWidth = 14;
      ctx.stroke();
    }
    ctx.restore();
  }

  function drawVignette() {
    const P = pal();
    const v = ctx.createRadialGradient(W / 2, H * 0.55, Math.min(W, H) * 0.42, W / 2, H * 0.55, Math.max(W, H) * 0.85);
    v.addColorStop(0, 'rgba(0,0,0,0)');
    v.addColorStop(1, P.vignette);
    ctx.fillStyle = v;
    ctx.fillRect(0, 0, W, H);
  }

  function drawPad(p, t, i) {
    const P = pal();
    const base = Math.min(W, H * 1.2);
    const r = p.r * base * (W < 600 ? 1.25 : 1);
    const ms = motionScale();
    const sway = Math.sin(t * 0.00012 * ms + i * 1.7) * 0.035;
    const x = p.x * W + Math.sin(t * 0.00008 * ms + i) * 2;
    const y = p.y * H + Math.cos(t * 0.00009 * ms + i * 2) * 1.5;
    ctx.save();
    ctx.globalAlpha = 0.9;
    ctx.translate(x, y);
    ctx.rotate(p.rot + sway);
    ctx.scale(1, 0.62);

    ctx.beginPath();
    ctx.ellipse(3, 6, r * 1.02, r * 1.02, 0, 0, Math.PI * 2);
    ctx.fillStyle = P.shadow;
    ctx.fill();

    const notch = 0.42;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.arc(0, 0, r, notch / 2, Math.PI * 2 - notch / 2);
    ctx.closePath();
    const tones = P.pad[p.tone];
    const g = ctx.createRadialGradient(-r * 0.25, -r * 0.25, r * 0.1, 0, 0, r);
    g.addColorStop(0, tones[0]);
    g.addColorStop(0.7, tones[1]);
    g.addColorStop(1, tones[2]);
    ctx.fillStyle = g;
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = P.padEdge;
    ctx.stroke();

    ctx.strokeStyle = P.vein;
    ctx.lineWidth = 1;
    for (let k = 0; k < 9; k++) {
      const a = notch / 2 + 0.15 + (k / 8) * (Math.PI * 2 - notch - 0.3);
      ctx.beginPath();
      ctx.moveTo(0, 0);
      ctx.quadraticCurveTo(Math.cos(a + 0.08) * r * 0.5, Math.sin(a + 0.08) * r * 0.5, Math.cos(a) * r * 0.92, Math.sin(a) * r * 0.92);
      ctx.stroke();
    }
    ctx.restore();
  }

  function petal(len, wid, fill) {
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.bezierCurveTo(wid, -len * 0.28, wid * 0.92, -len * 0.78, 0, -len);
    ctx.bezierCurveTo(-wid * 0.92, -len * 0.78, -wid, -len * 0.28, 0, 0);
    ctx.closePath();
    ctx.fillStyle = fill;
    ctx.fill();
  }
  function petalGradient(len, inner, outer) {
    const g = ctx.createLinearGradient(0, 0, 0, -len);
    g.addColorStop(0, inner);
    g.addColorStop(1, outer);
    return g;
  }

  function drawBloom(x, y, size, open, opts) {
    const o = opts || {};
    const P = pal();
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1, 0.78);

    const haloR = size * (o.personal ? 2.4 : 1.7);
    const halo = ctx.createRadialGradient(0, 0, size * 0.2, 0, 0, haloR);
    const ha = o.personal ? 0.16 + 0.14 * (o.rich || 0) : 0.08;
    halo.addColorStop(0, P.halo + ha + ')');
    halo.addColorStop(1, P.halo + '0)');
    ctx.fillStyle = halo;
    ctx.beginPath();
    ctx.arc(0, 0, haloR, 0, Math.PI * 2);
    ctx.fill();

    const spread = 0.35 + 0.65 * open;
    const outerCols = o.hue === 1 ? P.outer2 : P.outer;
    for (let i = 0; i < 8; i++) {
      ctx.save();
      ctx.rotate((i / 8) * Math.PI * 2 + Math.PI / 8);
      ctx.translate(0, -size * 0.05);
      const len = size * (0.62 + 0.42 * spread);
      petal(len, size * (0.2 + 0.1 * open), petalGradient(len, outerCols[0], outerCols[1]));
      ctx.restore();
    }
    for (let i = 0; i < 6; i++) {
      ctx.save();
      ctx.rotate((i / 6) * Math.PI * 2);
      const len = size * (0.5 + 0.3 * spread);
      petal(len * (0.7 + 0.3 * open), size * (0.17 + 0.08 * open), petalGradient(len, P.mid[0], P.mid[1]));
      ctx.restore();
    }
    for (let i = 0; i < 5; i++) {
      ctx.save();
      ctx.rotate((i / 5) * Math.PI * 2 + Math.PI / 5);
      const len = size * (0.36 + 0.22 * open);
      petal(len, size * (0.12 + 0.07 * open), petalGradient(len, P.inner[0], P.inner[1]));
      ctx.restore();
    }

    const cr = size * (0.1 + 0.06 * open);
    if (open > 0.25) {
      const a0 = Math.min(1, (open - 0.25) / 0.5);
      ctx.strokeStyle = P.stamen.replace(/[\d.]+\)$/, (m) => (parseFloat(m) * a0).toFixed(3) + ')');
      ctx.lineWidth = Math.max(0.8, size * 0.018);
      for (let i = 0; i < 14; i++) {
        const a = (i / 14) * Math.PI * 2;
        ctx.beginPath();
        ctx.moveTo(Math.cos(a) * cr * 0.6, Math.sin(a) * cr * 0.6);
        ctx.lineTo(Math.cos(a) * cr * 2.1 * open, Math.sin(a) * cr * 2.1 * open);
        ctx.stroke();
      }
    }
    const cg = ctx.createRadialGradient(-cr * 0.3, -cr * 0.3, 0, 0, 0, cr * 1.1);
    cg.addColorStop(0, P.centre[0]);
    cg.addColorStop(1, P.centre[1]);
    ctx.fillStyle = cg;
    ctx.beginPath();
    ctx.arc(0, 0, cr, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  function drawGoalRing(x, y, size) {
    const P = pal();
    const R = size * 1.75;
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1, 0.78);
    ctx.beginPath();
    ctx.arc(0, 0, R, 0, Math.PI * 2);
    ctx.strokeStyle = P.ring;
    ctx.lineWidth = 4;
    ctx.stroke();
    const p = ringShown;
    if (p > 0.002) {
      ctx.beginPath();
      ctx.arc(0, 0, R, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * p);
      const g = ctx.createLinearGradient(-R, -R, R, R);
      g.addColorStop(0, P.ringA);
      g.addColorStop(1, P.ringB);
      ctx.strokeStyle = g;
      ctx.lineWidth = 5;
      ctx.lineCap = 'round';
      ctx.stroke();
      const a = -Math.PI / 2 + Math.PI * 2 * p;
      ctx.beginPath();
      ctx.arc(Math.cos(a) * R, Math.sin(a) * R, 4, 0, Math.PI * 2);
      ctx.fillStyle = P.tip;
      ctx.fill();
    }
    ctx.restore();
  }

  function drawStageLabel(x, y, size) {
    ctx.save();
    const font = comfort.text === 'spacious' ? '"Atkinson Hyperlegible", system-ui, sans-serif' : 'Fraunces, Georgia, serif';
    ctx.font = (comfort.text === 'spacious' ? '700 ' : 'italic 500 ') + Math.max(14, Math.round(size * 0.21)) + 'px ' + font;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillStyle = pal().label;
    ctx.fillText(STAGES[stageIndex()], x, y);
    ctx.restore();
  }

  function drawRipples(dt) {
    const P = pal();
    const still = comfort.motion === 'still';
    for (const r of ripples) {
      for (let k = 0; k < 2; k++) {
        const rr = r.r - k * 12;
        if (rr <= 0) continue;
        ctx.beginPath();
        ctx.ellipse(r.x, r.y, rr, rr * 0.55, 0, 0, Math.PI * 2);
        ctx.strokeStyle = P.ripple + Math.max(0, r.life) * (0.26 - k * 0.1) + ')';
        ctx.lineWidth = 1.4;
        ctx.stroke();
      }
      if (still) {
        r.r = 26; // a calm, steady circle that softly fades
        r.life -= 0.012 * dt;
      } else {
        r.r += 0.9 * dt;
        r.life -= 0.007 * dt;
      }
    }
    ripples = ripples.filter((r) => r.life > 0);
  }

  function drawFireflies(t, dt) {
    const P = pal();
    const ms = motionScale();
    ctx.save();
    if (comfort.theme !== 'paper') ctx.globalCompositeOperation = 'lighter';
    const count = comfort.motion === 'flowing' ? fireflies.length : Math.ceil(fireflies.length * 0.75);
    for (let i = 0; i < count; i++) {
      const f = fireflies[i];
      if (ms > 0) {
        f.x += f.vx * ms * dt + Math.sin(t * 0.0002 * f.sp * ms + f.ph) * 0.05 * ms;
        f.y += f.vy * ms * dt;
      }
      if (f.y < -10) { f.y = H + 10; f.x = Math.random() * W; }
      if (f.x < -10) f.x = W + 10;
      if (f.x > W + 10) f.x = -10;
      // slow, shallow breathing glow rather than blinking
      const tw = ms > 0 ? 0.62 + 0.18 * Math.sin(t * 0.00035 * f.sp * 3 + f.ph) : 0.6;
      const g = ctx.createRadialGradient(f.x, f.y, 0, f.x, f.y, f.r * 6);
      g.addColorStop(0, P.firefly + (0.55 * tw).toFixed(3) + ')');
      g.addColorStop(0.35, P.firefly + (0.18 * tw).toFixed(3) + ')');
      g.addColorStop(1, P.firefly + '0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(f.x, f.y, f.r * 6, 0, Math.PI * 2);
      ctx.fill();
    }
    for (const s of sparks) {
      if (ms > 0) { s.x += s.vx * dt; s.y += s.vy * dt; }
      s.life -= 0.006 * dt;
      if (s.life <= 0) continue;
      const g = ctx.createRadialGradient(s.x, s.y, 0, s.x, s.y, s.r * 5);
      g.addColorStop(0, P.firefly + (s.life * 0.8).toFixed(3) + ')');
      g.addColorStop(1, P.firefly + '0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(s.x, s.y, s.r * 5, 0, Math.PI * 2);
      ctx.fill();
    }
    sparks = sparks.filter((s) => s.life > 0);
    ctx.restore();
  }

  function celebrate() {
    if (celebratedToday) return;
    celebratedToday = true;
    const cx = personal.x * W, cy = personal.y * H;
    if (comfort.motion !== 'still') {
      for (let i = 0; i < 36; i++) {
        const a = Math.random() * Math.PI * 2;
        const sp = rnd(0.3, 1.6);
        sparks.push({ x: cx, y: cy, vx: Math.cos(a) * sp, vy: Math.sin(a) * sp * 0.7 - 0.3, r: rnd(1.4, 2.6), life: 1 });
      }
    }
    ripples.push({ x: cx, y: cy, r: 0, life: 1 });
    toast('Your lotus is radiant today. Well done for making time for yourself.');
    playChime();
  }

  /* ------------------------------------------------------------------ */
  /* Breathing: 4s in · 2s hold · 6s out (slower pace stretches it)       */
  /* ------------------------------------------------------------------ */
  let breathing = false;
  let breathPaused = false;
  let breathSlow = false;
  let breathElapsed = 0; // ms within the current cycle position
  const ease = (x) => x * x * (3 - 2 * x);

  function breathPhases() {
    const k = breathSlow ? 1.5 : 1;
    return [
      { name: 'Breathe in slowly', dur: 4 * k },
      { name: 'Hold gently', dur: 2 * k },
      { name: 'Breathe out slowly', dur: 6 * k }
    ];
  }

  function breathState() {
    const ph = breathPhases();
    const total = ph.reduce((a, b) => a + b.dur, 0);
    let t = (breathElapsed / 1000) % total;
    let idx = 0;
    while (idx < ph.length - 1 && t >= ph[idx].dur) { t -= ph[idx].dur; idx++; }
    const f = t / ph[idx].dur;
    let openness = idx === 0 ? ease(f) : idx === 1 ? 1 : 1 - ease(f);
    const cyclePos = ((breathElapsed / 1000) % total) / total;
    return { label: breathPaused ? 'Paused' : ph[idx].name, remain: Math.max(1, Math.ceil(ph[idx].dur - t)), openness, phaseProgress: f, cyclePos };
  }

  function updateBreathPatternText() {
    const k = breathSlow ? 1.5 : 1;
    const f = (n) => String(Math.round(n * k));
    els.breathPattern.textContent = 'Breathe in ' + f(4) + 's · Hold ' + f(2) + 's · Breathe out ' + f(6) + 's';
  }

  function setBreathing(on) {
    breathing = on;
    breathPaused = false;
    breathElapsed = 0;
    const b = $('breathe');
    b.setAttribute('aria-pressed', String(on));
    b.setAttribute('aria-label', on ? 'Breathe: stop guided breathing' : 'Breathe: start guided breathing');
    els.breathCue.hidden = !on;
    $('breath-pause').textContent = 'Pause';
    $('breath-pause').setAttribute('aria-pressed', 'false');
    if (on) {
      closePanels(false);
      els.breathLabel.textContent = 'Breathe in slowly';
      els.breathCount.textContent = String(breathSlow ? 6 : 4);
      updateBreathPatternText();
    }
  }

  $('breathe').addEventListener('click', () => { setBreathing(!breathing); dismissWelcome(); });
  $('breath-stop').addEventListener('click', () => { setBreathing(false); $('breathe').focus({ preventScroll: true }); });
  $('breath-pause').addEventListener('click', () => {
    breathPaused = !breathPaused;
    $('breath-pause').textContent = breathPaused ? 'Resume' : 'Pause';
    $('breath-pause').setAttribute('aria-pressed', String(breathPaused));
  });
  $('breath-pace').addEventListener('click', () => {
    breathSlow = !breathSlow;
    $('breath-pace').textContent = breathSlow ? 'Regular pace' : 'Slower pace';
    $('breath-pace').setAttribute('aria-pressed', String(breathSlow));
    updateBreathPatternText();
  });

  /* ------------------------------------------------------------------ */
  /* Animation loop                                                      */
  /* ------------------------------------------------------------------ */
  let ringShown = 0;
  let sceneTime = 0; // advances only when motion is allowed
  let lastT = performance.now();
  let lastTick = Date.now();
  let lastSave = Date.now();
  let uiAccum = 0;

  function frame(t) {
    const dtMs = Math.min(100, t - lastT);
    const dt = dtMs / 16.67;
    lastT = t;
    if (comfort.motion !== 'still') sceneTime += dtMs * (comfort.motion === 'flowing' ? 1.4 : 1);

    const nowMs = Date.now();
    const delta = Math.min(5000, nowMs - lastTick);
    lastTick = nowMs;
    if (document.visibilityState === 'visible') {
      sessionMs += delta;
      state.todayMs = Math.min(state.todayMs + delta, 24 * 3600000);
      if (progress() >= 1 && state.completedDay !== state.day) checkCompletion();
      if (breathing && !breathPaused) breathElapsed += delta;
    }
    rollover();
    if (nowMs - lastSave > 5000) { lastSave = nowMs; saveState(); }
    uiAccum += delta;
    if (uiAccum > 500) { uiAccum = 0; updateUI(); }

    ctx.clearRect(0, 0, W, H);
    drawWater(sceneTime);
    PADS.forEach((p, i) => drawPad(p, sceneTime, i));

    let breathOpen = null;
    if (breathing) {
      const bs = breathState();
      breathOpen = bs.openness;
      if (els.breathLabel.textContent !== bs.label) els.breathLabel.textContent = bs.label;
      const rc = breathPaused ? '' : String(bs.remain);
      if (els.breathCount.textContent !== rc) els.breathCount.textContent = rc;
      els.breathFill.style.width = (bs.phaseProgress * 100).toFixed(1) + '%';
      els.breathCue.style.setProperty('--breath-scale', comfort.motion === 'still' ? '1' : (0.75 + 0.7 * bs.openness).toFixed(3));
    }

    const still = comfort.motion === 'still';
    const base = Math.min(W, H) * (W < 600 ? 0.15 : 0.12);
    FRIENDS.forEach((f) => {
      const idle = still ? 0.6 : 0.58 + 0.06 * Math.sin(sceneTime * 0.00025 + f.phase);
      // in Still mode the petals rest; the text and progress bar carry the breathing cue
      const open = breathOpen === null || still ? idle : 0.3 + 0.7 * breathOpen;
      drawBloom(f.x * W, f.y * H, base * f.s * (W < 600 ? 1.1 : 1), open, { hue: f.hue });
    });

    const p = progress();
    if (still) ringShown = p;
    else {
      ringShown += (p - ringShown) * Math.min(1, 0.04 * dt);
      if (Math.abs(p - ringShown) < 0.001) ringShown = p;
    }
    const stageOpen = 0.12 + 0.88 * ringShown;
    const pOpen = breathOpen === null || still ? stageOpen : Math.min(1, 0.25 + 0.35 * stageOpen + 0.45 * breathOpen);
    const px = personal.x * W;
    const py = personal.y * H;
    const pSize = base * (W < 600 ? 1.25 : 1.35) * (1 + 0.08 * ringShown);
    drawGoalRing(px, py, pSize);
    drawBloom(px, py, pSize, pOpen, { personal: true, rich: ringShown });
    drawStageLabel(px, py - pSize * 1.75 * 0.78 - pSize * 0.24, pSize);

    drawRipples(dt);
    drawFireflies(sceneTime, dt);
    drawVignette();

    requestAnimationFrame(frame);
  }

  canvas.addEventListener('pointerdown', (e) => {
    if (openPanel) { closePanels(); return; }
    const rect = canvas.getBoundingClientRect();
    const x = e.clientX - rect.left, y = e.clientY - rect.top;
    ripples.push({ x, y, r: 0, life: 1 });
    if (comfort.motion !== 'still') {
      for (let i = 0; i < 3; i++) sparks.push({ x, y, vx: rnd(-0.25, 0.25), vy: rnd(-0.45, -0.1), r: rnd(0.8, 1.6), life: 0.7 });
    }
    dismissWelcome();
  });

  /* ------------------------------------------------------------------ */
  /* Sounds: always start off, fade in and out gently                    */
  /* ------------------------------------------------------------------ */
  let audioCtx = null;
  let soundOn = false;
  const bus = { pad: null, water: null, chime: null };
  let chimeTimer = 0;

  function makeNoiseBuffer(kind) {
    const len = audioCtx.sampleRate * 4;
    const buf = audioCtx.createBuffer(1, len, audioCtx.sampleRate);
    const d = buf.getChannelData(0);
    let last = 0;
    for (let i = 0; i < len; i++) {
      const w = Math.random() * 2 - 1;
      if (kind === 'brown') { last = (last + 0.02 * w) / 1.02; d[i] = last * 3.5; }
      else d[i] = w;
    }
    return buf;
  }

  function initAudio() {
    if (audioCtx) return;
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    audioCtx = new AC();

    bus.pad = audioCtx.createGain();
    bus.pad.gain.value = 0;
    const padFilter = audioCtx.createBiquadFilter();
    padFilter.type = 'lowpass';
    padFilter.frequency.value = 1000;
    padFilter.Q.value = 0.5;
    padFilter.connect(bus.pad);
    bus.pad.connect(audioCtx.destination);
    const chord = [
      { f: 146.83, type: 'sine', g: 0.34 },
      { f: 220.00, type: 'triangle', g: 0.16 },
      { f: 293.66, type: 'sine', g: 0.20 },
      { f: 329.63, type: 'sine', g: 0.10 },
      { f: 369.99, type: 'triangle', g: 0.08 },
      { f: 440.00, type: 'sine', g: 0.09 }
    ];
    chord.forEach((n, i) => {
      [-4, 4].forEach((det) => {
        const o = audioCtx.createOscillator();
        o.type = n.type;
        o.frequency.value = n.f;
        o.detune.value = det;
        const g = audioCtx.createGain();
        g.gain.value = n.g / 2;
        const lfo = audioCtx.createOscillator();
        lfo.frequency.value = 0.025 + i * 0.009;
        const lfoGain = audioCtx.createGain();
        lfoGain.gain.value = n.g / 6;
        lfo.connect(lfoGain);
        lfoGain.connect(g.gain);
        lfo.start();
        o.connect(g);
        g.connect(padFilter);
        o.start();
      });
    });

    bus.water = audioCtx.createGain();
    bus.water.gain.value = 0;
    bus.water.connect(audioCtx.destination);
    const rain = audioCtx.createBufferSource();
    rain.buffer = makeNoiseBuffer('brown');
    rain.loop = true;
    const rainLp = audioCtx.createBiquadFilter();
    rainLp.type = 'lowpass';
    rainLp.frequency.value = 700;
    rain.connect(rainLp);
    rainLp.connect(bus.water);
    rain.start();
    const shimmer = audioCtx.createBufferSource();
    shimmer.buffer = makeNoiseBuffer('white');
    shimmer.loop = true;
    const bp = audioCtx.createBiquadFilter();
    bp.type = 'bandpass';
    bp.frequency.value = 2200;
    bp.Q.value = 0.5;
    const sg = audioCtx.createGain();
    sg.gain.value = 0.12;
    shimmer.connect(bp);
    bp.connect(sg);
    sg.connect(bus.water);
    shimmer.start();

    bus.chime = audioCtx.createGain();
    bus.chime.gain.value = 0;
    const cf = audioCtx.createBiquadFilter();
    cf.type = 'lowpass';
    cf.frequency.value = 3800;
    bus.chime.connect(cf);
    cf.connect(audioCtx.destination);
  }

  const CHIME_NOTES = [587.33, 659.25, 739.99, 880.0, 987.77];
  function strike(freq, when, amp) {
    if (!audioCtx || !bus.chime) return;
    [[1, 1], [2.76, 0.18]].forEach(([mult, a]) => {
      const o = audioCtx.createOscillator();
      o.type = 'sine';
      o.frequency.value = freq * mult;
      const g = audioCtx.createGain();
      g.gain.setValueAtTime(0.0001, when);
      g.gain.exponentialRampToValueAtTime(amp * a, when + 0.04);
      g.gain.exponentialRampToValueAtTime(0.0001, when + 4 / Math.sqrt(mult));
      o.connect(g);
      g.connect(bus.chime);
      o.start(when);
      o.stop(when + 4.5);
    });
  }
  function scheduleChime() {
    clearTimeout(chimeTimer);
    chimeTimer = setTimeout(() => {
      if (audioCtx && soundOn) {
        const now = audioCtx.currentTime;
        const count = 1 + Math.floor(Math.random() * 2);
        for (let i = 0; i < count; i++) strike(CHIME_NOTES[Math.floor(Math.random() * CHIME_NOTES.length)], now + i * rnd(0.4, 0.8), 0.12);
      }
      scheduleChime();
    }, rnd(9000, 18000));
  }
  function playChime() {
    if (!audioCtx || !soundOn) return;
    const now = audioCtx.currentTime;
    [587.33, 739.99, 880].forEach((f, i) => strike(f, now + i * 0.35, 0.12));
  }

  function applyVolumes(fade = 1.6) {
    if (!audioCtx) return;
    const t = audioCtx.currentTime;
    const ramp = (node, v) => {
      if (!node) return;
      node.gain.cancelScheduledValues(t);
      node.gain.setTargetAtTime(soundOn ? v : 0, t, fade);
    };
    ramp(bus.pad, (state.volumes.pad / 100) * 0.14);
    ramp(bus.water, (state.volumes.water / 100) * 0.18);
    ramp(bus.chime, (state.volumes.chime / 100) * 0.45);
  }

  function setSound(on, message) {
    soundOn = on;
    if (on) {
      initAudio();
      if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
      scheduleChime();
    }
    applyVolumes(on ? 1.8 : 0.6);
    const tg = $('sound-toggle');
    tg.setAttribute('aria-pressed', String(on));
    tg.textContent = on ? 'Turn sounds off' : 'Turn sounds on';
    $('sounds').classList.toggle('active', on);
    $('sound-status').textContent = message || (on ? 'Sounds are on, fading in softly.' : 'Sounds are off.');
  }

  $('sound-toggle').addEventListener('click', () => setSound(!soundOn));
  $('quiet-all').addEventListener('click', () => setSound(false, 'All sounds are quiet.'));
  ['pad', 'water', 'chime'].forEach((k) => {
    const input = $('vol-' + k);
    input.value = String(state.volumes[k]);
    input.addEventListener('input', () => {
      state.volumes[k] = Number(input.value);
      saveState();
      applyVolumes(0.3);
    });
  });

  /* ------------------------------------------------------------------ */
  /* Wiring                                                              */
  /* ------------------------------------------------------------------ */
  $('my-lotus').addEventListener('click', () => { pendingTarget = state.target; els.intention.value = state.intention; updateUI(); showPanel('goal'); });
  els.pill.addEventListener('click', () => { pendingTarget = state.target; els.intention.value = state.intention; updateUI(); showPanel('goal'); });
  $('sounds').addEventListener('click', () => showPanel('sounds'));
  $('comfort').addEventListener('click', () => showPanel('comfort'));
  $('close-goal').addEventListener('click', () => closePanels());
  $('close-sounds').addEventListener('click', () => closePanels());
  $('close-comfort').addEventListener('click', () => closePanels());
  $('welcome-close').addEventListener('click', dismissWelcome);

  document.querySelectorAll('.chip').forEach((c) => c.addEventListener('click', () => {
    els.intention.value = c.dataset.intention;
    updateUI();
  }));
  els.intention.addEventListener('input', updateUI);
  document.querySelectorAll('.target').forEach((b) => b.addEventListener('click', () => {
    pendingTarget = Number(b.dataset.target);
    updateUI();
  }));

  $('goal-form').addEventListener('submit', (e) => {
    e.preventDefault();
    state.intention = els.intention.value.trim().slice(0, 40);
    state.target = TARGETS.includes(pendingTarget) ? pendingTarget : 5;
    saveState();
    checkCompletion();
    toast('Goal saved' + (state.intention ? ': ' + state.intention : '') + ' · ' + state.target + ' min a day');
  });

  $('tend').addEventListener('click', () => {
    const before = state.completedDay === state.day;
    addCalm(60000);
    if (!before || state.completedDay !== state.day) toast('One calm minute added for your lotus.');
  });
  $('complete').addEventListener('click', () => {
    rollover();
    if (state.todayMs < targetMs()) state.todayMs = targetMs();
    const already = state.completedDay === state.day;
    checkCompletion();
    if (already) toast('Today is already marked complete. Your lotus is radiant.');
  });
  $('reset-today').addEventListener('click', () => {
    rollover();
    if (webSync) webSync.observe(syncSnapshot(), { force: true });
    state.todayMs = 0;
    state.completedDay = state.completedDay === state.day ? null : state.completedDay;
    celebratedToday = false;
    if (webSync) webSync.observe(syncSnapshot(), { reset: true });
    saveState();
    updateUI();
    toast('Today\u2019s progress starts again. No rush.');
  });

  $('fullscreen').addEventListener('click', () => {
    if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
    else document.exitFullscreen?.();
  });
  document.addEventListener('fullscreenchange', () => {
    $('fullscreen').textContent = document.fullscreenElement ? 'Leave full screen' : 'Full screen';
  });

  function saveBeforeLeaving() {
    writeJSON(KEY, state);
    if (webSync) webSync.observe(syncSnapshot(), { force: true });
  }
  document.addEventListener('visibilitychange', () => {
    lastTick = Date.now();
    if (document.visibilityState === 'hidden') saveBeforeLeaving();
    else {
      saveState();
      if (webSync) webSync.flush();
    }
  });
  window.addEventListener('pagehide', saveBeforeLeaving);

  /* ------------------------------------------------------------------ */
  /* Start                                                               */
  /* ------------------------------------------------------------------ */
  recordVisit();
  ringShown = progress();
  resize();
  applyComfort(false);
  applyScene(false);
  if (!state.welcomed) els.welcome.hidden = false;
  updateUI();
  requestAnimationFrame(frame);
  startWebSync();

  // Read-only snapshot used for checking behaviour
  window.GlowPond = {
    snapshot: () => ({ ...state, comfort: { ...comfort }, progress: progress(), stage: STAGES[stageIndex()], breathing, breathPaused, breathSlow, soundOn, openPanel })
  };
})();
