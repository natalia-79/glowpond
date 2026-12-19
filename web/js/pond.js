const videoEl = document.getElementById('bg-video');
const canvas = document.getElementById('pond');
const ctx = canvas.getContext('2d', { alpha: true });
const pondVideos = [
  'https://cdn.pixabay.com/video/2024/01/27/198261-907094569_large.mp4',
  'https://cdn.pixabay.com/video/2020/05/01/37772-414754787_large.mp4',
  'https://cdn.pixabay.com/video/2024/09/05/229993-907094569_large.mp4'
];
let videoIndex = 0;

function loadVideo(i) {
  videoIndex = ((i % pondVideos.length) + pondVideos.length) % pondVideos.length;
  videoEl.src = pondVideos[videoIndex];
  videoEl.load();
  videoEl.play().catch(() => {});
}
loadVideo(0);
document.getElementById('video').onclick = () => loadVideo(videoIndex + 1);
let lotuses = [];
let ripples = [];
let particles = [];
let breathing = false;
let breathPhase = 0;
let soundOn = true;
let audioCtx;
let layers = { pad: null, water: null, chime: null };
let gains = { pad: null, water: null, chime: null };
let sessionStart = Date.now();
let totalMinutes = parseFloat(localStorage.getItem('glowpond-minutes') || '0');
let lotusLevel = Math.min(5, Math.floor(totalMinutes / 5));

function resize() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  canvas.width = Math.floor(window.innerWidth * dpr);
  canvas.height = Math.floor(window.innerHeight * dpr);
  canvas.style.width = window.innerWidth + 'px';
  canvas.style.height = window.innerHeight + 'px';
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  initLotuses();
}
window.addEventListener('resize', resize);
resize();

function initLotuses() {
  lotuses = [];
  const count = Math.max(5, Math.min(11, Math.floor(window.innerWidth / 190)));
  for (let i = 0; i < count; i++) {
    lotuses.push({
      x: window.innerWidth * (0.12 + Math.random() * 0.76),
      y: window.innerHeight * (0.26 + Math.random() * 0.58),
      size: 34 + Math.random() * 50,
      open: 0.3 + Math.random() * 0.5,
      glow: 0.5 + Math.random() * 0.45,
      phase: Math.random() * Math.PI * 2,
      personal: i === 0
    });
  }
  updateStatus();
}

function updateStatus() {
  const el = document.getElementById('lotus-status');
  const names = ['resting', 'awakening', 'opening', 'glowing', 'blooming', 'radiant'];
  el.textContent = `your lotus is ${names[lotusLevel]} · ${Math.floor(totalMinutes)} min`;
}

function spawnParticle(x, y) {
  particles.push({
    x, y,
    vx: (Math.random() - 0.5) * 0.85,
    vy: -0.35 - Math.random() * 1,
    life: 1,
    size: 1 + Math.random() * 2
  });
}

function getTimeOfDay() {
  const h = new Date().getHours();
  if (h < 6) return 'night';
  if (h < 10) return 'dawn';
  if (h < 17) return 'day';
  if (h < 20) return 'dusk';
  return 'night';
}

function initAudio() {
  if (audioCtx) return;
  audioCtx = new (window.AudioContext || window.webkitAudioContext)();
  const padOsc = audioCtx.createOscillator();
  padOsc.type = 'sine';
  padOsc.frequency.value = 98;
  gains.pad = audioCtx.createGain();
  gains.pad.gain.value = 0.035;
  padOsc.connect(gains.pad);
  gains.pad.connect(audioCtx.destination);
  padOsc.start();
  layers.pad = padOsc;
  const bufferSize = 2 * audioCtx.sampleRate;
  const noiseBuffer = audioCtx.createBuffer(1, bufferSize, audioCtx.sampleRate);
  const output = noiseBuffer.getChannelData(0);
  for (let i = 0; i < bufferSize; i++) output[i] = Math.random() * 2 - 1;
  const noise = audioCtx.createBufferSource();
  noise.buffer = noiseBuffer;
  noise.loop = true;
  const filter = audioCtx.createBiquadFilter();
  filter.type = 'lowpass';
  filter.frequency.value = 400;
  gains.water = audioCtx.createGain();
  gains.water.gain.value = 0.02;
  noise.connect(filter);
  filter.connect(gains.water);
  gains.water.connect(audioCtx.destination);
  noise.start();
  layers.water = noise;
  const chime = audioCtx.createOscillator();
  chime.type = 'triangle';
  chime.frequency.value = 440;
  gains.chime = audioCtx.createGain();
  gains.chime.gain.value = 0.008;
  chime.connect(gains.chime);
  gains.chime.connect(audioCtx.destination);
  chime.start();
  layers.chime = chime;
  applyVolumes();
}

function applyVolumes() {
  if (!gains.pad) return;
  const pad = (document.getElementById('vol-pad').value / 100) * 0.1;
  const water = (document.getElementById('vol-water').value / 100) * 0.06;
  const chime = (document.getElementById('vol-chime').value / 100) * 0.03;
  gains.pad.gain.value = soundOn ? pad : 0;
  gains.water.gain.value = soundOn ? water : 0;
  gains.chime.gain.value = soundOn ? chime : 0;
}

document.getElementById('sound').onclick = () => {
  soundOn = !soundOn;
  applyVolumes();
  document.getElementById('sound').textContent = soundOn ? 'Sound' : 'Muted';
  document.getElementById('sound').classList.toggle('active', soundOn);
};
document.getElementById('breathe').onclick = () => {
  breathing = !breathing;
  document.getElementById('breathe').textContent = breathing ? 'Still' : 'Breathe';
  document.getElementById('breathe').classList.toggle('active', breathing);
};
document.getElementById('fullscreen').onclick = () => {
  if (!document.fullscreenElement) document.documentElement.requestFullscreen().catch(() => {});
  else document.exitFullscreen();
};
document.getElementById('mixer').onclick = () => {
  document.getElementById('mixer-panel').classList.toggle('hidden');
};
document.getElementById('close-mixer').onclick = () => {
  document.getElementById('mixer-panel').classList.add('hidden');
};
['vol-pad', 'vol-water', 'vol-chime'].forEach(id => {
  document.getElementById(id).oninput = applyVolumes;
});

function handlePointer(e) {
  const rect = canvas.getBoundingClientRect();
  const x = (e.clientX || e.touches?.[0]?.clientX) - rect.left;
  const y = (e.clientY || e.touches?.[0]?.clientY) - rect.top;
  if (x == null) return;
  ripples.push({ x, y, r: 0, life: 1 });
  for (let i = 0; i < 9; i++) spawnParticle(x, y);
  lotuses.forEach(l => {
    const d = Math.hypot(l.x - x, l.y - y);
    if (d < 230) l.open = Math.min(1, l.open + 0.16);
  });
  if (!audioCtx) initAudio();
}
canvas.addEventListener('click', handlePointer);
canvas.addEventListener('touchstart', (e) => { e.preventDefault(); handlePointer(e); }, { passive: false });

function drawLotus(l) {
  let open = breathing ? 0.42 + 0.58 * Math.sin(breathPhase + l.phase) : l.open;
  if (l.personal) open = Math.min(1, open + lotusLevel * 0.08);
  const glowBoost = l.personal ? 1 + lotusLevel * 0.12 : 1;
  ctx.save();
  ctx.translate(l.x, l.y);
  const g = ctx.createRadialGradient(0, 0, 0, 0, 0, l.size * 2);
  g.addColorStop(0, `rgba(255, 140, 180, ${0.4 * l.glow * glowBoost})`);
  g.addColorStop(0.4, `rgba(160, 90, 210, ${0.14 * l.glow})`);
  g.addColorStop(1, 'transparent');
  ctx.fillStyle = g;
  ctx.beginPath();
  ctx.arc(0, 0, l.size * 2, 0, Math.PI * 2);
  ctx.fill();
  for (let i = 0; i < 8; i++) {
    ctx.save();
    ctx.rotate((i / 8) * Math.PI * 2);
    ctx.beginPath();
    ctx.ellipse(0, -l.size * 0.36 * open, l.size * 0.18, l.size * 0.46 * open, 0, 0, Math.PI * 2);
    ctx.fillStyle = `rgba(255, ${130 + i * 5}, ${170 + i * 6}, 0.76)`;
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 205, 225, 0.32)';
    ctx.lineWidth = 0.65;
    ctx.beginPath();
    ctx.moveTo(0, -l.size * 0.06 * open);
    ctx.lineTo(0, -l.size * 0.7 * open);
    ctx.stroke();
    ctx.restore();
  }
  ctx.beginPath();
  ctx.arc(0, 0, l.size * 0.12, 0, Math.PI * 2);
  ctx.fillStyle = l.personal ? 'rgba(255, 220, 140, 0.95)' : 'rgba(255, 210, 145, 0.9)';
  ctx.fill();
  ctx.restore();
}

function animate() {
  ctx.clearRect(0, 0, window.innerWidth, window.innerHeight);
  const water = ctx.createLinearGradient(0, window.innerHeight * 0.3, 0, window.innerHeight);
  water.addColorStop(0, 'rgba(10, 20, 40, 0.15)');
  water.addColorStop(1, 'rgba(5, 10, 25, 0.35)');
  ctx.fillStyle = water;
  ctx.fillRect(0, 0, window.innerWidth, window.innerHeight);

  if (breathing) breathPhase += 0.013;

  ripples.forEach(r => {
    ctx.beginPath();
    ctx.arc(r.x, r.y, r.r, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(255, 150, 190, ${r.life * 0.42})`;
    ctx.lineWidth = 1.3;
    ctx.stroke();
    r.r += 2.1;
    r.life -= 0.013;
  });
  ripples = ripples.filter(r => r.life > 0);

  particles.forEach(p => {
    ctx.beginPath();
    ctx.arc(p.x, p.y, p.size, 0, Math.PI * 2);
    ctx.fillStyle = `rgba(255, 170, 200, ${p.life})`;
    ctx.fill();
    p.x += p.vx;
    p.y += p.vy;
    p.life -= 0.01;
  });
  particles = particles.filter(p => p.life > 0);

  lotuses.forEach(drawLotus);

  if (Math.random() < 0.22) {
    spawnParticle(Math.random() * window.innerWidth, window.innerHeight * 0.32 + Math.random() * window.innerHeight * 0.55);
  }

  const elapsed = (Date.now() - sessionStart) / 60000;
  if (elapsed > 0.5 && Math.floor(elapsed * 2) !== Math.floor(((Date.now() - 500) - sessionStart) / 60000 * 2)) {
    totalMinutes += 0.5;
    localStorage.setItem('glowpond-minutes', totalMinutes.toFixed(1));
    const newLevel = Math.min(5, Math.floor(totalMinutes / 5));
    if (newLevel !== lotusLevel) {
      lotusLevel = newLevel;
      updateStatus();
    }
  }

  requestAnimationFrame(animate);
}
animate();

document.body.addEventListener('pointerdown', () => {
  if (!audioCtx) initAudio();
}, { once: true });
