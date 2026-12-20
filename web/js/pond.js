/* GlowPond — cozy lotus sanctuary
 * Painterly canvas pond, personal lotus with a daily goal ring,
 * guided breathing, warm ambient sound, and scene / time-of-day moods. */
(() => {
  'use strict';

  const $ = (id) => document.getElementById(id);
  const canvas = $('pond');
  const ctx = canvas.getContext('2d');
  const videoEl = $('bg-video');
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* ------------------------------------------------------------------ */
  /* Storage                                                             */
  /* ------------------------------------------------------------------ */
  const KEY = 'glowpond-lotus-v2';
  const SCENES = [
    { id: 'painterly', label: 'Painterly Pond (No Video)', video: null, tod: null },
    { id: 'video-1', label: 'Lily Pond Video', video: 0, tod: null },
    { id: 'video-2', label: 'Quiet Water Video', video: 1, tod: null },
    { id: 'video-3', label: 'Lotus Pond Video', video: 2, tod: null },
    { id: 'dawn', label: 'Dawn', video: null, tod: 'dawn' },
    { id: 'afternoon', label: 'Afternoon', video: null, tod: 'afternoon' },
    { id: 'dusk', label: 'Dusk', video: null, tod: 'dusk' },
    { id: 'moonlit', label: 'Moonlit', video: null, tod: 'moonlit' }
  ];
  const POND_VIDEOS = [
    'https://cdn.pixabay.com/video/2024/01/27/198261-907094569_large.mp4',
    'https://cdn.pixabay.com/video/2020/05/01/37772-414754787_large.mp4',
    'https://cdn.pixabay.com/video/2024/09/05/229993-907094569_large.mp4'
  ];
  const STAGES = ['Resting Bud', 'Awakening', 'Unfurling', 'Blooming', 'Full Bloom', 'Radiant'];
  const TARGETS = [5, 10, 15, 20, 30];

  function localDate(d = new Date()) {
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, '0');
    const day = String(d.getDate()).padStart(2, '0');
    return y + '-' + m + '-' + day;
  }
  function shiftDate(iso, days) {
    const [y, m, d] = iso.split('-').map(Number);
    const dt = new Date(y, m - 1, d + days);
    return localDate(dt);
  }

  const defaults = () => ({
    intention: '',
    target: 10,
    day: localDate(),
    todayMs: 0,
    completedDay: null,
    streak: 0,
    scene: 0,
    welcomed: false,
    volumes: { pad: 45, water: 35, chime: 30 }
  });

  function loadState() {
    const s = defaults();
    try {
      const raw = JSON.parse(localStorage.getItem(KEY) || 'null');
      if (raw && typeof raw === 'object') {
        Object.assign(s, raw);
        s.volumes = Object.assign({ pad: 45, water: 35, chime: 30 }, raw.volumes || {});
      } else {
        // carry over time from the earlier version of the pond, if any
        const legacy = parseFloat(localStorage.getItem('glowpond-minutes') || '0');
        if (legacy > 0) s.todayMs = Math.min(legacy, 240) * 60000;
      }
    } catch (e) { /* ignore unreadable storage */ }
    if (!TARGETS.includes(Number(s.target))) s.target = 10;
    s.target = Number(s.target);
    s.intention = String(s.intention || '').slice(0, 40);
    s.todayMs = Math.max(0, Number(s.todayMs) || 0);
    s.streak = Math.max(0, Math.floor(Number(s.streak) || 0));
    s.scene = Math.min(SCENES.length - 1, Math.max(0, Math.floor(Number(s.scene) || 0)));
    return s;
  }

  const state = loadState();

  function saveState() {
    try { localStorage.setItem(KEY, JSON.stringify(state)); } catch (e) { /* storage may be unavailable */ }
  }

  /* Daily rollover: a new local day starts today's minutes fresh.
     The streak survives only if the goal was reached yesterday. */
  function rollover() {
    const today = localDate();
    if (state.day === today) return false;
    const yesterday = shiftDate(today, -1);
    if (state.completedDay !== yesterday && state.completedDay !== today) state.streak = 0;
    state.day = today;
    state.todayMs = 0;
    celebratedToday = state.completedDay === today;
    saveState();
    updateUI();
    return true;
  }

  /* ------------------------------------------------------------------ */
  /* Goal logic                                                          */
  /* ------------------------------------------------------------------ */
  let celebratedToday = false;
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

  function addCalm(ms) {
    rollover();
    state.todayMs = Math.min(state.todayMs + ms, 24 * 3600000);
    checkCompletion();
  }

  function checkCompletion() {
    if (progress() >= 1 && state.completedDay !== state.day) {
      const yesterday = shiftDate(state.day, -1);
      state.streak = state.completedDay === yesterday ? state.streak + 1 : 1;
      state.completedDay = state.day;
      celebrate();
    }
    saveState();
    updateUI();
  }

  /* ------------------------------------------------------------------ */
  /* UI                                                                  */
  /* ------------------------------------------------------------------ */
  const els = {
    pill: $('lotus-pill'), pillText: $('pill-text'),
    goal: $('goal-panel'), mixer: $('mixer-panel'),
    intention: $('intention'), today: $('today-text'), stage: $('stage-text'),
    bar: $('progress-bar'), fill: $('progress-fill'),
    session: $('session-text'), streak: $('streak-text'), note: $('goal-note'),
    breathCue: $('breath-cue'), breathLabel: $('breath-label'), breathCount: $('breath-count'),
    welcome: $('welcome'), toast: $('toast'), sceneLabel: $('scene-label')
  };

  let sessionMs = 0;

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
    els.streak.textContent = 'Streak · ' + state.streak + (state.streak === 1 ? ' day' : ' days');
    els.note.textContent = p >= 1
      ? 'Your lotus is radiant. Today\u2019s goal is complete, lovely work.'
      : 'Time on the pond counts toward your goal. Use Tend Lotus to log calm minutes away from the screen.';
    document.querySelectorAll('.target').forEach((b) => {
      b.setAttribute('aria-checked', String(Number(b.dataset.target) === pendingTarget));
    });
    document.querySelectorAll('.chip').forEach((c) => {
      c.classList.toggle('selected', c.dataset.intention === els.intention.value.trim());
    });
  }

  let toastTimer = 0;
  function toast(msg, ms = 3200) {
    els.toast.textContent = msg;
    els.toast.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { els.toast.hidden = true; }, ms);
  }

  let pendingTarget = state.target;

  function syncPanelState() {
    document.body.classList.toggle('goal-open', !els.goal.hidden);
  }

  function openGoal() {
    closeMixer();
    pendingTarget = state.target;
    els.intention.value = state.intention;
    els.goal.hidden = false;
    $('my-lotus').classList.add('active');
    updateUI();
    dismissWelcome();
    setTimeout(() => { if (window.innerWidth > 520) els.intention.focus({ preventScroll: true }); }, 50);
    syncPanelState();
  }
  function closeGoal() {
    els.goal.hidden = true;
    $('my-lotus').classList.remove('active');
    syncPanelState();
  }
  function toggleGoal() { els.goal.hidden ? openGoal() : closeGoal(); }

  function openMixer() {
    closeGoal();
    els.mixer.hidden = false;
    $('mixer').setAttribute('aria-expanded', 'true');
    $('mixer').classList.add('active');
    dismissWelcome();
    syncPanelState();
  }
  function closeMixer() {
    els.mixer.hidden = true;
    $('mixer').setAttribute('aria-expanded', 'false');
    $('mixer').classList.remove('active');
    syncPanelState();
  }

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
  /* Scenes                                                              */
  /* ------------------------------------------------------------------ */
  let videoWanted = false;
  function applyScene(showLabel) {
    const sc = SCENES[state.scene];
    document.body.classList.toggle('scene-painterly', sc.video === null);
    if (sc.video !== null) {
      videoWanted = true;
      const src = POND_VIDEOS[sc.video];
      if (videoEl.getAttribute('src') !== src) {
        document.body.classList.remove('video-ready');
        videoEl.setAttribute('src', src);
        videoEl.load();
      }
      videoEl.play().catch(() => {});
    } else {
      videoWanted = false;
      videoEl.pause();
      document.body.classList.remove('video-ready');
    }
    if (showLabel) {
      els.sceneLabel.textContent = sc.label;
      els.sceneLabel.hidden = false;
      clearTimeout(applyScene.t);
      applyScene.t = setTimeout(() => { els.sceneLabel.hidden = true; }, 1800);
    }
  }
  videoEl.addEventListener('playing', () => { if (videoWanted) document.body.classList.add('video-ready'); });
  videoEl.addEventListener('error', () => { document.body.classList.remove('video-ready'); });

  function clockMood() {
    const h = new Date().getHours();
    if (h >= 5 && h < 9) return 'dawn';
    if (h >= 9 && h < 17) return 'afternoon';
    if (h >= 17 && h < 20) return 'dusk';
    return 'moonlit';
  }
  function currentMood() {
    return SCENES[state.scene].tod || clockMood();
  }

  /* ------------------------------------------------------------------ */
  /* Canvas scene                                                        */
  /* ------------------------------------------------------------------ */
  let W = 0, H = 0, DPR = 1;
  const rnd = (a, b) => a + Math.random() * (b - a);

  // Fixed layout in normalized coordinates so the pond feels composed.
  const PADS = [
    { x: 0.16, y: 0.62, r: 0.13, rot: 0.5, tone: 0 },
    { x: 0.84, y: 0.58, r: 0.15, rot: 2.4, tone: 1 },
    { x: 0.30, y: 0.84, r: 0.17, rot: 1.2, tone: 1 },
    { x: 0.72, y: 0.86, r: 0.16, rot: 4.0, tone: 0 },
    { x: 0.50, y: 0.70, r: 0.20, rot: 5.3, tone: 0 },
    { x: 0.08, y: 0.90, r: 0.12, rot: 3.3, tone: 1 },
    { x: 0.93, y: 0.80, r: 0.12, rot: 0.9, tone: 0 },
    { x: 0.40, y: 0.50, r: 0.09, rot: 2.0, tone: 1 },
    { x: 0.63, y: 0.48, r: 0.08, rot: 4.6, tone: 0 }
  ];
  const FRIENDS = [
    { x: 0.17, y: 0.58, s: 0.55, hue: 0, phase: 0.4 },
    { x: 0.83, y: 0.55, s: 0.62, hue: 1, phase: 2.1 },
    { x: 0.31, y: 0.80, s: 0.72, hue: 1, phase: 3.7 },
    { x: 0.71, y: 0.82, s: 0.68, hue: 0, phase: 5.0 },
    { x: 0.07, y: 0.86, s: 0.45, hue: 0, phase: 1.3 }
  ];
  const personal = { x: 0.5, y: 0.66 };

  let fireflies = [];
  let ripples = [];
  let sparks = [];

  function resize() {
    DPR = Math.min(window.devicePixelRatio || 1, 2);
    W = window.innerWidth;
    H = window.innerHeight;
    canvas.width = Math.floor(W * DPR);
    canvas.height = Math.floor(H * DPR);
    canvas.style.width = W + 'px';
    canvas.style.height = H + 'px';
    ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
    personal.y = W < 600 ? 0.62 : 0.66;
    if (!fireflies.length) {
      const n = Math.round(Math.min(46, Math.max(18, W / 34)));
      fireflies = Array.from({ length: n }, () => ({
        x: Math.random() * W, y: rnd(H * 0.15, H),
        vx: rnd(-0.12, 0.12), vy: rnd(-0.18, -0.03),
        r: rnd(1.1, 2.6), ph: Math.random() * Math.PI * 2, sp: rnd(0.6, 1.6)
      }));
    }
  }
  window.addEventListener('resize', resize);

  const MOODS = {
    dawn:      { top: '#2a3a3c', mid: '#22332f', bot: '#142320', glow: 'rgba(255, 206, 170, 0.22)', tint: 'rgba(255, 190, 160, 0.07)', glowPos: [0.25, 0.18] },
    afternoon: { top: '#27403a', mid: '#1f3631', bot: '#132421', glow: 'rgba(255, 232, 180, 0.20)', tint: 'rgba(255, 236, 190, 0.04)', glowPos: [0.5, 0.1] },
    dusk:      { top: '#2b3431', mid: '#21312d', bot: '#111e1c', glow: 'rgba(243, 180, 120, 0.26)', tint: 'rgba(243, 170, 110, 0.08)', glowPos: [0.75, 0.2] },
    moonlit:   { top: '#172a2c', mid: '#142523', bot: '#0c1716', glow: 'rgba(200, 220, 215, 0.14)', tint: 'rgba(150, 180, 190, 0.06)', glowPos: [0.7, 0.15] }
  };

  function drawWater(t, videoVisible) {
    const m = MOODS[currentMood()];
    if (!videoVisible) {
      const g = ctx.createLinearGradient(0, 0, 0, H);
      g.addColorStop(0, m.top);
      g.addColorStop(0.45, m.mid);
      g.addColorStop(1, m.bot);
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, W, H);

      // soft sky glow / lantern light
      const lg = ctx.createRadialGradient(W * m.glowPos[0], H * m.glowPos[1], 0, W * m.glowPos[0], H * m.glowPos[1], Math.max(W, H) * 0.7);
      lg.addColorStop(0, m.glow);
      lg.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.fillStyle = lg;
      ctx.fillRect(0, 0, W, H);

      // painterly water bands
      ctx.save();
      ctx.globalAlpha = 0.07;
      for (let i = 0; i < 9; i++) {
        const y = H * (0.3 + i * 0.08);
        ctx.beginPath();
        ctx.moveTo(0, y);
        for (let x = 0; x <= W; x += 24) {
          ctx.lineTo(x, y + Math.sin(x * 0.008 + t * 0.00025 + i) * 6 + Math.sin(x * 0.021 - t * 0.0004 + i * 2) * 2);
        }
        ctx.lineWidth = 10 + (i % 3) * 6;
        ctx.strokeStyle = i % 2 ? '#f3ca8c' : '#9fc2ad';
        ctx.stroke();
      }
      ctx.restore();

      // distant mist along the horizon
      const mist = ctx.createLinearGradient(0, H * 0.18, 0, H * 0.42);
      mist.addColorStop(0, 'rgba(220, 230, 215, 0)');
      mist.addColorStop(0.5, 'rgba(220, 230, 215, 0.07)');
      mist.addColorStop(1, 'rgba(220, 230, 215, 0)');
      ctx.fillStyle = mist;
      ctx.fillRect(0, H * 0.18, W, H * 0.24);
    } else {
      // warm wash over the video so it sits inside the cozy palette
      ctx.fillStyle = 'rgba(16, 29, 27, 0.42)';
      ctx.fillRect(0, 0, W, H);
      ctx.fillStyle = m.tint;
      ctx.fillRect(0, 0, W, H);
    }
  }

  function drawVignette(videoVisible) {
    const v = ctx.createRadialGradient(W / 2, H * 0.55, Math.min(W, H) * 0.35, W / 2, H * 0.55, Math.max(W, H) * 0.8);
    v.addColorStop(0, 'rgba(0,0,0,0)');
    v.addColorStop(1, videoVisible ? 'rgba(8, 16, 14, 0.55)' : 'rgba(6, 12, 11, 0.5)');
    ctx.fillStyle = v;
    ctx.fillRect(0, 0, W, H);
    if (!videoVisible && currentMood() !== 'afternoon') {
      ctx.fillStyle = MOODS[currentMood()].tint;
      ctx.fillRect(0, 0, W, H);
    }
  }

  function drawPad(p, t, i) {
    const base = Math.min(W, H * 1.2);
    const r = p.r * base * (W < 600 ? 1.25 : 1);
    const sway = Math.sin(t * 0.0004 + i * 1.7) * 0.05;
    const x = p.x * W + Math.sin(t * 0.0003 + i) * 3;
    const y = p.y * H + Math.cos(t * 0.00035 + i * 2) * 2;
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(p.rot + sway);
    ctx.scale(1, 0.62); // perspective: pond seen from a low angle

    // soft shadow on the water
    ctx.beginPath();
    ctx.ellipse(4, 8, r * 1.02, r * 1.02, 0, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(4, 10, 9, 0.28)';
    ctx.fill();

    const notch = 0.42;
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.arc(0, 0, r, notch / 2, Math.PI * 2 - notch / 2);
    ctx.closePath();
    const g = ctx.createRadialGradient(-r * 0.25, -r * 0.25, r * 0.1, 0, 0, r);
    if (p.tone === 0) { g.addColorStop(0, '#4a7561'); g.addColorStop(0.7, '#345646'); g.addColorStop(1, '#274236'); }
    else { g.addColorStop(0, '#426a58'); g.addColorStop(0.7, '#2f4f41'); g.addColorStop(1, '#233c31'); }
    ctx.fillStyle = g;
    ctx.fill();
    ctx.lineWidth = 1.2;
    ctx.strokeStyle = 'rgba(243, 202, 140, 0.16)';
    ctx.stroke();

    // veins
    ctx.strokeStyle = 'rgba(200, 222, 196, 0.13)';
    ctx.lineWidth = 1;
    for (let k = 0; k < 11; k++) {
      const a = notch / 2 + 0.15 + (k / 10) * (Math.PI * 2 - notch - 0.3);
      ctx.beginPath();
      ctx.moveTo(0, 0);
      ctx.quadraticCurveTo(Math.cos(a + 0.08) * r * 0.5, Math.sin(a + 0.08) * r * 0.5, Math.cos(a) * r * 0.92, Math.sin(a) * r * 0.92);
      ctx.stroke();
    }
    // dew highlight
    ctx.beginPath();
    ctx.ellipse(-r * 0.35, -r * 0.3, r * 0.22, r * 0.1, -0.6, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(253, 241, 232, 0.08)';
    ctx.fill();
    ctx.restore();
  }

  // A single petal drawn pointing up from the origin.
  function petal(len, wid, fill, edge) {
    ctx.beginPath();
    ctx.moveTo(0, 0);
    ctx.bezierCurveTo(wid, -len * 0.28, wid * 0.92, -len * 0.78, 0, -len);
    ctx.bezierCurveTo(-wid * 0.92, -len * 0.78, -wid, -len * 0.28, 0, 0);
    ctx.closePath();
    ctx.fillStyle = fill;
    ctx.fill();
    if (edge) {
      ctx.strokeStyle = edge;
      ctx.lineWidth = 0.8;
      ctx.stroke();
    }
  }

  function petalGradient(len, inner, outer) {
    const g = ctx.createLinearGradient(0, 0, 0, -len);
    g.addColorStop(0, inner);
    g.addColorStop(1, outer);
    return g;
  }

  /* open: 0 = closed bud, 1 = fully open. warmth: extra richness 0..1 */
  function drawBloom(x, y, size, open, opts) {
    const o = opts || {};
    const tilt = 0.78; // slight top-down view
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1, tilt);

    // halo
    const haloR = size * (o.personal ? 2.6 : 1.9);
    const halo = ctx.createRadialGradient(0, 0, size * 0.2, 0, 0, haloR);
    const ha = o.personal ? 0.26 + 0.22 * (o.rich || 0) : 0.14;
    halo.addColorStop(0, 'rgba(243, 202, 140, ' + ha + ')');
    halo.addColorStop(0.45, 'rgba(245, 194, 190, ' + ha * 0.35 + ')');
    halo.addColorStop(1, 'rgba(243, 202, 140, 0)');
    ctx.fillStyle = halo;
    ctx.beginPath();
    ctx.arc(0, 0, haloR, 0, Math.PI * 2);
    ctx.fill();

    const spread = 0.35 + 0.65 * open;      // how far petals lean outward
    const rich = o.rich || 0;
    const hueShift = o.hue === 1;

    // outer petals
    const outerN = 8;
    for (let i = 0; i < outerN; i++) {
      ctx.save();
      ctx.rotate((i / outerN) * Math.PI * 2 + Math.PI / outerN);
      ctx.translate(0, -size * 0.05);
      const len = size * (0.62 + 0.42 * spread);
      const wid = size * (0.2 + 0.1 * open);
      const g = petalGradient(len, hueShift ? '#e9a7a6' : '#f0b3b0', hueShift ? '#f8d3cc' : '#fdf1e8');
      petal(len, wid, g, 'rgba(214, 140, 140, 0.28)');
      ctx.restore();
    }
    // middle petals
    const midN = 6;
    for (let i = 0; i < midN; i++) {
      ctx.save();
      ctx.rotate((i / midN) * Math.PI * 2);
      const len = size * (0.5 + 0.3 * spread) * (0.55 + 0.45 * open + 0.0);
      const wid = size * (0.17 + 0.08 * open);
      const g = petalGradient(len, '#e69ca3', '#fbe3dc');
      petal(len * (0.7 + 0.3 * open), wid, g, 'rgba(230, 156, 163, 0.3)');
      ctx.restore();
    }
    // inner petals, more upright when closed
    const inN = 5;
    for (let i = 0; i < inN; i++) {
      ctx.save();
      ctx.rotate((i / inN) * Math.PI * 2 + Math.PI / inN);
      const len = size * (0.36 + 0.22 * open);
      const wid = size * (0.12 + 0.07 * open);
      petal(len, wid, petalGradient(len, '#f1b9b4', '#fff6ee'), null);
      ctx.restore();
    }

    // centre and golden stamens
    const cr = size * (0.1 + 0.06 * open);
    if (open > 0.25) {
      const stamenA = Math.min(1, (open - 0.25) / 0.5);
      ctx.strokeStyle = 'rgba(243, 202, 140, ' + 0.85 * stamenA + ')';
      ctx.lineWidth = Math.max(0.8, size * 0.018);
      const sn = 14;
      for (let i = 0; i < sn; i++) {
        const a = (i / sn) * Math.PI * 2;
        ctx.beginPath();
        ctx.moveTo(Math.cos(a) * cr * 0.6, Math.sin(a) * cr * 0.6);
        ctx.lineTo(Math.cos(a) * cr * 2.1 * open, Math.sin(a) * cr * 2.1 * open);
        ctx.stroke();
      }
    }
    const cg = ctx.createRadialGradient(-cr * 0.3, -cr * 0.3, 0, 0, 0, cr * 1.1);
    cg.addColorStop(0, '#fbe3a6');
    cg.addColorStop(1, '#e2b062');
    ctx.fillStyle = cg;
    ctx.beginPath();
    ctx.arc(0, 0, cr, 0, Math.PI * 2);
    ctx.fill();
    if (rich > 0.8 && o.personal) {
      ctx.fillStyle = 'rgba(255, 240, 200, ' + (rich - 0.8) * 1.5 + ')';
      ctx.beginPath();
      ctx.arc(0, 0, cr * 0.55, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.restore();
  }

  function drawGoalRing(x, y, size, t) {
    const R = size * 1.75;
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1, 0.78);
    // track
    ctx.beginPath();
    ctx.arc(0, 0, R, 0, Math.PI * 2);
    ctx.strokeStyle = 'rgba(253, 241, 232, 0.16)';
    ctx.lineWidth = 4;
    ctx.stroke();
    // progress
    const p = ringShown;
    if (p > 0.002) {
      ctx.beginPath();
      ctx.arc(0, 0, R, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * p);
      const g = ctx.createLinearGradient(-R, -R, R, R);
      g.addColorStop(0, '#f5c2be');
      g.addColorStop(1, '#f3ca8c');
      ctx.strokeStyle = g;
      ctx.lineWidth = 5;
      ctx.lineCap = 'round';
      ctx.shadowColor = 'rgba(243, 202, 140, 0.7)';
      ctx.shadowBlur = 10;
      ctx.stroke();
      ctx.shadowBlur = 0;
      // glowing tip
      const a = -Math.PI / 2 + Math.PI * 2 * p;
      ctx.beginPath();
      ctx.arc(Math.cos(a) * R, Math.sin(a) * R, 4.2, 0, Math.PI * 2);
      ctx.fillStyle = '#fff3dc';
      ctx.fill();
    }
    // tick marks for each stage
    ctx.strokeStyle = 'rgba(253, 241, 232, 0.22)';
    ctx.lineWidth = 1;
    [0.3, 0.55, 0.8].forEach((f) => {
      const a = -Math.PI / 2 + Math.PI * 2 * f;
      ctx.beginPath();
      ctx.moveTo(Math.cos(a) * (R - 6), Math.sin(a) * (R - 6));
      ctx.lineTo(Math.cos(a) * (R + 6), Math.sin(a) * (R + 6));
      ctx.stroke();
    });
    ctx.restore();

  }

  function drawStageLabel(x, y, size) {
    ctx.save();
    ctx.font = 'italic 500 ' + Math.max(14, Math.round(size * 0.21)) + 'px Fraunces, Georgia, serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillStyle = 'rgba(253, 241, 232, 0.86)';
    ctx.shadowColor = 'rgba(0,0,0,0.55)';
    ctx.shadowBlur = 8;
    ctx.fillText(STAGES[stageIndex()], x, y);
    ctx.restore();
  }

  function drawRipples() {
    for (const r of ripples) {
      for (let k = 0; k < 3; k++) {
        const rr = r.r - k * 12;
        if (rr <= 0) continue;
        ctx.beginPath();
        ctx.ellipse(r.x, r.y, rr, rr * 0.55, 0, 0, Math.PI * 2);
        ctx.strokeStyle = 'rgba(243, 222, 180, ' + Math.max(0, r.life) * (0.42 - k * 0.11) + ')';
        ctx.lineWidth = 1.6 - k * 0.3;
        ctx.stroke();
      }
      r.r += 1.7;
      r.life -= 0.011;
    }
    ripples = ripples.filter((r) => r.life > 0);
  }

  function drawFireflies(t, dt) {
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    for (const f of fireflies) {
      if (!reduceMotion) {
        f.x += f.vx * dt + Math.sin(t * 0.0006 * f.sp + f.ph) * 0.18;
        f.y += f.vy * dt;
      }
      if (f.y < -10) { f.y = H + 10; f.x = Math.random() * W; }
      if (f.x < -10) f.x = W + 10;
      if (f.x > W + 10) f.x = -10;
      const tw = 0.35 + 0.65 * (0.5 + 0.5 * Math.sin(t * 0.0018 * f.sp + f.ph));
      const g = ctx.createRadialGradient(f.x, f.y, 0, f.x, f.y, f.r * 6);
      g.addColorStop(0, 'rgba(255, 226, 160, ' + 0.85 * tw + ')');
      g.addColorStop(0.3, 'rgba(243, 202, 140, ' + 0.35 * tw + ')');
      g.addColorStop(1, 'rgba(243, 202, 140, 0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(f.x, f.y, f.r * 6, 0, Math.PI * 2);
      ctx.fill();
    }
    for (const s of sparks) {
      s.x += s.vx; s.y += s.vy; s.vy += 0.004; s.vx *= 0.992;
      s.life -= 0.008;
      if (s.life <= 0) continue;
      const g = ctx.createRadialGradient(s.x, s.y, 0, s.x, s.y, s.r * 5);
      g.addColorStop(0, 'rgba(255, 236, 190, ' + s.life + ')');
      g.addColorStop(1, 'rgba(245, 194, 190, 0)');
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
    const n = reduceMotion ? 24 : 70;
    for (let i = 0; i < n; i++) {
      const a = Math.random() * Math.PI * 2;
      const sp = rnd(0.6, 3.2);
      sparks.push({ x: cx, y: cy, vx: Math.cos(a) * sp, vy: Math.sin(a) * sp * 0.7 - 0.6, r: rnd(1.4, 3), life: 1 });
    }
    ripples.push({ x: cx, y: cy, r: 0, life: 1 });
    toast('Your lotus is in full radiant bloom. Daily goal complete.');
    playChime(true);
  }

  /* ------------------------------------------------------------------ */
  /* Breathing                                                           */
  /* ------------------------------------------------------------------ */
  let breathing = false;
  let breathStart = 0;
  const BREATH = [
    { name: 'Inhale softly', dur: 4 },
    { name: 'Hold gently', dur: 2 },
    { name: 'Exhale slowly', dur: 6 }
  ];
  const BREATH_TOTAL = 12;
  const ease = (x) => x * x * (3 - 2 * x);

  // returns { label, remain, openness 0..1 }
  function breathState(now) {
    let t = ((now - breathStart) / 1000) % BREATH_TOTAL;
    let openness;
    let idx;
    if (t < 4) { idx = 0; openness = ease(t / 4); }
    else if (t < 6) { idx = 1; openness = 1; }
    else { idx = 2; openness = 1 - ease((t - 6) / 6); }
    const phaseStart = idx === 0 ? 0 : idx === 1 ? 4 : 6;
    const remain = Math.max(1, Math.ceil(BREATH[idx].dur - (t - phaseStart)));
    return { label: BREATH[idx].name, remain, openness };
  }

  function setBreathing(on) {
    breathing = on;
    breathStart = performance.now();
    const b = $('breathe');
    b.setAttribute('aria-pressed', String(on));
    b.textContent = on ? 'Breathe · on' : 'Breathe';
    els.breathCue.hidden = !on;
    if (on) {
      els.breathLabel.textContent = BREATH[0].name;
      els.breathCount.textContent = '4';
    }
  }

  /* ------------------------------------------------------------------ */
  /* Animation loop                                                      */
  /* ------------------------------------------------------------------ */
  let ringShown = 0;
  let lastT = performance.now();
  let lastTick = Date.now();
  let lastSave = Date.now();
  let uiAccum = 0;

  function frame(t) {
    const dt = Math.min(3, (t - lastT) / 16.67);
    lastT = t;

    // accrue calm time while the page is visible
    const nowMs = Date.now();
    const delta = Math.min(5000, nowMs - lastTick);
    lastTick = nowMs;
    if (document.visibilityState === 'visible') {
      sessionMs += delta;
      addCalmSilent(delta);
    }
    rollover();
    if (nowMs - lastSave > 5000) { lastSave = nowMs; saveState(); }

    uiAccum += delta;
    if (uiAccum > 500) { uiAccum = 0; updateUI(); }

    const videoVisible = videoWanted && document.body.classList.contains('video-ready');
    ctx.clearRect(0, 0, W, H);
    drawWater(t, videoVisible);

    PADS.forEach((p, i) => drawPad(p, t, i));

    // breathing openness
    let breathOpen = null;
    if (breathing) {
      const bs = breathState(t);
      breathOpen = bs.openness;
      if (els.breathLabel.textContent !== bs.label) els.breathLabel.textContent = bs.label;
      if (els.breathCount.textContent !== String(bs.remain)) els.breathCount.textContent = String(bs.remain);
      els.breathCue.style.setProperty('--breath-scale', (0.7 + 0.8 * bs.openness).toFixed(3));
    }

    const base = Math.min(W, H) * (W < 600 ? 0.15 : 0.12);
    FRIENDS.forEach((f, i) => {
      const bob = Math.sin(t * 0.0006 + f.phase) * 2;
      const idle = 0.55 + 0.12 * Math.sin(t * 0.0004 + f.phase);
      const open = breathOpen === null ? idle : 0.3 + 0.7 * breathOpen;
      drawBloom(f.x * W, f.y * H + bob, base * f.s * (W < 600 ? 1.1 : 1), open, { hue: f.hue });
    });

    // personal lotus
    const p = progress();
    ringShown += (p - ringShown) * Math.min(1, 0.06 * dt);
    if (Math.abs(p - ringShown) < 0.001) ringShown = p;
    const stageOpen = 0.12 + 0.88 * ringShown;
    const idleSway = 0.03 * Math.sin(t * 0.0008);
    const pOpen = breathOpen === null ? Math.min(1, stageOpen + idleSway) : Math.min(1, 0.25 + 0.35 * stageOpen + 0.45 * breathOpen);
    const px = personal.x * W;
    const py = personal.y * H + Math.sin(t * 0.0005) * 2.5;
    const pSize = base * (W < 600 ? 1.25 : 1.35) * (1 + 0.08 * ringShown);
    drawGoalRing(px, py, pSize, t);
    drawStageLabel(px, py - pSize * 1.75 * 0.78 - pSize * 0.22, pSize);
    drawBloom(px, py, pSize, pOpen, { personal: true, rich: ringShown });

    drawRipples();
    drawFireflies(t, dt);
    drawVignette(videoVisible);

    requestAnimationFrame(frame);
  }

  function addCalmSilent(ms) {
    state.todayMs = Math.min(state.todayMs + ms, 24 * 3600000);
    if (progress() >= 1 && state.completedDay !== state.day) checkCompletion();
  }

  /* ------------------------------------------------------------------ */
  /* Sound: warm pentatonic pad, filtered rain/brook, soft wind chimes    */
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

    // Pad: D major pentatonic chord (D3 A3 D4 E4 F#4 A4), soft triangles + sines through a warm low-pass
    bus.pad = audioCtx.createGain();
    bus.pad.gain.value = 0;
    const padFilter = audioCtx.createBiquadFilter();
    padFilter.type = 'lowpass';
    padFilter.frequency.value = 1100;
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
      [-5, 5].forEach((det) => {
        const o = audioCtx.createOscillator();
        o.type = n.type;
        o.frequency.value = n.f;
        o.detune.value = det;
        const g = audioCtx.createGain();
        g.gain.value = n.g / 2;
        // slow breathing swell per voice
        const lfo = audioCtx.createOscillator();
        lfo.frequency.value = 0.03 + i * 0.011;
        const lfoGain = audioCtx.createGain();
        lfoGain.gain.value = n.g / 5;
        lfo.connect(lfoGain);
        lfoGain.connect(g.gain);
        lfo.start();
        o.connect(g);
        g.connect(padFilter);
        o.start();
      });
    });

    // Rain & brook: brown noise body + soft white noise shimmer, gently modulated
    bus.water = audioCtx.createGain();
    bus.water.gain.value = 0;
    bus.water.connect(audioCtx.destination);
    const brook = audioCtx.createBufferSource();
    brook.buffer = makeNoiseBuffer('brown');
    brook.loop = true;
    const brookLp = audioCtx.createBiquadFilter();
    brookLp.type = 'lowpass';
    brookLp.frequency.value = 520;
    brook.connect(brookLp);
    brookLp.connect(bus.water);
    brook.start();
    const rain = audioCtx.createBufferSource();
    rain.buffer = makeNoiseBuffer('white');
    rain.loop = true;
    const rainBp = audioCtx.createBiquadFilter();
    rainBp.type = 'bandpass';
    rainBp.frequency.value = 2400;
    rainBp.Q.value = 0.6;
    const rainGain = audioCtx.createGain();
    rainGain.gain.value = 0.18;
    rain.connect(rainBp);
    rainBp.connect(rainGain);
    rainGain.connect(bus.water);
    rain.start();
    const sweep = audioCtx.createOscillator();
    sweep.frequency.value = 0.07;
    const sweepGain = audioCtx.createGain();
    sweepGain.gain.value = 160;
    sweep.connect(sweepGain);
    sweepGain.connect(brookLp.frequency);
    sweep.start();

    // Chimes bus
    bus.chime = audioCtx.createGain();
    bus.chime.gain.value = 0;
    const chimeFilter = audioCtx.createBiquadFilter();
    chimeFilter.type = 'lowpass';
    chimeFilter.frequency.value = 4200;
    bus.chime.connect(chimeFilter);
    chimeFilter.connect(audioCtx.destination);
    scheduleChime(2500);
  }

  const CHIME_NOTES = [587.33, 659.25, 739.99, 880.0, 987.77, 1174.66];
  function strike(freq, when, amp) {
    if (!audioCtx || !bus.chime) return;
    [[1, 1], [2.76, 0.25], [5.4, 0.08]].forEach(([mult, a]) => {
      const o = audioCtx.createOscillator();
      o.type = 'sine';
      o.frequency.value = freq * mult;
      const g = audioCtx.createGain();
      g.gain.setValueAtTime(0.0001, when);
      g.gain.exponentialRampToValueAtTime(amp * a, when + 0.015);
      g.gain.exponentialRampToValueAtTime(0.0001, when + 3.6 / Math.sqrt(mult));
      o.connect(g);
      g.connect(bus.chime);
      o.start(when);
      o.stop(when + 4);
    });
  }
  function scheduleChime(delay) {
    clearTimeout(chimeTimer);
    chimeTimer = setTimeout(() => {
      if (audioCtx && soundOn) {
        const now = audioCtx.currentTime;
        const count = 1 + Math.floor(Math.random() * 3);
        for (let i = 0; i < count; i++) {
          strike(CHIME_NOTES[Math.floor(Math.random() * CHIME_NOTES.length)], now + i * rnd(0.18, 0.45), 0.16);
        }
      }
      scheduleChime(rnd(5000, 12000));
    }, delay);
  }
  function playChime(flourish) {
    if (!audioCtx || !soundOn) return;
    const now = audioCtx.currentTime;
    const seq = flourish ? [587.33, 739.99, 880, 1174.66] : [880];
    seq.forEach((f, i) => strike(f, now + i * 0.22, 0.18));
  }

  function applyVolumes() {
    if (!audioCtx) return;
    const t = audioCtx.currentTime;
    const set = (node, v) => { if (node) node.gain.setTargetAtTime(soundOn ? v : 0, t, 0.25); };
    set(bus.pad, (state.volumes.pad / 100) * 0.16);
    set(bus.water, (state.volumes.water / 100) * 0.22);
    set(bus.chime, (state.volumes.chime / 100) * 0.5);
  }

  function setSound(on) {
    soundOn = on;
    if (on) {
      initAudio();
      if (audioCtx && audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
    }
    applyVolumes();
    const b = $('sound');
    b.setAttribute('aria-pressed', String(on));
    b.textContent = on ? 'Sound · on' : 'Sound';
    $('mixer-hint').textContent = on ? 'Blend the pad, rain and chimes.' : 'Turn on Sound to hear the pond.';
  }

  /* ------------------------------------------------------------------ */
  /* Events                                                              */
  /* ------------------------------------------------------------------ */
  function addRipple(x, y) {
    ripples.push({ x, y, r: 0, life: 1 });
    for (let i = 0; i < 5; i++) {
      sparks.push({ x, y, vx: rnd(-0.5, 0.5), vy: rnd(-0.9, -0.2), r: rnd(0.8, 1.8), life: 0.8 });
    }
  }
  canvas.addEventListener('pointerdown', (e) => {
    dismissWelcome();
    const rect = canvas.getBoundingClientRect();
    addRipple(e.clientX - rect.left, e.clientY - rect.top);
    dismissWelcome();
  });

  els.pill.addEventListener('click', toggleGoal);
  $('my-lotus').addEventListener('click', toggleGoal);
  $('close-goal').addEventListener('click', closeGoal);
  $('mixer').addEventListener('click', () => { els.mixer.hidden ? openMixer() : closeMixer(); });
  $('close-mixer').addEventListener('click', closeMixer);
  $('welcome-close').addEventListener('click', dismissWelcome);

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') { closeGoal(); closeMixer(); }
  });

  $('breathe').addEventListener('click', () => { setBreathing(!breathing); dismissWelcome(); });
  $('sound').addEventListener('click', () => { setSound(!soundOn); dismissWelcome(); });
  $('scene').addEventListener('click', () => {
    state.scene = (state.scene + 1) % SCENES.length;
    saveState();
    applyScene(true);
    dismissWelcome();
  });
  $('fullscreen').addEventListener('click', () => {
    if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
    else document.exitFullscreen?.();
  });

  document.querySelectorAll('.chip').forEach((c) => {
    c.addEventListener('click', () => {
      els.intention.value = c.dataset.intention;
      updateUI();
    });
  });
  els.intention.addEventListener('input', updateUI);
  document.querySelectorAll('.target').forEach((b) => {
    b.addEventListener('click', () => {
      pendingTarget = Number(b.dataset.target);
      updateUI();
    });
  });

  $('goal-form').addEventListener('submit', (e) => {
    e.preventDefault();
    state.intention = els.intention.value.trim().slice(0, 40);
    state.target = TARGETS.includes(pendingTarget) ? pendingTarget : 10;
    saveState();
    checkCompletion();
    toast('Goal saved' + (state.intention ? ': ' + state.intention : '') + ' · ' + state.target + ' min a day');
  });

  $('tend').addEventListener('click', () => {
    addCalm(60000);
    toast('+1 calm minute for your lotus');
  });
  $('complete').addEventListener('click', () => {
    rollover();
    if (state.todayMs < targetMs()) state.todayMs = targetMs();
    checkCompletion();
    if (state.completedDay === state.day && celebratedToday) toast('Your lotus is in full radiant bloom. Daily goal complete.');
  });
  $('reset-today').addEventListener('click', () => {
    rollover();
    if (state.completedDay === state.day) {
      state.completedDay = null;
      state.streak = Math.max(0, state.streak - 1);
    }
    state.todayMs = 0;
    celebratedToday = false;
    saveState();
    updateUI();
    toast('Today\u2019s progress reset');
  });

  ['pad', 'water', 'chime'].forEach((k) => {
    const input = $('vol-' + k);
    input.value = String(state.volumes[k]);
    input.addEventListener('input', () => {
      state.volumes[k] = Number(input.value);
      saveState();
      applyVolumes();
    });
  });

  document.addEventListener('visibilitychange', () => { lastTick = Date.now(); saveState(); });
  window.addEventListener('pagehide', saveState);

  /* ------------------------------------------------------------------ */
  /* Start                                                               */
  /* ------------------------------------------------------------------ */
  rollover();
  celebratedToday = state.completedDay === state.day;
  ringShown = progress();
  resize();
  applyScene(false);
  if (!state.welcomed) els.welcome.hidden = false;
  updateUI();
  requestAnimationFrame(frame);

  // Small debug/testing hook (read-only snapshot)
  window.GlowPond = {
    snapshot: () => ({ ...state, progress: progress(), stage: STAGES[stageIndex()], breathing, soundOn, scene: SCENES[state.scene].id })
  };
})();
