<script>
/* eslint-disable no-bitwise */
import { darkModeEnabled } from '~/lib/utils/color_utils';
import { PREFERS_DARK } from '~/lib/utils/constants';

// Port of the Rebased design team's Grid Shimmer: 2px dots on a 3px grid whose opacity follows
// layered Perlin noise, ordered-dithered into 3 steps. The numbers below are design-tuned.
// The canvas fills the card; the wave stays centred on the 400x200 area it was tuned on,
// so a wider card extends the field instead of shifting it.
const ORIGIN_X = 200;
const ORIGIN_Y = 100;
const DOT = 2;
const PITCH = 3;
const STEP_OPACITY = 0.13;
const SPEED = 0.08;
// The wave repeats once per unit of phase (12.5s at SPEED). Settle on a still frame after one
// pass so the card doesn't keep moving for as long as the page is open.
const CYCLES = 1;
const FRAME_MS = 1000 / 20;
const REDUCED_MOTION_QUERY = `(prefers-reduced-motion: reduce)`;
const BAYER = [
  [0, 8, 2, 10],
  [12, 4, 14, 6],
  [3, 11, 1, 9],
  [15, 7, 13, 5],
];
const GX = [1, -1, 1, -1, 1, -1, 0, 0];
const GY = [1, 1, -1, -1, 0, 0, 1, -1];

// Seeded shuffle (mulberry32, seed 1) so every card draws the designer's exact pattern.
const PERM = (() => {
  let seed = 1;
  const random = () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t ^= t + Math.imul(t ^ (t >>> 7), 61 | t);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const base = Array.from({ length: 256 }, (_, i) => i);
  for (let i = 255; i > 0; i -= 1) {
    const j = Math.floor(random() * (i + 1));
    [base[i], base[j]] = [base[j], base[i]];
  }
  return Uint8Array.from({ length: 512 }, (_, i) => base[i & 255]);
})();

const grad = (hash, x, y) => GX[hash & 7] * x + GY[hash & 7] * y;
const fade = (t) => t * t * t * (t * (t * 6 - 15) + 10);

const noise = (x, y) => {
  const xi = Math.floor(x);
  const yi = Math.floor(y);
  const xf = x - xi;
  const yf = y - yi;
  const X = xi & 255;
  const Y = yi & 255;
  const aa = PERM[PERM[X] + Y];
  const ab = PERM[PERM[X] + Y + 1];
  const ba = PERM[PERM[X + 1] + Y];
  const bb = PERM[PERM[X + 1] + Y + 1];
  const u = fade(xf);
  const x1 = grad(aa, xf, yf) + u * (grad(ba, xf - 1, yf) - grad(aa, xf, yf));
  const x2 = grad(ab, xf, yf - 1) + u * (grad(bb, xf - 1, yf - 1) - grad(ab, xf, yf - 1));
  return x1 + fade(yf) * (x2 - x1);
};

const fbm = (x, y, octaves) => {
  let sum = 0;
  let amp = 0.5;
  let freq = 1;
  let norm = 0;
  for (let i = 0; i < octaves; i += 1) {
    sum += amp * noise(x * freq, y * freq);
    norm += amp;
    amp *= 0.5;
    freq *= 2.03;
  }
  return sum / norm;
};

// Wave field at 184°, scale 480px, stretch 6, turbulence 0.85, contrast 0.7, bias -0.11.
const COS = Math.cos((184 * Math.PI) / 180);
const SIN = Math.sin((184 * Math.PI) / 180);
const SX = 480 * Math.sqrt(6);
const SY = 480 / Math.sqrt(6);

const level = (col, row, t) => {
  const dx = col * PITCH + DOT / 2 - ORIGIN_X;
  const dy = row * PITCH + DOT / 2 - ORIGIN_Y;
  const x = (dx * COS + dy * SIN) / SX;
  const y = (-dx * SIN + dy * COS) / SY;
  const swell = 0.9 * fbm(x * 0.6 + t * 0.1, y * 0.6 + 4.7, 3);
  const streak = fbm(x * 0.9 + 11.3 + t * 0.3, y * 6, 4);
  const band = Math.sin((y * 1.2 + swell + 0.255 * streak) * 2 * Math.PI - t * 2 * Math.PI);
  const envelope = 0.65 + 0.35 * Math.tanh(2 * fbm(x * 0.45 - 2.1, y * 0.6 + 8.3 + t * 0.2, 2));
  const field = 0.5 + 0.55 * band * envelope + 0.102 * streak;
  const q = 3 * Math.min(1, Math.max(0, (field - 0.5) * 0.7 + 0.39));
  const lo = Math.floor(q);
  return Math.min(3, lo + (q - lo > (BAYER[row % 4][col % 4] + 0.5) / 16 ? 1 : 0));
};

const drawFrame = (ctx, { ink, t, width, height }) => {
  const dots = [[], [], [], []];
  for (let row = 0; row < height / PITCH; row += 1) {
    for (let col = 0; col < width / PITCH; col += 1) {
      const l = level(col, row, t);
      if (l) dots[l].push(col * PITCH, row * PITCH);
    }
  }
  ctx.clearRect(0, 0, width, height);
  for (let l = 1; l < dots.length; l += 1) {
    // eslint-disable-next-line no-param-reassign
    ctx.fillStyle = `rgba(${ink},${STEP_OPACITY * l})`;
    ctx.beginPath();
    for (let i = 0; i < dots[l].length; i += 2) ctx.rect(dots[l][i], dots[l][i + 1], DOT, DOT);
    ctx.fill();
  }
};

export default {
  name: 'RebasedShimmer',
  mounted() {
    const { canvas } = this.$refs;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    // Light mode uses a deep purple: near-black dots turn muddy over the glow.
    const inkColor = () => (darkModeEnabled() ? '247,247,245' : '60,40,140');
    let ink = inkColor();
    const startPhase = 1;
    let phase = startPhase;
    let width = 0;
    let height = 0;
    const draw = () => drawFrame(ctx, { ink, t: phase, width, height });

    // Setting the canvas size resets the context, so rescale and redraw.
    const resize = () => {
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      width = canvas.clientWidth;
      height = canvas.clientHeight;
      canvas.width = width * dpr;
      canvas.height = height * dpr;
      ctx.scale(dpr, dpr);
      draw();
    };
    resize();
    this.resizeObserver = new ResizeObserver(resize);
    this.resizeObserver.observe(canvas);

    // "Auto" colour mode flips `gl-dark` when the OS theme changes, so redraw to match.
    this.colorScheme = window.matchMedia?.(PREFERS_DARK);
    this.onColorSchemeChange = () => {
      ink = inkColor();
      draw();
    };
    this.colorScheme?.addEventListener('change', this.onColorSchemeChange);

    // Reduced motion: keep the still frame above and skip the animation.
    if (window.matchMedia?.(REDUCED_MOTION_QUERY).matches) return;

    let visible = true;
    this.observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
    });
    this.observer.observe(canvas);

    let last = 0;
    const tick = (now) => {
      this.frame = requestAnimationFrame(tick);
      if (!visible || now - last < FRAME_MS) return;
      // Cap the step so the wave doesn't jump after a hidden tab or offscreen pause.
      phase += (Math.min(now - last, 100) / 1000) * SPEED;
      last = now;
      draw();
      if (phase - startPhase >= CYCLES) {
        cancelAnimationFrame(this.frame);
        this.observer.disconnect();
      }
    };
    this.frame = requestAnimationFrame(tick);
  },
  beforeUnmount() {
    cancelAnimationFrame(this.frame);
    this.observer?.disconnect();
    this.resizeObserver?.disconnect();
    this.colorScheme?.removeEventListener('change', this.onColorSchemeChange);
  },
};
</script>

<template>
  <canvas ref="canvas" aria-hidden="true"></canvas>
</template>
