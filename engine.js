/* ══════════════════════════════════════════════════════════════════════════
   AuraCut Engine — WebGL2 compositor, keyframes, transitions, speed ramps,
   text studio renderer and audio mixer.  No dependencies.
   ══════════════════════════════════════════════════════════════════════════ */
(function (global) {
  'use strict';

  /* ────────────────────────────────────────────────────────────────────────
     0. Small utilities
     ──────────────────────────────────────────────────────────────────────── */
  const clamp = (v, a = 0, b = 1) => (v < a ? a : v > b ? b : v);
  const lerp = (a, b, t) => a + (b - a) * t;
  const TAU = Math.PI * 2;
  const uid = (p) => p + '_' + Math.random().toString(36).slice(2, 9);
  const deg2rad = (d) => (d * Math.PI) / 180;

  /* ────────────────────────────────────────────────────────────────────────
     1. Easing — real cubic-bezier solver (Newton + bisection fallback)
     ──────────────────────────────────────────────────────────────────────── */
  const BEZIERS = {
    linear: [0, 0, 1, 1],
    smooth: [0.4, 0, 0.2, 1],
    easeIn: [0.42, 0, 1, 1],
    easeOut: [0, 0, 0.58, 1],
    easeInOut: [0.42, 0, 0.58, 1],
    snap: [0.2, 0.9, 0.3, 1],
    spring: [0.22, 1.35, 0.36, 1],
    back: [0.34, 1.56, 0.64, 1],
    expo: [0.16, 1, 0.3, 1],
  };

  function cubicBezier(x1, y1, x2, y2) {
    if (x1 === y1 && x2 === y2) return (t) => t;
    const cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx;
    const cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by;
    const fx = (t) => ((ax * t + bx) * t + cx) * t;
    const dfx = (t) => (3 * ax * t + 2 * bx) * t + cx;
    return function (x) {
      if (x <= 0) return 0;
      if (x >= 1) return 1;
      let t = x;
      for (let i = 0; i < 6; i++) {
        const err = fx(t) - x;
        if (Math.abs(err) < 1e-5) break;
        const d = dfx(t);
        if (Math.abs(d) < 1e-6) break;
        t -= err / d;
      }
      if (t < 0 || t > 1) {
        let lo = 0, hi = 1;
        t = x;
        for (let i = 0; i < 22; i++) {
          const v = fx(t);
          if (Math.abs(v - x) < 1e-5) break;
          if (v > x) hi = t; else lo = t;
          t = (lo + hi) * 0.5;
        }
      }
      return ((ay * t + by) * t + cy) * t;
    };
  }

  const Easing = {
    curves: BEZIERS,
    fn(name) {
      if (typeof name === 'function') return name;
      if (name === 'bounceOut') {
        return (t) => {
          const n = 7.5625, d = 2.75;
          if (t < 1 / d) return n * t * t;
          if (t < 2 / d) return n * (t -= 1.5 / d) * t + 0.75;
          if (t < 2.5 / d) return n * (t -= 2.25 / d) * t + 0.9375;
          return n * (t -= 2.625 / d) * t + 0.984375;
        };
      }
      const c = BEZIERS[name] || BEZIERS.smooth;
      return cubicBezier(c[0], c[1], c[2], c[3]);
    },
    apply(name, t) {
      return Easing.fn(name)(clamp(t));
    },
  };

  /* ────────────────────────────────────────────────────────────────────────
     2. Keyframe system — diamond keyframes per clip
     Props: x, y, scale, rot, opacity (all animatable)
     ──────────────────────────────────────────────────────────────────────── */
  const KEY_PROPS = ['x', 'y', 'scale', 'rot', 'opacity'];

  const Keyframes = {
    /** create a keyframe at local clip time `t` */
    add(clip, t, props = null) {
      const cur = Keyframes.sample(clip, t);
      const kf = {
        t: Math.max(0, +t.toFixed(4)),
        ease: 'smooth',
        x: cur.x, y: cur.y, scale: cur.scale, rot: cur.rot, opacity: cur.opacity,
      };
      if (props) Object.assign(kf, props);
      clip.keyframes = clip.keyframes || [];
      const existing = clip.keyframes.findIndex((k) => Math.abs(k.t - kf.t) < 0.02);
      if (existing >= 0) clip.keyframes[existing] = kf;
      else clip.keyframes.push(kf);
      clip.keyframes.sort((a, b) => a.t - b.t);
      return kf;
    },
    remove(clip, t) {
      if (!clip.keyframes) return;
      const i = clip.keyframes.findIndex((k) => Math.abs(k.t - t) < 0.03);
      if (i >= 0) clip.keyframes.splice(i, 1);
    },
    nearest(clip, t, tol = 0.12) {
      if (!clip.keyframes) return -1;
      let best = -1, bestD = tol;
      clip.keyframes.forEach((k, i) => {
        const d = Math.abs(k.t - t);
        if (d <= bestD) { best = i; bestD = d; }
      });
      return best;
    },
    /** evaluate interpolated transform for a clip at local time t */
    sample(clip, t) {
      const tr = clip.transform || {};
      const base = {
        x: tr.x || 0, y: tr.y || 0,
        scale: tr.scale == null ? 1 : tr.scale,
        rot: tr.rot || 0,
        opacity: tr.opacity == null ? 1 : tr.opacity,
      };
      const kfs = clip.keyframes;
      if (!kfs || !kfs.length) return base;
      if (kfs.length === 1) {
        const k = kfs[0];
        return { x: k.x, y: k.y, scale: k.scale, rot: k.rot, opacity: k.opacity };
      }
      if (t <= kfs[0].t) {
        const k = kfs[0];
        return { x: k.x, y: k.y, scale: k.scale, rot: k.rot, opacity: k.opacity };
      }
      const last = kfs[kfs.length - 1];
      if (t >= last.t) {
        return { x: last.x, y: last.y, scale: last.scale, rot: last.rot, opacity: last.opacity };
      }
      let a = kfs[0], b = kfs[1];
      for (let i = 0; i < kfs.length - 1; i++) {
        if (t >= kfs[i].t && t <= kfs[i + 1].t) { a = kfs[i]; b = kfs[i + 1]; break; }
      }
      const span = Math.max(1e-4, b.t - a.t);
      const raw = (t - a.t) / span;
      const p = Easing.apply(b.ease || a.ease || 'smooth', raw);
      return {
        x: lerp(a.x, b.x, p),
        y: lerp(a.y, b.y, p),
        scale: lerp(a.scale, b.scale, p),
        rot: lerp(a.rot, b.rot, p),
        opacity: lerp(a.opacity, b.opacity, p),
      };
    },
  };

  /* ────────────────────────────────────────────────────────────────────────
     3. Speed ramps — constant + smooth curves with pitch preservation
     ──────────────────────────────────────────────────────────────────────── */
  const SPEED_PRESETS = {
    none: null,
    montage: { label: 'Montage', points: [{ at: 0, v: 2.4 }, { at: 0.18, v: 1 }, { at: 0.72, v: 1 }, { at: 1, v: 3.2 }] },
    hero: { label: 'Hero Time', points: [{ at: 0, v: 0.45 }, { at: 0.55, v: 0.45 }, { at: 0.78, v: 1.2 }, { at: 1, v: 0.8 }] },
    bullet: { label: 'Bullet', points: [{ at: 0, v: 0.3 }, { at: 0.3, v: 0.3 }, { at: 0.42, v: 4.5 }, { at: 0.82, v: 4.5 }, { at: 1, v: 1 }] },
    jumpcut: { label: 'Jump Cut', points: [{ at: 0, v: 1 }, { at: 0.2, v: 0.4 }, { at: 0.34, v: 2.6 }, { at: 0.55, v: 0.5 }, { at: 0.72, v: 3 }, { at: 1, v: 1 }] },
  };

  const Speed = {
    presets: SPEED_PRESETS,
    /** speed multiplier at normalized position u (0..1) of the timeline clip */
    multiplier(clip, u) {
      if (clip.speedCurve && clip.speedCurve.points && clip.speedCurve.points.length > 1) {
        const pts = clip.speedCurve.points;
        if (u <= pts[0].at) return pts[0].v;
        for (let i = 0; i < pts.length - 1; i++) {
          if (u >= pts[i].at && u <= pts[i + 1].at) {
            const span = Math.max(1e-4, pts[i + 1].at - pts[i].at);
            const k = Easing.apply(clip.speedCurve.ease || 'smooth', (u - pts[i].at) / span);
            return lerp(pts[i].v, pts[i + 1].v, k);
          }
        }
        return pts[pts.length - 1].v;
      }
      return clip.speed || 1;
    },
    /** media time for a given local time inside the clip */
    sourceTime(clip, localT) {
      const dur = Math.max(1e-4, clip.dur);
      if (clip.speedCurve && clip.speedCurve.points) {
        // integrate speed over normalized range in 12 steps
        const steps = 24;
        const u = clamp(localT / dur);
        let sum = 0;
        for (let i = 0; i < steps; i++) {
          const a = (i / steps) * u, b = ((i + 1) / steps) * u;
          sum += (Speed.multiplier(clip, a) + Speed.multiplier(clip, b)) * 0.5 * (b - a);
        }
        const avg = sum / Math.max(1e-4, u);
        return (clip.in || 0) + localT * avg;
      }
      return (clip.in || 0) + localT * (clip.speed || 1);
    },
    /** timeline duration of a clip given in/out and speed (constant only) */
    duration(clipIn, clipOut, speed) {
      return Math.max(0.05, (clipOut - clipIn) / Math.max(0.05, speed || 1));
    },
  };

  /* ────────────────────────────────────────────────────────────────────────
     4. Transitions & clip animations
     ──────────────────────────────────────────────────────────────────────── */
  const TRANSITION_TYPES = [
    { id: 'none', label: 'None' },
    { id: 'dissolve', label: 'Dissolve' },
    { id: 'zoomIn', label: 'Zoom In' },
    { id: 'zoomOut', label: 'Zoom Out' },
    { id: 'slideLeft', label: 'Slide L' },
    { id: 'slideRight', label: 'Slide R' },
    { id: 'whipPan', label: 'Whip Pan' },
    { id: 'flashWhite', label: 'Flash' },
    { id: 'glitch', label: 'Glitch' },
  ];

  const ANIM_TYPES = [
    { id: 'none', label: 'None' },
    { id: 'fade', label: 'Fade' },
    { id: 'pop', label: 'Pop' },
    { id: 'slide', label: 'Slide' },
    { id: 'bounce', label: 'Bounce' },
    { id: 'spin', label: 'Spin' },
  ];

  const Animations = {
    types: ANIM_TYPES,
    /** returns {x,y,scale,rot,opacity} multipliers/additions at local t */
    eval(type, t, dur, phase) {
      const out = { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 };
      if (!type || type === 'none') return out;
      const ease = Easing.fn('expo');
      if (phase === 'in') {
        const p = ease(clamp(t / Math.max(0.05, dur)));
        switch (type) {
          case 'fade': out.opacity = p; break;
          case 'pop': out.scale = lerp(0.62, 1, p); out.opacity = clamp(p * 1.6); break;
          case 'slide': out.x = lerp(-0.55, 0, p); out.opacity = p; break;
          case 'bounce': out.y = lerp(-0.42, 0, Easing.apply('bounceOut', clamp(t / Math.max(0.05, dur)))); out.opacity = clamp(p * 2); break;
          case 'spin': out.rot = lerp(-130, 0, p); out.scale = lerp(0.55, 1, p); out.opacity = p; break;
        }
      } else if (phase === 'out') {
        const p = ease(clamp(t / Math.max(0.05, dur)));
        switch (type) {
          case 'fade': out.opacity = 1 - p; break;
          case 'pop': out.scale = lerp(1, 0.6, p); out.opacity = 1 - p; break;
          case 'slide': out.x = lerp(0, 0.55, p); out.opacity = 1 - p; break;
          case 'bounce': out.y = lerp(0, 0.42, Easing.apply('easeIn', p)); out.opacity = 1 - p * 0.7; break;
          case 'spin': out.rot = lerp(0, 130, p); out.scale = lerp(1, 0.55, p); out.opacity = 1 - p; break;
        }
      }
      return out;
    },
  };

  const Transitions = {
    types: TRANSITION_TYPES,
    /** transform pair for an outgoing / incoming pair at progress p (0..1) */
    frame(type, p) {
      const out = { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 };
      const inn = { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 };
      switch (type) {
        case 'dissolve': {
          out.opacity = 1 - p;
          inn.opacity = p;
          break;
        }
        case 'zoomIn': {
          out.scale = lerp(1, 1.45, p); out.opacity = 1 - p;
          inn.scale = lerp(0.72, 1, p); inn.opacity = p;
          break;
        }
        case 'zoomOut': {
          out.scale = lerp(1, 0.7, p); out.opacity = 1 - p;
          inn.scale = lerp(1.4, 1, p); inn.opacity = p;
          break;
        }
        case 'slideLeft': {
          out.x = lerp(0, -1.02, Easing.apply('expo', p));
          inn.x = lerp(1.02, 0, Easing.apply('expo', p));
          break;
        }
        case 'slideRight': {
          out.x = lerp(0, 1.02, Easing.apply('expo', p));
          inn.x = lerp(-1.02, 0, Easing.apply('expo', p));
          break;
        }
        case 'whipPan': {
          const e = Easing.apply('expo', p);
          out.x = lerp(0, -1.5, e); out.opacity = 1 - p * 0.9;
          inn.x = lerp(1.5, 0, e);
          break;
        }
        case 'flashWhite': {
          out.opacity = p < 0.5 ? 1 : Math.max(0, 1 - (p - 0.5) * 4);
          inn.opacity = p < 0.5 ? Math.max(0, p * 2 - 0.2) : 1;
          break;
        }
        case 'glitch': {
          out.opacity = 1 - p * 0.7;
          inn.opacity = p * 0.95;
          break;
        }
        default: {
          out.opacity = 1;
          inn.opacity = 0;
        }
      }
      return { out, in: inn };
    },
    /** extra post effects during a transition */
    post(type, p) {
      if (type === 'flashWhite') {
        const f = 1 - Math.abs(p - 0.42) * 2.2;
        return { flash: clamp(f), glitch: 0 };
      }
      if (type === 'glitch') {
        const f = Math.sin(p * Math.PI);
        return { flash: f * 0.14, glitch: f };
      }
      if (type === 'whipPan') return { flash: 0, glitch: Math.abs(p - 0.5) < 0.16 ? 0.35 : 0 };
      return { flash: 0, glitch: 0 };
    },
  };

  /* ────────────────────────────────────────────────────────────────────────
     5. Filter presets (10 cinematic looks)
     ──────────────────────────────────────────────────────────────────────── */
  const FILTERS = [
    { id: 'none', label: 'Original', tint: [0, 0, 0, 0], grade: {} },
    { id: 'cinematic', label: 'Cinematic', tint: [0.06, 0.02, 0.14, 0.5], grade: { contrast: 1.12, saturation: 1.06, shadows: 0.18, highlights: -0.12, temp: -0.04 } },
    { id: 'tealorange', label: 'Teal & Orange', tint: [0.1, 0.05, -0.06, 0.6], grade: { contrast: 1.16, saturation: 1.18, temp: 0.1, shadows: 0.1 } },
    { id: 'filmwarm', label: 'Film Warm', tint: { shadows: [0.1, 0.03, -0.02] }, grade: { contrast: 1.06, saturation: 0.96, temp: 0.14, brightness: 0.02 } },
    { id: 'noir', label: 'Mono Noir', grade: { saturation: 0, contrast: 1.3, brightness: -0.02 } },
    { id: 'retro76', label: 'Retro 76', tint: { shadows: [0.09, 0.05, 0.02] }, grade: { contrast: 0.9, saturation: 0.85, brightness: 0.05, highlights: 0.08 } },
    { id: 'cyberpunk', label: 'Cyberpunk', tint: [0.14, -0.04, 0.16, 0.55], grade: { contrast: 1.2, saturation: 1.4, temp: -0.12, shadows: -0.04 } },
    { id: 'vivid', label: 'Vivid Pop', grade: { contrast: 1.14, saturation: 1.45, brightness: 0.02 } },
    { id: 'matte', label: 'Fade Matte', tint: [0.04, 0.05, 0.07, 0.7], grade: { contrast: 0.86, saturation: 0.9, brightness: 0.06, shadows: 0.22 } },
    { id: 'nordic', label: 'Nordic Cool', tint: [0.02, 0.05, 0.13, 0.6], grade: { contrast: 1.08, saturation: 0.82, temp: -0.16, highlights: 0.06 } },
  ];
  const FILTER_INDEX = Object.fromEntries(FILTERS.map((f, i) => [f.id, i]));

  const DEFAULT_GRADE = {
    brightness: 0, contrast: 1, saturation: 1, exposure: 0,
    highlights: 0, shadows: 0, temp: 0, tint: 0, sharpen: 0, vignette: 0,
  };

  function resolveGrade(filter) {
    const g = Object.assign({}, DEFAULT_GRADE);
    const presetIdx = FILTER_INDEX[(filter && filter.preset) || 'none'] || 0;
    const preset = FILTERS[presetIdx];
    const intensity = filter && typeof filter.intensity === 'number' ? clamp(filter.intensity) : 1;
    const pg = preset.grade || {};
    Object.keys(pg).forEach((k) => {
      const base = DEFAULT_GRADE[k] == null ? 0 : DEFAULT_GRADE[k];
      g[k] = base + (pg[k] - base) * intensity;
    });
    if (filter) {
      ['brightness', 'contrast', 'saturation', 'exposure', 'highlights', 'shadows', 'temp', 'tint', 'sharpen', 'vignette'].forEach((k) => {
        if (typeof filter[k] === 'number' && filter[k] !== DEFAULT_GRADE[k]) g[k] = filter[k];
      });
    }
    return { g, presetIdx };
  }

  /* ────────────────────────────────────────────────────────────────────────
     6. WebGL2 compositor
     ──────────────────────────────────────────────────────────────────────── */
  const VERT_SRC = `#version 300 es
  precision highp float;
  in vec2 aPos;
  uniform mat3 uMat;
  out vec2 vUv;
  void main(){
    vUv = aPos * 0.5 + 0.5;
    vec3 p = uMat * vec3(aPos, 1.0);
    gl_Position = vec4(p.xy, 0.0, 1.0);
  }`;

  const LAYER_FRAG = `#version 300 es
  precision highp float;
  in vec2 vUv;
  out vec4 outColor;

  uniform sampler2D uTex;
  uniform vec4  uUv;          // xy = offset, zw = scale (negative height flips)
  uniform vec2  uSize;        // render target size in px
  uniform float uOpacity;
  uniform int   uFilter;      // preset index (0 = original)
  uniform float uBrightness, uContrast, uSaturation, uExposure;
  uniform float uHighlights, uShadows, uTemp, uTint, uSharpen, uVignette;
  uniform int   uChroma;
  uniform vec3  uKey;
  uniform float uSimilarity, uSmooth;
  uniform float uGlitch;
  uniform float uSeed;
  uniform int   uPremul;

  const vec3 LW = vec3(0.2126, 0.7152, 0.0722);

  vec3 grade(vec3 c){
    c = max(c, 0.0);

    // exposure (linear light)
    c *= pow(2.0, uExposure);

    // brightness
    c += uBrightness;

    // contrast around 0.5
    c = (c - 0.5) * uContrast + 0.5;

    // saturation
    float l = dot(c, LW);
    c = mix(vec3(l), c, uSaturation);

    // temperature / tint
    c.r += uTemp * 0.14;
    c.b -= uTemp * 0.14;
    c.g += uTint * 0.1;

    // highlights / shadows
    float lum = dot(c, LW);
    float hiW = smoothstep(0.55, 1.0, lum);
    float loW = 1.0 - smoothstep(0.0, 0.45, lum);
    c += uHighlights * 0.35 * hiW;
    c += uShadows * 0.35 * loW;

    // preset curve tweak
    if (uFilter == 4) {          // noir
      float g = dot(c, LW);
      c = vec3(g);
    } else if (uFilter == 5) {   // retro 76 faded blacks
      c = c * 0.94 + 0.055;
      c.b *= 1.03;
    } else if (uFilter == 8) {   // matte lift
      c = mix(c, vec3(0.10, 0.11, 0.14), 0.14);
    } else if (uFilter == 3) {   // film warm lift
      c = c * 1.02 + vec3(0.012, 0.004, -0.004);
    } else if (uFilter == 2) {   // teal & orange split tone
      float g2 = dot(c, LW);
      c += mix(vec3(-0.02, 0.01, 0.05), vec3(0.05, 0.02, -0.03), smoothstep(0.2, 0.85, g2));
    } else if (uFilter == 6) {   // cyberpunk split
      float g3 = dot(c, LW);
      c += mix(vec3(0.03, -0.02, 0.09), vec3(0.02, 0.05, -0.03), g3);
    }

    return clamp(c, 0.0, 1.0);
  }

  vec3 sharpen(vec3 base, vec2 uv){
    if (uSharpen <= 0.001) return base;
    vec2 px = 1.0 / uSize;
    vec3 n = texture(uTex, uUv.xy + uUv.zw * clamp(uv + vec2(0.0, px.y * 1.6), 0.0, 1.0)).rgb;
    vec3 s = texture(uTex, uUv.xy + uUv.zw * clamp(uv - vec2(0.0, px.y * 1.6), 0.0, 1.0)).rgb;
    vec3 e = texture(uTex, uUv.xy + uUv.zw * clamp(uv + vec2(px.x * 1.6, 0.0), 0.0, 1.0)).rgb;
    vec3 w = texture(uTex, uUv.xy + uUv.zw * clamp(uv - vec2(px.x * 1.6, 0.0), 0.0, 1.0)).rgb;
    vec3 hp = base * 4.0 - n - s - e - w;
    return base + hp * uSharpen * 0.6;
  }

  float chromaMask(vec3 c){
    vec3 kc = uKey;
    float d = distance(c, kc);
    float t = smoothstep(uSimilarity, uSimilarity + max(0.001, uSmooth), d);
    return t;
  }

  void main(){
    vec2 uv = vUv;
    if (uGlitch > 0.001) {
      float band = floor(uv.y * 34.0 + uSeed * 7.0);
      float rnd = fract(sin(band * 91.7 + uSeed * 37.1) * 43758.5453);
      uv.x += (rnd - 0.5) * 0.075 * uGlitch * step(0.62, rnd);
      uv.y += (rnd - 0.5) * 0.005 * uGlitch;
    }
    vec2 tuv = uUv.xy + uUv.zw * uv;
    vec4 src = texture(uTex, tuv);

    if (uPremul == 0 && src.a < 0.002) { outColor = vec4(0.0); return; }

    vec3 c = src.rgb;
    if (uChroma == 1) {
      float m = chromaMask(c);
      if (m < 0.02) { outColor = vec4(0.0); return; }
      src.a *= m;
      float spill = clamp((c.g - max(c.r, c.b)) * 1.4, 0.0, 1.0);
      c.g -= spill * 0.55;
    }

    c = grade(c);
    c = sharpen(c, uv);

    if (uVignette > 0.001) {
      vec2 d = uv - 0.5;
      float v = 1.0 - dot(d, d) * (1.35 * uVignette);
      c *= clamp(v, 0.0, 1.0);
    }

    float a = src.a * uOpacity;
    if (a <= 0.001) { outColor = vec4(0.0); return; }
    outColor = vec4(clamp(c, 0.0, 1.0), clamp(a, 0.0, 1.0));
  }`;

  const BLEND_FRAG = `#version 300 es
  precision highp float;
  in vec2 vUv;
  out vec4 outColor;
  uniform sampler2D uBase;
  uniform sampler2D uLayer;
  uniform int uMode;
  uniform float uAlpha;

  vec3 blendOverlay(vec3 b, vec3 s){
    return mix(2.0 * b * s, 1.0 - 2.0 * (1.0 - b) * (1.0 - s), step(0.5, b));
  }

  void main(){
    vec4 B = texture(uBase, vUv);
    vec4 L = texture(uLayer, vUv);
    float a = clamp(L.a * uAlpha, 0.0, 1.0);

    vec3 s = L.rgb;
    vec3 mixed;
    if (uMode == 1)      mixed = B.rgb * s;
    else if (uMode == 2) mixed = 1.0 - (1.0 - B.rgb) * (1.0 - s);
    else if (uMode == 3) mixed = blendOverlay(B.rgb, s);
    else                 mixed = s;

    outColor = vec4(mix(B.rgb, mixed, a), 1.0);
  }`;

  const FILL_FRAG = `#version 300 es
  precision highp float;
  in vec2 vUv;
  out vec4 outColor;
  uniform vec4 uColor;
  void main(){ outColor = uColor; }`;

  const BLEND_MODES = { normal: 0, multiply: 1, screen: 2, overlay: 3 };

  function compile(gl, type, src) {
    const sh = gl.createShader(type);
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      const log = gl.getShaderInfoLog(sh);
      gl.deleteShader(sh);
      throw new Error('Shader compile failed: ' + log);
    }
    return sh;
  }

  function program(gl, vs, fs) {
    const p = gl.createProgram();
    const v = compile(gl, gl.VERTEX_SHADER, vs);
    const f = compile(gl, gl.FRAGMENT_SHADER, fs);
    gl.attachShader(p, v);
    gl.attachShader(p, f);
    gl.linkProgram(p);
    gl.deleteShader(v);
    gl.deleteShader(f);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) {
      throw new Error('Program link failed: ' + gl.getProgramInfoLog(p));
    }
    return p;
  }

  class Compositor {
    constructor(canvas) {
      this.canvas = canvas;
      const gl = canvas.getContext('webgl2', {
        alpha: false, antialias: false, depth: false, stencil: false,
        premultipliedAlpha: false, preserveDrawingBuffer: false,
        powerPreference: 'high-performance',
        desynchronized: true,
      });
      if (!gl) throw new Error('WebGL2 unavailable');
      this.gl = gl;
      this.width = canvas.width || 720;
      this.height = canvas.height || 1280;
      this._init();
    }

    _init() {
      const gl = this.gl;
      this.progLayer = program(gl, VERT_SRC, LAYER_FRAG);
      this.progBlend = program(gl, VERT_SRC, BLEND_FRAG);
      this.progFill = program(gl, VERT_SRC, FILL_FRAG);

      this.uL = this._uniforms(this.progLayer, [
        'uMat', 'uTex', 'uUv', 'uSize', 'uOpacity', 'uFilter', 'uBrightness', 'uContrast',
        'uSaturation', 'uExposure', 'uHighlights', 'uShadows', 'uTemp', 'uTint', 'uSharpen',
        'uVignette', 'uChroma', 'uKey', 'uSimilarity', 'uSmooth', 'uGlitch', 'uSeed', 'uPremul',
      ]);
      this.uB = this._uniforms(this.progBlend, ['uMat', 'uBase', 'uLayer', 'uMode', 'uAlpha']);
      this.uF = this._uniforms(this.progFill, ['uMat', 'uColor']);

      // full-screen triangle-strip quad
      this.quad = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, this.quad);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);

      this.identity = new Float32Array([1, 0, 0, 0, 1, 0, 0, 0, 1]);
      this._makeTargets();
    }

    _uniforms(prog, names) {
      const out = {};
      names.forEach((n) => (out[n] = this.gl.getUniformLocation(prog, n)));
      return out;
    }

    _makeTargets() {
      const gl = this.gl;
      this.targets = [];
      for (let i = 0; i < 3; i++) {
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, this.width, this.height, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        const fbo = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        this.targets.push({ tex, fbo });
      }
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      this.baseIdx = 0;
      this.layerIdx = 1;
      this.tmpIdx = 2;
    }

    resize(w, h) {
      w = Math.max(2, Math.round(w));
      h = Math.max(2, Math.round(h));
      if (w === this.width && h === this.height) return;
      this.width = w;
      this.height = h;
      this.canvas.width = w;
      this.canvas.height = h;
      const gl = this.gl;
      this.targets.forEach((t) => {
        gl.bindTexture(gl.TEXTURE_2D, t.tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      });
    }

    _bindQuad(prog) {
      const gl = this.gl;
      gl.useProgram(prog);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.quad);
      const loc = gl.getAttribLocation(prog, 'aPos');
      gl.enableVertexAttribArray(loc);
      gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    }

    /** build a mat3 mapping unit quad (-1..1) to pixel-space rect + rotation, then clip space */
    _mat3(cx, cy, w, h, rotRad) {
      const gl = this.gl;
      const c = Math.cos(rotRad), s = Math.sin(rotRad);
      const sx = w * 0.5, sy = h * 0.5;
      // local -> px offset
      const a = (c * sx) / (this.width * 0.5);
      const b = (-s * sy) / (this.height * 0.5);
      const cc = (s * sx) / (this.width * 0.5);
      const d = (c * sy) / (this.height * 0.5);
      const tx = ((cx - this.width * 0.5) / (this.width * 0.5));
      const ty = (-(cy - this.height * 0.5) / (this.height * 0.5));
      return new Float32Array([a, b, 0, cc, d, 0, tx, ty, 1]);
    }

    _drawLayer(layer) {
      const gl = this.gl;
      const u = this.uL;
      const prog = this.progLayer;
      this._bindQuad(prog);

      const target = this.targets[this.layerIdx];
      gl.bindFramebuffer(gl.FRAMEBUFFER, target.fbo);
      gl.viewport(0, 0, this.width, this.height);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.disable(gl.BLEND);

      gl.uniformMatrix3fv(u.uMat, false, layer.matrix || this.identity);

      // texture
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, layer.texture || this._blankTex());
      gl.uniform1i(u.uTex, 0);
      gl.uniform4fv(u.uUv, layer.uv || [0, 1, 1, -1]);
      gl.uniform2f(u.uSize, this.width, this.height);
      gl.uniform1f(u.uOpacity, layer.opacity == null ? 1 : layer.opacity);

      const { g, presetIdx } = resolveGrade(layer.filter);
      gl.uniform1i(u.uFilter, presetIdx);
      gl.uniform1f(u.uBrightness, g.brightness);
      gl.uniform1f(u.uContrast, g.contrast);
      gl.uniform1f(u.uSaturation, g.saturation);
      gl.uniform1f(u.uExposure, g.exposure);
      gl.uniform1f(u.uHighlights, g.highlights);
      gl.uniform1f(u.uShadows, g.shadows);
      gl.uniform1f(u.uTemp, g.temp);
      gl.uniform1f(u.uTint, g.tint);
      gl.uniform1f(u.uSharpen, g.sharpen);
      gl.uniform1f(u.uVignette, g.vignette);

      const ch = layer.chroma;
      gl.uniform1i(u.uChroma, ch && ch.enabled ? 1 : 0);
      gl.uniform3fv(u.uKey, ch && ch.color ? ch.color : [0, 1, 0]);
      gl.uniform1f(u.uSimilarity, ch ? ch.similarity == null ? 0.32 : ch.similarity : 0.32);
      gl.uniform1f(u.uSmooth, ch ? ch.smooth == null ? 0.1 : ch.smooth : 0.1);
      gl.uniform1f(u.uGlitch, layer.glitch || 0);
      gl.uniform1f(u.uSeed, (layer.seed || 0) % 100);
      gl.uniform1i(u.uPremul, 0);

      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }

    _blankTex() {
      if (!this._blank) {
        const gl = this.gl;
        this._blank = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, this._blank);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([0, 0, 0, 0]));
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      }
      return this._blank;
    }

    _blend(mode, alpha) {
      const gl = this.gl;
      const u = this.uB;
      this._bindQuad(this.progBlend);
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.targets[this.tmpIdx].fbo);
      gl.viewport(0, 0, this.width, this.height);
      gl.disable(gl.BLEND);
      gl.uniformMatrix3fv(u.uMat, false, this.identity);

      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.targets[this.baseIdx].tex);
      gl.uniform1i(u.uBase, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.targets[this.layerIdx].tex);
      gl.uniform1i(u.uLayer, 1);
      gl.uniform1i(u.uMode, mode | 0);
      gl.uniform1f(u.uAlpha, alpha);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.activeTexture(gl.TEXTURE0);

      const b = this.baseIdx;
      this.baseIdx = this.tmpIdx;
      this.tmpIdx = b;
    }

    _fill(color) {
      const gl = this.gl;
      const u = this.uF;
      this._bindQuad(this.progFill);
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.targets[this.tmpIdx].fbo);
      gl.viewport(0, 0, this.width, this.height);
      gl.disable(gl.BLEND);
      gl.uniformMatrix3fv(u.uMat, false, this.identity);
      gl.uniform4fv(u.uColor, color);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      const b = this.baseIdx;
      this.baseIdx = this.tmpIdx;
      this.tmpIdx = b;
    }

    present() {
      const gl = this.gl;
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, this.width, this.height);
      gl.clearColor(0, 0, 0, 1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      // blit base -> screen through blend program in "replace" mode
      const u = this.uB;
      this._bindQuad(this.progBlend);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.targets[this.baseIdx].tex);
      gl.uniform1i(u.uBase, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.targets[this.baseIdx].tex);
      gl.uniform1i(u.uLayer, 1);
      gl.uniform1i(u.uMode, 0);
      gl.uniform1f(u.uAlpha, 0);
      gl.uniformMatrix3fv(u.uMat, false, this.identity);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.activeTexture(gl.TEXTURE0);
    }

    dispose() {
      const gl = this.gl;
      this.targets.forEach((t) => { gl.deleteTexture(t.tex); gl.deleteFramebuffer(t.fbo); });
      [this.progLayer, this.progBlend, this.progFill].forEach((p) => gl.deleteProgram(p));
    }
  }

  /**
   * Render a frame.
   * scene = {
   *   layers: [{ texture, matrix, uv, opacity, filter, chroma, blend, glitch, seed }],
   *   flash: 0..1
   * }
   */
  Compositor.prototype.render = function (scene) {
    const gl = this.gl;
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.targets[this.baseIdx].fbo);
    gl.viewport(0, 0, this.width, this.height);
    gl.clearColor(0, 0, 0, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);

    const layers = scene.layers || [];
    for (let i = 0; i < layers.length; i++) {
      const layer = layers[i];
      const alpha = layer.opacity == null ? 1 : layer.opacity;
      if (alpha <= 0.001) continue;
      this._drawLayer(layer);
      this._blend(BLEND_MODES[layer.blend] || 0, alpha);
    }

    if (scene.flash > 0.002) {
      // white flash over the accumulated frame
      const u = this.uB;
      this._bindQuad(this.progBlend);
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.targets[this.tmpIdx].fbo);
      gl.viewport(0, 0, this.width, this.height);
      gl.disable(gl.BLEND);
      gl.uniformMatrix3fv(u.uMat, false, this.identity);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.targets[this.baseIdx].tex);
      gl.uniform1i(u.uBase, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this._whiteTex());
      gl.uniform1i(u.uLayer, 1);
      gl.uniform1i(u.uMode, 0);
      gl.uniform1f(u.uAlpha, clamp(scene.flash));
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.activeTexture(gl.TEXTURE0);
      const b = this.baseIdx;
      this.baseIdx = this.tmpIdx;
      this.tmpIdx = b;
    }

    this.present();
  };

  Compositor.prototype._whiteTex = function () {
    if (this.__white) return this.__white;
    const gl = this.gl;
    const t = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255, 255]));
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    this.__white = t;
    return t;
  };

  /* ────────────────────────────────────────────────────────────────────────
     7. Texture cache — uploads decoded media straight to the GPU
     ──────────────────────────────────────────────────────────────────────── */
  class TextureCache {
    constructor(gl) {
      this.gl = gl;
      this.map = new WeakMap();
      this.pool = [];
    }
    get(source) {
      if (!source) return null;
      let entry = this.map.get(source);
      if (!entry) {
        const gl = this.gl;
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        entry = { tex, w: 0, h: 0, last: 0, key: '' };
        this.map.set(source, entry);
      }
      const gl = this.gl;
      const w = source.videoWidth || source.naturalWidth || source.width;
      const h = source.videoHeight || source.naturalHeight || source.height;
      if (!w || !h) return entry;
      // avoid re-upload for paused video / still image
      const key = (source.currentTime || 0).toFixed(3) + ':' + w + 'x' + h;
      if (entry.key !== key) {
        gl.bindTexture(gl.TEXTURE_2D, entry.tex);
        try {
          gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
          gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
          entry.w = w; entry.h = h;
          entry.key = key;
        } catch (e) { /* source not ready */ }
      }
      return entry;
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     8. Text Studio — 2D canvas text/caption/sticker renderer
     ──────────────────────────────────────────────────────────────────────── */
  const TEXT_FONTS = [
    { id: 'sans', label: 'Sans', stack: '-apple-system, "SF Pro Display", Inter, "Helvetica Neue", Arial, sans-serif' },
    { id: 'serif', label: 'Serif', stack: 'Georgia, "Times New Roman", serif' },
    { id: 'rounded', label: 'Rounded', stack: 'ui-rounded, "SF Pro Rounded", "Segoe UI", system-ui, sans-serif' },
    { id: 'mono', label: 'Mono', stack: 'ui-monospace, "SF Mono", Menlo, monospace' },
    { id: 'condensed', label: 'Condensed', stack: '"Helvetica Neue", "Arial Narrow", sans-serif' },
    { id: 'display', label: 'Display', stack: '"Avenir Next", "Futura", "Trebuchet MS", sans-serif' },
  ];

  const TEXT_ANIMS = [
    { id: 'none', label: 'None' },
    { id: 'typewriter', label: 'Typewriter' },
    { id: 'bouncePop', label: 'Bounce Pop' },
    { id: 'karaoke', label: 'Karaoke' },
    { id: 'wave', label: 'Wave' },
  ];

  function fontStack(id) {
    const f = TEXT_FONTS.find((x) => x.id === id) || TEXT_FONTS[0];
    return f.stack;
  }

  function roundRect(ctx, x, y, w, h, r) {
    const rr = Math.min(r, w * 0.5, h * 0.5);
    ctx.beginPath();
    ctx.moveTo(x + rr, y);
    ctx.arcTo(x + w, y, x + w, y + h, rr);
    ctx.arcTo(x + w, y + h, x, y + h, rr);
    ctx.arcTo(x, y + h, x, y, rr);
    ctx.arcTo(x, y, x + w, y, rr);
    ctx.closePath();
  }

  class TextRenderer {
    constructor(canvas) {
      this.canvas = canvas;
      this.ctx = canvas.getContext('2d');
    }

    resize(w, h) {
      if (this.canvas.width !== w || this.canvas.height !== h) {
        this.canvas.width = w;
        this.canvas.height = h;
      }
    }

    clear() {
      this.ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
    }

    /**
     * draw a list of text clips active at `t` (timeline seconds)
     * clip.text holds the style; clip.transform/keyframes hold placement
     */
    render(clips, t) {
      this.clear();
      const ctx = this.ctx;
      const W = this.canvas.width, H = this.canvas.height;
      for (const clip of clips) {
        const local = t - clip.start;
        if (local < -0.001 || local > clip.dur + 0.001) continue;
        this._drawClip(ctx, clip, local, W, H);
      }
    }

    _drawClip(ctx, clip, local, W, H) {
      const style = clip.text || {};
      const kf = Keyframes.sample(clip, local);
      if ((kf.opacity == null ? 1 : kf.opacity) <= 0.004) return;

      const baseSize = (style.size || 0.062) * H;
      const alpha = clamp(kf.opacity == null ? 1 : kf.opacity) * (style.opacity == null ? 1 : style.opacity);
      const content = style.content == null ? '' : String(style.content);
      if (!content) return;

      const lines = content.split('\n');
      const weight = style.weight || 700;
      const stack = fontStack(style.font);
      const letter = (style.letterSpacing || 0) * baseSize;
      const lineH = baseSize * (style.lineHeight || 1.22);
      const align = style.align || 'center';

      ctx.save();
      ctx.globalAlpha = alpha;
      ctx.translate(W * 0.5 + (kf.x || 0) * W, H * 0.5 + (kf.y || 0) * H);
      if (kf.rot) ctx.rotate(deg2rad(kf.rot));
      const sc = kf.scale == null ? 1 : kf.scale;
      let animScale = 1;
      if (style.anim === 'bouncePop') {
        const p = Easing.apply('back', clamp(local / 0.5));
        animScale = 0.6 + 0.4 * p + Math.sin(clamp(local / 0.5) * Math.PI) * 0.06;
      }
      ctx.scale(sc * animScale, sc * animScale);

      // typewriter
      let revealed = Infinity;
      if (style.anim === 'typewriter') {
        const speed = style.animSpeed || 26; // chars / second
        revealed = Math.max(0, Math.floor(local * speed));
      }

      ctx.font = `${weight} ${baseSize}px ${stack}`;
      ctx.textBaseline = 'middle';
      ctx.textAlign = align === 'left' ? 'left' : align === 'right' ? 'right' : 'center';

      const measured = lines.map((ln) => ctx.measureText(ln).width + Math.max(0, ln.length - 1) * letter);
      const maxW = Math.max(...measured, baseSize * 0.6);
      const totalH = lineH * lines.length;
      const padX = (style.pill && style.pill.padX ? style.pill.padX : 0.55) * baseSize;
      const padY = (style.pill && style.pill.padY ? style.pill.padY : 0.26) * baseSize;

      // pill background
      if (style.pill && style.pill.enabled) {
        ctx.save();
        ctx.fillStyle = style.pill.color || 'rgba(0,0,0,0.55)';
        roundRect(ctx, -maxW * 0.5 - padX, -totalH * 0.5 - padY, maxW + padX * 2, totalH + padY * 2, (style.pill.radius || 0.5) * baseSize);
        ctx.fill();
        ctx.restore();
      }

      // outline / glow / shadow setup
      const outlineW = (style.outline && style.outline.width ? style.outline.width : 0) * baseSize;
      const shadow = style.shadow || {};
      if (style.glow && style.glow.size > 0) {
        ctx.shadowColor = style.glow.color || 'rgba(0,229,255,0.9)';
        ctx.shadowBlur = style.glow.size * baseSize;
      } else if (shadow.blur > 0) {
        ctx.shadowColor = shadow.color || 'rgba(0,0,0,0.6)';
        ctx.shadowBlur = shadow.blur * baseSize;
        ctx.shadowOffsetX = (shadow.x || 0) * baseSize;
        ctx.shadowOffsetY = (shadow.y || 0.02) * baseSize;
      }

      const startY = -totalH * 0.5 + lineH * 0.5;

      if (style.curve && Math.abs(style.curve) > 0.01) {
        this._drawCurved(ctx, lines, style, baseSize, letter, outlineW, revealed, local);
      } else {
        let charIndex = 0;
        lines.forEach((line, li) => {
          const y = startY + li * lineH;
          const lineY = style.anim === 'wave'
            ? y + Math.sin(local * 4 + li * 0.6) * baseSize * 0.08
            : y;
          const visible = line.slice(0, Math.max(0, revealed - charIndex));
          const lineAlpha = style.anim === 'typewriter' && revealed < charIndex ? 0 : 1;
          charIndex += line.length;

          if (!visible || !lineAlpha) return;
          this._paintLine(ctx, visible, 0, lineY, style, baseSize, letter, outlineW, local, revealed - charIndex + visible.length);
        });
      }

      ctx.restore();
    }

    _paintLine(ctx, text, x, y, style, baseSize, letter, outlineW, local, revealedChars) {
      const align = style.align || 'center';
      const totalW = ctx.measureText(text).width + Math.max(0, text.length - 1) * letter;
      let startX = x;
      if (align === 'center') startX = x - totalW * 0.5;
      else if (align === 'right') startX = x - totalW;

      // per-char placement (letter spacing + optional wave)
      const draw = (fill) => {
        let cx = startX;
        for (let i = 0; i < text.length; i++) {
          const ch = text[i];
          const cw = ctx.measureText(ch).width;
          const isHighlight = style.anim === 'karaoke' && i < revealedChars;
          const wy = style.anim === 'wave' ? Math.sin(local * 5.5 + i * 0.55) * baseSize * 0.085 : 0;
          if (fill) {
            if (style.anim === 'karaoke') {
              ctx.fillStyle = isHighlight ? (style.highlight || '#00e5ff') : (style.color || '#ffffff');
            } else {
              ctx.fillStyle = style.color || '#ffffff';
            }
          }
          if (outlineW > 0 && !fill) {
            ctx.strokeStyle = (style.outline && style.outline.color) || '#000000';
            ctx.lineWidth = outlineW * 2;
            ctx.strokeText(ch, cx, y + wy);
          } else if (fill) {
            ctx.fillText(ch, cx, y + wy);
          }
          cx += cw + letter;
        }
      };
      if (outlineW > 0) draw(false);
      draw(true);
    }

    _drawCurved(ctx, lines, style, baseSize, letter, outlineW, revealed, local) {
      const text = lines.join(' ');
      const radius = baseSize * 6 / Math.max(0.12, Math.abs(style.curve));
      const dir = style.curve >= 0 ? 1 : -1;
      const chars = text.split('');
      const widths = chars.map((c) => ctx.measureText(c).width + letter);
      const total = widths.reduce((a, b) => a + b, 0);
      let angle = -total / radius / 2;

      ctx.save();
      if (style.curve < 0) ctx.scale(1, -1);
      for (let i = 0; i < chars.length; i++) {
        if (i > revealed) break;
        const cw = widths[i];
        const a = angle + cw / radius / 2;
        const px = Math.sin(a) * radius;
        const py = -Math.cos(a) * radius + radius;
        ctx.save();
        ctx.translate(px, py);
        ctx.rotate(a * dir);
        if (outlineW > 0) {
          ctx.strokeStyle = (style.outline && style.outline.color) || '#000';
          ctx.lineWidth = outlineW * 2;
          ctx.strokeText(chars[i], 0, 0);
        }
        ctx.fillStyle = style.color || '#fff';
        ctx.fillText(chars[i], 0, 0);
        ctx.restore();
        angle += cw / radius;
      }
      ctx.restore();
    }

    /** measure the on-screen bounding box of a text clip (for the gizmo) */
    bounds(clip, local, W, H) {
      const style = clip.text || {};
      const baseSize = (style.size || 0.062) * H;
      const ctx = this.ctx;
      ctx.save();
      ctx.font = `${style.weight || 700} ${baseSize}px ${fontStack(style.font)}`;
      const lines = String(style.content || '').split('\n');
      const letter = (style.letterSpacing || 0) * baseSize;
      let maxW = 0;
      lines.forEach((l) => { maxW = Math.max(maxW, ctx.measureText(l).width + Math.max(0, l.length - 1) * letter); });
      ctx.restore();
      const kf = Keyframes.sample(clip, local);
      const padX = style.pill && style.pill.enabled ? (style.pill.padX || 0.55) * baseSize * 2 : 0;
      const padY = style.pill && style.pill.enabled ? (style.pill.padY || 0.26) * baseSize * 2 : 0;
      const w = (maxW + padX) * (kf.scale || 1);
      const h = (baseSize * (style.lineHeight || 1.22) * lines.length + padY) * (kf.scale || 1);
      return {
        cx: W * 0.5 + (kf.x || 0) * W,
        cy: H * 0.5 + (kf.y || 0) * H,
        w, h, rot: kf.rot || 0,
      };
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     9. Scene builder — resolves the document into a render plan
     ──────────────────────────────────────────────────────────────────────── */
  class SceneBuilder {
    constructor(opts = {}) {
      this.W = opts.width || 720;
      this.H = opts.height || 1280;
      this.textures = opts.textures;
      this.getSource = opts.getSource || (() => null);
      this.getMedia = opts.getMedia || (() => null);
    }

    setSize(w, h) { this.W = w; this.H = h; }

    /** main-track clip visible at t */
    _mainAt(doc, t) {
      const clips = doc.tracks.main || [];
      for (const c of clips) if (t >= c.start && t < c.start + c.dur) return c;
      return null;
    }

    _active(clips, t) {
      return clips.filter((c) => t >= c.start - 0.0001 && t < c.start + c.dur + 0.0001);
    }

    /**
     * Resolve a transition straddling the cut it belongs to.
     * The window is centred on the boundary and spans the full transition
     * duration, so `p` runs 0 → 1 across both halves.
     */
    _transitionAt(clips, t) {
      for (let i = 0; i < clips.length; i++) {
        const a = clips[i];
        const tr = a.transitionOut;
        if (!tr || !tr.type || tr.type === 'none' || !(tr.duration > 0.02)) continue;

        const cut = a.start + a.dur;
        const half = tr.duration * 0.5;
        if (t < cut - half || t > cut + half) continue;

        const b = clips.find((c) => c !== a && Math.abs(c.start - cut) < 0.02) || null;
        return { a, b, tr, p: clamp((t - (cut - half)) / tr.duration) };
      }
      return null;
    }

    /** compute the transform matrix for a layer */
    _matrixFor(clip, local, kf, fit, srcW, srcH) {
      const W = this.W, H = this.H;
      const sScale = srcW && srcH ? (fit === 'contain' ? Math.min(W / srcW, H / srcH) : Math.max(W / srcW, H / srcH)) : 1;
      const w = (srcW || W) * sScale * (kf.scale == null ? 1 : kf.scale);
      const h = (srcH || H) * sScale * (kf.scale == null ? 1 : kf.scale);
      const cx = W * 0.5 + (kf.x || 0) * W;
      const cy = H * 0.5 + (kf.y || 0) * H;
      return this._mat3(cx, cy, w, h, deg2rad(kf.rot || 0));
    }

    _mat3(cx, cy, w, h, rot) {
      const W = this.W, H = this.H;
      const c = Math.cos(rot), s = Math.sin(rot);
      const sx = w * 0.5, sy = h * 0.5;
      const a = (c * sx) / (W * 0.5);
      const b = (-s * sy) / (H * 0.5);
      const cc = (s * sx) / (W * 0.5);
      const d = (c * sy) / (H * 0.5);
      const tx = (cx - W * 0.5) / (W * 0.5);
      const ty = -(cy - H * 0.5) / (H * 0.5);
      return new Float32Array([a, b, 0, cc, d, 0, tx, ty, 1]);
    }

    /** returns layers + flash for the compositing pass */
    build(doc, t) {
      const layers = [];
      let flash = 0;

      // ── main track (with transitions) ──
      // A transition straddles the cut, so it must be resolved before picking
      // the active clip: past the cut the incoming clip is the one `_mainAt`
      // returns, yet the outgoing clip still has to fade out over that half.
      const mainClips = doc.tracks.main || [];
      const bridge = this._transitionAt(mainClips, t);

      if (bridge) {
        const { a, b, tr, p } = bridge;
        const f = Transitions.frame(tr.type, p);
        const post = Transitions.post(tr.type, p);
        flash = Math.max(flash, post.flash);

        const outLayer = this._videoLayer(a, clamp(t - a.start, 0, a.dur), 1, 'cover', f.out, post.glitch);
        if (outLayer) layers.push(outLayer);

        if (b) {
          const inLayer = this._videoLayer(b, clamp(t - b.start, 0, b.dur), 1, 'cover', f.in, post.glitch);
          if (inLayer) layers.push(inLayer);
        }
      } else {
        const main = this._mainAt(doc, t);
        if (main) {
          const layer = this._videoLayer(main, t - main.start, 1, 'cover');
          if (layer) layers.push(layer);
        }
      }

      // ── overlay / PIP ──
      const overlays = this._active(doc.tracks.overlay || [], t);
      overlays.forEach((c) => {
        const local = t - c.start;
        const l = this._videoLayer(c, local, null, 'contain');
        if (l) {
          l.blend = c.blend || 'normal';
          layers.push(l);
        }
      });

      return { layers, flash: clamp(flash) };
    }

    _videoLayer(clip, local, opacityMul, fit, extra, glitch) {
      const src = this.getSource(clip.mediaId);
      if (!src) return null;
      const media = this.getMedia(clip.mediaId) || {};
      const kf = Keyframes.sample(clip, local);
      let { x, y, rot, scale } = kf;
      let opacity = kf.opacity == null ? 1 : kf.opacity;
      if (extra) {
        x += extra.x || 0; y += extra.y || 0;
        scale *= extra.scale == null ? 1 : extra.scale;
        rot += extra.rot || 0;
        opacity *= extra.opacity == null ? 1 : extra.opacity;
      }
      if (opacityMul != null) opacity *= opacityMul;

      // clip in / out animations
      const animIn = clip.animIn && clip.animIn.type && clip.animIn.type !== 'none'
        ? Animations.eval(clip.animIn.type, local, clip.animIn.duration || 0.5, 'in') : null;
      const animOut = clip.animOut && clip.animOut.type && clip.animOut.type !== 'none'
        ? Animations.eval(clip.animOut.type, Math.max(0, clip.dur - local), clip.animOut.duration || 0.5, 'out') : null;
      [animIn, animOut].forEach((a) => {
        if (!a) return;
        x += a.x; y += a.y; rot += a.rot;
        scale *= a.scale; opacity *= a.opacity;
      });

      const entry = this.textures.get(src);
      if (!entry || opacity <= 0.002) return null;
      const sw = entry.w || media.width || 1;
      const sh = entry.h || media.height || 1;
      const matrix = this._matrixFor(clip, local, { x, y, scale, rot }, fit, sw, sh);

      return {
        texture: entry.tex,
        matrix,
        uv: [0, 1, 1, -1],
        opacity: clamp(opacity),
        filter: clip.filter,
        chroma: clip.chroma,
        blend: clip.blend || 'normal',
        glitch: glitch || 0,
        seed: local * 3.1 + 1.7,
        clipId: clip.id,
      };
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     10. Audio mixer — WebAudio graph with fades, volume, denoise
     ──────────────────────────────────────────────────────────────────────── */
  class AudioMixer {
    constructor() {
      this.ctx = null;
      this.master = null;
      this.nodes = new Map();
      this.muted = false;
      this.volume = 1;
      this.analyser = null;
      this.buffer = null;
    }

    ensure() {
      if (this.ctx) return this.ctx;
      const Ctx = global.AudioContext || global.webkitAudioContext;
      if (!Ctx) return null;
      this.ctx = new Ctx({ latencyHint: 'interactive' });
      this.master = this.ctx.createGain();
      this.master.gain.value = this.volume;
      this.master.connect(this.ctx.destination);
      this.analyser = this.ctx.createAnalyser();
      this.analyser.fftSize = 1024;
      this.master.connect(this.analyser);
      return this.ctx;
    }

    resume() {
      const ctx = this.ensure();
      if (ctx && ctx.state === 'suspended') ctx.resume();
    }

    setMasterVolume(v) {
      this.volume = clamp(v, 0, 2);
      if (this.master) this.master.gain.value = this.muted ? 0 : this.volume;
    }

    setMuted(m) {
      this.muted = !!m;
      if (this.master) this.master.gain.value = this.muted ? 0 : this.volume;
    }

    _buildChain(clip) {
      const ctx = this.ctx;
      const g = ctx.createGain();
      let last = g;
      if (clip.denoise) {
        const hp = ctx.createBiquadFilter();
        hp.type = 'highpass';
        hp.frequency.value = 110;
        hp.Q.value = 0.7;
        const notch = ctx.createBiquadFilter();
        notch.type = 'peaking';
        notch.frequency.value = 2600;
        notch.Q.value = 1.2;
        notch.gain.value = -3;
        const comp = ctx.createDynamicsCompressor();
        comp.threshold.value = -32;
        comp.knee.value = 18;
        comp.ratio.value = 5;
        comp.attack.value = 0.004;
        comp.release.value = 0.22;
        g.connect(hp); hp.connect(notch); notch.connect(comp);
        last = comp;
      }
      last.connect(this.master);
      return { input: g, output: last };
    }

    /** create/refresh per-clip audio nodes from decoded buffers */
    sync(doc, buffers, opts = {}) {
      const ctx = this.ensure();
      if (!ctx) return;
      const playing = !!opts.playing;
      const t = opts.time || 0;

      const activeIds = new Set();
      const all = (doc.tracks.audio || []).concat(
        (doc.tracks.main || []).filter((c) => !c.muted && c.volume !== 0 && c.speed <= 4)
      );

      all.forEach((clip) => {
        const local = t - clip.start;
        const isAudio = clip.track === 'audio' || clip.kind === 'audio';
        if (!isAudio && !opts.videoAudio) return;
        const buf = buffers[clip.mediaId];
        if (!buf) return;
        activeIds.add(clip.id);

        let node = this.nodes.get(clip.id);
        if (!node) {
          const chain = this._buildChain(clip);
          const src = ctx.createBufferSource();
          src.buffer = buf;
          src.loop = false;
          if (src.preservesPitch != null) src.preservesPitch = true;
          else if (src.mozPreservesPitch != null) src.mozPreservesPitch = true;
          else if (src.webkitPreservesPitch != null) src.webkitPreservesPitch = true;
          src.playbackRate.value = clip.speedCurve ? 1 : (clip.speed || 1);
          src.connect(chain.input);
          node = { src, ...chain, started: false, clipId: clip.id, offset: 0 };
          this.nodes.set(clip.id, node);
        }

        const gain = node.input.gain;
        const vol = (clip.volume == null ? 1 : clip.volume) * (clip.muted ? 0 : 1);
        node.input.gain.value = clamp(vol, 0, 2);

        if (playing) {
          if (local < 0) { if (node.started) { try { node.src.stop(); } catch (e) {} } return; }
          if (local > clip.dur) { if (node.started) { try { node.src.stop(); } catch (e) {} } return; }
          if (!node.started) {
            const offset = (clip.in || 0) + Speed.sourceTime(clip, local) - (clip.in || 0);
            const dur = Math.max(0.05, clip.dur - local);
            try {
              node.src.start(ctx.currentTime + 0.01, Math.max(0, offset), dur);
              node.started = true;
              node.startedAt = ctx.currentTime;
            } catch (e) { /* already started */ }
          }
          // fade envelope
          this._applyFade(node, clip, local);
        } else if (node.started) {
          try { node.src.stop(); } catch (e) {}
          node.started = false;
          node.src = node.src; // keep
        }
      });

      // stop nodes that no longer exist
      this.nodes.forEach((node, id) => {
        if (!activeIds.has(id)) {
          if (node.started) { try { node.src.stop(); } catch (e) {} }
          try { node.src.disconnect(); node.input.disconnect(); } catch (e) {}
          this.nodes.delete(id);
        }
      });
    }

    _applyFade(node, clip, local) {
      const fi = clip.fadeIn || 0, fo = clip.fadeOut || 0;
      let k = 1;
      if (fi > 0) k *= clamp(local / fi);
      if (fo > 0) k *= clamp((clip.dur - local) / fo);
      const base = (clip.volume == null ? 1 : clip.volume) * (clip.muted ? 0 : 1);
      node.input.gain.setTargetAtTime(clamp(base * k, 0, 2), this.ctx.currentTime, 0.02);
    }

    stopAll() {
      this.nodes.forEach((node) => {
        if (node.started) { try { node.src.stop(); } catch (e) {} }
        try { node.src.disconnect(); node.input.disconnect(); } catch (e) {}
      });
      this.nodes.clear();
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     11. Waveform analysis (for timeline bars + audio clip visuals)
     ──────────────────────────────────────────────────────────────────────── */
  function waveformBars(buffer, count = 96) {
    if (!buffer) return new Array(count).fill(0.1);
    const data = buffer.getChannelData ? buffer.getChannelData(0) : (buffer.channelData ? buffer.channelData[0] : null);
    if (!data) return new Array(count).fill(0.1);
    const block = Math.max(1, Math.floor(data.length / count));
    const bars = [];
    for (let i = 0; i < count; i++) {
      let sum = 0;
      const start = i * block;
      const end = Math.min(data.length, start + block);
      for (let j = start; j < end; j += 4) sum += Math.abs(data[j]);
      bars.push(clamp((sum / Math.max(1, (end - start) / 4)) * 2.6, 0.06, 1));
    }
    return bars;
  }

  function decodeAudio(ctx, arrayBuffer) {
    return new Promise((resolve, reject) => {
      const ctx2 = ctx || new (global.AudioContext || global.webkitAudioContext)();
      const p = ctx2.decodeAudioData(arrayBuffer.slice(0), resolve, reject);
      if (p && p.then) p.then(resolve).catch(reject);
    });
  }

  /* ────────────────────────────────────────────────────────────────────────
     12. Frame clock — rAF loop with fps stats
     ──────────────────────────────────────────────────────────────────────── */
  class FrameClock {
    constructor(onFrame, onStats) {
      this.onFrame = onFrame;
      this.onStats = onStats;
      this.raf = 0;
      this.last = 0;
      this.fps = 60;
      this._acc = 0;
      this._n = 0;
      this.running = false;
      this._tick = this._tick.bind(this);
    }
    start() {
      if (this.running) return;
      this.running = true;
      this.last = performance.now();
      this.raf = requestAnimationFrame(this._tick);
    }
    stop() {
      this.running = false;
      cancelAnimationFrame(this.raf);
    }
    _tick(now) {
      if (!this.running) return;
      const dt = Math.min(0.1, (now - this.last) / 1000);
      this.last = now;
      this._acc += dt; this._n++;
      if (this._acc >= 0.5) {
        this.fps = Math.round(this._n / this._acc);
        this._acc = 0; this._n = 0;
        if (this.onStats) this.onStats(this.fps);
      }
      this.onFrame(dt, now / 1000);
      this.raf = requestAnimationFrame(this._tick);
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     13. Export — WebCodecs + mp4-muxer (desktop), native bridge (iOS)
     ──────────────────────────────────────────────────────────────────────── */
  const ASPECTS = {
    '9:16': { w: 720, h: 1280, label: 'TikTok' },
    '16:9': { w: 1280, h: 720, label: 'YouTube' },
    '1:1': { w: 960, h: 960, label: 'Square' },
    '4:5': { w: 864, h: 1080, label: 'Portrait' },
  };

  class NativeBridge {
    constructor() {
      this.plugin = null;
      this.available = false;
      this._detect();
    }
    _detect() {
      const cap = global.Capacitor;
      try {
        if (cap && cap.isNativePlatform && cap.isNativePlatform()) {
          const plugins = (cap.Plugins) || {};
          if (plugins.AuraNativeExporter) {
            this.plugin = plugins.AuraNativeExporter;
            this.available = true;
          }
        }
      } catch (e) { /* ignore */ }
    }
    async exportTimeline(payload, onProgress) {
      if (!this.available) throw new Error('Native exporter unavailable');
      if (this.plugin.addListener) {
        this._off = await this.plugin.addListener('exportProgress', (e) => {
          if (onProgress) onProgress(e.progress || 0, e.stage || '');
        });
      }
      const res = await this.plugin.exportTimeline(payload);
      if (this._off) { try { this._off.remove(); } catch (e) {} this._off = null; }
      return res;
    }
    async saveToCameraRoll(filePath) {
      if (!this.available) throw new Error('Native exporter unavailable');
      return this.plugin.saveToCameraRoll({ filePath });
    }
    async haptic() {
      const cap = global.Capacitor;
      const H = cap && cap.Plugins && cap.Plugins.Haptics;
      if (H && H.impact) { try { await H.impact({ style: 'MEDIUM' }); } catch (e) {} }
    }
  }

  /**
   * WebCodecs exporter — deterministic offline render:
   * seeks media, composites via a hidden WebGL canvas, encodes H.264, muxes MP4.
   */
  class WebCodecsExporter {
    constructor(opts) {
      this.opts = opts;
      this.cancelled = false;
      this.muxerModule = null;
    }

    cancel() { this.cancelled = true; }

    async _loadMuxer() {
      if (this.muxerModule) return this.muxerModule;
      const mod = await import('./vendor/mp4-muxer.mjs');
      this.muxerModule = mod;
      return mod;
    }

    async export(payload, onProgress, onLog) {
      const { width, height, fps = 60, duration, buildFrame, audio } = payload;
      const log = (m) => { if (onLog) onLog(m); };

      if (typeof VideoEncoder === 'undefined') throw new Error('WebCodecs VideoEncoder unavailable');

      const mod = await this._loadMuxer();
      const { Muxer, ArrayBufferTarget } = mod;

      let config = {
        codec: width > 1280 || height > 1280 ? 'avc1.640033' : 'avc1.4d0032',
        width, height, bitrate: 12_000_000, framerate: fps,
        latencyMode: 'quality',
      };
      let support = await VideoEncoder.isConfigSupported(config).catch(() => ({ supported: false }));
      if (!support || !support.supported) {
        config = { codec: 'avc1.42001f', width, height, bitrate: 8_000_000, framerate: fps };
        support = await VideoEncoder.isConfigSupported(config).catch(() => ({ supported: false }));
        if (!support || !support.supported) throw new Error('H.264 encoding not supported');
      }

      // ── optional AAC audio ──
      let audioConfig = null;
      if (audio && audio.channels && typeof AudioEncoder !== 'undefined') {
        const channelData = audio.channels;
        const numCh = channelData.length;
        let aac = { codec: 'mp4a.40.2', sampleRate: audio.sampleRate, numberOfChannels: numCh, bitrate: 192000 };
        let aSupport = await AudioEncoder.isConfigSupported(aac).catch(() => ({ supported: false }));
        if (!aSupport || !aSupport.supported) {
          aac = { codec: 'mp4a.40.2', sampleRate: Math.min(48000, audio.sampleRate), numberOfChannels: Math.min(2, numCh), bitrate: 128000 };
          aSupport = await AudioEncoder.isConfigSupported(aac).catch(() => ({ supported: false }));
        }
        if (aSupport && aSupport.supported) audioConfig = aac;
        else log('AAC encoding unsupported — exporting video only');
      }

      const muxer = new Muxer({
        target: new ArrayBufferTarget(),
        video: { codec: 'avc', width, height },
        ...(audioConfig
          ? { audio: { codec: 'aac', sampleRate: audioConfig.sampleRate, numberOfChannels: audioConfig.numberOfChannels } }
          : {}),
        fastStart: 'in-memory',
      });

      let audioEncoder = null;
      let audioError = null;
      if (audioConfig) {
        const chs = audio.channels;
        const n = audioConfig.numberOfChannels;
        const total = chs[0].length;
        const chunkFrames = 1024;
        const sr = audio.sampleRate;
        audioEncoder = new AudioEncoder({
          output: (chunk, meta) => muxer.addAudioChunk(chunk, meta),
          error: (e) => { audioError = e; },
        });
        audioEncoder.configure(audioConfig);
        // feed planar channel data in AAC frame-sized chunks
        for (let off = 0; off < total; off += chunkFrames) {
          if (this.cancelled) break;
          const frames = Math.min(chunkFrames, total - off);
          const planar = new Float32Array(frames * n);
          for (let c = 0; c < n; c++) {
            const ch = chs[Math.min(c, chs.length - 1)];
            for (let i = 0; i < frames; i++) planar[c * frames + i] = ch[off + i] || 0;
          }
          const ad = new AudioData({
            format: 'f32-planar',
            sampleRate: sr,
            numberOfFrames: frames,
            numberOfChannels: n,
            timestamp: Math.round((off / sr) * 1e6),
            data: planar,
          });
          audioEncoder.encode(ad);
          ad.close();
          if (audioEncoder.encodeQueueSize > 24) await new Promise((r) => setTimeout(r, 6));
        }
        log(`Audio encoded · ${n}ch @ ${sr}Hz`);
      }

      let encodeError = null;
      const encoder = new VideoEncoder({
        output: (chunk, meta) => muxer.addVideoChunk(chunk, meta),
        error: (e) => { encodeError = e; },
      });
      encoder.configure(config);

      const totalFrames = Math.max(1, Math.round(duration * fps));
      const frameDur = 1 / fps;

      for (let i = 0; i < totalFrames; i++) {
        if (this.cancelled) { try { encoder.close(); } catch (e) {} throw new Error('Export cancelled'); }
        if (encodeError) throw encodeError;
        const t = i * frameDur;
        const frame = await buildFrame(t);
        if (!frame) throw new Error('Frame render failed at ' + t.toFixed(2));

        const vf = new VideoFrame(frame, { timestamp: Math.round(t * 1e6), duration: Math.round(frameDur * 1e6) });
        encoder.encode(vf, { keyFrame: i % Math.round(fps * 2) === 0 });
        vf.close();

        if (i % 4 === 0) {
          const pct = Math.round((i / totalFrames) * 100);
          if (onProgress) onProgress(pct, `${i}/${totalFrames} frames`);
          await new Promise((r) => setTimeout(r, 0));
        }
        // keep the encoder queue bounded
        if (encoder.encodeQueueSize > 12) {
          await new Promise((resolve) => {
            const check = () => (encoder.encodeQueueSize <= 6 ? resolve() : setTimeout(check, 12));
            check();
          });
        }
      }

      await encoder.flush();
      encoder.close();
      if (audioEncoder) {
        try { await audioEncoder.flush(); audioEncoder.close(); } catch (e) { log('Audio flush: ' + e.message); }
      }
      if (audioError) log('Audio encoder warning: ' + (audioError.message || audioError));
      muxer.finalize();
      const buffer = muxer.target.buffer;
      log(`MP4 ready · ${(buffer.byteLength / 1048576).toFixed(2)} MB`);
      if (onProgress) onProgress(100, 'Muxing complete');
      return { blob: new Blob([buffer], { type: 'video/mp4' }), mime: 'video/mp4' };
    }
  }

  /** MediaRecorder fallback (Safari / no WebCodecs) */
  class RecorderExporter {
    constructor() { this.cancelled = false; this.rec = null; }
    cancel() { this.cancelled = true; if (this.rec && this.rec.state !== 'inactive') this.rec.stop(); }
    async export(payload, onProgress, onLog) {
      const { canvas, duration, onStart, onStop } = payload;
      const stream = canvas.captureStream(60);
      const types = ['video/mp4;codecs=avc1.42E01E', 'video/mp4', 'video/webm;codecs=vp9', 'video/webm'];
      const mime = types.find((m) => global.MediaRecorder && MediaRecorder.isTypeSupported(m)) || '';
      const rec = new MediaRecorder(stream, { mimeType: mime, videoBitsPerSecond: 12_000_000 });
      this.rec = rec;
      const chunks = [];
      rec.ondataavailable = (e) => { if (e.data && e.data.size) chunks.push(e.data); };
      const done = new Promise((resolve) => { rec.onstop = () => resolve(new Blob(chunks, { type: mime || 'video/webm' })); });
      rec.start(250);
      await onStart();
      const start = performance.now();
      while ((performance.now() - start) / 1000 < duration) {
        if (this.cancelled) break;
        const pct = Math.min(99, Math.round(((performance.now() - start) / 1000 / duration) * 100));
        if (onProgress) onProgress(pct, 'Recording in real time');
        await new Promise((r) => setTimeout(r, 120));
      }
      await onStop();
      rec.stop();
      const blob = await done;
      if (onLog) onLog(`MediaRecorder produced ${mime}`);
      if (onProgress) onProgress(100, 'Recording complete');
      return { blob, mime: mime || 'video/webm' };
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     14. Public API
     ──────────────────────────────────────────────────────────────────────── */
  const AuraEngine = {
    version: '1.0.0',
    clamp, lerp, uid,
    Easing, Keyframes, KEY_PROPS,
    Speed, SPEED_PRESETS,
    Transitions, TRANSITION_TYPES,
    Animations, ANIM_TYPES,
    FILTERS, FILTER_INDEX, DEFAULT_GRADE, resolveGrade,
    TEXT_FONTS, TEXT_ANIMS, fontStack,
    BLEND_MODES,
    Compositor, TextureCache, TextRenderer, SceneBuilder,
    AudioMixer, decodeAudio, waveformBars,
    FrameClock, ASPECTS,
    NativeBridge, WebCodecsExporter, RecorderExporter,
    supports: {
      webgl2: (() => {
        try { return !!document.createElement('canvas').getContext('webgl2'); } catch (e) { return false; }
      })(),
      webcodecs: typeof VideoEncoder !== 'undefined',
      mediaRecorder: typeof MediaRecorder !== 'undefined',
      speech: typeof (global.SpeechRecognition || global.webkitSpeechRecognition) !== 'undefined',
    },
  };

  global.AuraEngine = AuraEngine;
})(typeof window !== 'undefined' ? window : globalThis);
