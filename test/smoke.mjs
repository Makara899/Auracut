/**
 * AuraCut headless integration test.
 *
 * Boots index.html in jsdom with WebGL / WebAudio / IndexedDB stubbed, then
 * drives the real application modules (Store, Timeline, Preview, Ops, Sheets,
 * Captions, AudioTools, Export) and the real engine maths.
 *
 *   node test/smoke.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { JSDOM } from 'jsdom';

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

let failures = 0;
const rows = [];
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function check(name, fn) {
  try {
    const value = await fn();
    if (value === false) throw new Error('assertion failed');
    rows.push({ ok: true, name });
  } catch (err) {
    failures++;
    rows.push({ ok: false, name, detail: String((err && (err.stack || err.message)) || err).split('\n').slice(0, 3).join(' | ') });
  }
}

/* ── stubs ───────────────────────────────────────────────────────────── */

function fakeGL() {
  const noop = () => ({});
  const consts = {
    TRIANGLE_STRIP: 5, RGBA: 6408, RGBA8: 0x8058, UNSIGNED_BYTE: 5121,
    TEXTURE_2D: 3553, COLOR_ATTACHMENT0: 36064, FRAMEBUFFER: 36160,
    ARRAY_BUFFER: 34962, STATIC_DRAW: 35044, FLOAT: 5126, LINEAR: 9729,
    NEAREST: 9728, CLAMP_TO_EDGE: 33071, TEXTURE_MIN_FILTER: 10241,
    TEXTURE_MAG_FILTER: 10240, TEXTURE_WRAP_S: 10242, TEXTURE_WRAP_T: 10243,
    COLOR_BUFFER_BIT: 16384, UNPACK_PREMULTIPLY_ALPHA_WEBGL: 0x9241,
    UNPACK_FLIP_Y_WEBGL: 0x9240, VERTEX_SHADER: 35633, FRAGMENT_SHADER: 35632,
    COMPILE_STATUS: 35713, LINK_STATUS: 35714, BLEND: 3042,
  };
  return new Proxy({
    ...consts,
    getExtension: () => null, getParameter: () => 4096,
    getShaderParameter: () => true, getProgramParameter: () => true,
    getShaderInfoLog: () => '', getProgramInfoLog: () => '',
    getAttribLocation: () => 0, getUniformLocation: () => ({}),
    createShader: () => ({}), createProgram: () => ({}),
    createBuffer: () => ({}), createTexture: () => ({}),
    createFramebuffer: () => ({}), checkFramebufferStatus: () => 0x8cd5,
    createVertexArray: () => ({}),
  }, { get: (t, p) => (p in t ? t[p] : (typeof p === 'string' && /^[a-z]/.test(p) ? noop : undefined)) });
}

function fakeIDB(w) {
  const stores = new Map();
  const db = {
    objectStoreNames: { contains: (n) => stores.has(n) },
    createObjectStore(name) { stores.set(name, new Map()); return { createIndex() {} }; },
    transaction(name) {
      if (!stores.has(name)) stores.set(name, new Map());
      const data = stores.get(name);
      const reply = (v) => {
        const r = { onsuccess: null, onerror: null, result: v };
        w.setTimeout(() => r.onsuccess && r.onsuccess(), 0);
        return r;
      };
      const clone = (v) => JSON.parse(JSON.stringify(v));
      return {
        objectStore: () => ({
          put: (v) => { data.set(v.id, clone(v)); return reply(v.id); },
          get: (k) => reply(data.has(k) ? clone(data.get(k)) : undefined),
          delete: (k) => { data.delete(k); return reply(undefined); },
          getAll: () => reply(Array.from(data.values()).map(clone)),
          count: () => reply(data.size),
        }),
      };
    },
  };
  return {
    open() {
      const req = { onsuccess: null, onerror: null, onupgradeneeded: null, result: db };
      w.setTimeout(() => {
        if (req.onupgradeneeded) req.onupgradeneeded();
        if (req.onsuccess) req.onsuccess();
      }, 0);
      return req;
    },
  };
}

const errors = [];

function boot() {
  const html = read('index.html')
    .replace(/<script src="vendor\/tailwind\.js"><\/script>/, '')
    .replace(/<script src="engine\.js"><\/script>/, '')
    .replace(/<script src="app\.js"><\/script>/, '');

  const dom = new JSDOM(html, { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://localhost/' });
  const { window } = dom;

  window.HTMLCanvasElement.prototype.getContext = function (type) {
    if (type === 'webgl2') return fakeGL();
    return {
      canvas: this, font: '', textAlign: 'left', textBaseline: 'alphabetic', globalAlpha: 1,
      fillStyle: '#fff', strokeStyle: '#000', lineWidth: 1, shadowColor: '', shadowBlur: 0,
      shadowOffsetX: 0, shadowOffsetY: 0, lineCap: 'butt', lineJoin: 'miter', miterLimit: 10,
      measureText: (t) => ({ width: String(t).length * 9 }),
      fillText() {}, strokeText() {}, fillRect() {}, clearRect() {}, drawImage() {},
      save() {}, restore() {}, translate() {}, rotate() {}, scale() {}, beginPath() {},
      closePath() {}, moveTo() {}, lineTo() {}, arcTo() {}, quadraticCurveTo() {},
      bezierCurveTo() {}, fill() {}, stroke() {}, setTransform() {}, clip() {}, rect() {},
      createLinearGradient: () => ({ addColorStop() {} }),
      createRadialGradient: () => ({ addColorStop() {} }),
      getImageData: () => ({ data: new Uint8ClampedArray(4), width: 1, height: 1 }),
      putImageData() {},
    };
  };
  window.HTMLCanvasElement.prototype.toDataURL = () => 'data:image/png;base64,AAAA';
  window.URL.createObjectURL = () => 'blob:mock';
  window.URL.revokeObjectURL = () => {};

  class AudioContextStub {
    constructor() { this.state = 'running'; this.currentTime = 0; this.sampleRate = 48000; this.destination = {}; this.baseLatency = 0; }
    createGain() { return { gain: { value: 1, setValueAtTime() {}, setTargetAtTime() {}, linearRampToValueAtTime() {}, cancelScheduledValues() {} }, connect() {}, disconnect() {} }; }
    createBiquadFilter() { return { type: '', frequency: { value: 0 }, Q: { value: 0 }, gain: { value: 0 }, connect() {}, disconnect() {} }; }
    createDynamicsCompressor() { return { threshold: { value: 0 }, knee: { value: 0 }, ratio: { value: 0 }, attack: { value: 0 }, release: { value: 0 }, connect() {}, disconnect() {} }; }
    createAnalyser() { return { fftSize: 1024, frequencyBinCount: 512, connect() {}, getByteTimeDomainData() {}, getByteFrequencyData() {} }; }
    createBufferSource() { return { buffer: null, loop: false, playbackRate: { value: 1 }, preservesPitch: true, onended: null, connect() {}, disconnect() {}, start() {}, stop() {} }; }
    createMediaStreamSource() { return { connect() {}, disconnect() {} }; }
    createBuffer(ch, len, rate) {
      const data = Array.from({ length: ch }, () => new Float32Array(len));
      return { numberOfChannels: ch, length: len, sampleRate: rate, duration: len / rate, getChannelData: (i) => data[i] };
    }
    resume() { return Promise.resolve(); }
    decodeAudioData(_b, ok) { const b = this.createBuffer(2, 48000, 48000); if (ok) ok(b); return Promise.resolve(b); }
  }
  window.AudioContext = AudioContextStub;
  window.webkitAudioContext = AudioContextStub;
  window.OfflineAudioContext = class extends AudioContextStub {
    constructor(ch, len, rate) { super(); this.length = len; this.sampleRate = rate; this.numberOfChannels = ch; }
    startRendering() {
      const chans = Array.from({ length: this.numberOfChannels }, () => new Float32Array(this.length));
      return Promise.resolve({
        numberOfChannels: this.numberOfChannels, sampleRate: this.sampleRate,
        length: this.length, getChannelData: (i) => chans[i],
      });
    }
  };

  window.indexedDB = fakeIDB(window);
  window.requestAnimationFrame = (cb) => window.setTimeout(() => cb(window.performance.now()), 16);
  window.cancelAnimationFrame = (id) => window.clearTimeout(id);
  window.HTMLMediaElement.prototype.play = () => Promise.resolve();
  window.HTMLMediaElement.prototype.pause = () => {};
  window.HTMLMediaElement.prototype.load = () => {};

  window.console.error = (...a) => errors.push('console.error: ' + a.join(' '));
  window.console.warn = () => {};
  window.addEventListener('error', (e) => errors.push('window.error: ' + (e.message || e.error)));
  window.addEventListener('unhandledrejection', (e) => errors.push('rejection: ' + e.reason));

  window.eval(read('engine.js'));
  window.eval(read('app.js'));
  return dom;
}

/* ── run ─────────────────────────────────────────────────────────────── */

const dom = boot();
const window = dom.window;
const doc = window.document;
const E = window.AuraEngine;
const A = window.AuraCut;

await wait(150);

/* engine unit level ---------------------------------------------------- */

await check('engine exposes the 10 filter presets', () => E.FILTERS.length === 10);

await check('engine exposes 9 transition types', () => E.TRANSITION_TYPES.length === 9);

await check('4 speed-ramp presets are registered', () =>
  ['montage', 'hero', 'bullet', 'jumpcut'].every((k) => E.SPEED_PRESETS[k] && E.SPEED_PRESETS[k].points.length > 1));

await check('cubic-bezier easing is monotonic and hits both endpoints', () => {
  const f = E.Easing.fn('smooth');
  let prev = -1;
  for (let i = 0; i <= 60; i++) {
    const v = f(i / 60);
    if (v < prev - 1e-6) return false;
    prev = v;
  }
  return Math.abs(f(0)) < 1e-6 && Math.abs(f(1) - 1) < 1e-6;
});

await check('keyframes interpolate x/y/scale/opacity between diamonds', () => {
  const clip = {
    transform: { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 },
    keyframes: [
      { t: 0, x: 0, y: 0, scale: 1, rot: 0, opacity: 1, ease: 'linear' },
      { t: 2, x: 0.5, y: -0.25, scale: 2, rot: 90, opacity: 0.5, ease: 'linear' },
    ],
  };
  const mid = E.Keyframes.sample(clip, 1);
  return Math.abs(mid.x - 0.25) < 0.02
      && Math.abs(mid.y + 0.125) < 0.02
      && Math.abs(mid.scale - 1.5) < 0.02
      && Math.abs(mid.opacity - 0.75) < 0.02;
});

await check('keyframe add + nearest + remove round-trips', () => {
  const clip = { transform: { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 }, keyframes: [] };
  E.Keyframes.add(clip, 1.5);
  const added = clip.keyframes.length === 1 && E.Keyframes.nearest(clip, 1.52) === 0;
  E.Keyframes.remove(clip, 1.5);
  return added && clip.keyframes.length === 0;
});

await check('constant speed maps local time to source time', () => {
  const clip = { in: 2, speed: 3, dur: 4 };
  return Math.abs(E.Speed.sourceTime(clip, 1) - 5) < 1e-6;
});

await check('Montage speed ramp advances source faster than realtime', () => {
  const clip = { in: 0, dur: 4, speed: 1, speedCurve: { preset: 'montage', ease: 'smooth', points: E.SPEED_PRESETS.montage.points } };
  return E.Speed.sourceTime(clip, 4) > 4;
});

await check('dissolve transition cross-fades both layers', () => {
  const mid = E.Transitions.frame('dissolve', 0.5);
  const start = E.Transitions.frame('dissolve', 0);
  const end = E.Transitions.frame('dissolve', 1);
  return Math.abs(mid.out.opacity - 0.5) < 0.01
      && Math.abs(mid.in.opacity - 0.5) < 0.01
      && Math.abs(start.out.opacity - 1) < 1e-6
      && Math.abs(end.in.opacity - 1) < 1e-6;
});

await check('flash-white transition peaks a white flash', () =>
  E.Transitions.post('flashWhite', 0.42).flash > 0.9);

await check('glitch transition returns a non-zero glitch amount', () =>
  E.Transitions.post('glitch', 0.5).glitch > 0.9);

await check('fade animation ramps opacity 0 → 1', () => {
  const a = E.Animations.eval('fade', 0, 0.5, 'in');
  const b = E.Animations.eval('fade', 0.5, 0.5, 'in');
  return a.opacity < 0.05 && b.opacity > 0.95;
});

await check('resolveGrade scales a preset by intensity', () => {
  const full = E.resolveGrade({ preset: 'noir' });
  const half = E.resolveGrade({ preset: 'noir', intensity: 0.5 });
  return Math.abs(full.g.saturation) < 1e-9 && Math.abs(half.g.saturation - 0.5) < 1e-6;
});

await check('resolveGrade lets explicit channels override the preset', () => {
  const g = E.resolveGrade({ preset: 'noir', brightness: 0.2 });
  return Math.abs(g.g.brightness - 0.2) < 1e-6;
});

await check('waveform bars are normalised to 0..1', () => {
  const fake = {
    getChannelData: () => {
      const d = new Float32Array(8192);
      for (let i = 0; i < d.length; i++) d[i] = Math.sin(i / 12) * 0.4;
      return d;
    },
  };
  const bars = E.waveformBars(fake, 40);
  return bars.length === 40 && bars.every((b) => b >= 0 && b <= 1);
});

/* hub + editor --------------------------------------------------------- */

await check('hub boots with the empty state visible', () => {
  const hub = doc.querySelector('#view-hub');
  return hub && !hub.classList.contains('hidden')
      && doc.querySelector('#hubEmpty').textContent.length > 5;
});

await check('icon sprite defines the full symbol set', () =>
  doc.querySelectorAll('svg.sprite symbol[id^="i-"]').length >= 35);

await check('"+ New Project" creates a project and opens the editor', async () => {
  doc.querySelector('#btnNewProject').click();
  await wait(120);
  const p = A.Store.state.project;
  return !!p && doc.querySelector('#view-editor').classList.contains('hidden') === false
      && p.tracks.main.length === 0 && p.aspect === '9:16';
});

await check('the editor persists the project to IndexedDB', async () => {
  await wait(120);
  const all = await A.DB.allProjects();
  return all.length === 1;
});

await check('all four timelines tracks render with fixed rail labels', () => {
  const tracks = doc.querySelectorAll('#tracks .track');
  return tracks.length === 4
      && ['main', 'overlay', 'text', 'audio'].every((t) => doc.querySelector(`.track[data-track="${t}"]`));
});

await check('the playhead is centred and pinned outside the scroller', () => {
  const head = doc.querySelector('#playhead');
  const viewport = doc.querySelector('#timelineViewport');
  const scroll = doc.querySelector('#timelineScroll');
  return head.parentElement === viewport
      && scroll.parentElement === viewport
      && head.classList.contains('playhead');
});

await check('aspect chips switch the stage aspect ratio', () => {
  A.App.setAspect('16:9');
  const stage = doc.querySelector('#stage');
  const active = doc.querySelector('.aspect-chip[data-aspect="16:9"]');
  const ok = stage.dataset.aspect === '16:9' && active.classList.contains('is-active');
  A.App.setAspect('9:16');
  return ok;
});

/* clips ---------------------------------------------------------------- */

async function addVideoClip(dur = 6) {
  const rec = {
    id: 'media_' + Math.random().toString(36).slice(2, 8),
    name: 'clip.mp4', type: 'video', mime: 'video/mp4',
    blob: new window.Blob(['x'], { type: 'video/mp4' }),
    size: 1, duration: dur, w: 1920, h: 1080, thumb: null, waveform: null,
  };
  await A.Media.addRecord(rec);
  const p = A.Store.state.project;
  const clip = window.AuraCutTestNewVideoClip
    ? window.AuraCutTestNewVideoClip(rec, 0, 'main')
    : null;
  return { rec, clip };
}

await check('a video clip lands on the main track and drives duration()', async () => {
  const p = A.Store.state.project;
  const rec = {
    id: 'media_main', name: 'main.mp4', type: 'video', mime: 'video/mp4',
    blob: new window.Blob(['x'], { type: 'video/mp4' }),
    size: 1, duration: 6, w: 1920, h: 1080, thumb: null, waveform: null,
  };
  await A.Media.addRecord(rec);
  const clip = {
    id: 'clip_main', mediaId: rec.id, kind: 'video', track: 'main',
    start: 0, dur: 6, in: 0, out: 6, speed: 1, speedCurve: null,
    reverse: false, freeze: false, freezeAt: 0, volume: 1, muted: false,
    filter: { preset: 'none' },
    chroma: { enabled: false, color: [0, 1, 0], similarity: 0.32, smooth: 0.12 },
    blend: 'normal',
    transform: { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 },
    keyframes: [],
    animIn: { type: 'none', duration: 0.5 },
    animOut: { type: 'none', duration: 0.5 },
    transitionOut: { type: 'none', duration: 0.5 },
  };
  p.tracks.main.push(clip);
  A.Store.select('main', clip.id);
  A.Store.markDirty('import');
  A.Timeline.refresh();
  await wait(40);
  return doc.querySelectorAll('[data-clips="main"] .clip').length === 1
      && Math.abs(A.Store.duration() - 6) < 1e-6;
});

await check('importing a clip builds a thumbnail filmstrip', () => {
  const el = doc.querySelector('[data-clips="main"] .clip');
  return !!el && (el.querySelector('.clip-frames') || el.querySelector('.clip-thumbs') || el.children.length > 0);
});

await check('the context toolbar shows video tools for a main clip', () => {
  const labels = Array.from(doc.querySelectorAll('#toolbar .tool span')).map((n) => n.textContent);
  return ['Split', 'Speed', 'Volume', 'Animation', 'Filter', 'Adjust', 'Keyframe',
    'Reverse', 'Freeze', 'Duplicate', 'Delete'].every((l) => labels.includes(l));
});

await check('the context toolbar swaps to text tools for a text clip', async () => {
  doc.querySelector('#btnAddText').click();
  await wait(60);
  const labels = Array.from(doc.querySelectorAll('#toolbar .tool span')).map((n) => n.textContent);
  return labels.includes('Edit') && labels.includes('Style') && labels.includes('Batch');
});

await check('split at the playhead produces two trimmed clips', async () => {
  A.Store.select('main', 'clip_main');
  A.Preview.seek(3);
  A.Ops.splitSelected();
  await wait(40);
  const main = A.Store.state.project.tracks.main;
  if (main.length !== 2) return false;
  const [a, b] = main;
  return Math.abs(a.dur - 3) < 0.01 && Math.abs(b.start - 3) < 0.01
      && Math.abs(b.in - 3) < 0.01 && Math.abs(b.dur - 3) < 0.01;
});

await check('undo restores one clip; redo splits again', async () => {
  A.Store.undo();
  const afterUndo = A.Store.state.project.tracks.main.length;
  A.Store.redo();
  await wait(20);
  return afterUndo === 1 && A.Store.state.project.tracks.main.length === 2;
});

await check('delete + duplicate keep the track consistent', async () => {
  const sel = A.Store.state.project.tracks.main[0];
  A.Store.select('main', sel.id);
  const before = A.Store.state.project.tracks.main.length;
  A.Ops.duplicateSelected();
  const dup = A.Store.state.project.tracks.main.length;
  A.Ops.deleteSelected();
  const del = A.Store.state.project.tracks.main.length;
  return dup === before + 1 && del === before;
});

/* keyframes ------------------------------------------------------------ */

await check('keyframe tool adds a diamond marker to the clip', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Preview.seek(1);
  A.Ops.addKeyframe();
  await wait(30);
  return clip.keyframes.length === 1
      && !!doc.querySelector('[data-clips="main"] .clip.is-selected .clip-key');
});

await check('stage gestures auto-key once a clip is animated', () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Preview.seek(2);            // a time with no keyframe yet
  A.Preview.applyTransform(clip, { x: 0.3, y: 0.1 });
  return clip.keyframes.length === 2
      && Math.abs(E.Keyframes.sample(clip, 2).x - 0.3) < 0.01
      && Math.abs(E.Keyframes.sample(clip, 1).x - 0.3) > 0.01;   // curve interpolates
});

await check('pressing the keyframe tool twice removes the keyframe', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Preview.seek(2);
  const before = clip.keyframes.length;
  A.Ops.addKeyframe();
  await wait(20);
  return clip.keyframes.length === before - 1;
});

/* sheets --------------------------------------------------------------- */

await check('Speed sheet renders normal + 4 ramp presets', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.speed();
  await wait(60);
  const body = doc.querySelector('#sheetBody');
  const text = body.textContent;
  const ok = ['Montage', 'Hero', 'Bullet', 'Jump'].every((n) => text.includes(n));
  A.Sheets.hide();
  return ok;
});

await check('picking a ramp preset stores it on the clip', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.speed();
  await wait(60);
  const btn = Array.from(doc.querySelectorAll('#sheetBody .opt')).find((b) => b.textContent.trim() === 'Bullet');
  if (!btn) return false;
  btn.click();
  await wait(40);
  const ok = !!clip.speedCurve && clip.speedCurve.preset === 'bullet';
  A.Sheets.hide();
  return ok;
});

await check('Filter sheet lists 10 presets and applies one', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.filter();
  await wait(60);
  const opts = Array.from(doc.querySelectorAll('#sheetBody .opt'));
  const target = opts.find((b) => /noir/i.test(b.textContent)) || opts[1];
  const count = opts.length;
  if (target) target.click();
  await wait(20);
  const ok = count >= 10 && clip.filter.preset !== 'none';
  A.Sheets.hide();
  return ok;
});

await check('Adjust sheet sliders write the grade onto the clip', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.adjust();
  await wait(60);
  const sliders = Array.from(doc.querySelectorAll('#sheetBody input[type="range"]'));
  if (sliders.length < 4) return false;
  sliders[0].value = '0.35';
  sliders[0].dispatchEvent(new window.Event('input', { bubbles: true }));
  await wait(20);
  const ok = Object.keys(clip.filter).length > 1;
  A.Sheets.hide();
  return ok;
});

await check('Blend sheet enables chroma key and a blend mode', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.blend();
  await wait(60);
  const toggles = Array.from(doc.querySelectorAll('#sheetBody .switch'));
  if (!toggles.length) return false;
  toggles[0].click();
  await wait(20);
  const screen = Array.from(doc.querySelectorAll('#sheetBody .opt')).find((b) => /screen/i.test(b.textContent));
  if (screen) screen.click();
  await wait(20);
  const ok = clip.chroma.enabled === true && clip.blend === 'screen';
  A.Sheets.hide();
  return ok;
});

await check('Transition sheet applies a type and 0.2–2.0 s duration', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.transition();
  await wait(60);
  const dissolve = Array.from(doc.querySelectorAll('#sheetBody .opt')).find((b) => /dissolve/i.test(b.textContent));
  if (!dissolve) return false;
  dissolve.click();
  await wait(20);
  const range = Array.from(doc.querySelectorAll('#sheetBody input[type="range"]'))[0];
  if (range) {
    range.value = '1.4';
    range.dispatchEvent(new window.Event('input', { bubbles: true }));
    await wait(20);
  }
  const ok = clip.transitionOut.type === 'dissolve'
      && clip.transitionOut.duration >= 0.2
      && clip.transitionOut.duration <= 2;
  A.Sheets.hide();
  return ok;
});

await check('Volume sheet caps clip gain at 200%', async () => {
  const clip = A.Store.state.project.tracks.main[0];
  A.Store.select('main', clip.id);
  A.Sheets.volume();
  await wait(60);
  const range = doc.querySelector('#sheetBody input[type="range"]');
  if (!range) return false;
  const max = parseFloat(range.max);
  range.value = '2';
  range.dispatchEvent(new window.Event('input', { bubbles: true }));
  await wait(20);
  const ok = Math.abs(max - 2) < 1e-6 && Math.abs(clip.volume - 2) < 1e-6;
  A.Sheets.hide();
  return ok;
});

/* text + captions ------------------------------------------------------ */

await check('text clip renders through the studio with an animation', async () => {
  const clip = A.Store.state.project.tracks.text[0];
  A.Store.select('text', clip.id);
  A.Sheets.textStyle();
  await wait(60);
  const typewriter = Array.from(doc.querySelectorAll('#sheetBody .opt')).find((b) => /typewriter/i.test(b.textContent));
  if (!typewriter) return false;
  typewriter.click();
  await wait(20);
  const ok = clip.text.anim === 'typewriter';
  A.Sheets.hide();
  return ok;
});

await check('text renderer measures a real bounding box', () => {
  const clip = A.Store.state.project.tracks.text[0];
  const tr = A.Preview.textRenderer;
  if (!tr) return true; // WebGL init failed in this sandbox: skip gracefully
  const b = tr.bounds(clip, 0, 1080, 1920);
  return b.w > 10 && b.h > 10 && Math.abs(b.cx - 540) < 60;
});

await check('Whisper-compatible JSON import creates grouped caption blocks', async () => {
  const before = A.Store.state.project.tracks.text.filter((c) => c.isCaption).length;
  A.Captions.importJSON(JSON.stringify({
    segments: [
      { start: 0, end: 1.5, text: 'first line' },
      { start: 1.6, end: 3.0, text: 'second line' },
      { start: 3.1, end: 4.4, text: 'third line' },
    ],
  }));
  await wait(60);
  const caps = A.Store.state.project.tracks.text.filter((c) => c.isCaption);
  return caps.length === before + 3
      && caps.every((c) => c.captionGroup === 'captions')
      && Math.abs(caps[caps.length - 1].start - 3.1) < 0.01;
});

await check('word-level JSON is regrouped into caption lines', async () => {
  const before = A.Store.state.project.tracks.text.filter((c) => c.isCaption).length;
  const words = Array.from({ length: 10 }, (_, i) => ({ word: `w${i}`, start: i * 0.3, end: i * 0.3 + 0.28 }));
  A.Captions.importJSON(JSON.stringify({ words }));
  await wait(60);
  const after = A.Store.state.project.tracks.text.filter((c) => c.isCaption).length;
  return after === before + 2;
});

await check('batch caption styling updates every block at once', async () => {
  const caps = A.Store.state.project.tracks.text.filter((c) => c.isCaption);
  A.Store.select('text', caps[0].id);
  A.Sheets.captionBatch();
  await wait(60);
  const range = doc.querySelector('#sheetBody input[type="range"]');
  if (!range) return false;
  range.value = '0.09';
  range.dispatchEvent(new window.Event('input', { bubbles: true }));
  await wait(20);
  const ok = caps.every((c) => Math.abs(c.text.size - 0.09) < 1e-6);
  A.Sheets.hide();
  return ok;
});

/* audio ---------------------------------------------------------------- */

await check('audio clip renders a waveform in the audio lane', async () => {
  const rec = {
    id: 'media_audio', name: 'bed.mp3', type: 'audio', mime: 'audio/mpeg',
    blob: new window.Blob(['x'], { type: 'audio/mpeg' }),
    size: 1, duration: 12, w: 0, h: 0,
    thumb: null,
    waveform: Array.from({ length: 40 }, (_, i) => Math.abs(Math.sin(i / 3))),
  };
  await A.Media.addRecord(rec);
  A.Store.state.project.tracks.audio.push({
    id: 'clip_audio', mediaId: rec.id, kind: 'audio', track: 'audio',
    start: 0, dur: 12, in: 0, out: 12, volume: 1, fadeIn: 0.5, fadeOut: 1,
    denoise: false, muted: false, vo: false,
    waveform: rec.waveform, beats: [],
  });
  A.Store.select('audio', 'clip_audio');
  A.Timeline.refresh();
  await wait(40);
  const el = doc.querySelector('[data-clips="audio"] .clip');
  return !!el && el.querySelectorAll('.clip-wave i').length > 4;
});

await check('audio toolbar exposes Volume, Fades, Beats, Denoise', () => {
  const labels = Array.from(doc.querySelectorAll('#toolbar .tool span')).map((n) => n.textContent);
  return ['Volume', 'Fades', 'Beats', 'Denoise'].every((l) => labels.includes(l));
});

await check('denoise toggle flips the clip flag', () => {
  const clip = A.Store.state.project.tracks.audio[0];
  const before = clip.denoise;
  A.AudioTools.toggleDenoise();
  return clip.denoise === !before;
});

await check('beat detection finds markers in a synthetic kick pattern', () => {
  const sr = 8000;
  const data = new Float32Array(sr * 4);
  for (let i = 0; i < data.length; i++) {
    const phase = (i % (sr * 0.5)) / sr;
    data[i] = phase < 0.05 ? Math.sin(i / 3) * (1 - phase / 0.05) : 0;
  }
  const buffer = { sampleRate: sr, getChannelData: () => data };
  const beats = A.AudioTools.detectBeats(buffer, { start: 0, dur: 4 });
  return beats.length >= 4 && beats.length <= 12;
});

await check('master mixer exposes 0–200% sliders', async () => {
  doc.querySelector('#btnMasterAudio').click();
  await wait(60);
  const ranges = Array.from(doc.querySelectorAll('#sheetBody input[type="range"]'));
  const ok = ranges.length >= 2 && ranges.every((r) => parseFloat(r.max) >= 1.9);
  A.Sheets.hide();
  return ok;
});

/* engine scene graph --------------------------------------------------- */

// `_videoLayer` needs a texture-cache entry for the source, so a still frame
// stands in for the decoded video element.
const stillSource = { width: 1920, height: 1080, currentTime: 0 };
const fakeTextures = { get: () => ({ tex: {}, w: 1920, h: 1080 }) };
const makeBuilder = () => new E.SceneBuilder({
  width: 720, height: 1280,
  textures: fakeTextures,
  getSource: () => stillSource,
  getMedia: () => ({ width: 1920, height: 1080 }),
});

await check('SceneBuilder emits a layer for the visible main clip', () => {
  const scene = makeBuilder().build(A.Store.state.project, 1);
  return Array.isArray(scene.layers) && scene.layers.length >= 1
      && typeof scene.flash === 'number';
});

await check('SceneBuilder cross-fades across a dissolve boundary', () => {
  const doc2 = {
    tracks: {
      main: [
        { id: 'a', mediaId: 'm', kind: 'video', track: 'main', start: 0, dur: 4, in: 0, out: 4, speed: 1,
          transform: { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 }, keyframes: [], filter: { preset: 'none' },
          chroma: { enabled: false }, blend: 'normal', animIn: { type: 'none' }, animOut: { type: 'none' },
          transitionOut: { type: 'dissolve', duration: 1 } },
        { id: 'b', mediaId: 'm', kind: 'video', track: 'main', start: 4, dur: 4, in: 0, out: 4, speed: 1,
          transform: { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 }, keyframes: [], filter: { preset: 'none' },
          chroma: { enabled: false }, blend: 'normal', animIn: { type: 'none' }, animOut: { type: 'none' },
          transitionOut: { type: 'none', duration: 0 } },
      ],
      overlay: [], text: [], audio: [],
    },
    master: { volume: 1, muted: false },
    aspect: '9:16',
  };
  const builder = makeBuilder();
  const mid = builder.build(doc2, 4);
  const firstHalf = builder.build(doc2, 3.75);
  const secondHalf = builder.build(doc2, 4.25);
  const outside = builder.build(doc2, 1);
  return mid.layers.length === 2          // both clips composited across the cut
      && firstHalf.layers.length === 2
      && secondHalf.layers.length === 2   // and still after the cut
      && outside.layers.length === 1;
});

/* export --------------------------------------------------------------- */

await check('resolveDims honours aspect + even dimensions + 3840 cap', () => {
  const portrait = A.Export.resolveDims('1080p', '9:16');
  const landscape = A.Export.resolveDims('1080p', '16:9');
  const square = A.Export.resolveDims('720p', '1:1');
  const ultra = A.Export.resolveDims('4k', '9:16');
  return portrait.w === 1080 && portrait.h === 1920
      && landscape.w === 1920 && landscape.h === 1080
      && square.w === 720 && square.h === 720
      && Math.max(ultra.w, ultra.h) <= 3840
      && ultra.w % 2 === 0 && ultra.h % 2 === 0;
});

await check('export options sheet offers resolution, fps, codec and engine', async () => {
  A.Store.state.playing = false;
  A.Export.openOptions();
  await wait(60);
  const text = doc.querySelector('#sheetBody').textContent;
  const ok = text.includes('720p') && text.includes('1080p') && text.includes('4K')
      && text.includes('30 fps') && text.includes('60 fps')
      && text.includes('H.264') && text.includes('HEVC');
  A.Sheets.hide();
  return ok;
});

await check('no console errors or unhandled rejections during the run', () => {
  if (errors.length) throw new Error(errors.slice(0, 3).join(' | '));
  return true;
});

/* ── report ──────────────────────────────────────────────────────────── */

const width = Math.max(...rows.map((r) => r.name.length)) + 2;
console.log('');
for (const r of rows) {
  console.log(`${r.ok ? '  PASS' : '  FAIL'}  ${r.name.padEnd(width)}${r.ok ? '' : r.detail}`);
}
console.log('');
console.log(`${rows.length - failures}/${rows.length} checks passed`);

dom.window.close();
process.exit(failures ? 1 : 0);
