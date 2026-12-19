const canvas = document.getElementById('pond');
const ctx = canvas.getContext('2d', { alpha: false });
let width, height, dpr;
let lotuses = [];
let ripples = [];
let particles = [];
let breathing = false;
let breathPhase = 0;
let soundOn = true;
let audioCtx, osc, gain;

function resize() {
  dpr = Math.min(window.devicePixelRatio || 1, 2);
  width = canvas.width = Math.floor(window.innerWidth * dpr);
  height = canvas.height = Math.floor(window.innerHeight * dpr);
  canvas.style.width = window.innerWidth + 'px';
  canvas.style.height = window.innerHeight + 'px';
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  initLotuses();
}
window.addEventListener('resize', resize);
resize();

function initLotuses() {
  lotuses = [];
  const count = Math.max(5, Math.min(12, Math.floor(window.innerWidth / 180)));
  for (let i = 0; i < count; i++) {
    lotuses.push({
      x: window.innerWidth * (0.15 + Math.random() * 0.7),
      y: window.innerHeight * (0.28 + Math.random() * 0.55),
      size: 36 + Math.random() * 48,
      open: 0.35 + Math.random() * 0.45,
      glow: 0.55 + Math.random() * 0.4,
      phase: Math.random() * Math.PI * 2
    });
  }
}

function spawnParticle(x, y) {
  particles.push({
    x, y,
    vx: (Math.random() - 0.5) * 0.9,
    vy: -0.4 - Math.random() * 1.1,
    life: 1,
    size: 1 + Math.random() * 2.2
  });
}

function initAudio() {
  if (audioCtx) return;
  audioCtx = new (window.AudioContext || window.webkitAudioContext)();
  osc = audioCtx.createOscillator();
  gain = audioCtx.createGain();
  osc.type = 'sine';
  osc.frequency.value = 98;
  gain.gain.value = 0.035;
  osc.connect(gain);
  gain.connect(audioCtx.destination);
  osc.start();
}

document.getElementById('sound').onclick = () => {
  soundOn = !soundOn;
  if (gain) gain.gain.value = soundOn ? 0.035 : 0;
  document.getElementById('sound').textContent = soundOn ? 'Sound' : 'Muted';
  document.getElementById('sound').classList.toggle('active', soundOn);
};

document.getElementById('breathe').onclick = () => {
  breathing = !breathing;
  document.getElementById('breathe').textContent = breathing ? 'Still' : 'Breathe';
  document.getElementById('breathe').classList.toggle('active', breathing);
};

document.getElementById('fullscreen').onclick = () => {
  if (!document.fullscreenElement) {
    document.documentElement.requestFullscreen().catch(() => {});
  } else {
    document.exitFullscreen();
  }
};

function handlePointer(e) {
  const rect = canvas.getBoundingClientRect();
  const x = (e.clientX || e.touches?.[0]?.clientX) - rect.left;
  const y = (e.clientY || e.touches?.[0]?.clientY) - rect.top;
  if (x == null || y == null) return;
  ripples.push({ x, y, r: 0, life: 1 });
  for (let i = 0; i < 10; i++) spawnParticle(x, y);
  lotuses.forEach(l => {
    const d = Math.hypot(l.x - x, l.y - y);
    if (d < 220) l.open = Math.min(1, l.open + 0.18);
  });
  if (!audioCtx) initAudio();
}
canvas.addEventListener('click', handlePointer);
canvas.addEventListener('touchstart', (e) => { e.preventDefault(); handlePointer(e); }, { passive: false });

function drawLotus(l) {
  const open = breathing ? 0.45 + 0.55 * Math.sin(breathPhase + l.phase) : l.open;
  ctx.save();
  ctx.translate(l.x, l.y);
  const g = ctx.createRadialGradient(0, 0, 0, 0, 0, l.size * 1.9);
  g.addColorStop(0, `rgba(255, 140, 180, ${0.42 * l.glow})`);
  g.addColorStop(0.45, `rgba(170, 100, 220, ${0.16 * l.glow})`);
  g.addColorStop(1, 'transparent');
  ctx.fillStyle = g;
  ctx.beginPath();
  ctx.arc(0, 0, l.size * 1.9, 0, Math.PI * 2);
  ctx.fill();
  for (let i = 0; i < 8; i++) {
    ctx.save();
    ctx.rotate((i / 8) * Math.PI * 2);
    ctx.beginPath();
    ctx.ellipse(0, -l.size * 0.38 * open, l.size * 0.19, l.size * 0.48 * open, 0, 0, Math.PI * 2);
    ctx.fillStyle = `rgba(255, ${135 + i * 6}, ${175 + i * 7}, 0.78)`;
    ctx.fill();
    ctx.strokeStyle = 'rgba(255, 210, 230, 0.35)';
    ctx.lineWidth = 0.7;
    ctx.beginPath();
    ctx.moveTo(0, -l.size * 0.08 * open);
    ctx.lineTo(0, -l.size * 0.72 * open);
    ctx.stroke();
    ctx.restore();
  }
  ctx.beginPath();
  ctx.arc(0, 0, l.size * 0.13, 0, Math.PI * 2);
  ctx.fillStyle = 'rgba(255, 215, 150, 0.92)';
  ctx.fill();
  ctx.restore();
}

function animate() {
  ctx.fillStyle = '#0a0e1a';
  ctx.fillRect(0, 0, window.innerWidth, window.innerHeight);
  const water = ctx.createLinearGradient(0, window.innerHeight * 0.38, 0, window.innerHeight);
  water.addColorStop(0, 'rgba(18, 28, 58, 0.35)');
  water.addColorStop(1, 'rgba(8, 12, 32, 0.75)');
  ctx.fillStyle = water;
  ctx.fillRect(0, window.innerHeight * 0.32, window.innerWidth, window.innerHeight);

  if (breathing) breathPhase += 0.014;

  ripples.forEach(r => {
    ctx.beginPath();
    ctx.arc(r.x, r.y, r.r, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(255, 155, 195, ${r.life * 0.45})`;
    ctx.lineWidth = 1.4;
    ctx.stroke();
    r.r += 2.2;
    r.life -= 0.014;
  });
  ripples = ripples.filter(r => r.life > 0);

  particles.forEach(p => {
    ctx.beginPath();
    ctx.arc(p.x, p.y, p.size, 0, Math.PI * 2);
    ctx.fillStyle = `rgba(255, 175, 205, ${p.life})`;
    ctx.fill();
    p.x += p.vx;
    p.y += p.vy;
    p.life -= 0.011;
  });
  particles = particles.filter(p => p.life > 0);

  lotuses.forEach(drawLotus);

  if (Math.random() < 0.25) {
    spawnParticle(Math.random() * window.innerWidth, window.innerHeight * 0.35 + Math.random() * window.innerHeight * 0.55);
  }
  requestAnimationFrame(animate);
}
animate();

// Start audio context on first interaction
document.body.addEventListener('pointerdown', () => {
  if (!audioCtx) initAudio();
}, { once: true });
