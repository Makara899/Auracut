import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { JSDOM } from 'jsdom';

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

function makeFakeGL() {
  const noop = () => ({});
  const consts = {
    TRIANGLE_STRIP: 5, RGBA: 6408, RGBA8: 0x8058, UNSIGNED_BYTE: 5121,
    TEXTURE_2D: 3553, COLOR_ATTACHMENT0: 36064, FRAMEBUFFER: 36160,
    ARRAY_BUFFER: 34962, STATIC_DRAW: 35044, FLOAT: 5126, LINEAR: 9729,
    NEAREST: 9728, CLAMP_TO_EDGE: 33071, TEXTURE_MIN_FILTER: 10241,
    TEXTURE_MAG_FILTER: 10240, TEXTURE_WRAP_S: 10242, TEXTURE_WRAP_T: 10243,
    COLOR_BUFFER_BIT: 16384, UNPACK_PREMULTIPLY_ALPHA_WEBGL: 0x9241,
    UNPACK_FLIP_Y_WEBGL: 0x9240, VERTEX_SHADER: 35633, FRAGMENT_SHADER: 35632,
    COMPILE_STATUS: 35713, LINK_STATUS: 35714, DEPTH_TEST: 2929, BLEND: 3042,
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
  }, {
    get: (t, p) => (p in t ? t[p] : (typeof p === 'string' && /^[a-z]/.test(p) ? noop : undefined)),
  });
}

const html = read('index.html')
  .replace(/<script src="vendor\/tailwind\.js"><\/script>/, '')
  .replace(/<script src="engine\.js"><\/script>/, '')
  .replace(/<script src="app\.js"><\/script>/, '');

const dom = new JSDOM(html, { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://localhost/' });
const { window } = dom;
const doc = window.document;

window.HTMLCanvasElement.prototype.getContext = function (type) {
  if (type === 'webgl2') return makeFakeGL();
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

class FakeAudioContext {
  constructor() { this.state = 'running'; this.currentTime = 0; this.sampleRate = 48000; this.destination = {}; }
  createGain() { return { gain: { value: 1, setValueAtTime() {}, setTargetAtTime() {}, linearRampToValueAtTime() {}, cancelScheduledValues() {} }, connect() {}, disconnect() {} }; }
  createBiquadFilter() { return { type: '', frequency: { value: 0 }, Q: { value: 0 }, gain: { value: 0 }, connect() {}, disconnect() {} }; }
  createDynamicsCompressor() { return { threshold: { value: 0 }, knee: { value: 0 }, ratio: { value: 0 }, attack: { value: 0 }, release: { value: 0 }, connect() {}, disconnect() {} }; }
  createAnalyser() { return { fftSize: 1024, frequencyBinCount: 512, connect() {}, getByteTimeDomainData() {}, getByteFrequencyData() {} }; }
  createBufferSource() { return { buffer: null, loop: false, playbackRate: { value: 1 }, preservesPitch: true, connect() {}, disconnect() {}, start() {}, stop() {}, onended: null }; }
  createMediaStreamSource() { return { connect() {}, disconnect() {} }; }
  createChannelMerger() { return { connect() {} }; }
  createBuffer(ch, len, rate) { const data = Array.from({ length: ch }, () => new Float32Array(len)); return { numberOfChannels: ch, length: len, sampleRate: rate, duration: len / rate, getChannelData: (i) => data[i] }; }
  resume() { return Promise.resolve(); }
  decodeAudioData(_b, ok) { const b = this.createBuffer(2, 48000, 48000); if (ok) ok(b); return Promise.resolve(b); }
}
window.AudioContext = FakeAudioContext;
window.webkitAudioContext = FakeAudioContext;
window.OfflineAudioContext = class extends FakeAudioContext {
  constructor(ch, len, rate) { super(); this.length = len; this.sampleRate = rate; this.numberOfChannels = ch; }
  startRendering() {
    const chans = Array.from({ length: this.numberOfChannels }, () => new Float32Array(this.length));
    return Promise.resolve({ numberOfChannels: this.numberOfChannels, sampleRate: this.sampleRate, length: this.length, getChannelData: (i) => chans[i] });
  }
};

/* IndexedDB stub */
function fakeIDB(w) {
  const stores = new Map();
  const makeDB = () => ({
    objectStoreNames: { contains: (n) => stores.has(n) },
    createObjectStore(name) { stores.set(name, new Map()); return { createIndex() {} }; },
    transaction(name) {
      if (!stores.has(name)) stores.set(name, new Map());
      const data = stores.get(name);
      const reply = (v) => { const r = { onsuccess: null, onerror: null, result: v }; w.setTimeout(() => r.onsuccess && r.onsuccess(), 0); return r; };
      return {
        objectStore: () => ({
          put: (v) => { data.set(v.id, JSON.parse(JSON.stringify(v))); return reply(v.id); },
          get: (k) => reply(data.has(k) ? JSON.parse(JSON.stringify(data.get(k))) : undefined),
          delete: (k) => { data.delete(k); return reply(undefined); },
          getAll: () => reply(Array.from(data.values()).map((v) => JSON.parse(JSON.stringify(v)))),
          count: () => reply(data.size),
        }),
      };
    },
  });
  const db = makeDB();
  return {
    open() {
      const req = { onsuccess: null, onerror: null, onupgradeneeded: null, onblocked: null, result: db };
      w.setTimeout(() => { try { req.onupgradeneeded && req.onupgradeneeded(); } catch (e) { console.error('IDB upgrade', e); } req.onsuccess && req.onsuccess(); }, 0);
      return req;
    },
  };
}
window.indexedDB = fakeIDB(window);

window.requestAnimationFrame = (cb) => window.setTimeout(() => cb(window.performance.now()), 16);
window.cancelAnimationFrame = (id) => window.clearTimeout(id);
window.HTMLMediaElement.prototype.play = () => Promise.resolve();
window.HTMLMediaElement.prototype.pause = () => {};
window.HTMLMediaElement.prototype.load = () => {};

const errors = [];
window.console.error = (...a) => errors.push('console.error: ' + a.join(' '));
window.console.warn = () => {};
window.addEventListener('error', (e) => errors.push('error: ' + (e.message || e.error)));
window.addEventListener('unhandledrejection', (e) => errors.push('rejection: ' + e.reason));

window.eval(read('engine.js'));
window.eval(read('app.js'));

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

await wait(200);

console.log('--- boot probe ---');
console.log('AuraEngine keys:', Object.keys(window.AuraEngine || {}).length);
console.log('AuraCut keys:', Object.keys(window.AuraCut || {}).join(','));
console.log('hub hidden?', doc.querySelector('#view-hub').classList.contains('hidden'));
console.log('editor hidden?', doc.querySelector('#view-editor').classList.contains('hidden'));
console.log('project count text:', (doc.querySelector('#hubEmpty') || {}).textContent?.trim().slice(0, 40));
console.log('buttons found:', doc.querySelectorAll('button').length);
console.log('errors:', errors.length ? errors : 'none');

dom.window.close();
process.exit(0);
