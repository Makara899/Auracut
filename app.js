/* ══════════════════════════════════════════════════════════════════════════
   AuraCut — application controller
   Project hub · multi-track timeline · shader preview · text studio ·
   captions · audio mixer · export bridge
   ══════════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';

  const E = window.AuraEngine;
  const clamp = E.clamp;
  const $ = (sel, root) => (root || document).querySelector(sel);
  const $$ = (sel, root) => Array.from((root || document).querySelectorAll(sel));

  /* ────────────────────────────────────────────────────────────────────────
     Constants
     ──────────────────────────────────────────────────────────────────────── */
  const ASPECTS = E.ASPECTS;
  const CAPTION_GROUP = 'captions';

  const uid = E.uid;
  const now = () => Date.now();

  const DEFAULT_TEXT_STYLE = () => ({
    content: 'Your text',
    font: 'sans',
    size: 0.062,
    weight: 800,
    color: '#ffffff',
    align: 'center',
    lineHeight: 1.22,
    letterSpacing: 0,
    opacity: 1,
    outline: { width: 0.035, color: '#000000' },
    shadow: { blur: 0.05, color: 'rgba(0,0,0,0.55)', x: 0, y: 0.02 },
    glow: { size: 0, color: '#00e5ff' },
    pill: { enabled: false, color: 'rgba(0,0,0,0.55)', radius: 0.5, padX: 0.55, padY: 0.26 },
    curve: 0,
    anim: 'none',
    animSpeed: 26,
    highlight: '#00e5ff',
  });

  const FONT_OPTIONS = E.TEXT_FONTS;
  const TEXT_ANIM_OPTIONS = E.TEXT_ANIMS;

  /* ────────────────────────────────────────────────────────────────────────
     DOM handles
     ──────────────────────────────────────────────────────────────────────── */
  const dom = {};
  function grabDom() {
    const ids = [
      'view-hub', 'view-editor', 'hubScroll', 'projectGrid', 'hubEmpty', 'statProjects', 'statMedia',
      'btnNewProject', 'btnNewProject2', 'btnImportProject', 'btnFab', 'btnHubExportInfo',
      'btnBack', 'projectTitle', 'savedBadge', 'btnUndo', 'btnRedo', 'btnExport', 'btnQuickExport',
      'stage', 'stageFrame', 'glCanvas', 'textCanvas', 'safeZones', 'stageEmpty', 'btnStageAdd',
      'stageGizmo', 'gizmoReset', 'stageBadge', 'timecodeNow', 'timecodeDur', 'btnPlay',
      'btnFullscreen', 'btnKeyframe', 'btnAddMedia', 'btnAddText', 'btnAddAudio', 'btnAutoCaption',
      'btnAutoCaption2', 'btnVoiceover', 'btnMasterAudio', 'btnDelete', 'btnZoomIn', 'btnZoomOut',
      'zoomRange', 'btnSnap', 'timelineViewport', 'timelineScroll', 'timelineContent', 'ruler',
      'tracks', 'playhead', 'playheadTime', 'snapGuide', 'timelineEmpty', 'toolbar', 'toolbarHint',
      'fileInput', 'audioInput', 'captionInput', 'sheetScrim', 'sheet', 'sheetTitle', 'sheetBody',
      'sheetFooter', 'sheetClose', 'sheetGrab', 'exportOverlay', 'exportTitle', 'exportStatus',
      'exportBar', 'exportPct', 'exportEngine', 'exportLog', 'btnExportCancel', 'btnExportSave',
      'btnExportDone', 'voOverlay', 'voCount', 'voCanvas', 'voStatus', 'btnVoCancel', 'btnVoStop',
      'toast', 'dragGhost', 'hubDeviceTag',
    ];
    ids.forEach((id) => {
      const key = id.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
      dom[key] = document.getElementById(id);
    });
    dom.aspectChips = $$('.aspect-chip');
  }

  /* ────────────────────────────────────────────────────────────────────────
     Utilities
     ──────────────────────────────────────────────────────────────────────── */
  function fmtClock(t, withFrames) {
    t = Math.max(0, t || 0);
    const m = Math.floor(t / 60);
    const s = Math.floor(t % 60);
    const cs = Math.floor((t % 1) * 100);
    const base = `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
    if (withFrames === false) return base;
    return `${base}.${String(cs).padStart(2, '0')}`;
  }
  function fmtShort(t) {
    t = Math.max(0, t || 0);
    const m = Math.floor(t / 60);
    const s = Math.round(t % 60);
    if (m <= 0) return `${s}s`;
    return `${m}:${String(s).padStart(2, '0')}`;
  }
  function fmtRuler(t) {
    const m = Math.floor(t / 60);
    const s = t % 60;
    if (m > 0) return `${m}:${String(Math.floor(s)).padStart(2, '0')}`;
    return `${s.toFixed(0)}s`;
  }
  const debounce = (fn, ms) => {
    let t = 0;
    return function (...a) {
      clearTimeout(t);
      t = setTimeout(() => fn.apply(this, a), ms);
    };
  };
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const deepClone = (o) => JSON.parse(JSON.stringify(o));

  let toastTimer = 0;
  function toast(msg, isError) {
    if (!dom.toast) return;
    dom.toast.textContent = msg;
    dom.toast.classList.toggle('is-error', !!isError);
    dom.toast.classList.add('is-visible');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => dom.toast.classList.remove('is-visible'), 2200);
  }

  function haptic(style) {
    const cap = window.Capacitor;
    if (cap && cap.Plugins && cap.Plugins.Haptics && cap.Plugins.Haptics.impact) {
      cap.Plugins.Haptics.impact({ style: style || 'LIGHT' }).catch(() => {});
    } else if (navigator.vibrate) {
      try { navigator.vibrate(8); } catch (e) { /* noop */ }
    }
  }

  /* ────────────────────────────────────────────────────────────────────────
     IndexedDB
     ──────────────────────────────────────────────────────────────────────── */
  const DB = (() => {
    const NAME = 'auracut';
    const VERSION = 1;
    let dbp = null;

    function open() {
      if (dbp) return dbp;
      dbp = new Promise((resolve, reject) => {
        const req = indexedDB.open(NAME, VERSION);
        req.onupgradeneeded = () => {
          const db = req.result;
          if (!db.objectStoreNames.contains('projects')) {
            const s = db.createObjectStore('projects', { keyPath: 'id' });
            s.createIndex('updatedAt', 'updatedAt');
          }
          if (!db.objectStoreNames.contains('media')) {
            db.createObjectStore('media', { keyPath: 'id' });
          }
        };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      });
      return dbp;
    }

    function tx(store, mode) {
      return open().then((db) => db.transaction(store, mode).objectStore(store));
    }

    function wrap(req) {
      return new Promise((resolve, reject) => {
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      });
    }

    return {
      async putProject(p) { const s = await tx('projects', 'readwrite'); return wrap(s.put(p)); },
      async getProject(id) { const s = await tx('projects', 'readonly'); return wrap(s.get(id)); },
      async delProject(id) { const s = await tx('projects', 'readwrite'); return wrap(s.delete(id)); },
      async allProjects() {
        const s = await tx('projects', 'readonly');
        const list = await wrap(s.getAll());
        return list.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0));
      },
      async putMedia(m) { const s = await tx('media', 'readwrite'); return wrap(s.put(m)); },
      async getMedia(id) { const s = await tx('media', 'readonly'); return wrap(s.get(id)); },
      async delMedia(id) { const s = await tx('media', 'readwrite'); return wrap(s.delete(id)); },
      async countMedia() { const s = await tx('media', 'readonly'); return wrap(s.count()); },
    };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Media registry — blobs, object URLs, decoded sources
     ──────────────────────────────────────────────────────────────────────── */
  const Media = (() => {
    const items = new Map(); // id -> { rec, url, el, thumb, waveform, buffer }

    function makeUrl(blob) { return URL.createObjectURL(blob); }

    async function addRecord(rec) {
      if (items.has(rec.id)) return items.get(rec.id);
      const entry = { rec, url: null, el: null, thumb: rec.thumb || null, waveform: rec.waveform || null, buffer: null };
      items.set(rec.id, entry);
      if (rec.blob) entry.url = makeUrl(rec.blob);
      return entry;
    }

    function get(id) { return items.get(id); }

    function source(id) {
      const m = items.get(id);
      if (!m) return null;
      if (m.el) return m.el;
      if (!m.url && m.rec && m.rec.blob) m.url = makeUrl(m.rec.blob);
      if (!m.url) return null;
      if (m.rec.type === 'image') {
        const img = new Image();
        img.decoding = 'async';
        img.src = m.url;
        m.el = img;
      } else {
        const v = document.createElement('video');
        v.src = m.url;
        v.muted = true;
        v.playsInline = true;
        v.setAttribute('playsinline', '');
        v.preload = 'auto';
        v.crossOrigin = 'anonymous';
        m.el = v;
      }
      return m.el;
    }

    /** decode an audio blob into an AudioBuffer using the shared mixer ctx */
    async function decode(entry) {
      if (!entry || !entry.url) return null;
      if (entry.buffer) return entry.buffer;
      try {
        const res = await fetch(entry.url);
        const buf = await res.arrayBuffer();
        const ctx = Mixer.ensure();
        const audio = await E.decodeAudio(ctx, buf);
        entry.buffer = audio;
        if (!entry.waveform) entry.waveform = E.waveformBars(audio, 84);
        return audio;
      } catch (e) {
        return null;
      }
    }

    async function probe(entry) {
      const rec = entry.rec;
      if (rec.type === 'image') {
        const img = source(rec.id);
        await new Promise((resolve) => {
          if (img.complete && img.naturalWidth) return resolve();
          img.onload = resolve;
          img.onerror = resolve;
          setTimeout(resolve, 3000);
        });
        rec.w = img.naturalWidth || 1080;
        rec.h = img.naturalHeight || 1080;
        entry.thumb = entry.thumb || rec.urlThumb || null;
        if (!entry.thumb) entry.thumb = await imageThumb(img);
        return;
      }
      const v = source(rec.id);
      await new Promise((resolve) => {
        if (v.readyState >= 1 && v.duration) return resolve();
        v.onloadedmetadata = resolve;
        v.onerror = resolve;
        setTimeout(resolve, 4000);
      });
      rec.duration = isFinite(v.duration) ? v.duration : rec.duration || 5;
      rec.w = v.videoWidth || rec.w || 1080;
      rec.h = v.videoHeight || rec.h || 1920;
      if (!entry.thumb) entry.thumb = await videoThumb(v, rec.duration);
    }

    function imageThumb(img) {
      return new Promise((resolve) => {
        try {
          const c = document.createElement('canvas');
          const w = 320, h = Math.max(1, Math.round((img.naturalHeight / img.naturalWidth) * 320));
          c.width = w; c.height = h;
          c.getContext('2d').drawImage(img, 0, 0, w, h);
          resolve(c.toDataURL('image/jpeg', 0.7));
        } catch (e) { resolve(null); }
      });
    }

    function videoThumb(video, duration) {
      return new Promise((resolve) => {
        const done = (val) => resolve(val);
        try {
          const t = Math.min(Math.max(0.05, duration * 0.12), Math.max(0.1, duration - 0.1));
          const c = document.createElement('canvas');
          c.width = 320;
          c.height = Math.max(1, Math.round((video.videoHeight / Math.max(1, video.videoWidth)) * 320)) || 180;
          const ctx = c.getContext('2d');
          const seek = () => {
            try {
              ctx.drawImage(video, 0, 0, c.width, c.height);
              done(c.toDataURL('image/jpeg', 0.72));
            } catch (e) { done(null); }
          };
          video.addEventListener('seeked', seek, { once: true });
          video.currentTime = t;
          setTimeout(() => done(null), 2500);
        } catch (e) { done(null); }
      });
    }

    async function importFile(file, typeHint) {
      const type = typeHint || (file.type.startsWith('video') ? 'video'
        : file.type.startsWith('image') ? 'image'
        : file.type.startsWith('audio') ? 'audio'
        : /\.(mp3|m4a|wav|aac|ogg)$/i.test(file.name) ? 'audio' : 'video');
      const rec = {
        id: uid('media'),
        name: file.name || type,
        type,
        mime: file.type || '',
        blob: file,
        size: file.size,
        duration: 0,
        w: 0,
        h: 0,
        thumb: null,
        waveform: null,
        createdAt: now(),
      };
      const entry = await addRecord(rec);
      await probe(entry);
      if (type === 'audio') {
        await decode(entry);
        if (entry.buffer) rec.duration = entry.buffer.duration;
        rec.waveform = entry.waveform;
      }
      rec.thumb = entry.thumb;
      await DB.putMedia(rec);
      return rec;
    }

    function all() { return items; }

    function release(ids) {
      ids.forEach((id) => {
        const m = items.get(id);
        if (!m) return;
        if (m.url) { try { URL.revokeObjectURL(m.url); } catch (e) {} }
        if (m.el && m.el.tagName === 'VIDEO') { try { m.el.pause(); m.el.removeAttribute('src'); m.el.load(); } catch (e) {} }
        items.delete(id);
      });
    }

    function waveformOf(id) {
      const m = items.get(id);
      return (m && m.waveform) || null;
    }
    function thumbOf(id) {
      const m = items.get(id);
      return (m && m.thumb) || (m && m.rec && m.rec.thumb) || null;
    }

    return { addRecord, get, source, probe, importFile, decode, all, release, waveformOf, thumbOf };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Mixer (WebAudio) + engine compositor handles
     ──────────────────────────────────────────────────────────────────────── */
  const Mixer = (() => {
    let mixer = null;
    return {
      ensure() {
        if (!mixer) mixer = new E.AudioMixer();
        return mixer.ensure();
      },
      instance() {
        if (!mixer) mixer = new E.AudioMixer();
        return mixer;
      },
      sync(doc, playing, t, videoAudio) {
        if (!mixer) return;
        const buffers = {};
        Media.all().forEach((m, id) => { if (m.buffer) buffers[id] = m.buffer; });
        mixer.sync(doc, buffers, { playing, time: t, videoAudio });
      },
      stopAll() { if (mixer) mixer.stopAll(); },
      setMaster(v) { this.instance().setMasterVolume(v); },
      setMuted(m) { this.instance().setMuted(m); },
    };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Project state
     ──────────────────────────────────────────────────────────────────────── */
  const Store = (() => {
    const state = {
      project: null,
      selection: null,      // { track, id }
      playhead: 0,
      playing: false,
      pps: 64,
      snapping: true,
      undo: [],
      redo: [],
      dirty: false,
      exporting: false,
    };

    const listeners = new Set();
    function emit(reason) { listeners.forEach((fn) => fn(reason)); }
    function on(fn) { listeners.add(fn); return () => listeners.delete(fn); }

    function emptyProject(name) {
      return {
        id: uid('proj'),
        name: name || 'Untitled project',
        aspect: '9:16',
        createdAt: now(),
        updatedAt: now(),
        thumb: null,
        master: { volume: 1, muted: false },
        tracks: { main: [], overlay: [], text: [], audio: [] },
      };
    }

    /** clip lists, ordered by start */
    function sortTracks(p) {
      ['main', 'overlay', 'text', 'audio'].forEach((k) => {
        p.tracks[k].sort((a, b) => a.start - b.start);
      });
    }

    function duration() {
      const p = state.project;
      if (!p) return 0;
      let end = 0;
      ['main', 'overlay', 'text', 'audio'].forEach((k) => {
        p.tracks[k].forEach((c) => { end = Math.max(end, c.start + c.dur); });
      });
      return end;
    }

    function snapshot() {
      if (!state.project) return null;
      return JSON.stringify(state.project);
    }

    function pushUndo() {
      if (!state.project) return;
      state.undo.push(snapshot());
      if (state.undo.length > 50) state.undo.shift();
      state.redo.length = 0;
      updateUndoButtons();
    }

    function restore(json) {
      if (!json) return;
      state.project = JSON.parse(json);
      const sel = state.selection;
      if (sel) {
        const c = state.project.tracks[sel.track].find((x) => x.id === sel.id);
        if (!c) state.selection = null;
      }
      state.dirty = true;
      state.playhead = Math.min(state.playhead, duration());
      emit('restore');
      scheduleSave();
    }

    function undo() {
      if (!state.undo.length) return;
      const cur = snapshot();
      const prev = state.undo.pop();
      state.redo.push(cur);
      restore(prev);
      updateUndoButtons();
      toast('Undo');
    }

    function redo() {
      if (!state.redo.length) return;
      const cur = snapshot();
      const next = state.redo.pop();
      state.undo.push(cur);
      restore(next);
      updateUndoButtons();
      toast('Redo');
    }

    function updateUndoButtons() {
      if (dom.btnUndo) dom.btnUndo.style.opacity = state.undo.length ? '1' : '.35';
      if (dom.btnRedo) dom.btnRedo.style.opacity = state.redo.length ? '1' : '.35';
    }

    const saveNow = async () => {
      if (!state.project) return;
      const p = state.project;
      p.updatedAt = now();
      try {
        await DB.putProject(p);
        state.dirty = false;
        if (dom.savedBadge) {
          dom.savedBadge.textContent = 'Saved';
          dom.savedBadge.className = 'saved-badge is-saved';
        }
      } catch (e) {
        if (dom.savedBadge) { dom.savedBadge.textContent = 'Offline'; dom.savedBadge.className = 'saved-badge is-dirty'; }
      }
    };
    const scheduleSave = debounce(saveNow, 700);

    function markDirty(reason) {
      state.dirty = true;
      if (dom.savedBadge) { dom.savedBadge.textContent = 'Saving'; dom.savedBadge.className = 'saved-badge is-dirty'; }
      scheduleSave();
      emit(reason || 'change');
    }

    function selectionClip() {
      const sel = state.selection;
      if (!sel || !state.project) return null;
      return state.project.tracks[sel.track].find((c) => c.id === sel.id) || null;
    }

    function select(track, id) {
      if (!track || !id) state.selection = null;
      else state.selection = { track, id };
      emit('selection');
    }

    return {
      state, on, emit, emptyProject, sortTracks, duration, pushUndo, undo, redo,
      markDirty, saveNow, scheduleSave, selectionClip, select, updateUndoButtons, restore,
    };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Preview renderer
     ──────────────────────────────────────────────────────────────────────── */
  const Preview = (() => {
    let gl = null, comp = null, textures = null, builder = null, textRenderer = null;
    let clock = null;
    let cssW = 0, cssH = 0, backingW = 0, backingH = 0;
    let dirty = true;
    let lastFps = 60;

    function init() {
      if (!dom.glCanvas) return;
      try {
        comp = new E.Compositor(dom.glCanvas);
        textures = new E.TextureCache(comp.gl);
      } catch (err) {
        console.warn('WebGL2 init failed', err);
        dom.glCanvas.style.display = 'none';
        toast('WebGL2 unavailable — preview limited', true);
        return;
      }
      textRenderer = new E.TextRenderer(dom.textCanvas);
      builder = new E.SceneBuilder({
        width: 720, height: 1280, textures,
        getSource: (id) => Media.source(id),
        getMedia: (id) => (Media.get(id) || {}).rec || null,
      });
      clock = new E.FrameClock(onFrame);
      clock.start();
      bindStageGestures();
      resizeObserver();
    }

    function resizeObserver() {
      if (!dom.stageFrame || typeof ResizeObserver === 'undefined') return;
      const ro = new ResizeObserver(() => layout());
      ro.observe(dom.stageFrame);
    }

    function layout() {
      if (!dom.stageFrame || !comp) return;
      const box = dom.stageFrame.getBoundingClientRect();
      cssW = Math.max(40, Math.round(box.width));
      cssH = Math.max(40, Math.round(box.height));
      const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
      const cap = 1280;
      let w = Math.round(cssW * dpr);
      let h = Math.round(cssH * dpr);
      const maxDim = Math.max(w, h);
      if (maxDim > cap) { const k = cap / maxDim; w = Math.round(w * k); h = Math.round(h * k); }
      // keep even dimensions for encoders
      backingW = w - (w % 2);
      backingH = h - (h % 2);
      dom.glCanvas.width = backingW;
      dom.glCanvas.height = backingH;
      comp.resize(backingW, backingH);
      dom.textCanvas.width = backingW;
      dom.textCanvas.height = backingH;
      textRenderer.resize(backingW, backingH);
      builder.setSize(backingW, backingH);
      dirty = true;
      render();
      updateGizmo();
    }

    function activeTextClips() {
      const p = Store.state.project;
      if (!p) return [];
      return p.tracks.text.filter((c) => !c.hidden);
    }

    function render() {
      const p = Store.state.project;
      if (!comp || !p) return;
      const t = Store.state.playhead;
      const scene = builder.build(p, t);
      comp.render(scene);
      const list = activeTextClips();
      if (list.length) textRenderer.render(list, t);
      else textRenderer.clear();
    }

    function onFrame(dt) {
      const st = Store.state;
      if (st.playing && st.project) {
        let t = st.playhead + dt;
        const dur = Store.duration();
        if (t >= dur) {
          t = dur;
          setPlaying(false);
        }
        st.playhead = t;
        syncVideos(st.playhead, true);
        updateTransport();
        updatePlayheadPosition();
        dirty = true;
      }
      if (st.playing) Mixer.sync(st.project, true, st.playhead, true);
      if (dirty) {
        render();
        if (st.project && (st.selection || st.playing)) updateGizmo();
        dirty = false;
      }
    }

    function invalidate() { dirty = true; }

    function syncVideos(t, playing) {
      const p = Store.state.project;
      if (!p) return;
      const seen = new Set();
      const clips = p.tracks.main.concat(p.tracks.overlay);
      clips.forEach((clip) => {
        if (clip.kind === 'image' || clip.kind === 'text') return;
        const m = Media.get(clip.mediaId);
        if (!m) return;
        const el = Media.source(clip.mediaId);
        if (!el || el.tagName !== 'VIDEO') return;
        seen.add(clip.mediaId);
        const local = t - clip.start;
        const inside = local >= -0.001 && local <= clip.dur + 0.001;
        if (!inside) {
          if (!el.paused) { try { el.pause(); } catch (e) {} }
          return;
        }
        const st = clipSourceTime(clip, local);
        const target = clamp(st, 0, Math.max(0.01, (m.rec.duration || 1) - 0.03));
        const drift = Math.abs(el.currentTime - target);
        const canPlay = playing && !clip.reverse && !clip.freeze;
        try {
          el.playbackRate = clamp(rateAt(clip, local), 0.0625, 8);
        } catch (e) { /* noop */ }
        if (drift > (canPlay ? 0.3 : 0.02)) {
          try { el.currentTime = target; } catch (e) { /* noop */ }
        }
        if (canPlay) {
          if (el.paused) el.play().catch(() => {});
        } else if (!el.paused) {
          try { el.pause(); } catch (e) {}
        }
        if (clip.muted || (clip.volume || 0) === 0) el.volume = 0;
        else el.volume = clamp((clip.volume == null ? 1 : clip.volume) * (Store.state.project.master.muted ? 0 : 1), 0, 1);
      });
      // pause media that is no longer on any track
      Media.all().forEach((m, id) => {
        if (!seen.has(id) && m.el && m.el.tagName === 'VIDEO' && !m.el.paused) {
          try { m.el.pause(); } catch (e) {}
        }
      });
    }

    function setPlaying(v) {
      const st = Store.state;
      if (!st.project) return;
      if (v) {
        Mixer.ensure();
        Mixer.instance().resume();
        if (Store.duration() <= 0.02) { toast('Add a clip first'); return; }
        if (st.playhead >= Store.duration() - 0.02) st.playhead = 0;
        st.playing = true;
        Mixer.sync(st.project, true, st.playhead, true);
      } else {
        st.playing = false;
        Mixer.sync(st.project, false, st.playhead, true);
        Mixer.stopAll();
        syncVideos(st.playhead, false);
      }
      dom.btnPlay.classList.toggle('is-playing', st.playing);
      $('.play-ico', dom.btnPlay).classList.toggle('hidden', st.playing);
      $('.pause-ico', dom.btnPlay).classList.toggle('hidden', !st.playing);
      dirty = true;
      Timeline.follow();
    }

    function seek(t, opts) {
      const st = Store.state;
      st.playhead = clamp(t, 0, Math.max(Store.duration(), 0.0001));
      if (!st.playing) {
        syncVideos(st.playhead, false);
      } else {
        Mixer.sync(st.project, false, st.playhead, true);
        Mixer.stopAll();
        Mixer.sync(st.project, true, st.playhead, true);
        syncVideos(st.playhead, true);
      }
      updateTransport();
      updatePlayheadPosition();
      dirty = true;
      if (!opts || !opts.silent) Timeline.follow();
    }

    function updateTransport() {
      const st = Store.state;
      if (dom.timecodeNow) dom.timecodeNow.textContent = fmtClock(st.playhead);
      if (dom.timecodeDur) dom.timecodeDur.textContent = fmtClock(Store.duration());
      if (dom.playheadTime) dom.playheadTime.textContent = fmtClock(st.playhead);
    }

    function updatePlayheadPosition() {
      // playhead is fixed at center; only the scroll offset moves
    }

    /* ── stage gestures: move / pinch-scale / rotate overlays ── */
    function bindStageGestures() {
      const canvas = dom.textCanvas;
      if (!canvas) return;
      const pointers = new Map();
      let mode = null;       // 'move' | 'pinch'
      let startDist = 0, startAngle = 0, startScale = 1, startRot = 0;
      let startX = 0, startY = 0, baseX = 0, baseY = 0;
      let moved = false;

      const frameRect = () => dom.stageFrame.getBoundingClientRect();

      function toNorm(ev) {
        const r = frameRect();
        return { x: (ev.clientX - r.left) / Math.max(1, r.width), y: (ev.clientY - r.top) / Math.max(1, r.height) };
      }

      function target() {
        const clip = Store.selectionClip();
        if (!clip) return null;
        if (clip.track === 'text' || clip.kind === 'text' || clip.track === 'overlay') return clip;
        return null;
      }

      function beginMove(ev) {
        const clip = target();
        if (!clip) return false;
        const p = toNorm(ev);
        const b = boundingOf(clip);
        if (!b) return false;
        // hit test (rotated rect)
        const dx = p.x - b.cx, dy = p.y - b.cy;
        const a = -(b.rot || 0) * Math.PI / 180;
        const lx = dx * Math.cos(a) - dy * Math.sin(a);
        const ly = dx * Math.sin(a) + dy * Math.cos(a);
        const pad = 0.03;
        if (Math.abs(lx) > b.w / 2 + pad || Math.abs(ly) > b.h / 2 + pad) return false;
        const cur = currentTransform(clip);
        baseX = cur.x; baseY = cur.y;
        startX = p.x; startY = p.y;
        return true;
      }

      canvas.addEventListener('pointerdown', (ev) => {
        const clip = target();
        if (!clip) return;
        pointers.set(ev.pointerId, ev);
        if (pointers.size === 1) {
          if (!beginMove(ev)) { pointers.clear(); return; }
          mode = 'move';
          moved = false;
          canvas.setPointerCapture(ev.pointerId);
          dom.safeZones.classList.add('is-visible');
          ev.preventDefault();
        } else if (pointers.size === 2) {
          const [a, b] = Array.from(pointers.values());
          startDist = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY) || 1;
          startAngle = Math.atan2(b.clientY - a.clientY, b.clientX - a.clientX);
          const cur = currentTransform(clip);
          startScale = cur.scale; startRot = cur.rot;
          mode = 'pinch';
        }
      }, { passive: false });

      canvas.addEventListener('pointermove', (ev) => {
        if (!pointers.has(ev.pointerId)) return;
        pointers.set(ev.pointerId, ev);
        const clip = target();
        if (!clip) return;
        if (mode === 'move' && pointers.size === 1) {
          const p = toNorm(ev);
          const nx = clamp(baseX + (p.x - startX), -1.2, 1.2);
          const ny = clamp(baseY + (p.y - startY), -1.2, 1.2);
          applyTransform(clip, { x: nx, y: ny });
          moved = true;
          invalidate();
          updateGizmo();
          ev.preventDefault();
        } else if (mode === 'pinch' && pointers.size >= 2) {
          const [a, b] = Array.from(pointers.values());
          const dist = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY) || 1;
          const ang = Math.atan2(b.clientY - a.clientY, b.clientX - a.clientX);
          const sc = clamp(startScale * (dist / startDist), 0.15, 6);
          const rot = startRot + (ang - startAngle) * 180 / Math.PI;
          applyTransform(clip, { scale: sc, rot });
          moved = true;
          invalidate();
          updateGizmo();
        }
      }, { passive: false });

      const end = (ev) => {
        if (!pointers.has(ev.pointerId)) return;
        pointers.delete(ev.pointerId);
        if (pointers.size === 0) {
          if (moved) Store.markDirty('transform');
          dom.safeZones.classList.remove('is-visible');
          mode = null;
          if (moved) haptic();
        } else if (pointers.size === 1) {
          mode = 'move';
          const cur = currentTransform(target());
          baseX = cur.x; baseY = cur.y;
          const only = Array.from(pointers.values())[0];
          const p = toNorm(only);
          startX = p.x; startY = p.y;
        }
      };
      canvas.addEventListener('pointerup', end);
      canvas.addEventListener('pointercancel', end);

      if (dom.gizmoReset) {
        dom.gizmoReset.addEventListener('click', () => {
          const clip = target();
          if (!clip) return;
          Store.pushUndo();
          clip.transform = { x: 0, y: clip.track === 'text' ? 0.2 : 0, scale: 1, rot: 0, opacity: 1 };
          clip.keyframes = [];
          Store.markDirty('transform');
          invalidate();
          updateGizmo();
        });
      }
    }

    function rateAt(clip, local) {
      if (clip.freeze) return 0.001;
      if (clip.speedCurve && clip.speedCurve.points) {
        return E.Speed.multiplier(clip, clamp(local / Math.max(0.01, clip.dur)));
      }
      return clip.speed || 1;
    }

    function clipSourceTime(clip, local) {
      if (clip.freeze) return clip.freezeAt || clip.in || 0;
      let st = E.Speed.sourceTime(clip, local);
      if (clip.reverse) st = (clip.out || clip.dur) - (st - (clip.in || 0));
      return Math.max(0, st);
    }

    function currentTransform(clip) {
      if (!clip) return { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 };
      const local = clamp(Store.state.playhead - clip.start, 0, clip.dur);
      return E.Keyframes.sample(clip, local);
    }

    function applyTransform(clip, patch) {
      if (!clip) return;
      const local = clamp(Store.state.playhead - clip.start, 0, clip.dur);
      const kfIdx = E.Keyframes.nearest(clip, local, 0.08);
      if (clip.keyframes && clip.keyframes.length && kfIdx >= 0) {
        const k = clip.keyframes[kfIdx];
        Object.assign(k, patch);
      } else if (clip.keyframes && clip.keyframes.length) {
        // auto-key: extend the curve at the current time
        const cur = E.Keyframes.sample(clip, local);
        E.Keyframes.add(clip, local, Object.assign({}, cur, patch));
      } else {
        clip.transform = Object.assign({ x: 0, y: 0, scale: 1, rot: 0, opacity: 1 }, clip.transform, patch);
      }
    }

    function boundingOf(clip) {
      if (!clip) return null;
      const local = clamp(Store.state.playhead - clip.start, 0, clip.dur);
      const kf = E.Keyframes.sample(clip, local);
      if (clip.track === 'text' || clip.kind === 'text') {
        const b = textRenderer.bounds(clip, local, backingW, backingH);
        return {
          cx: b.cx / backingW, cy: b.cy / backingH,
          w: b.w / backingW, h: b.h / backingH, rot: b.rot,
        };
      }
      const m = Media.get(clip.mediaId);
      if (!m) return null;
      const mw = m.rec.w || 1080, mh = m.rec.h || 1920;
      const fit = 'contain';
      const s = Math.min(backingW / mw, backingH / mh);
      const w = (mw * s) / backingW;
      const h = (mh * s) / backingH;
      return {
        cx: 0.5 + (kf.x || 0),
        cy: 0.5 + (kf.y || 0),
        w: w * (kf.scale || 1),
        h: h * (kf.scale || 1),
        rot: kf.rot || 0,
      };
    }

    function updateGizmo() {
      if (!dom.stageGizmo) return;
      const clip = Store.selectionClip();
      if (!clip || (clip.track !== 'text' && clip.track !== 'overlay' && clip.kind !== 'text')) {
        dom.stageGizmo.classList.add('hidden');
        return;
      }
      const b = boundingOf(clip);
      if (!b) { dom.stageGizmo.classList.add('hidden'); return; }
      dom.stageGizmo.classList.remove('hidden');
      const box = $('.gizmo-box', dom.stageGizmo);
      const w = b.w * 100, h = b.h * 100;
      box.style.width = `${clamp(w, 2, 400)}%`;
      box.style.height = `${clamp(h, 2, 400)}%`;
      box.style.left = `${b.cx * 100 - clamp(w, 2, 400) / 2}%`;
      box.style.top = `${b.cy * 100 - clamp(h, 2, 400) / 2}%`;
      box.style.transform = `rotate(${b.rot || 0}deg)`;
    }

    return {
      init, layout, render, invalidate, setPlaying, seek, updateTransport, updateGizmo,
      syncVideos, clipSourceTime, rateAt, currentTransform, applyTransform,
      get compositor() { return comp; },
      get textures() { return textures; },
      get textRenderer() { return textRenderer; },
      get backing() { return { w: backingW, h: backingH }; },
      get sceneBuilder() { return builder; },
      get fps() { return lastFps; },
    };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Timeline
     ──────────────────────────────────────────────────────────────────────── */
  const Timeline = (() => {
    const TRACKS = ['overlay', 'main', 'text', 'audio'];
    let pad = 0;
    let viewW = 0;
    let drag = null;
    let rafFollow = 0;

    function pps() { return Store.state.pps; }
    function contentDuration() {
      return Math.max(Store.duration() + 3, 8);
    }

    function measure() {
      if (!dom.timelineViewport) return;
      viewW = dom.timelineViewport.clientWidth;
      pad = Math.round(viewW / 2);
      dom.timelineContent.style.paddingLeft = `${pad}px`;
      dom.timelineContent.style.paddingRight = `${pad}px`;
      dom.timelineContent.style.width = `${contentDuration() * pps() + pad * 2}px`;
    }

    function timeToX(t) { return pad + t * pps(); }
    function xToTime(x) {
      const scroll = dom.timelineScroll.scrollLeft;
      return Math.max(0, (x + scroll - pad) / pps());
    }

    function scrollToTime(t, smooth) {
      if (!dom.timelineScroll) return;
      const target = Math.max(0, pad + t * pps() - viewW / 2);
      if (smooth) {
        dom.timelineScroll.scrollTo({ left: target, behavior: 'smooth' });
      } else {
        dom.timelineScroll.scrollLeft = target;
      }
    }

    function follow() {
      if (rafFollow) cancelAnimationFrame(rafFollow);
      rafFollow = requestAnimationFrame(() => {
        rafFollow = 0;
        if (!dom.timelineScroll) return;
        const target = Math.max(0, pad + Store.state.playhead * pps() - viewW / 2);
        const cur = dom.timelineScroll.scrollLeft;
        if (Math.abs(cur - target) > 2) dom.timelineScroll.scrollLeft = target;
        renderRuler();
        renderSnapGuide();
      });
    }

    function renderRuler() {
      if (!dom.ruler) return;
      const scroll = dom.timelineScroll.scrollLeft;
      const startT = Math.max(0, (scroll - pad) / pps());
      const endT = (scroll + viewW - pad) / pps();
      const candidates = [0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120];
      const minPx = 56;
      let step = candidates.find((c) => c * pps() >= minPx) || 120;
      const sub = step / (pps() * step > 130 ? 4 : 2);

      const frag = document.createDocumentFragment();
      const first = Math.floor(startT / sub) * sub;
      for (let t = first; t <= endT + step; t += sub) {
        if (t < 0) continue;
        const x = timeToX(t);
        const major = Math.abs(t / step - Math.round(t / step)) < 0.001;
        const tick = document.createElement('i');
        tick.className = 'ruler-tick' + (major ? ' major' : '');
        tick.style.left = `${x}px`;
        tick.style.height = major ? '100%' : '42%';
        tick.style.top = major ? '0' : '58%';
        frag.appendChild(tick);
        if (major) {
          const label = document.createElement('span');
          label.className = 'ruler-label';
          label.style.left = `${x}px`;
          label.textContent = fmtRuler(t);
          frag.appendChild(label);
        }
      }
      dom.ruler.innerHTML = '';
      dom.ruler.appendChild(frag);
    }

    /** thumbnail data URL helpers */
    function thumbFor(clip) {
      return Media.thumbOf(clip.mediaId);
    }

    function clipEl(clip, track) {
      const el = document.createElement('div');
      el.className = `clip track-kind-${track}`;
      el.dataset.id = clip.id;
      el.dataset.track = track;
      el.style.left = `${timeToX(clip.start)}px`;
      el.style.width = `${Math.max(14, clip.dur * pps())}px`;
      if (clip.hidden) el.classList.add('is-muted');
      if (clip.muted) el.classList.add('is-muted');

      if (track === 'main' || track === 'overlay') {
        const t = thumbFor(clip);
        if (t) {
          const strip = document.createElement('div');
          strip.className = 'clip-filmstrip';
          const cellW = 46;
          const n = clamp(Math.round(clip.dur * pps() / cellW), 1, 14);
          for (let i = 0; i < n; i++) {
            const c = document.createElement('i');
            c.className = 'fs-cell';
            c.style.width = `${100 / n}%`;
            c.style.backgroundImage = `url("${t}")`;
            strip.appendChild(c);
          }
          el.appendChild(strip);
        }
        const label = document.createElement('div');
        label.className = 'clip-label';
        const kindIc = clip.kind === 'image' ? 'i-image' : 'i-film';
        const speedTxt = clip.speedCurve ? '· ramp' : (clip.speed && clip.speed !== 1 ? `· ${clip.speed.toFixed(2)}x` : '');
        label.innerHTML = `<svg class="ic"><use href="#${kindIc}"/></svg><span>${esc((Media.get(clip.mediaId) || {}).rec ? Media.get(clip.mediaId).rec.name : 'clip')} ${speedTxt}</span>`;
        el.appendChild(label);
      } else if (track === 'text') {
        el.classList.add('clip-text');
        const body = document.createElement('div');
        body.className = 'clip-text-body';
        body.textContent = (clip.text && clip.text.content) || 'Text';
        el.appendChild(body);
        const label = document.createElement('div');
        label.className = 'clip-label';
        label.innerHTML = `<svg class="ic"><use href="#i-text"/></svg><span>${clip.isCaption ? 'Caption' : 'Text'}</span>`;
        el.appendChild(label);
      } else if (track === 'audio') {
        const bars = clip.waveform || Media.waveformOf(clip.mediaId);
        const wave = document.createElement('div');
        wave.className = 'clip-wave' + (clip.vo ? ' vo' : '');
        if (bars && bars.length) {
          const n = clamp(Math.round(clip.dur * pps() / 3), 8, 120);
          for (let i = 0; i < n; i++) {
            const v = bars[Math.floor((i / n) * bars.length)] || 0.1;
            const b = document.createElement('i');
            b.style.height = `${Math.max(8, v * 88)}%`;
            wave.appendChild(b);
          }
        } else {
          for (let i = 0; i < 24; i++) {
            const b = document.createElement('i');
            b.style.height = `${20 + Math.random() * 60}%`;
            wave.appendChild(b);
          }
        }
        el.appendChild(wave);
        const label = document.createElement('div');
        label.className = 'clip-label';
        label.innerHTML = `<svg class="ic"><use href="#i-${clip.vo ? 'mic' : 'audio'}"/></svg><span>${esc((Media.get(clip.mediaId) || {}).rec ? Media.get(clip.mediaId).rec.name : 'audio')}</span>`;
        el.appendChild(label);
        if (clip.beats && clip.beats.length) {
          clip.beats.forEach((b) => {
            if (b < clip.start || b > clip.start + clip.dur) return;
            const dot = document.createElement('i');
            dot.className = 'clip-key on-aura';
            dot.style.left = `${((b - clip.start) / clip.dur) * 100}%`;
            dot.style.bottom = '1px';
            dot.style.width = '3px';
            dot.style.height = '100%';
            dot.style.borderRadius = '1px';
            dot.style.transform = 'none';
            dot.style.background = 'rgba(0,229,255,.75)';
            el.appendChild(dot);
          });
        }
      }

      // keyframe diamonds
      (clip.keyframes || []).forEach((k) => {
        const d = document.createElement('i');
        d.className = 'clip-key';
        d.style.left = `${(k.t / Math.max(0.01, clip.dur)) * 100}%`;
        el.appendChild(d);
      });

      // trim handles (not for text/audio captions? allow all)
      const l = document.createElement('div');
      l.className = 'clip-handle l';
      l.dataset.handle = 'l';
      const r = document.createElement('div');
      r.className = 'clip-handle r';
      r.dataset.handle = 'r';
      el.appendChild(l);
      el.appendChild(r);

      return el;
    }

    function renderTracks() {
      const p = Store.state.project;
      if (!p) return;
      TRACKS.forEach((track) => {
        const holder = $(`[data-clips="${track}"]`);
        if (!holder) return;
        const frag = document.createDocumentFragment();
        p.tracks[track].forEach((clip) => {
          const el = clipEl(clip, track);
          if (Store.state.selection && Store.state.selection.id === clip.id) el.classList.add('is-selected');
          frag.appendChild(el);
        });
        holder.innerHTML = '';
        holder.appendChild(frag);
        renderTransitionBadges(holder, p.tracks[track]);
      });

      const total = Store.duration();
      dom.timelineEmpty.classList.toggle('hidden', total > 0.01);
      dom.timelineContent.style.width = `${contentDuration() * pps() + pad * 2}px`;
      renderRuler();
      Preview.updateTransport();
    }

    function renderTransitionBadges(holder, clips) {
      clipPairs(clips).forEach(({ a, b }) => {
        const x = timeToX(a.start + a.dur);
        const badge = document.createElement('button');
        badge.className = 'transition-badge' + (!a.transitionOut || a.transitionOut.type === 'none' ? ' is-disabled' : '');
        badge.style.left = `${x}px`;
        badge.dataset.transition = a.id;
        badge.setAttribute('aria-label', 'Transition between clips');
        badge.innerHTML = `<svg class="ic"><use href="#i-magic"/></svg>`;
        badge.addEventListener('pointerdown', (ev) => ev.stopPropagation());
        badge.addEventListener('click', (ev) => {
          ev.stopPropagation();
          Store.select('main', a.id);
          Sheets.transition();
        });
        holder.appendChild(badge);
      });
    }

    function clipPairs(clips) {
      const out = [];
      const main = clips.filter((c) => c.kind === 'video' || c.kind === 'image');
      for (let i = 0; i < main.length - 1; i++) {
        const a = main[i], b = main[i + 1];
        if (Math.abs(a.start + a.dur - b.start) < 0.08) out.push({ a, b });
      }
      return out;
    }

    function selectAt(target) {
      const el = target.closest('.clip');
      if (!el) { Store.select(null); return false; }
      Store.select(el.dataset.track, el.dataset.id);
      return true;
    }

    /* ── clip dragging / trimming ── */
    function beginDrag(ev, el, handle) {
      const track = el.dataset.track;
      const clip = Store.state.project.tracks[track].find((c) => c.id === el.dataset.id);
      if (!clip) return;
      Store.select(track, clip.id);
      Store.pushUndo();
      const startX = ev.clientX;
      const origStart = clip.start;
      const origDur = clip.dur;
      const origIn = clip.in || 0;
      const origOut = clip.out == null ? origIn + origDur : clip.out;
      const others = edgesOf(track, clip.id);

      drag = {
        clip, track, el, handle, startX, origStart, origDur, origIn, origOut,
        moved: false, snapX: 0, others,
      };
      el.classList.add('is-dragging');
      el.setPointerCapture(ev.pointerId);
      dom.playhead.classList.add('is-scrubbing');

      const move = (ev2) => {
        if (!drag) return;
        const dx = ev2.clientX - startX;
        const dt = dx / pps();
        if (Math.abs(dx) > 3) drag.moved = true;
        let target = 0;
        let snapTo = null;

        if (!handle) {
          target = Math.max(0, origStart + dt);
          if (Store.state.snapping) {
            const cands = [];
            drag.others.forEach((e) => { cands.push(e, e - origDur); });
            cands.push(Store.state.playhead, 0);
            let best = null, bestD = 12 / pps();
            cands.forEach((c) => {
              const d = Math.abs(c - target);
              if (d < bestD) { bestD = d; best = c; }
            });
            if (best != null) { target = Math.max(0, best); snapTo = target; }
          }
          clip.start = +target.toFixed(4);
          el.style.left = `${timeToX(clip.start)}px`;
        } else if (handle === 'l') {
          let ns = origStart + dt;
          let nin = origIn + (ns - origStart) * (clip.speed || 1);
          const minDur = 0.1;
          if (ns < 0) { ns = 0; nin = origIn + (0 - origStart) * (clip.speed || 1); }
          if (origStart + origDur - ns < minDur) {
            ns = origStart + origDur - minDur;
            nin = origOut - minDur * (clip.speed || 1);
          }
          clip.start = +ns.toFixed(4);
          clip.in = Math.max(0, +nin.toFixed(4));
          clip.dur = +(origStart + origDur - ns).toFixed(4);
          clip.out = +(clip.in + clip.dur * (clip.speed || 1)).toFixed(4);
          el.style.left = `${timeToX(clip.start)}px`;
          el.style.width = `${Math.max(14, clip.dur * pps())}px`;
        } else {
          let nd = origDur + dt;
          const minDur = 0.1;
          const mediaMax = (Media.get(clip.mediaId) || {}).rec ? (Media.get(clip.mediaId).rec.duration || 1e9) : 1e9;
          const maxDurByMedia = (mediaMax - (clip.in || 0)) / (clip.speed || 1);
          nd = clamp(nd, minDur, Math.max(minDur, maxDurByMedia));
          if (Store.state.snapping) {
            const endT = clip.start + nd;
            let best = null, bestD = 12 / pps();
            drag.others.forEach((e) => { const d = Math.abs(e - endT); if (d < bestD) { bestD = d; best = e; } });
            if (best != null) nd = Math.max(minDur, best - clip.start);
          }
          clip.dur = +nd.toFixed(4);
          clip.out = +((clip.in || 0) + nd * (clip.speed || 1)).toFixed(4);
          el.style.width = `${Math.max(14, clip.dur * pps())}px`;
        }
        if (snapTo != null) showSnap(snapTo); else hideSnap();
        Preview.invalidate();
      };

      const up = (ev2) => {
        if (!drag) return;
        el.classList.remove('is-dragging');
        dom.playhead.classList.remove('is-scrubbing');
        hideSnap();
        try { el.releasePointerCapture(ev2.pointerId); } catch (e) {}
        if (drag.moved) {
          Store.markDirty('clip');
          haptic();
        }
        drag = null;
        renderTracks();
        Preview.invalidate();
      };

      el.addEventListener('pointermove', move);
      el.addEventListener('pointerup', up, { once: true });
      el.addEventListener('pointercancel', up, { once: true });
    }

    function edgesOf(track, excludeId) {
      const list = Store.state.project.tracks[track];
      const edges = [];
      list.forEach((c) => {
        if (c.id === excludeId) return;
        edges.push(c.start, c.start + c.dur);
      });
      return edges;
    }

    function showSnap(t) {
      if (!dom.snapGuide) return;
      const x = timeToX(t) - dom.timelineScroll.scrollLeft;
      dom.snapGuide.style.left = `${x}px`;
      dom.snapGuide.classList.remove('hidden');
    }
    function hideSnap() {
      if (!dom.snapGuide) return;
      dom.snapGuide.classList.add('hidden');
    }
    function renderSnapGuide() { /* reserved for magnet preview */ }

    /* ── scrubbing ── */
    function bindScrub() {
      const vp = dom.timelineViewport;
      if (!vp) return;
      let active = false;

      const begin = (ev) => {
        if (ev.target.closest('.clip') || ev.target.closest('.transition-badge')) return;
        active = true;
        dom.playhead.classList.add('is-scrubbing');
        const r = vp.getBoundingClientRect();
        const t = xToTime(ev.clientX - r.left);
        Preview.seek(t, { silent: true });
        vp.setPointerCapture(ev.pointerId);
      };
      const move = (ev) => {
        if (!active) return;
        const r = vp.getBoundingClientRect();
        Preview.seek(xToTime(ev.clientX - r.left), { silent: true });
      };
      const end = () => {
        active = false;
        dom.playhead.classList.remove('is-scrubbing');
        renderRuler();
      };

      vp.addEventListener('pointerdown', begin);
      vp.addEventListener('pointermove', move);
      vp.addEventListener('pointerup', end);
      vp.addEventListener('pointercancel', end);

      vp.addEventListener('click', (ev) => {
        if (ev.target.closest('.clip') || ev.target.closest('.transition-badge')) return;
        Store.select(null);
      });
    }

    function bindTrackPointer() {
      TRACKS.forEach((track) => {
        const holder = $(`[data-clips="${track}"]`);
        if (!holder) return;
        holder.addEventListener('pointerdown', (ev) => {
          const el = ev.target.closest('.clip');
          if (!el) return;
          const handle = ev.target.dataset && ev.target.dataset.handle;
          ev.stopPropagation();
          if (handle) beginDrag(ev, el, handle);
          else beginDrag(ev, el, null);
        });
        holder.addEventListener('click', (ev) => {
          const el = ev.target.closest('.clip');
          if (!el) return;
          Store.select(el.dataset.track, el.dataset.id);
        });
      });
    }

    function bindZoom() {
      if (dom.btnZoomIn) dom.btnZoomIn.addEventListener('click', () => setZoom(Store.state.pps * 1.35));
      if (dom.btnZoomOut) dom.btnZoomOut.addEventListener('click', () => setZoom(Store.state.pps / 1.35));
      if (dom.zoomRange) {
        dom.zoomRange.addEventListener('input', () => setZoom(+dom.zoomRange.value, true));
      }
      if (dom.btnSnap) {
        dom.btnSnap.addEventListener('click', () => {
          Store.state.snapping = !Store.state.snapping;
          dom.btnSnap.classList.toggle('is-on', Store.state.snapping);
          dom.btnSnap.style.color = Store.state.snapping ? '' : '#5f636e';
          toast(Store.state.snapping ? 'Magnetic snapping on' : 'Snapping off');
        });
      }
      if (dom.timelineScroll) {
        dom.timelineScroll.addEventListener('scroll', debounce(() => renderRuler(), 20), { passive: true });
      }
      window.addEventListener('resize', debounce(() => { measure(); renderTracks(); follow(); }, 120));
    }

    function setZoom(v, fromSlider) {
      const before = Store.state.playhead;
      Store.state.pps = clamp(v, 18, 220);
      if (dom.zoomRange && !fromSlider) dom.zoomRange.value = String(Math.round(Store.state.pps));
      measure();
      renderTracks();
      scrollToTime(before, false);
      renderRuler();
    }

    function setTrackHidden(track, hidden) {
      const t = dom.tracks.querySelector(`[data-track="${track}"]`);
      if (t) t.dataset.hidden = hidden ? '1' : '0';
      const btn = t && $('.track-toggle', t);
      if (btn) {
        btn.classList.toggle('is-off', !!hidden);
        const use = $('use', btn);
        if (use) use.setAttribute('href', hidden ? '#i-eye-off' : '#i-eye');
      }
      const p = Store.state.project;
      if (!p) return;
      const clips = p.tracks[track];
      if (track === 'main' || track === 'overlay' || track === 'text') {
        clips.forEach((c) => { c.hidden = !!hidden; });
        Store.markDirty('visibility');
      } else {
        clips.forEach((c) => { c.muted = !!hidden; });
        Store.markDirty('mute');
      }
      Preview.invalidate();
    }

    function bindTrackToggles() {
      $$('.track-toggle').forEach((btn) => {
        btn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          const track = btn.dataset.toggle;
          const row = btn.closest('.track');
          const hidden = row.dataset.hidden === '1';
          setTrackHidden(track, !hidden);
        });
      });
    }

    function init() {
      measure();
      bindScrub();
      bindTrackPointer();
      bindZoom();
      bindTrackToggles();
      renderTracks();
      scrollToTime(0, false);
    }

    function refresh() {
      measure();
      renderTracks();
    }

    function updateClipEl(clip, track) {
      const holder = $(`[data-clips="${track}"]`);
      if (!holder) return;
      const el = holder.querySelector(`[data-id="${clip.id}"]`);
      if (!el) return;
      el.style.left = `${timeToX(clip.start)}px`;
      el.style.width = `${Math.max(14, clip.dur * pps())}px`;
    }

    return { init, refresh, follow, renderTracks, setZoom, selectAt, scrollToTime, updateClipEl, measure, renderRuler, setTrackHidden };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Clip factories & edit operations
     ──────────────────────────────────────────────────────────────────────── */
  function newVideoClip(rec, start, track) {
    const isImage = rec.type === 'image';
    const dur = isImage ? 4 : Math.min(rec.duration || 5, 30);
    const clip = {
      id: uid('clip'),
      mediaId: rec.id,
      kind: isImage ? 'image' : 'video',
      track,
      start: start || 0,
      dur,
      in: 0,
      out: dur,
      speed: 1,
      speedCurve: null,
      reverse: false,
      freeze: false,
      freezeAt: 0,
      volume: track === 'main' ? 1 : 0,
      muted: false,
      filter: { preset: 'none' },
      chroma: { enabled: false, color: [0, 1, 0], similarity: 0.32, smooth: 0.12 },
      blend: 'normal',
      transform: track === 'overlay'
        ? { x: 0.24, y: -0.26, scale: 0.42, rot: 0, opacity: 1 }
        : { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 },
      keyframes: [],
      animIn: { type: 'none', duration: 0.5 },
      animOut: { type: 'none', duration: 0.5 },
      transitionOut: { type: 'none', duration: 0.5 },
    };
    return clip;
  }

  function newTextClip(start, content, opts) {
    const style = DEFAULT_TEXT_STYLE();
    if (content != null) style.content = content;
    if (opts && opts.style) Object.assign(style, opts.style);
    return {
      id: uid('clip'),
      kind: 'text',
      track: 'text',
      start: start || 0,
      dur: (opts && opts.dur) || 3,
      text: style,
      transform: { x: 0, y: (opts && opts.y != null) ? opts.y : 0.24, scale: 1, rot: 0, opacity: 1 },
      keyframes: [],
      isCaption: !!(opts && opts.isCaption),
      captionGroup: opts && opts.group ? opts.group : null,
      animIn: { type: 'none', duration: 0.4 },
      animOut: { type: 'none', duration: 0.4 },
    };
  }

  function newAudioClip(rec, start, opts) {
    const dur = rec.duration || 10;
    return {
      id: uid('clip'),
      kind: 'audio',
      track: 'audio',
      mediaId: rec.id,
      start: start || 0,
      dur: (opts && opts.dur) || dur,
      in: 0,
      out: (opts && opts.dur) || dur,
      volume: 1,
      fadeIn: 0,
      fadeOut: 0,
      denoise: !!(opts && opts.denoise),
      muted: false,
      vo: !!(opts && opts.vo),
      waveform: Media.waveformOf(rec.id),
      beats: [],
    };
  }

  function trackEnd(track) {
    const list = Store.state.project.tracks[track];
    return list.reduce((m, c) => Math.max(m, c.start + c.dur), 0);
  }

  const Ops = {
    splitSelected() {
      const clip = Store.selectionClip();
      const sel = Store.state.selection;
      if (!clip || !sel) return;
      const t = Store.state.playhead;
      if (t <= clip.start + 0.05 || t >= clip.start + clip.dur - 0.05) {
        toast('Move the playhead inside the clip');
        return;
      }
      Store.pushUndo();
      const local = t - clip.start;
      const left = deepClone(clip);
      const right = deepClone(clip);
      left.id = uid('clip');
      right.id = uid('clip');

      const rate = clip.speed || 1;
      left.dur = +local.toFixed(4);
      left.out = +((left.in || 0) + local * rate).toFixed(4);
      left.transitionOut = deepClone(clip.transitionOut);
      left.animOut = deepClone(clip.animOut);

      right.start = +t.toFixed(4);
      right.dur = +(clip.dur - local).toFixed(4);
      right.in = +left.out.toFixed(4);
      right.out = clip.out == null ? right.in + right.dur * rate : clip.out;
      right.animIn = deepClone(clip.animIn);
      right.keyframes = (clip.keyframes || [])
        .filter((k) => k.t >= local)
        .map((k) => Object.assign({}, k, { t: +(k.t - local).toFixed(4) }));
      left.keyframes = (clip.keyframes || [])
        .filter((k) => k.t < local)
        .map((k) => Object.assign({}, k));

      const list = Store.state.project.tracks[sel.track];
      const idx = list.findIndex((c) => c.id === clip.id);
      list.splice(idx, 1, left, right);
      Store.select(sel.track, right.id);
      Store.markDirty('split');
      Timeline.refresh();
      Preview.invalidate();
      toast('Clip split');
      haptic();
    },

    deleteSelected() {
      const sel = Store.state.selection;
      if (!sel) { toast('Select a clip first'); return; }
      Store.pushUndo();
      const list = Store.state.project.tracks[sel.track];
      const i = list.findIndex((c) => c.id === sel.id);
      if (i >= 0) list.splice(i, 1);
      Store.select(null);
      Store.markDirty('delete');
      Timeline.refresh();
      Preview.invalidate();
      toast('Deleted');
      haptic();
    },

    duplicateSelected() {
      const sel = Store.state.selection;
      if (!sel) return;
      const list = Store.state.project.tracks[sel.track];
      const clip = list.find((c) => c.id === sel.id);
      if (!clip) return;
      Store.pushUndo();
      const copy = deepClone(clip);
      copy.id = uid('clip');
      copy.start = +(clip.start + clip.dur).toFixed(4);
      if (copy.isCaption) { copy.isCaption = false; copy.captionGroup = null; }
      list.push(copy);
      Store.sortTracks(Store.state.project);
      Store.select(sel.track, copy.id);
      Store.markDirty('duplicate');
      Timeline.refresh();
      Preview.invalidate();
      toast('Duplicated');
    },

    toggleReverse() {
      const clip = Store.selectionClip();
      if (!clip || clip.kind !== 'video') { toast('Reverse works on video clips'); return; }
      Store.pushUndo();
      clip.reverse = !clip.reverse;
      Store.markDirty('reverse');
      Preview.invalidate();
      toast(clip.reverse ? 'Reversed' : 'Forward');
    },

    freezeFrame() {
      const clip = Store.selectionClip();
      if (!clip || clip.kind === 'image' || clip.kind === 'text') { toast('Select a video clip'); return; }
      Store.pushUndo();
      const local = clamp(Store.state.playhead - clip.start, 0, clip.dur);
      clip.freeze = true;
      clip.freezeAt = Preview.clipSourceTime(clip, local);
      clip._frozenDur = clip.dur;
      clip.speedCurve = null;
      Store.markDirty('freeze');
      Preview.invalidate();
      toast(`Frozen at ${fmtClock(clip.freezeAt)}`);
      haptic();
    },

    addKeyframe() {
      const clip = Store.selectionClip();
      if (!clip) { toast('Select a clip to keyframe'); return; }
      Store.pushUndo();
      const local = clamp(Store.state.playhead - clip.start, 0, clip.dur);
      const existing = E.Keyframes.nearest(clip, local, 0.04);
      if (existing >= 0) {
        E.Keyframes.remove(clip, clip.keyframes[existing].t);
        toast('Keyframe removed');
      } else {
        E.Keyframes.add(clip, local);
        toast(`Keyframe at ${fmtClock(local)}`);
        haptic();
      }
      Store.markDirty('keyframe');
      Timeline.refresh();
      Preview.invalidate();
      Preview.updateGizmo();
    },
  };

  /* ────────────────────────────────────────────────────────────────────────
     Sheet framework
     ──────────────────────────────────────────────────────────────────────── */
  const Sheets = (() => {
    let openFlag = false;

    function show() {
      if (!dom.sheet || !dom.sheetScrim) return;
      openFlag = true;
      dom.sheet.classList.remove('hidden');
      dom.sheetScrim.classList.remove('hidden');
      requestAnimationFrame(() => {
        dom.sheet.classList.add('is-open');
        dom.sheetScrim.classList.add('is-open');
      });
    }

    function hide() {
      if (!dom.sheet) return;
      openFlag = false;
      dom.sheet.classList.remove('is-open');
      dom.sheetScrim.classList.remove('is-open');
      setTimeout(() => {
        if (!openFlag) {
          dom.sheet.classList.add('hidden');
          dom.sheetScrim.classList.add('hidden');
        }
      }, 280);
    }

    function open(title, build, footer) {
      if (!dom.sheet) return;
      dom.sheetTitle.textContent = title;
      dom.sheetBody.innerHTML = '';
      dom.sheetFooter.innerHTML = '';
      build(dom.sheetBody);
      if (footer) footer(dom.sheetFooter);
      show();
    }

    function bind() {
      if (dom.sheetClose) dom.sheetClose.addEventListener('click', hide);
      if (dom.sheetScrim) dom.sheetScrim.addEventListener('click', hide);
      if (dom.sheetGrab) {
        let startY = 0, dy = 0;
        const grab = dom.sheetGrab;
        grab.addEventListener('pointerdown', (ev) => {
          startY = ev.clientY;
          dy = 0;
          grab.setPointerCapture(ev.pointerId);
        });
        grab.addEventListener('pointermove', (ev) => {
          if (!startY) return;
          dy = Math.max(0, ev.clientY - startY);
          dom.sheet.style.transform = `translateY(${dy}px)`;
        });
        const release = () => {
          if (!startY) return;
          startY = 0;
          dom.sheet.style.transform = '';
          if (dy > 90) hide();
          dy = 0;
        };
        grab.addEventListener('pointerup', release);
        grab.addEventListener('pointercancel', release);
      }
      document.addEventListener('keydown', (ev) => {
        if (ev.key === 'Escape') {
          if (openFlag) hide();
          else if (dom.exportOverlay && !dom.exportOverlay.classList.contains('hidden')) Export.cancel();
        }
      });
    }

    /* ── UI builders ── */
    function section(label) {
      const f = document.createElement('div');
      f.className = 'field';
      const row = document.createElement('div');
      row.className = 'field-row';
      const l = document.createElement('span');
      l.className = 'field-label';
      l.textContent = label;
      row.appendChild(l);
      f.appendChild(row);
      f._row = row;
      return f;
    }

    function slider(opts) {
      const f = section(opts.label);
      const valueEl = document.createElement('span');
      valueEl.className = 'field-value';
      f._row.appendChild(valueEl);
      const input = document.createElement('input');
      input.type = 'range';
      input.className = 'slider';
      input.min = opts.min; input.max = opts.max; input.step = opts.step == null ? 0.01 : opts.step;
      input.value = opts.value;

      const paint = () => {
        const pct = ((input.value - opts.min) / (opts.max - opts.min)) * 100;
        input.style.setProperty('--fill', `${pct}%`);
        valueEl.textContent = opts.format ? opts.format(+input.value) : (+input.value).toFixed(2);
      };
      input.addEventListener('input', () => {
        paint();
        opts.onInput(+input.value);
      });
      f.appendChild(input);
      if (opts.hint) {
        const h = document.createElement('p');
        h.className = 'field-hint';
        h.textContent = opts.hint;
        f.appendChild(h);
      }
      requestAnimationFrame(paint);
      return { el: f, input, set(v) { input.value = v; paint(); } };
    }

    function segmented(opts) {
      const wrap = document.createElement('div');
      wrap.className = 'seg';
      const buttons = opts.options.map((o) => {
        const b = document.createElement('button');
        b.textContent = o.label;
        if (o.value === opts.value) b.classList.add('is-active');
        b.addEventListener('click', () => {
          buttons.forEach((x) => x.classList.remove('is-active'));
          b.classList.add('is-active');
          opts.onChange(o.value);
        });
        wrap.appendChild(b);
        return b;
      });
      return wrap;
    }

    function optGrid(opts) {
      const grid = document.createElement('div');
      grid.className = 'opt-grid' + (opts.cols ? ` cols-${opts.cols}` : '');
      opts.options.forEach((o) => {
        const b = document.createElement('button');
        b.className = 'opt' + (o.value === opts.value ? ' is-active' : '');
        if (o.swatch) {
          const sw = document.createElement('span');
          sw.className = 'opt-swatch';
          sw.style.background = o.swatch;
          b.appendChild(sw);
          const tag = document.createElement('span');
          tag.className = 'opt-tag';
          tag.textContent = o.label;
          b.appendChild(tag);
        } else {
          b.innerHTML = `<svg class="ic"><use href="#${o.icon || 'i-magic'}"/></svg>${esc(o.label)}`;
        }
        b.addEventListener('click', () => {
          Array.from(grid.children).forEach((c) => c.classList.remove('is-active'));
          b.classList.add('is-active');
          opts.onPick(o.value, b);
        });
        grid.appendChild(b);
      });
      return grid;
    }

    function toggleRow(opts) {
      const row = document.createElement('div');
      row.className = 'toggle-row';
      const copy = document.createElement('div');
      copy.className = 'toggle-copy';
      copy.innerHTML = `<b>${esc(opts.label)}</b>${opts.hint ? `<span>${esc(opts.hint)}</span>` : ''}`;
      const sw = document.createElement('button');
      sw.className = 'switch' + (opts.value ? ' is-on' : '');
      sw.setAttribute('aria-pressed', opts.value ? 'true' : 'false');
      sw.addEventListener('click', () => {
        const next = !sw.classList.contains('is-on');
        sw.classList.toggle('is-on', next);
        opts.onChange(next);
      });
      row.appendChild(copy);
      row.appendChild(sw);
      return row;
    }

    function colorRow(colors, current, onPick) {
      const row = document.createElement('div');
      row.className = 'color-row';
      colors.forEach((c) => {
        const b = document.createElement('button');
        b.className = 'swatch' + (c === current ? ' is-active' : '');
        b.style.background = c;
        b.addEventListener('click', () => {
          Array.from(row.children).forEach((x) => x.classList.remove('is-active'));
          b.classList.add('is-active');
          onPick(c);
        });
        row.appendChild(b);
      });
      return row;
    }

    /* ── tool sheets ── */
    function transition() {
      const clip = Store.selectionClip();
      if (!clip) return;
      const tr = clip.transitionOut || (clip.transitionOut = { type: 'none', duration: 0.5 });
      open('Transition', (body) => {
        const grid = optGrid({
          cols: 3,
          value: tr.type,
          options: E.TRANSITION_TYPES.map((t) => ({ value: t.id, label: t.label, icon: 'i-magic' })),
          onPick: (v) => {
            Store.pushUndo();
            tr.type = v;
            Store.markDirty('transition');
            Timeline.refresh();
            Preview.invalidate();
            durSlider.el.style.opacity = v === 'none' ? '.4' : '1';
            durSlider.input.disabled = v === 'none';
          },
        });
        const f = section('Transition type');
        f.appendChild(grid);
        body.appendChild(f);

        const durSlider = slider({
          label: 'Duration',
          min: 0.2, max: 2.0, step: 0.05,
          value: tr.duration || 0.5,
          format: (v) => `${v.toFixed(2)}s`,
          onInput: (v) => {
            tr.duration = v;
            Store.markDirty('transition');
            Preview.invalidate();
          },
        });
        body.appendChild(durSlider.el);
        const hint = document.createElement('p');
        hint.className = 'field-hint';
        hint.textContent = 'Transition is placed at the cut between this clip and the next one on the main track.';
        body.appendChild(hint);
      }, (foot) => {
        const reset = document.createElement('button');
        reset.className = 'btn-ghost sm';
        reset.textContent = 'Reset';
        reset.addEventListener('click', () => {
          Store.pushUndo();
          clip.transitionOut = { type: 'none', duration: 0.5 };
          Store.markDirty('transition');
          Timeline.refresh();
          Preview.invalidate();
          hide();
        });
        foot.appendChild(reset);
      });
    }

    function speed() {
      const clip = Store.selectionClip();
      if (!clip) return;
      open('Speed', (body) => {
        const speedVal = { v: clip.speed || 1 };
        const curve = clip.speedCurve;

        const s = slider({
          label: 'Normal speed',
          min: 0.1, max: 8, step: 0.05,
          value: clip.speedCurve ? 1 : (clip.speed || 1),
          format: (v) => `${v.toFixed(2)}×`,
          onInput: (v) => {
            clip.speed = v;
            clip.speedCurve = null;
            const m = Media.get(clip.mediaId);
            const maxDur = m ? (m.rec.duration || 1e9) : 1e9;
            const newDur = Math.min((clip.out - clip.in) / v, Math.max(0.1, maxDur / v));
            clip.dur = +Math.max(0.1, newDur).toFixed(4);
            Store.markDirty('speed');
            Preview.invalidate();
            Timeline.refresh();
          },
        });
        body.appendChild(s.el);

        const rampField = section('Speed curve');
        const rampGrid = optGrid({
          cols: 4,
          value: curve ? curve.preset : 'none',
          options: [
            { value: 'none', label: 'None', icon: 'i-magic' },
            { value: 'montage', label: 'Montage', icon: 'i-speed' },
            { value: 'hero', label: 'Hero', icon: 'i-speed' },
            { value: 'bullet', label: 'Bullet', icon: 'i-speed' },
            { value: 'jumpcut', label: 'Jump', icon: 'i-speed' },
          ],
          onPick: (v) => {
            Store.pushUndo();
            if (v === 'none') {
              clip.speedCurve = null;
            } else {
              const preset = E.SPEED_PRESETS[v];
              clip.speedCurve = { preset: v, ease: 'smooth', points: deepClone(preset.points) };
            }
            Store.markDirty('speed');
            Preview.invalidate();
            Timeline.refresh();
            s.input.disabled = v !== 'none';
            s.el.style.opacity = v === 'none' ? '1' : '.45';
          },
        });
        rampField.appendChild(rampGrid);
        body.appendChild(rampField);

        const audioNote = document.createElement('p');
        audioNote.className = 'field-hint';
        audioNote.textContent = 'Audio pitch is preserved automatically for both constant speed and ramp curves (0.1×–8×).';
        body.appendChild(audioNote);

        body.appendChild(toggleRow({
          label: 'Reverse clip',
          hint: 'Plays the media backwards. Preview seeks frame by frame.',
          value: !!clip.reverse,
          onChange: (v) => {
            Store.pushUndo();
            clip.reverse = v;
            Store.markDirty('reverse');
            Preview.invalidate();
          },
        }));
      });
    }

    function volume() {
      const clip = Store.selectionClip();
      if (!clip) return;
      open('Volume', (body) => {
        const f = section('Clip volume');
        const val = document.createElement('span');
        val.className = 'field-value';
        val.textContent = `${Math.round((clip.volume == null ? 1 : clip.volume) * 100)}%`;
        f._row.appendChild(val);
        const input = document.createElement('input');
        input.type = 'range'; input.className = 'slider';
        input.min = 0; input.max = 2; input.step = 0.01;
        input.value = clip.volume == null ? 1 : clip.volume;
        const paint = () => {
          input.style.setProperty('--fill', `${(input.value / 2) * 100}%`);
          val.textContent = `${Math.round(input.value * 100)}%`;
        };
        input.addEventListener('input', () => {
          clip.volume = +input.value;
          paint();
          Store.markDirty('volume');
          Preview.syncVideos(Store.state.playhead, Store.state.playing);
        });
        f.appendChild(input);
        body.appendChild(f);
        requestAnimationFrame(paint);

        body.appendChild(toggleRow({
          label: 'Mute clip',
          value: !!clip.muted,
          onChange: (v) => {
            Store.pushUndo();
            clip.muted = v;
            Store.markDirty('mute');
            Preview.syncVideos(Store.state.playhead, Store.state.playing);
            Timeline.refresh();
          },
        }));

        if (clip.track === 'audio') {
          const fi = slider({
            label: 'Fade in', min: 0, max: 5, step: 0.05,
            value: clip.fadeIn || 0, format: (v) => `${v.toFixed(2)}s`,
            onInput: (v) => { clip.fadeIn = v; Store.markDirty('fade'); },
          });
          const fo = slider({
            label: 'Fade out', min: 0, max: 5, step: 0.05,
            value: clip.fadeOut || 0, format: (v) => `${v.toFixed(2)}s`,
            onInput: (v) => { clip.fadeOut = v; Store.markDirty('fade'); },
          });
          body.appendChild(fi.el);
          body.appendChild(fo.el);
          body.appendChild(toggleRow({
            label: 'Noise reduction',
            hint: 'High-pass + presence dip + compressor for clean voiceover.',
            value: !!clip.denoise,
            onChange: (v) => {
              Store.pushUndo();
              clip.denoise = v;
              Store.markDirty('denoise');
              Mixer.stopAll();
              Mixer.sync(Store.state.project, Store.state.playing, Store.state.playhead, true);
            },
          }));
        }

        if (clip.track !== 'audio' && clip.track !== 'text') {
          body.appendChild(toggleRow({
            label: 'Enable clip audio',
            hint: 'Main-track audio is mixed with the music track.',
            value: (clip.volume || 0) > 0,
            onChange: (v) => {
              Store.pushUndo();
              clip.volume = v ? 1 : 0;
              Store.markDirty('volume');
              Preview.syncVideos(Store.state.playhead, Store.state.playing);
            },
          }));
        }
      });
    }

    function animation() {
      const clip = Store.selectionClip();
      if (!clip) return;
      open('Animation', (body) => {
        const mk = (label, key) => {
          const f = section(label);
          if (!clip[key]) clip[key] = { type: 'none', duration: 0.5 };
          const cur = clip[key];
          f.appendChild(optGrid({
            cols: 3,
            value: cur.type,
            options: E.ANIM_TYPES.map((a) => ({ value: a.id, label: a.label, icon: 'i-anim' })),
            onPick: (v) => {
              Store.pushUndo();
              cur.type = v;
              Store.markDirty('animation');
              Preview.invalidate();
            },
          }));
          const d = slider({
            label: `${label} duration`, min: 0.1, max: 2, step: 0.05,
            value: cur.duration || 0.5, format: (v) => `${v.toFixed(2)}s`,
            onInput: (v) => { cur.duration = v; Store.markDirty('animation'); Preview.invalidate(); },
          });
          body.appendChild(f);
          body.appendChild(d.el);
        };
        mk('In animation', 'animIn');
        mk('Out animation', 'animOut');

        body.appendChild(toggleRow({
          label: 'Combo animation',
          hint: 'Mirror the in animation on the way out.',
          value: !!(clip.animOut && clip.animIn && clip.animOut.type === clip.animIn.type && clip.animIn.type !== 'none'),
          onChange: (v) => {
            Store.pushUndo();
            if (v) {
              clip.animIn = clip.animIn || { type: 'pop', duration: 0.5 };
              clip.animOut = { type: clip.animIn.type, duration: clip.animIn.duration };
            } else {
              clip.animOut = { type: 'none', duration: 0.5 };
            }
            Store.markDirty('animation');
            Preview.invalidate();
          },
        }));
      });
    }

    function filter() {
      const clip = Store.selectionClip();
      if (!clip) return;
      if (!clip.filter) clip.filter = { preset: 'none' };
      open('Filters', (body) => {
        const f = section('Cinematic presets');
        f.appendChild(optGrid({
          cols: 4,
          value: clip.filter.preset || 'none',
          options: E.FILTERS.map((p) => ({ value: p.id, label: p.label, icon: 'i-filter' })),
          onPick: (v) => {
            Store.pushUndo();
            clip.filter.preset = v;
            Store.markDirty('filter');
            Preview.invalidate();
            toast(`Filter: ${(E.FILTERS.find((x) => x.id === v) || {}).label || v}`);
          },
        }));
        body.appendChild(f);

        const strength = slider({
          label: 'Preset intensity',
          min: 0, max: 1, step: 0.01,
          value: typeof clip.filter.intensity === 'number' ? clip.filter.intensity : 1,
          format: (v) => `${Math.round(v * 100)}%`,
          onInput: (v) => { clip.filter.intensity = v; Store.markDirty('filter'); Preview.invalidate(); },
        });
        body.appendChild(strength.el);

        const note = document.createElement('p');
        note.className = 'field-hint';
        note.textContent = 'Presets are GPU shader curves (no LUT download). Combine with Adjust for full grade control.';
        body.appendChild(note);
      });
    }

    function adjust() {
      const clip = Store.selectionClip();
      if (!clip) return;
      if (!clip.filter) clip.filter = { preset: 'none' };
      const F = clip.filter;
      open('Adjust', (body) => {
        const defs = [
          { key: 'brightness', label: 'Brightness', min: -0.5, max: 0.5, def: 0 },
          { key: 'contrast', label: 'Contrast', min: 0.4, max: 2, def: 1 },
          { key: 'saturation', label: 'Saturation', min: 0, max: 2.4, def: 1 },
          { key: 'exposure', label: 'Exposure', min: -1.5, max: 1.5, def: 0 },
          { key: 'highlights', label: 'Highlights', min: -1, max: 1, def: 0 },
          { key: 'shadows', label: 'Shadows', min: -1, max: 1, def: 0 },
          { key: 'temp', label: 'Temperature', min: -1, max: 1, def: 0 },
          { key: 'tint', label: 'Tint', min: -1, max: 1, def: 0 },
          { key: 'sharpen', label: 'Sharpen', min: 0, max: 1.5, def: 0 },
          { key: 'vignette', label: 'Vignette', min: 0, max: 1.6, def: 0 },
        ];
        const sliders = {};
        defs.forEach((d) => {
          const s = slider({
            label: d.label, min: d.min, max: d.max, step: 0.01,
            value: typeof F[d.key] === 'number' ? F[d.key] : d.def,
            format: (v) => (Math.abs(v) < 10 ? v.toFixed(2) : v.toFixed(0)),
            onInput: (v) => { F[d.key] = v; Store.markDirty('adjust'); Preview.invalidate(); },
          });
          sliders[d.key] = s;
          body.appendChild(s.el);
        });
        const reset = document.createElement('button');
        reset.className = 'btn-ghost sm';
        reset.textContent = 'Reset all';
        reset.style.width = '100%';
        reset.addEventListener('click', () => {
          Store.pushUndo();
          defs.forEach((d) => { F[d.key] = d.def; sliders[d.key].set(d.def); });
          Store.markDirty('adjust');
          Preview.invalidate();
        });
        body.appendChild(reset);
      });
    }

    function blend() {
      const clip = Store.selectionClip();
      if (!clip) return;
      open('Blend & chroma', (body) => {
        const f = section('Blend mode');
        f.appendChild(optGrid({
          cols: 4,
          value: clip.blend || 'normal',
          options: [
            { value: 'normal', label: 'Normal', icon: 'i-image' },
            { value: 'screen', label: 'Screen', icon: 'i-magic' },
            { value: 'multiply', label: 'Multiply', icon: 'i-magic' },
            { value: 'overlay', label: 'Overlay', icon: 'i-magic' },
          ],
          onPick: (v) => {
            Store.pushUndo();
            clip.blend = v;
            Store.markDirty('blend');
            Preview.invalidate();
          },
        }));
        body.appendChild(f);

        if (!clip.chroma) clip.chroma = { enabled: false, color: [0, 1, 0], similarity: 0.32, smooth: 0.12 };
        const ch = clip.chroma;
        body.appendChild(toggleRow({
          label: 'Chroma key / green screen',
          hint: 'Removes the keyed colour and suppresses green spill in one pass.',
          value: !!ch.enabled,
          onChange: (v) => {
            Store.pushUndo();
            ch.enabled = v;
            Store.markDirty('chroma');
            Preview.invalidate();
          },
        }));

        const sim = slider({
          label: 'Similarity', min: 0.02, max: 0.9, step: 0.01,
          value: ch.similarity, format: (v) => v.toFixed(2),
          onInput: (v) => { ch.similarity = v; Store.markDirty('chroma'); Preview.invalidate(); },
        });
        const smooth = slider({
          label: 'Smoothness', min: 0.01, max: 0.6, step: 0.01,
          value: ch.smooth, format: (v) => v.toFixed(2),
          onInput: (v) => { ch.smooth = v; Store.markDirty('chroma'); Preview.invalidate(); },
        });
        body.appendChild(sim.el);
        body.appendChild(smooth.el);

        const colourLabel = section('Key colour');
        colourLabel.appendChild(colorRow(
          ['#00ff00', '#0047ff', '#00e5ff', '#ff00ff', '#ffffff', '#000000'],
          rgbToHex(ch.color),
          (hex) => {
            ch.color = hexToRgb(hex);
            ch.enabled = true;
            Store.markDirty('chroma');
            Preview.invalidate();
          }
        ));
        body.appendChild(colourLabel);
      });
    }

    function text() {
      const clip = Store.selectionClip();
      if (!clip || (clip.kind !== 'text' && clip.track !== 'text')) return;
      const st = clip.text;
      open('Text', (body) => {
        const ta = document.createElement('textarea');
        ta.className = 'textarea';
        ta.value = st.content || '';
        ta.placeholder = 'Type your text…';
        ta.addEventListener('input', () => {
          st.content = ta.value;
          Store.markDirty('text');
          Preview.invalidate();
          Timeline.refresh();
        });
        body.appendChild(ta);

        const fontField = section('Font');
        fontField.appendChild(optGrid({
          cols: 3,
          value: st.font,
          options: FONT_OPTIONS.map((f) => ({ value: f.id, label: f.label, icon: 'i-text' })),
          onPick: (v) => { st.font = v; Store.markDirty('text'); Preview.invalidate(); },
        }));
        body.appendChild(fontField);

        body.appendChild(slider({
          label: 'Size', min: 0.02, max: 0.22, step: 0.002,
          value: st.size, format: (v) => `${Math.round(v * 1000) / 10}%`,
          onInput: (v) => { st.size = v; Store.markDirty('text'); Preview.invalidate(); Preview.updateGizmo(); },
        }).el);

        body.appendChild(slider({
          label: 'Opacity', min: 0, max: 1, step: 0.01,
          value: st.opacity == null ? 1 : st.opacity, format: (v) => `${Math.round(v * 100)}%`,
          onInput: (v) => { st.opacity = v; Store.markDirty('text'); Preview.invalidate(); },
        }).el);

        body.appendChild(slider({
          label: 'Letter spacing', min: -0.02, max: 0.1, step: 0.002,
          value: st.letterSpacing || 0, format: (v) => v.toFixed(3),
          onInput: (v) => { st.letterSpacing = v; Store.markDirty('text'); Preview.invalidate(); },
        }).el);

        body.appendChild(slider({
          label: 'Curve', min: -1, max: 1, step: 0.02,
          value: st.curve || 0, format: (v) => (v === 0 ? 'off' : v.toFixed(2)),
          onInput: (v) => { st.curve = v; Store.markDirty('text'); Preview.invalidate(); },
        }).el);

        const colField = section('Fill colour');
        colField.appendChild(colorRow(
          ['#ffffff', '#00e5ff', '#ffd166', '#ff4d61', '#33e6a1', '#b28dff', '#000000'],
          st.color, (c) => { st.color = c; Store.markDirty('text'); Preview.invalidate(); }
        ));
        body.appendChild(colField);
      }, (foot) => {
        const styleBtn = document.createElement('button');
        styleBtn.className = 'btn-primary sm';
        styleBtn.textContent = 'More style';
        styleBtn.addEventListener('click', () => textStyle());
        foot.appendChild(styleBtn);
      });
    }

    function textStyle() {
      const clip = Store.selectionClip();
      if (!clip || clip.kind !== 'text') return;
      const st = clip.text;
      open('Text style', (body) => {
        const outline = slider({
          label: 'Outline stroke', min: 0, max: 0.12, step: 0.002,
          value: (st.outline && st.outline.width) || 0, format: (v) => v.toFixed(3),
          onInput: (v) => { st.outline = { width: v, color: (st.outline && st.outline.color) || '#000' }; Store.markDirty('style'); Preview.invalidate(); },
        });
        body.appendChild(outline.el);

        const oc = section('Outline colour');
        oc.appendChild(colorRow(['#000000', '#ffffff', '#00e5ff', '#ff4d61'], (st.outline && st.outline.color) || '#000000', (c) => {
          st.outline = { width: (st.outline && st.outline.width) || 0.03, color: c };
          Store.markDirty('style'); Preview.invalidate();
        }));
        body.appendChild(oc);

        body.appendChild(slider({
          label: 'Drop shadow', min: 0, max: 0.3, step: 0.005,
          value: (st.shadow && st.shadow.blur) || 0, format: (v) => v.toFixed(3),
          onInput: (v) => { st.shadow = Object.assign({ color: 'rgba(0,0,0,.6)', x: 0, y: 0.02 }, st.shadow, { blur: v }); Store.markDirty('style'); Preview.invalidate(); },
        }).el);

        body.appendChild(slider({
          label: 'Glow', min: 0, max: 0.6, step: 0.01,
          value: (st.glow && st.glow.size) || 0, format: (v) => v.toFixed(2),
          onInput: (v) => { st.glow = { size: v, color: (st.glow && st.glow.color) || '#00e5ff' }; Store.markDirty('style'); Preview.invalidate(); },
        }).el);

        const gl = section('Glow colour');
        gl.appendChild(colorRow(['#00e5ff', '#ff4d61', '#ffd166', '#b28dff'], (st.glow && st.glow.color) || '#00e5ff', (c) => {
          st.glow = { size: (st.glow && st.glow.size) || 0.2, color: c };
          Store.markDirty('style'); Preview.invalidate();
        }));
        body.appendChild(gl);

        body.appendChild(toggleRow({
          label: 'Rounded background pill',
          hint: 'Great for captions and lower thirds.',
          value: !!(st.pill && st.pill.enabled),
          onChange: (v) => {
            st.pill = Object.assign({ color: 'rgba(0,0,0,.55)', radius: 0.5, padX: 0.55, padY: 0.26 }, st.pill, { enabled: v });
            Store.markDirty('style'); Preview.invalidate();
          },
        }));

        if (st.pill && st.pill.enabled) {
          const pc = section('Pill colour');
          pc.appendChild(colorRow(
            ['rgba(0,0,0,.55)', 'rgba(0,0,0,.8)', 'rgba(0,229,255,.85)', 'rgba(255,77,97,.85)', 'rgba(255,255,255,.92)'],
            st.pill.color,
            (c) => { st.pill.color = c; Store.markDirty('style'); Preview.invalidate(); }
          ));
          body.appendChild(pc);
        }

        const animField = section('Kinetic animation');
        animField.appendChild(optGrid({
          cols: 3,
          value: st.anim || 'none',
          options: TEXT_ANIM_OPTIONS.map((a) => ({ value: a.id, label: a.label, icon: 'i-anim' })),
          onPick: (v) => {
            st.anim = v;
            Store.markDirty('style');
            Preview.invalidate();
          },
        }));
        body.appendChild(animField);

        body.appendChild(slider({
          label: 'Animation speed', min: 6, max: 90, step: 1,
          value: st.animSpeed || 26, format: (v) => `${v} cps`,
          onInput: (v) => { st.animSpeed = v; Store.markDirty('style'); Preview.invalidate(); },
        }).el);

        const hl = section('Karaoke highlight colour');
        hl.appendChild(colorRow(['#00e5ff', '#ffd166', '#33e6a1', '#ff4d61'], st.highlight || '#00e5ff', (c) => {
          st.highlight = c; Store.markDirty('style'); Preview.invalidate();
        }));
        body.appendChild(hl);
      });
    }

    function clipTiming() {
      const clip = Store.selectionClip();
      if (!clip) return;
      open('Clip timing', (body) => {
        body.appendChild(slider({
          label: 'Start', min: 0, max: Math.max(10, Store.duration() + 2), step: 0.01,
          value: clip.start, format: (v) => fmtClock(v),
          onInput: (v) => { clip.start = v; Store.markDirty('timing'); Preview.invalidate(); Timeline.refresh(); },
        }).el);
        body.appendChild(slider({
          label: 'Duration', min: 0.1, max: 60, step: 0.05,
          value: clip.dur, format: (v) => `${v.toFixed(2)}s`,
          onInput: (v) => {
            clip.dur = v;
            if (clip.track !== 'text') clip.out = (clip.in || 0) + v * (clip.speed || 1);
            Store.markDirty('timing'); Preview.invalidate(); Timeline.refresh();
          },
        }).el);
        if (clip.track !== 'text') {
          body.appendChild(slider({
            label: 'Source in-point', min: 0, max: Math.max(1, (Media.get(clip.mediaId) || { rec: {} }).rec.duration || 20), step: 0.01,
            value: clip.in || 0, format: (v) => fmtClock(v),
            onInput: (v) => {
              clip.in = v;
              clip.out = +(v + clip.dur * (clip.speed || 1)).toFixed(4);
              Store.markDirty('timing'); Preview.invalidate();
            },
          }).el);
        }
      });
    }

    function captionBatch() {
      const sel = Store.selectionClip();
      const group = (sel && sel.captionGroup) || CAPTION_GROUP;
      const clips = Store.state.project.tracks.text.filter((c) => c.captionGroup === group);
      if (!clips.length) { toast('No captions yet'); return; }
      const first = clips[0];
      open(`Caption style · ${clips.length} blocks`, (body) => {
        const hint = document.createElement('p');
        hint.className = 'field-hint';
        hint.textContent = 'Edits apply to every caption in this batch.';
        body.appendChild(hint);

        body.appendChild(slider({
          label: 'Font size', min: 0.03, max: 0.14, step: 0.002,
          value: first.text.size, format: (v) => `${(v * 100).toFixed(1)}%`,
          onInput: (v) => { clips.forEach((c) => { c.text.size = v; }); Store.markDirty('caption-style'); Preview.invalidate(); },
        }).el);

        body.appendChild(slider({
          label: 'Bottom offset', min: 0.05, max: 0.45, step: 0.005,
          value: first.transform.y, format: (v) => v.toFixed(3),
          onInput: (v) => { clips.forEach((c) => { c.transform.y = v; }); Store.markDirty('caption-style'); Preview.invalidate(); Preview.updateGizmo(); },
        }).el);

        const colours = section('Text colour');
        colours.appendChild(colorRow(['#ffffff', '#ffe066', '#00e5ff', '#ff4d61'], first.text.color, (c) => {
          clips.forEach((cl) => { cl.text.color = c; });
          Store.markDirty('caption-style'); Preview.invalidate();
        }));
        body.appendChild(colours);

        body.appendChild(toggleRow({
          label: 'Background pill',
          value: !!(first.text.pill && first.text.pill.enabled),
          onChange: (v) => {
            clips.forEach((c) => {
              c.text.pill = Object.assign({ color: 'rgba(0,0,0,.55)', radius: 0.5, padX: 0.5, padY: 0.24 }, c.text.pill, { enabled: v });
            });
            Store.markDirty('caption-style'); Preview.invalidate();
          },
        }));

        const animField = section('Kinetic animation');
        animField.appendChild(optGrid({
          cols: 3,
          value: first.text.anim || 'none',
          options: TEXT_ANIM_OPTIONS.map((a) => ({ value: a.id, label: a.label, icon: 'i-anim' })),
          onPick: (v) => {
            clips.forEach((c) => { c.text.anim = v; });
            Store.markDirty('caption-style'); Preview.invalidate();
          },
        }));
        body.appendChild(animField);
      });
    }

    return {
      show, hide, bind, open, section, slider, segmented, optGrid, toggleRow, colorRow,
      transition, speed, volume, animation, filter, adjust, blend, text, textStyle,
      clipTiming, captionBatch,
    };
  })();

  const rgbToHex = (arr) => {
    if (!arr) return '#00ff00';
    return '#' + arr.slice(0, 3).map((v) => Math.round(clamp(v, 0, 1) * 255).toString(16).padStart(2, '0')).join('');
  };
  const hexToRgb = (hex) => {
    const m = /^#?([0-9a-f]{6})$/i.exec(hex);
    if (!m) return [0, 1, 0];
    const n = parseInt(m[1], 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
  };

  /* ────────────────────────────────────────────────────────────────────────
     Toolbar
     ──────────────────────────────────────────────────────────────────────── */
  const Toolbar = (() => {
    const base = [
      { id: 'media', icon: 'i-plus', label: 'Media', run: () => Files.pickMedia() },
      { id: 'text', icon: 'i-text', label: 'Text', run: () => addTextClip() },
      { id: 'audio', icon: 'i-audio', label: 'Audio', run: () => Files.pickAudio() },
      { id: 'caption', icon: 'i-captions', label: 'Captions', run: () => Captions.openDialog() },
    ];

    const videoTools = [
      { id: 'split', icon: 'i-scissors', label: 'Split', run: () => Ops.splitSelected() },
      { id: 'speed', icon: 'i-speed', label: 'Speed', run: () => Sheets.speed() },
      { id: 'volume', icon: 'i-volume', label: 'Volume', run: () => Sheets.volume() },
      { id: 'anim', icon: 'i-anim', label: 'Animation', run: () => Sheets.animation() },
      { id: 'filter', icon: 'i-filter', label: 'Filter', run: () => Sheets.filter() },
      { id: 'adjust', icon: 'i-adjust', label: 'Adjust', run: () => Sheets.adjust() },
      { id: 'key', icon: 'i-key', label: 'Keyframe', run: () => Ops.addKeyframe() },
      { id: 'reverse', icon: 'i-reverse', label: 'Reverse', run: () => Ops.toggleReverse() },
      { id: 'freeze', icon: 'i-freeze', label: 'Freeze', run: () => Ops.freezeFrame() },
      { id: 'dup', icon: 'i-copy', label: 'Duplicate', run: () => Ops.duplicateSelected() },
      { id: 'del', icon: 'i-trash', label: 'Delete', run: () => Ops.deleteSelected(), danger: true },
    ];

    const overlayTools = [
      { id: 'split', icon: 'i-scissors', label: 'Split', run: () => Ops.splitSelected() },
      { id: 'blend', icon: 'i-magic', label: 'Blend', run: () => Sheets.blend() },
      { id: 'speed', icon: 'i-speed', label: 'Speed', run: () => Sheets.speed() },
      { id: 'volume', icon: 'i-volume', label: 'Volume', run: () => Sheets.volume() },
      { id: 'anim', icon: 'i-anim', label: 'Animation', run: () => Sheets.animation() },
      { id: 'filter', icon: 'i-filter', label: 'Filter', run: () => Sheets.filter() },
      { id: 'adjust', icon: 'i-adjust', label: 'Adjust', run: () => Sheets.adjust() },
      { id: 'key', icon: 'i-key', label: 'Keyframe', run: () => Ops.addKeyframe() },
      { id: 'dup', icon: 'i-copy', label: 'Duplicate', run: () => Ops.duplicateSelected() },
      { id: 'del', icon: 'i-trash', label: 'Delete', run: () => Ops.deleteSelected(), danger: true },
    ];

    const textTools = [
      { id: 'edit', icon: 'i-text', label: 'Edit', run: () => Sheets.text() },
      { id: 'style', icon: 'i-magic', label: 'Style', run: () => Sheets.textStyle() },
      { id: 'anim', icon: 'i-anim', label: 'Animation', run: () => Sheets.animation() },
      { id: 'timing', icon: 'i-expand', label: 'Timing', run: () => Sheets.clipTiming() },
      { id: 'key', icon: 'i-key', label: 'Keyframe', run: () => Ops.addKeyframe() },
      { id: 'batch', icon: 'i-captions', label: 'Batch', run: () => Sheets.captionBatch() },
      { id: 'dup', icon: 'i-copy', label: 'Duplicate', run: () => Ops.duplicateSelected() },
      { id: 'del', icon: 'i-trash', label: 'Delete', run: () => Ops.deleteSelected(), danger: true },
    ];

    const audioTools = [
      { id: 'volume', icon: 'i-volume', label: 'Volume', run: () => Sheets.volume() },
      { id: 'fade', icon: 'i-anim', label: 'Fades', run: () => Sheets.volume() },
      { id: 'beats', icon: 'i-snap', label: 'Beats', run: () => AudioTools.beatSheet() },
      { id: 'denoise', icon: 'i-magic', label: 'Denoise', run: () => AudioTools.toggleDenoise() },
      { id: 'split', icon: 'i-scissors', label: 'Split', run: () => Ops.splitSelected() },
      { id: 'dup', icon: 'i-copy', label: 'Duplicate', run: () => Ops.duplicateSelected() },
      { id: 'del', icon: 'i-trash', label: 'Delete', run: () => Ops.deleteSelected(), danger: true },
    ];

    function toolsFor() {
      const sel = Store.state.selection;
      if (!sel) return base;
      const clip = Store.selectionClip();
      if (!clip) return base;
      if (clip.track === 'main') return videoTools;
      if (clip.track === 'overlay') return overlayTools;
      if (clip.track === 'text') return textTools;
      if (clip.track === 'audio') return audioTools;
      return base;
    }

    function render() {
      if (!dom.toolbar) return;
      const tools = toolsFor();
      dom.toolbar.innerHTML = '';
      tools.forEach((t) => {
        const b = document.createElement('button');
        b.className = 'tool' + (t.danger ? ' danger' : '');
        b.innerHTML = `<svg class="ic"><use href="#${t.icon}"/></svg><span>${esc(t.label)}</span>`;
        b.addEventListener('click', () => {
          try { t.run(); } catch (e) { console.error(e); toast('Action failed', true); }
        });
        dom.toolbar.appendChild(b);
      });
      if (dom.toolbarHint) {
        const has = !!Store.state.selection;
        dom.toolbarHint.textContent = has ? '' : 'Select a clip for tools';
        dom.toolbarHint.classList.toggle('is-visible', !has);
      }
    }

    return { render, toolsFor };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Files / import
     ──────────────────────────────────────────────────────────────────────── */
  const Files = (() => {
    let pendingTrack = 'main';

    function pickMedia(track) {
      pendingTrack = track || 'main';
      if (!Store.state.project) {
        toast('Create a project first');
        return;
      }
      dom.fileInput.value = '';
      dom.fileInput.click();
    }

    function pickAudio() {
      if (!Store.state.project) { toast('Create a project first'); return; }
      dom.audioInput.value = '';
      dom.audioInput.click();
    }

    async function handleFiles(files, track) {
      if (!files || !files.length) return;
      if (!Store.state.project) newProject();
      Store.pushUndo();
      let count = 0;
      for (const file of Array.from(files)) {
        const isAudio = file.type.startsWith('audio') || /\.(mp3|m4a|wav|aac|ogg|flac)$/i.test(file.name);
        const target = isAudio ? 'audio' : (track === 'overlay' ? 'overlay' : 'main');
        try {
          const rec = await Media.importFile(file);
          if (isAudio) {
            const clip = newAudioClip(rec, Store.state.playhead);
            Store.state.project.tracks.audio.push(clip);
          } else {
            const start = target === 'main' ? trackEnd('main') : Store.state.playhead;
            const clip = newVideoClip(rec, start, target);
            Store.state.project.tracks[target].push(clip);
            Store.select(target, clip.id);
          }
          count++;
        } catch (e) {
          console.error('import failed', e);
          toast(`Could not import ${file.name}`, true);
        }
      }
      Store.sortTracks(Store.state.project);
      Store.markDirty('import');
      Timeline.refresh();
      Preview.invalidate();
      Preview.updateTransport();
      if (count) { toast(`${count} ${count === 1 ? 'item' : 'items'} added`); haptic(); }
    }

    async function handleCaptionFile(file) {
      try {
        const text = await file.text();
        Captions.importJSON(text);
      } catch (e) {
        toast('Could not read caption file', true);
      }
    }

    function bind() {
      if (dom.fileInput) {
        dom.fileInput.addEventListener('change', () => {
          handleFiles(dom.fileInput.files, pendingTrack);
        });
      }
      if (dom.audioInput) {
        dom.audioInput.addEventListener('change', () => handleFiles(dom.audioInput.files, 'audio'));
      }
      if (dom.captionInput) {
        dom.captionInput.addEventListener('change', () => {
          if (dom.captionInput.files[0]) handleCaptionFile(dom.captionInput.files[0]);
        });
      }
      // drag & drop (desktop convenience)
      const stop = (e) => { e.preventDefault(); e.stopPropagation(); };
      ['dragenter', 'dragover', 'drop'].forEach((ev) => {
        document.addEventListener(ev, (e) => {
          stop(e);
          if (ev === 'drop' && e.dataTransfer && e.dataTransfer.files.length) {
            const files = Array.from(e.dataTransfer.files);
            const vids = files.filter((f) => !(f.type.startsWith('audio') || /\.(mp3|m4a|wav|aac)$/i.test(f.name)));
            if (vids.length) handleFiles(vids, 'main');
          }
        });
      });
    }

    return { pickMedia, pickAudio, handleFiles, bind, handleCaptionFile };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Text & captions
     ──────────────────────────────────────────────────────────────────────── */
  function addTextClip(opts) {
    const p = Store.state.project;
    if (!p) return null;
    Store.pushUndo();
    const clip = newTextClip(Store.state.playhead, (opts && opts.content) || 'Your text', opts);
    p.tracks.text.push(clip);
    Store.sortTracks(p);
    Store.select('text', clip.id);
    Store.markDirty('text-add');
    Timeline.refresh();
    Preview.invalidate();
    return clip;
  }

  const Captions = (() => {
    let recognition = null;
    let recognizing = false;
    let sessionStart = 0;
    let collected = [];

    function openDialog() {
      if (!Store.state.project) { toast('Create a project first'); return; }
      if (!Store.state.project.tracks.main.length) {
        toast('Add a video first — captions sync to the main track');
        return;
      }
      Sheets.open('Auto captions', (body) => {
        const hint = document.createElement('p');
        hint.className = 'field-hint';
        hint.textContent = 'Captions are written to the Text track and grouped for batch styling.';
        body.appendChild(hint);

        const list = document.createElement('div');
        list.className = 'caption-list';
        const actions = [
          { icon: 'i-mic', title: 'Dictate with microphone', sub: WebSpeechSupported() ? 'Web Speech API · live' : 'Add text manually', run: () => dictate() },
          { icon: 'i-download', title: 'Import Whisper JSON', sub: 'segments[] with start / end / text', run: () => { Sheets.hide(); dom.captionInput.click(); } },
          { icon: 'i-text', title: 'Paste a transcript', sub: 'Auto-distribute across the timeline', run: () => transcript() },
        ];
        actions.forEach((a) => {
          const b = document.createElement('button');
          b.className = 'caption-row';
          b.innerHTML = `<svg class="ic"><use href="#${a.icon}"/></svg><div style="flex:1;min-width:0;text-align:left"><div style="font-size:12.5px;font-weight:700;color:#e8ecf2">${esc(a.title)}</div><div style="font-size:10.5px;color:#6b707b;margin-top:1px">${esc(a.sub)}</div></div>`;
          b.addEventListener('click', a.run);
          list.appendChild(b);
        });
        body.appendChild(list);

        const existing = Store.state.project.tracks.text.filter((c) => c.isCaption);
        if (existing.length) {
          const f = Sheets.section(`Existing captions · ${existing.length}`);
          const b = document.createElement('button');
          b.className = 'btn-ghost sm';
          b.style.width = '100%';
          b.textContent = 'Batch edit caption style';
          b.addEventListener('click', () => { Sheets.hide(); Sheets.captionBatch(); });
          f.appendChild(b);
          body.appendChild(f);

          const clr = document.createElement('button');
          clr.className = 'mini-btn danger';
          clr.style.width = '100%';
          clr.style.marginTop = '8px';
          clr.textContent = 'Clear all captions';
          clr.addEventListener('click', () => {
            Store.pushUndo();
            Store.state.project.tracks.text = Store.state.project.tracks.text.filter((c) => !c.isCaption);
            Store.markDirty('caption-clear');
            Timeline.refresh();
            Preview.invalidate();
            Sheets.hide();
            toast('Captions cleared');
          });
          body.appendChild(clr);
        }
      });
    }

    function WebSpeechSupported() {
      return !!(window.SpeechRecognition || window.webkitSpeechRecognition);
    }

    function dictate() {
      const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
      if (!SR) { toast('Speech recognition unavailable — paste a transcript instead', true); return; }
      Sheets.hide();
      try {
        recognition = new SR();
        recognition.continuous = true;
        recognition.interimResults = true;
        recognition.lang = navigator.language || 'en-US';
        sessionStart = Store.state.playhead;
        collected = [];
        recognizing = true;
        toast('Listening… tap stop when done');

        recognition.onresult = (ev) => {
          for (let i = ev.resultIndex; i < ev.results.length; i++) {
            const res = ev.results[i];
            if (!res.isFinal) continue;
            const text = (res[0] && res[0].transcript || '').trim();
            if (!text) continue;
            const t = sessionStart + (collected.reduce((a, b) => a + b.dur, 0));
            collected.push({ t, text, dur: clamp(text.split(/\s+/).length * 0.32, 0.9, 6) });
          }
        };
        recognition.onerror = (ev) => {
          if (ev.error !== 'no-speech') toast(`Speech: ${ev.error}`, true);
        };
        recognition.onend = () => {
          if (recognizing) {
            // restart while the user keeps the session open
            try { recognition.start(); return; } catch (e) { /* fallthrough */ }
          }
          commit(collected);
        };
        recognition.start();

        setTimeout(() => {
          if (!recognizing) return;
          showDictationBar();
        }, 250);
      } catch (e) {
        toast('Could not start speech recognition', true);
      }
    }

    function showDictationBar() {
      const stopBtn = document.createElement('button');
      stopBtn.className = 'tool-pill accent';
      stopBtn.style.position = 'fixed';
      stopBtn.style.left = '50%';
      stopBtn.style.bottom = 'calc(env(safe-area-inset-bottom) + 84px)';
      stopBtn.style.transform = 'translateX(-50%)';
      stopBtn.style.zIndex = '150';
      stopBtn.textContent = 'Stop dictation';
      stopBtn.addEventListener('click', () => {
        recognizing = false;
        try { if (recognition) recognition.stop(); } catch (e) {}
        commit(collected);
        stopBtn.remove();
      });
      document.body.appendChild(stopBtn);
      setTimeout(() => {
        if (!recognizing) stopBtn.remove();
      }, 60000);
    }

    function commit(items) {
      if (!items.length) { toast('No speech captured'); return; }
      Store.pushUndo();
      const p = Store.state.project;
      const style = DEFAULT_TEXT_STYLE();
      style.size = 0.052;
      style.content = '';
      items.forEach((it, i) => {
        const clip = newTextClip(it.t, it.text, {
          dur: it.dur,
          y: 0.34,
          isCaption: true,
          group: CAPTION_GROUP,
          style: { size: 0.05, weight: 700, color: '#ffffff', content: it.text },
        });
        clip.text.pill = { enabled: true, color: 'rgba(0,0,0,0.55)', radius: 0.5, padX: 0.45, padY: 0.2 };
        if (i === 0) clip.text.anim = 'typewriter';
        p.tracks.text.push(clip);
      });
      Store.sortTracks(p);
      Store.markDirty('captions');
      Timeline.refresh();
      Preview.invalidate();
      toast(`${items.length} captions added`);
      haptic();
    }

    function importJSON(text) {
      let data;
      try { data = JSON.parse(text); } catch (e) { toast('Invalid JSON file', true); return; }
      let segments = [];
      if (Array.isArray(data)) segments = data;
      else if (data.segments) segments = data.segments;
      else if (data.captions) segments = data.captions;
      else if (data.words) {
        // group words into ~8-word lines
        let line = [];
        data.words.forEach((w) => {
          line.push(w);
          if (line.length >= 8) {
            segments.push({ start: line[0].start, end: line[line.length - 1].end, text: line.map((x) => x.word || x.text).join(' ') });
            line = [];
          }
        });
        if (line.length) segments.push({ start: line[0].start, end: line[line.length - 1].end, text: line.map((x) => x.word || x.text).join(' ') });
      }
      segments = segments
        .map((s) => ({
          start: +s.start || 0,
          end: +(s.end != null ? s.end : (+s.start || 0) + 2),
          text: String(s.text || '').trim(),
        }))
        .filter((s) => s.text)
        .sort((a, b) => a.start - b.start);

      if (!segments.length) { toast('No segments found in file', true); return; }

      Store.pushUndo();
      const p = Store.state.project;
      const offset = 0;
      segments.forEach((s) => {
        const clip = newTextClip(s.start + offset, s.text, {
          dur: Math.max(0.35, s.end - s.start),
          y: 0.34,
          isCaption: true,
          group: CAPTION_GROUP,
          style: { size: 0.05, weight: 700, color: '#ffffff', content: s.text },
        });
        clip.text.pill = { enabled: true, color: 'rgba(0,0,0,0.55)', radius: 0.5, padX: 0.45, padY: 0.2 };
        p.tracks.text.push(clip);
      });
      Store.sortTracks(p);
      Store.markDirty('captions');
      Timeline.refresh();
      Preview.invalidate();
      toast(`${segments.length} captions imported`);
    }

    function transcript() {
      Sheets.open('Transcript', (body) => {
        const ta = document.createElement('textarea');
        ta.className = 'textarea';
        ta.style.minHeight = '140px';
        ta.placeholder = 'Paste your script here. Each sentence becomes a caption.';
        body.appendChild(ta);
        const row = document.createElement('div');
        row.style.cssText = 'display:flex;gap:8px;margin-top:10px';
        const dur = document.createElement('input');
        dur.type = 'number';
        dur.className = 'input-line';
        dur.value = '4';
        dur.min = '1';
        dur.max = '12';
        dur.setAttribute('aria-label', 'Seconds per caption');
        row.appendChild(dur);
        const go = document.createElement('button');
        go.className = 'btn-primary sm';
        go.style.flex = '0 0 auto';
        go.textContent = 'Generate';
        row.appendChild(go);
        body.appendChild(row);

        go.addEventListener('click', () => {
          const sentences = ta.value
            .split(/(?<=[.!?…])\s+|\n+/)
            .map((s) => s.trim())
            .filter(Boolean);
          if (!sentences.length) { toast('Paste some text first'); return; }
          const per = clamp(parseFloat(dur.value) || 4, 1, 12);
          const start = Store.state.playhead;
          const items = sentences.map((s, i) => ({ t: start + i * per, text: s, dur: per }));
          commit(items);
          Sheets.hide();
        });
      });
    }

    return { openDialog, importJSON, transcript, commit };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Audio tools — beats, voiceover
     ──────────────────────────────────────────────────────────────────────── */
  const AudioTools = (() => {
    function beatSheet() {
      const clip = Store.selectionClip();
      if (!clip || clip.track !== 'audio') { toast('Select an audio clip'); return; }
      Sheets.open('Beat markers', (body) => {
        const hint = document.createElement('p');
        hint.className = 'field-hint';
        hint.textContent = 'Markers snap visually on the audio clip and guide your cuts.';
        body.appendChild(hint);

        const add = document.createElement('button');
        add.className = 'btn-primary sm';
        add.style.width = '100%';
        add.textContent = `Add marker at ${fmtClock(Store.state.playhead)}`;
        add.addEventListener('click', () => {
          Store.pushUndo();
          const t = Store.state.playhead;
          if (t < clip.start || t > clip.start + clip.dur) { toast('Playhead is outside the clip'); return; }
          clip.beats = clip.beats || [];
          clip.beats.push(+t.toFixed(3));
          clip.beats.sort((a, b) => a - b);
          Store.markDirty('beats');
          Timeline.refresh();
          toast('Beat marker added');
          haptic();
        });
        body.appendChild(add);

        const auto = document.createElement('button');
        auto.className = 'btn-ghost sm';
        auto.style.cssText = 'width:100%;margin-top:8px';
        auto.textContent = 'Auto-detect beats';
        auto.addEventListener('click', async () => {
          const m = Media.get(clip.mediaId);
          if (!m || !m.buffer) { toast('Audio not decoded'); return; }
          Store.pushUndo();
          clip.beats = detectBeats(m.buffer, clip);
          Store.markDirty('beats');
          Timeline.refresh();
          toast(`${clip.beats.length} beats detected`);
        });
        body.appendChild(auto);

        if (clip.beats && clip.beats.length) {
          const list = document.createElement('div');
          list.className = 'caption-list';
          list.style.marginTop = '12px';
          clip.beats.forEach((b) => {
            const row = document.createElement('button');
            row.className = 'caption-row';
            row.innerHTML = `<time>${fmtClock(b)}</time><span>Beat marker</span>`;
            row.addEventListener('click', () => Preview.seek(b));
            list.appendChild(row);
          });
          body.appendChild(list);
        }
      }, (foot) => {
        const clear = document.createElement('button');
        clear.className = 'btn-ghost sm';
        clear.textContent = 'Clear markers';
        clear.addEventListener('click', () => {
          Store.pushUndo();
          clip.beats = [];
          Store.markDirty('beats');
          Timeline.refresh();
          Sheets.hide();
        });
        foot.appendChild(clear);
      });
    }

    function detectBeats(buffer, clip) {
      const data = buffer.getChannelData(0);
      const sr = buffer.sampleRate;
      const win = Math.floor(sr * 0.02);
      const energy = [];
      for (let i = 0; i + win < data.length; i += win) {
        let e = 0;
        for (let j = i; j < i + win; j += 3) e += Math.abs(data[j]);
        energy.push(e / (win / 3));
      }
      const mean = energy.reduce((a, b) => a + b, 0) / Math.max(1, energy.length);
      const threshold = mean * 1.8;
      const beats = [];
      let lastT = -1;
      for (let i = 1; i < energy.length - 1; i++) {
        const e = energy[i];
        if (e > threshold && e > energy[i - 1] && e >= energy[i + 1]) {
          const t = (i * win) / sr;
          if (t - lastT > 0.22) {
            const abs = clip.start + t;
            if (abs <= clip.start + clip.dur) beats.push(+abs.toFixed(3));
            lastT = t;
          }
        }
      }
      return beats.slice(0, 200);
    }

    function toggleDenoise() {
      const clip = Store.selectionClip();
      if (!clip || clip.track !== 'audio') return;
      Store.pushUndo();
      clip.denoise = !clip.denoise;
      Store.markDirty('denoise');
      Mixer.stopAll();
      Mixer.sync(Store.state.project, Store.state.playing, Store.state.playhead, true);
      toast(clip.denoise ? 'Noise reduction on' : 'Noise reduction off');
    }

    /* ── voiceover recorder with 3-2-1 countdown ── */
    async function recordVoiceover() {
      if (!Store.state.project) { toast('Create a project first'); return; }
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        toast('Microphone not available', true);
        return;
      }
      const overlay = dom.voOverlay;
      const countEl = dom.voCount;
      const statusEl = dom.voStatus;
      const stopBtn = dom.btnVoStop;
      const canvas = dom.voCanvas;
      const ctx = canvas.getContext('2d');

      overlay.classList.remove('hidden');
      stopBtn.classList.add('hidden');
      countEl.classList.remove('is-recording');
      countEl.textContent = '3';
      statusEl.textContent = 'Get ready…';

      let stream = null;
      let recorder = null;
      let chunks = [];
      let analyser = null;
      let rafId = 0;
      let cancelled = false;

      function drawWave() {
        rafId = requestAnimationFrame(drawWave);
        if (!analyser) return;
        const buf = new Uint8Array(analyser.frequencyBinCount);
        analyser.getByteTimeDomainData(buf);
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        ctx.strokeStyle = '#ff4d61';
        ctx.lineWidth = 3;
        ctx.beginPath();
        for (let i = 0; i < buf.length; i++) {
          const x = (i / (buf.length - 1)) * canvas.width;
          const y = canvas.height / 2 + ((buf[i] - 128) / 128) * (canvas.height * 0.42);
          if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
        }
        ctx.stroke();
      }

      const cleanup = () => {
        cancelAnimationFrame(rafId);
        if (stream) stream.getTracks().forEach((t) => t.stop());
        overlay.classList.add('hidden');
      };

      try {
        stream = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
        });
      } catch (e) {
        cleanup();
        toast('Microphone permission denied', true);
        return;
      }

      const ac = Mixer.ensure();
      const src = ac.createMediaStreamSource(stream);
      analyser = ac.createAnalyser();
      analyser.fftSize = 2048;
      src.connect(analyser);
      drawWave();

      // 3-2-1 countdown
      for (let n = 3; n >= 1; n--) {
        if (cancelled) { cleanup(); return; }
        countEl.textContent = String(n);
        statusEl.textContent = n === 3 ? 'Get ready…' : 'Rolling in ' + (n - 1);
        await new Promise((r) => setTimeout(r, 800));
        haptic('LIGHT');
      }

      if (cancelled) { cleanup(); return; }

      const mime = ['audio/mp4', 'audio/webm;codecs=opus', 'audio/webm'].find((m) => MediaRecorder.isTypeSupported(m)) || '';
      recorder = new MediaRecorder(stream, mime ? { mimeType: mime } : undefined);
      chunks = [];
      recorder.ondataavailable = (e) => { if (e.data && e.data.size) chunks.push(e.data); };

      const startedAt = now();
      const startPlayhead = Store.state.playhead;

      recorder.onstop = async () => {
        const blob = new Blob(chunks, { type: mime || 'audio/webm' });
        cleanup();
        if (blob.size < 512) { toast('Recording too short'); return; }
        const duration = Math.max(0.4, (now() - startedAt) / 1000);
        try {
          const file = new File([blob], `Voiceover ${new Date().toLocaleTimeString()}.${mime.includes('mp4') ? 'm4a' : 'webm'}`, { type: blob.type });
          const rec = await Media.importFile(file, 'audio');
          if (!rec.duration) rec.duration = duration;
          Store.pushUndo();
          const clip = newAudioClip(rec, startPlayhead, { dur: duration, vo: true, denoise: true });
          clip.name = 'Voiceover';
          Store.state.project.tracks.audio.push(clip);
          Store.sortTracks(Store.state.project);
          Store.select('audio', clip.id);
          Store.markDirty('voiceover');
          Timeline.refresh();
          Preview.invalidate();
          toast('Voiceover added');
          haptic('MEDIUM');
          if (window.Capacitor && window.Capacitor.Plugins && window.Capacitor.Plugins.AuraNativeExporter) {
            window.Capacitor.Plugins.AuraNativeExporter.haptic().catch(() => {});
          }
        } catch (e) {
          console.error(e);
          toast('Could not store voiceover', true);
        }
      };

      countEl.textContent = 'REC';
      countEl.classList.add('is-recording');
      statusEl.textContent = 'Recording… tap stop when finished';
      stopBtn.classList.remove('hidden');
      recorder.start(200);

      // auto-stop at 5 minutes as a guard
      setTimeout(() => { if (recorder && recorder.state === 'recording') recorder.stop(); }, 300000);

      stopBtn.onclick = () => {
        if (recorder && recorder.state === 'recording') recorder.stop();
        stopBtn.classList.add('hidden');
        statusEl.textContent = 'Processing…';
      };
      dom.btnVoCancel.onclick = () => {
        cancelled = true;
        if (recorder && recorder.state === 'recording') { recorder.stop(); }
        else { cleanup(); }
      };
    }

    return { beatSheet, toggleDenoise, recordVoiceover, detectBeats };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Audio mixer sheet (master + per-track)
     ──────────────────────────────────────────────────────────────────────── */
  function masterMixer() {
    const p = Store.state.project;
    if (!p) return;
    Sheets.open('Audio mixer', (body) => {
      const m = p.master || (p.master = { volume: 1, muted: false });
      body.appendChild(Sheets.toggleRow({
        label: 'Mute all audio',
        hint: 'Applies to preview and export.',
        value: !!m.muted,
        onChange: (v) => {
          m.muted = v;
          Mixer.setMuted(v);
          Store.markDirty('master');
        },
      }));

      const mast = Sheets.slider({
        label: 'Master volume', min: 0, max: 2, step: 0.01,
        value: m.volume == null ? 1 : m.volume,
        format: (v) => `${Math.round(v * 100)}%`,
        onInput: (v) => {
          m.volume = v;
          Mixer.setMaster(v);
          Store.markDirty('master');
        },
      });
      body.appendChild(mast.el);

      const audioClips = p.tracks.audio;
      const mainClips = p.tracks.main.filter((c) => (c.volume || 0) > 0 && !c.muted);

      const listHeader = Sheets.section(`Tracks · ${audioClips.length + mainClips.length}`);
      body.appendChild(listHeader);

      audioClips.forEach((clip) => {
        const rec = (Media.get(clip.mediaId) || {}).rec;
        const row = document.createElement('div');
        row.className = 'mixer-row';
        const head = document.createElement('div');
        head.className = 'mixer-head';
        head.innerHTML = `<b><svg class="ic"><use href="#i-${clip.vo ? 'mic' : 'audio'}"/></svg><span>${esc(rec ? rec.name : 'Audio')}</span></b><em>${fmtClock(clip.start)} → ${fmtClock(clip.start + clip.dur)}</em>`;
        row.appendChild(head);

        const s = Sheets.slider({
          label: 'Volume', min: 0, max: 2, step: 0.01,
          value: clip.volume == null ? 1 : clip.volume,
          format: (v) => `${Math.round(v * 100)}%`,
          onInput: (v) => { clip.volume = v; Store.markDirty('mixer'); Mixer.sync(p, Store.state.playing, Store.state.playhead, true); },
        });
        row.appendChild(s.el);

        const acts = document.createElement('div');
        acts.className = 'mixer-actions';
        const den = document.createElement('button');
        den.className = 'mini-btn' + (clip.denoise ? ' is-on' : '');
        den.textContent = 'Denoise';
        den.addEventListener('click', () => {
          clip.denoise = !clip.denoise;
          den.classList.toggle('is-on', clip.denoise);
          Store.markDirty('mixer');
          Mixer.stopAll();
          Mixer.sync(p, Store.state.playing, Store.state.playhead, true);
        });
        acts.appendChild(den);
        const mute = document.createElement('button');
        mute.className = 'mini-btn' + (clip.muted ? ' danger' : '');
        mute.textContent = clip.muted ? 'Muted' : 'Mute';
        mute.addEventListener('click', () => {
          clip.muted = !clip.muted;
          mute.classList.toggle('danger', clip.muted);
          mute.textContent = clip.muted ? 'Muted' : 'Mute';
          Store.markDirty('mixer');
          Mixer.stopAll();
          Mixer.sync(p, Store.state.playing, Store.state.playhead, true);
        });
        acts.appendChild(mute);
        const sel = document.createElement('button');
        sel.className = 'mini-btn';
        sel.textContent = 'Select';
        sel.addEventListener('click', () => {
          Store.select('audio', clip.id);
          Preview.seek(clip.start);
          Sheets.hide();
        });
        acts.appendChild(sel);
        row.appendChild(acts);
        body.appendChild(row);
      });

      if (mainClips.length) {
        const note = document.createElement('p');
        note.className = 'field-hint';
        note.textContent = `${mainClips.length} main-track clip${mainClips.length > 1 ? 's have' : ' has'} embedded audio. Adjust per clip with the Volume tool.`;
        body.appendChild(note);
      }
      if (!audioClips.length && !mainClips.length) {
        const empty = document.createElement('p');
        empty.className = 'field-hint';
        empty.textContent = 'No audio yet — import music or record a voiceover.';
        body.appendChild(empty);
      }
    });
  }

  /* ────────────────────────────────────────────────────────────────────────
     Export
     ──────────────────────────────────────────────────────────────────────── */
  const Export = (() => {
    let active = null;
    let native = null;

    function init() {
      native = new E.NativeBridge();
      if (dom.btnExportSave) dom.btnExportSave.addEventListener('click', saveResult);
      if (dom.btnExportCancel) dom.btnExportCancel.addEventListener('click', cancel);
      if (dom.btnExportDone) dom.btnExportDone.addEventListener('click', close);
      if (dom.exportOverlay) {
        dom.exportOverlay.addEventListener('click', (ev) => {
          if (ev.target === dom.exportOverlay && dom.btnExportDone && !dom.btnExportDone.classList.contains('hidden')) close();
        });
      }
    }

    function setProgress(pct, status) {
      if (dom.exportBar) dom.exportBar.style.width = `${clamp(pct, 0, 100)}%`;
      if (dom.exportPct) dom.exportPct.textContent = `${Math.round(pct)}%`;
      if (status && dom.exportStatus) dom.exportStatus.textContent = status;
    }

    function logLine(msg) {
      if (!dom.exportLog) return;
      const div = document.createElement('div');
      div.textContent = msg;
      dom.exportLog.appendChild(div);
      dom.exportLog.scrollTop = dom.exportLog.scrollHeight;
    }

    function openOptions() {
      const p = Store.state.project;
      if (!p) return;
      if (Store.duration() < 0.2) { toast('Nothing to export yet'); return; }

      const choice = {
        resolution: '1080p',
        fps: 60,
        codec: 'h264',
        engine: native.available ? 'native' : (E.supports.webcodecs ? 'webcodecs' : 'recorder'),
      };

      Sheets.open('Export', (body) => {
        const hint = document.createElement('p');
        hint.className = 'field-hint';
        hint.textContent = native.available
          ? 'AuraNativeExporter detected — rendering on the Apple media engine.'
          : E.supports.webcodecs
            ? 'Rendering with WebCodecs H.264 and muxing a real MP4 in-browser.'
            : 'WebCodecs unavailable — real-time MediaRecorder fallback will be used.';
        body.appendChild(hint);

        const resField = Sheets.section('Resolution');
        resField.appendChild(Sheets.optGrid({
          cols: 3,
          value: choice.resolution,
          options: [
            { value: '720p', label: '720p', icon: 'i-expand' },
            { value: '1080p', label: '1080p', icon: 'i-expand' },
            { value: '4k', label: '4K', icon: 'i-spark' },
          ],
          onPick: (v) => { choice.resolution = v; },
        }));
        body.appendChild(resField);

        const fpsField = Sheets.section('Frame rate');
        fpsField.appendChild(Sheets.segmented({
          value: '60',
          options: [{ value: '30', label: '30 fps' }, { value: '60', label: '60 fps' }],
          onChange: (v) => { choice.fps = +v; },
        }));
        body.appendChild(fpsField);

        const codecField = Sheets.section('Codec');
        codecField.appendChild(Sheets.segmented({
          value: 'h264',
          options: [{ value: 'h264', label: 'H.264' }, { value: 'hevc', label: 'HEVC' }],
          onChange: (v) => { choice.codec = v; },
        }));
        body.appendChild(codecField);

        const engineField = Sheets.section('Engine');
        engineField.appendChild(Sheets.optGrid({
          cols: 3,
          value: choice.engine,
          options: [
            { value: 'native', label: native.available ? 'Native' : 'Native ✕', icon: 'i-spark' },
            { value: 'webcodecs', label: E.supports.webcodecs ? 'WebCodecs' : 'WebCodecs ✕', icon: 'i-cloud' },
            { value: 'recorder', label: 'Recorder', icon: 'i-film' },
          ],
          onPick: (v) => { choice.engine = v; },
        }));
        body.appendChild(engineField);

        const summary = document.createElement('p');
        summary.className = 'field-hint';
        const paintSummary = () => {
          const d = resolveDims(choice.resolution, p.aspect);
          summary.textContent = `${d.w}×${d.h} · ${choice.fps} fps · ${fmtClock(Store.duration())} runtime`;
        };
        paintSummary();
        body.appendChild(summary);
        body.addEventListener('click', paintSummary);
      }, (foot) => {
        const go = document.createElement('button');
        go.className = 'btn-primary sm';
        go.innerHTML = '<svg class="ic"><use href="#i-export"/></svg> Start export';
        go.addEventListener('click', () => {
          if (choice.engine === 'native' && !native.available) { toast('Native engine unavailable here', true); return; }
          if (choice.engine === 'webcodecs' && !E.supports.webcodecs) { toast('WebCodecs unsupported here', true); return; }
          Sheets.hide();
          start(choice);
        });
        foot.appendChild(go);
      });
    }

    function resolveDims(res, aspect) {
      const map = { '9:16': [9, 16], '16:9': [16, 9], '1:1': [1, 1], '4:5': [4, 5] };
      const [aw, ah] = map[aspect] || map['9:16'];
      const shortSide = res === '720p' ? 720 : res === '4k' ? 2160 : 1080;
      let w, h;
      if (aw >= ah) { h = shortSide; w = Math.round((shortSide * aw) / ah); }
      else { w = shortSide; h = Math.round((shortSide * ah) / aw); }
      // even dimensions for H.264
      w -= w % 2; h -= h % 2;
      if (Math.max(w, h) > 3840) {
        const k = 3840 / Math.max(w, h);
        w = Math.round((w * k) / 2) * 2;
        h = Math.round((h * k) / 2) * 2;
      }
      return { w, h };
    }

    function start(choice) {
      const p = Store.state.project;
      const dims = resolveDims(choice.resolution, p.aspect);
      Store.state.exporting = true;
      Store.state.playing = false;
      Preview.setPlaying(false);
      dom.exportOverlay.classList.remove('hidden');
      if (dom.exportTitle) dom.exportTitle.textContent = 'Rendering';
      if (dom.exportEngine) dom.exportEngine.textContent = choice.engine === 'native' ? 'AVFoundation' : choice.engine === 'webcodecs' ? 'WebCodecs' : 'MediaRecorder';
      if (dom.exportLog) dom.exportLog.innerHTML = '';
      if (dom.btnExportDone) dom.btnExportDone.classList.add('hidden');
      if (dom.btnExportSave) dom.btnExportSave.classList.add('hidden');
      if (dom.btnExportCancel) dom.btnExportCancel.classList.remove('hidden');
      setProgress(0, 'Preparing timeline…');
      logLine(`target ${dims.w}×${dims.h} @ ${choice.fps}fps · ${Store.duration().toFixed(2)}s`);

      if (choice.engine === 'native') {
        runNative(choice, dims);
      } else if (choice.engine === 'webcodecs') {
        runWebCodecs(choice, dims);
      } else {
        runRecorder(choice, dims);
      }
    }

    /* ── native path ── */
    async function runNative(choice, dims) {
      setProgress(2, 'Writing media to app storage…');
      try {
        const cap = window.Capacitor;
        const Fs = cap && cap.Plugins && cap.Plugins.Filesystem;
        const payload = await buildNativePayload(dims, choice, Fs);
        setProgress(6, 'Rendering on the Apple media engine…');
        const res = await native.exportTimeline(payload, (pct, stage) => {
          setProgress(pct, stage || 'Rendering…');
        });
        active = { kind: 'native', path: res && (res.filePath || res.path), mime: 'video/mp4' };
        setProgress(100, 'Export complete');
        finish(!!active.path);
        await native.haptic();
      } catch (err) {
        console.error(err);
        logLine(String(err && err.message || err));
        setProgress(0, 'Native export failed');
        toast('Native export failed — try WebCodecs', true);
        finish(false);
      }
    }

    async function buildNativePayload(dims, choice, Fs) {
      const p = Store.state.project;
      const mediaDir = 'aura_media';
      const mediaOut = [];

      // Write each referenced media blob into app storage once.
      const usedIds = new Set();
      ['main', 'overlay', 'audio'].forEach((tr) => p.tracks[tr].forEach((c) => { if (c.mediaId) usedIds.add(c.mediaId); }));

      for (const id of usedIds) {
        const m = Media.get(id);
        if (!m || !m.rec || !m.rec.blob) continue;
        const ext = m.rec.type === 'image'
          ? (m.rec.mime.includes('png') ? 'png' : 'jpg')
          : m.rec.type === 'audio'
            ? (m.rec.mime.includes('mp4') ? 'm4a' : 'm4a')
            : 'mp4';
        const path = `${mediaDir}/${id}.${ext}`;
        if (Fs) {
          const b64 = await blobToBase64(m.rec.blob);
          try {
            await Fs.writeFile({ path, data: b64, directory: 'CACHE', recursive: true });
          } catch (e) { console.warn('writeFile failed', e); }
          let uri = { uri: '' };
          try { uri = await Fs.getUri({ path, directory: 'CACHE' }); } catch (e) {}
          mediaOut.push({ id, path: uri.uri || `capacitor://localhost/_capacitor_file_/${path}`, type: m.rec.type, w: m.rec.w, h: m.rec.h, duration: m.rec.duration });
        } else {
          mediaOut.push({ id, type: m.rec.type, w: m.rec.w, h: m.rec.h, duration: m.rec.duration, blob: m.rec.blob });
        }
      }
      const urlOf = (id) => {
        const found = mediaOut.find((x) => x.id === id);
        return found ? found.path : '';
      };

      const main = p.tracks.main;
      const clips = main.map((c, i) => {
        const prev = main[i - 1];
        const transitionIn = (prev && prev.transitionOut && prev.transitionOut.type !== 'none'
          && Math.abs(prev.start + prev.dur - c.start) < 0.09)
          ? { type: prev.transitionOut.type, duration: prev.transitionOut.duration || 0.5 }
          : { type: 'none', duration: 0 };
        return normalizeClip(c, 'main', urlOf(c.mediaId), transitionIn);
      });
      p.tracks.overlay.forEach((c) => {
        clips.push(normalizeClip(c, 'overlay', urlOf(c.mediaId), { type: 'none', duration: 0 }));
      });

      const textLayers = [];
      for (const c of p.tracks.text) {
        if (c.hidden) continue;
        const png = await rasterizeTextLayer(c, dims);
        textLayers.push({
          id: c.id,
          pngBase64: png,
          start: c.start,
          duration: c.dur,
          transform: c.transform,
          keyframes: c.keyframes || [],
          animIn: c.animIn,
          animOut: c.animOut,
        });
      }

      const audioTracks = p.tracks.audio.map((c) => ({
        id: c.id,
        url: urlOf(c.mediaId),
        start: c.start,
        duration: c.dur,
        sourceStart: c.in || 0,
        volume: c.volume == null ? 1 : c.volume,
        fadeIn: c.fadeIn || 0,
        fadeOut: c.fadeOut || 0,
        muted: !!c.muted,
        denoise: !!c.denoise,
      }));

      return {
        width: dims.w, height: dims.h, fps: choice.fps,
        duration: Store.duration(),
        codec: choice.codec === 'hevc' ? 'hevc' : 'h264',
        bitrate: choice.resolution === '4k' ? 60000000 : choice.resolution === '720p' ? 8000000 : 20000000,
        backgroundColor: '#09090d',
        clips,
        textLayers,
        audioTracks,
        masterVolume: (p.master && p.master.volume) || 1,
      };
    }

    function normalizeClip(c, track, url, transitionIn) {
      const filterSpec = E.resolveGrade(c.filter || { preset: 'none' });
      return {
        id: c.id,
        track,
        url,
        kind: c.kind,
        start: c.start,
        duration: c.dur,
        sourceStart: c.in || 0,
        sourceEnd: c.out == null ? (c.in || 0) + c.dur : c.out,
        speed: c.speed || 1,
        speedCurve: c.speedCurve || null,
        reverse: !!c.reverse,
        freeze: !!c.freeze,
        freezeAt: c.freezeAt || 0,
        volume: c.volume == null ? 1 : c.volume,
        muted: !!c.muted,
        fadeIn: c.fadeIn || 0,
        fadeOut: c.fadeOut || 0,
        blend: c.blend || 'normal',
        fit: track === 'overlay' ? 'contain' : 'cover',
        transform: c.transform || { x: 0, y: 0, scale: 1, rot: 0, opacity: 1 },
        keyframes: c.keyframes || [],
        animIn: c.animIn || { type: 'none', duration: 0 },
        animOut: c.animOut || { type: 'none', duration: 0 },
        transitionIn,
        chroma: c.chroma || { enabled: false },
        filter: Object.assign({ preset: (c.filter && c.filter.preset) || 'none' }, filterSpec.g, {
          presetIndex: filterSpec.presetIdx,
        }),
      };
    }

    function rasterizeTextLayer(clip, dims) {
      return new Promise((resolve) => {
        try {
          const c = document.createElement('canvas');
          c.width = dims.w; c.height = dims.h;
          const tr = new E.TextRenderer(c);
          // draw the text with its resting transform; keyframes are applied natively
          const flat = Object.assign({}, clip, {
            transform: Object.assign({}, clip.transform, { scale: 1, rot: 0, opacity: 1 }),
            keyframes: [],
          });
          const local = 0;
          tr.render([Object.assign({}, flat, { start: 0, dur: 1 })], 0.5);
          resolve(c.toDataURL('image/png'));
        } catch (e) {
          resolve(null);
        }
      });
    }

    /* ── WebCodecs path ── */
    async function runWebCodecs(choice, dims) {
      setProgress(1, 'Preparing media…');
      try {
        const p = Store.state.project;
        await prepareMediaForExport(p);

        const canvas = document.createElement('canvas');
        canvas.width = dims.w;
        canvas.height = dims.h;
        const comp = new E.Compositor(canvas);
        const textures = new E.TextureCache(comp.gl);
        const builder = new E.SceneBuilder({
          width: dims.w, height: dims.h, textures,
          getSource: (id) => Media.source(id),
          getMedia: (id) => (Media.get(id) || {}).rec || null,
        });
        const textCanvas = document.createElement('canvas');
        textCanvas.width = dims.w;
        textCanvas.height = dims.h;
        const textR = new E.TextRenderer(textCanvas);
        const flat = document.createElement('canvas');
        flat.width = dims.w;
        flat.height = dims.h;
        const flatCtx = flat.getContext('2d');

        const textClips = p.tracks.text.filter((c) => !c.hidden);

        const buildFrame = async (t) => {
          await seekForExport(p, t);
          const scene = builder.build(p, t);
          comp.render(scene);
          textR.clear();
          if (textClips.length) textR.render(textClips, t);
          flatCtx.clearRect(0, 0, dims.w, dims.h);
          flatCtx.drawImage(canvas, 0, 0, dims.w, dims.h);
          flatCtx.drawImage(textCanvas, 0, 0, dims.w, dims.h);
          return flat;
        };

        setProgress(2, 'Mixing audio…');
        const audio = await tryAudioTrack(p, Store.duration());
        if (audio) logLine(`Audio mix ready · ${audio.channels.length}ch @ ${audio.sampleRate}Hz`);

        const exporter = new E.WebCodecsExporter();
        active = { exporter };
        logLine('H.264 encoder configured');
        setProgress(3, 'Encoding frames…');

        const result = await exporter.export({
          width: dims.w, height: dims.h, fps: choice.fps,
          duration: Store.duration() + 0.0001, buildFrame, audio,
        }, (pct, msg) => {
          setProgress(3 + pct * 0.94, `Encoding · ${msg || ''}`);
        }, (m) => logLine(m));

        active = { kind: 'web', blob: result.blob, mime: result.mime || 'video/mp4' };
        comp.dispose();
        setProgress(100, 'Export complete');
        finish(true);
        await native.haptic();
      } catch (err) {
        console.error(err);
        logLine(String(err && err.message || err));
        if (String(err && err.message).includes('cancelled')) {
          setProgress(0, 'Cancelled');
          finish(false);
        } else {
          setProgress(0, 'WebCodecs failed — falling back to recorder');
          toast('Falling back to real-time recorder', true);
          runRecorder(choice, dims);
        }
      }
    }

    async function prepareMediaForExport(p) {
      const ids = new Set();
      ['main', 'overlay', 'audio'].forEach((tr) => p.tracks[tr].forEach((c) => c.mediaId && ids.add(c.mediaId)));
      for (const id of ids) {
        const m = Media.get(id);
        if (!m) continue;
        const el = Media.source(id);
        if (el && el.tagName === 'VIDEO' && el.readyState < 2) {
          await new Promise((res) => {
            el.addEventListener('loadeddata', res, { once: true });
            setTimeout(res, 3000);
          });
        }
        if (m.rec.type === 'audio' && !m.buffer) await Media.decode(m);
      }
    }

    function seekVideo(el, time) {
      return new Promise((resolve) => {
        if (!el) return resolve();
        if (el.readyState < 2) {
          const onReady = () => { el.removeEventListener('seeked', onSeeked); resolve(); };
          const onSeeked = () => { el.removeEventListener('loadeddata', onReady); resolve(); };
          el.addEventListener('loadeddata', onReady, { once: true });
          el.addEventListener('seeked', onSeeked, { once: true });
          try { el.currentTime = time; } catch (e) { resolve(); }
          setTimeout(resolve, 500);
          return;
        }
        if (Math.abs(el.currentTime - time) < 0.004) return resolve();
        let done = false;
        const finish = () => { if (!done) { done = true; resolve(); } };
        el.addEventListener('seeked', finish, { once: true });
        try { el.currentTime = time; } catch (e) { finish(); }
        setTimeout(finish, 600);
      });
    }

    async function seekForExport(p, t) {
      const jobs = [];
      const clips = p.tracks.main.concat(p.tracks.overlay);
      clips.forEach((clip) => {
        if (clip.kind !== 'video') return;
        const local = t - clip.start;
        if (local < -0.02 || local > clip.dur + 0.02) return;
        const el = Media.source(clip.mediaId);
        if (!el || el.tagName !== 'VIDEO') return;
        if (!el.paused) { try { el.pause(); } catch (e) {} }
        const st = Preview.clipSourceTime(clip, clamp(local, 0, clip.dur));
        jobs.push(seekVideo(el, st));
      });
      await Promise.all(jobs);
    }

    async function tryAudioTrack(p, duration) {
      const hasAudio = p.tracks.audio.length || p.tracks.main.some((c) => (c.volume || 0) > 0 && !c.muted && c.kind === 'video');
      if (!hasAudio) return null;
      try {
        const sr = 48000;
        const ctx = new OfflineAudioContext(2, Math.ceil(sr * duration), sr);
        let scheduled = 0;
        const addClip = (clip, isVideo) => {
          const m = Media.get(clip.mediaId);
          if (!m || !m.buffer) return;
          if (clip.muted) return;
          const src = ctx.createBufferSource();
          src.buffer = m.buffer;
          src.playbackRate.value = clamp(isVideo ? (clip.speed || 1) : (clip.speed || 1), 0.1, 8);
          if (src.preservesPitch != null) src.preservesPitch = true;
          const g = ctx.createGain();
          const base = (clip.volume == null ? 1 : clip.volume) * ((p.master && p.master.muted) ? 0 : (p.master && p.master.volume) || 1);
          g.gain.setValueAtTime(0, 0);
          const fadeIn = clip.fadeIn || 0;
          const fadeOut = clip.fadeOut || 0;
          if (fadeIn > 0) {
            g.gain.linearRampToValueAtTime(base, clip.start + fadeIn);
          } else {
            g.gain.setValueAtTime(base, clip.start);
          }
          if (fadeOut > 0) {
            g.gain.setValueAtTime(base, Math.max(clip.start, clip.start + clip.dur - fadeOut));
            g.gain.linearRampToValueAtTime(0, clip.start + clip.dur);
          }
          src.connect(g);
          g.connect(ctx.destination);
          try {
            src.start(clip.start, clip.in || 0, Math.min(clip.dur, m.buffer.duration));
            scheduled++;
          } catch (e) { /* skip */ }
        };
        p.tracks.audio.forEach((c) => addClip(c, false));
        p.tracks.main.forEach((c) => addClip(c, true));
        if (!scheduled) return null;
        const rendered = await ctx.startRendering();
        const channels = [];
        for (let c = 0; c < rendered.numberOfChannels; c++) channels.push(rendered.getChannelData(c));
        return { channels, sampleRate: rendered.sampleRate, duration };
      } catch (e) {
        console.warn('offline audio failed', e);
        return null;
      }
    }

    /* ── MediaRecorder fallback ── */
    async function runRecorder(choice, dims) {
      try {
        const p = Store.state.project;
        await prepareMediaForExport(p);
        const canvas = dom.glCanvas;
        const prevW = canvas.width, prevH = canvas.height;
        Preview.setPlaying(false);
        Preview.seek(0);

        const rec = new E.RecorderExporter();
        active = { exporter: rec };
        setProgress(2, 'Real-time recording…');

        const result = await rec.export({
          canvas,
          duration: Store.duration(),
          onStart: async () => {
            Preview.setPlaying(true);
            Preview.seek(0, { silent: true });
          },
          onStop: async () => {
            Preview.setPlaying(false);
          },
        }, (pct, msg) => setProgress(pct, msg), logLine);

        canvas.width = prevW; canvas.height = prevH;
        active = { kind: 'web', blob: result.blob, mime: result.mime };
        setProgress(100, 'Export complete');
        finish(true);
      } catch (err) {
        console.error(err);
        logLine(String(err && err.message || err));
        setProgress(0, 'Recording failed');
        finish(false);
      }
    }

    function finish(hasFile) {
      const st = Store.state;
      st.exporting = false;
      if (dom.btnExportCancel) dom.btnExportCancel.classList.add('hidden');
      if (hasFile) {
        if (dom.btnExportSave) dom.btnExportSave.classList.remove('hidden');
        if (dom.btnExportDone) dom.btnExportDone.classList.remove('hidden');
        if (dom.exportTitle) dom.exportTitle.textContent = 'Export complete';
        if (dom.exportStatus) dom.exportStatus.textContent = 'Ready to save';
      } else {
        if (dom.btnExportDone) dom.btnExportDone.classList.remove('hidden');
      }
    }

    async function saveResult() {
      if (!active) return;
      if (active.kind === 'native') {
        try {
          await native.saveToCameraRoll(active.path);
          toast('Saved to Photos');
          await native.haptic();
          if (dom.exportStatus) dom.exportStatus.textContent = 'Saved to Photos';
        } catch (e) {
          toast('Save to Photos failed', true);
        }
        return;
      }
      if (active.blob) {
        const ext = (active.mime || '').includes('mp4') ? 'mp4' : 'webm';
        const name = `${(Store.state.project.name || 'auracut').replace(/[^\w\-]+/g, '_')}.${ext}`;
        try {
          if (navigator.canShare && navigator.canShare({ files: [new File([active.blob], name)] })) {
            const file = new File([active.blob], name, { type: active.mime || 'video/mp4' });
            await navigator.share({ files: [file], title: name });
            toast('Shared');
            return;
          }
        } catch (e) { /* fall through to download */ }
        const url = URL.createObjectURL(active.blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = name;
        document.body.appendChild(a);
        a.click();
        a.remove();
        setTimeout(() => URL.revokeObjectURL(url), 4000);
        toast('Downloaded ' + name);
      }
    }

    function cancel() {
      if (active && active.exporter && active.exporter.cancel) active.exporter.cancel();
      if (Store.state.playing) Preview.setPlaying(false);
      Store.state.exporting = false;
      setProgress(0, 'Cancelled');
      toast('Export cancelled');
      finish(false);
    }

    function close() {
      if (dom.exportOverlay) dom.exportOverlay.classList.add('hidden');
      active = null;
    }

    function blobToBase64(blob) {
      return new Promise((resolve, reject) => {
        const fr = new FileReader();
        fr.onload = () => {
          const s = String(fr.result || '');
          resolve(s.slice(s.indexOf(',') + 1));
        };
        fr.onerror = reject;
        fr.readAsDataURL(blob);
      });
    }

    return { init, openOptions, cancel, close, resolveDims, get native() { return native; } };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Project hub
     ──────────────────────────────────────────────────────────────────────── */
  const Hub = (() => {
    let sortMode = 'recent';
    let projects = [];

    async function refresh() {
      try {
        projects = await DB.allProjects();
      } catch (e) {
        console.error(e);
        projects = [];
      }
      render();
      if (dom.statProjects) dom.statProjects.textContent = String(projects.length);
      try {
        const c = await DB.countMedia();
        if (dom.statMedia) dom.statMedia.textContent = String(c);
      } catch (e) { /* noop */ }
    }

    function render() {
      if (!dom.projectGrid) return;
      const list = projects.slice().sort((a, b) => {
        if (sortMode === 'name') return String(a.name).localeCompare(String(b.name));
        return (b.updatedAt || 0) - (a.updatedAt || 0);
      });
      dom.projectGrid.innerHTML = '';
      dom.hubEmpty.classList.toggle('hidden', list.length > 0);
      list.forEach((p) => {
        const card = document.createElement('article');
        card.className = 'project-card';
        const dur = projectDuration(p);
        card.innerHTML = `
          <div class="pc-thumb">
            ${p.thumb ? `<img src="${p.thumb}" alt="" loading="lazy" />` : `<svg class="ic"><use href="#i-film"/></svg>`}
            <span class="pc-dur">${fmtClock(dur, false)}</span>
            <button class="pc-del" aria-label="Delete project"><svg class="ic"><use href="#i-trash"/></svg></button>
          </div>
          <div class="pc-meta">
            <p class="pc-name">${esc(p.name)}</p>
            <p class="pc-sub">${aspectLabel(p.aspect)} · ${clipCount(p)} clips</p>
          </div>`;
        card.addEventListener('click', (ev) => {
          if (ev.target.closest('.pc-del')) return;
          App.openProject(p.id);
        });
        const del = $('.pc-del', card);
        del.addEventListener('click', async (ev) => {
          ev.stopPropagation();
          if (!confirm(`Delete "${p.name}"? This cannot be undone.`)) return;
          await DB.delProject(p.id);
          const ids = new Set();
          ['main', 'overlay', 'text', 'audio'].forEach((tr) => (p.tracks[tr] || []).forEach((c) => c.mediaId && ids.add(c.mediaId)));
          // only remove media that no other project references
          const others = projects.filter((x) => x.id !== p.id);
          const stillUsed = new Set();
          others.forEach((o) => ['main', 'overlay', 'text', 'audio'].forEach((tr) => (o.tracks[tr] || []).forEach((c) => c.mediaId && stillUsed.add(c.mediaId))));
          for (const id of ids) if (!stillUsed.has(id)) { Media.release([id]); await DB.delMedia(id); }
          toast('Project deleted');
          refresh();
        });
        dom.projectGrid.appendChild(card);
      });
    }

    function projectDuration(p) {
      let end = 0;
      ['main', 'overlay', 'text', 'audio'].forEach((k) => (p.tracks[k] || []).forEach((c) => { end = Math.max(end, c.start + c.dur); }));
      return end;
    }
    function clipCount(p) {
      return ['main', 'overlay', 'text', 'audio'].reduce((n, k) => n + (p.tracks[k] || []).length, 0);
    }
    function aspectLabel(a) {
      return ({ '9:16': '9:16 · TikTok', '16:9': '16:9 · YouTube', '1:1': '1:1 · Square', '4:5': '4:5 · Portrait' })[a] || a;
    }

    function bind() {
      $$('.hub-filters .chip').forEach((chip) => {
        chip.addEventListener('click', () => {
          $$('.hub-filters .chip').forEach((c) => c.classList.remove('is-active'));
          chip.classList.add('is-active');
          sortMode = chip.dataset.sort;
          render();
        });
      });
      if (dom.btnHubExportInfo) {
        dom.btnHubExportInfo.addEventListener('click', () => {
          Sheets.open('About export', (body) => {
            const p = document.createElement('div');
            p.innerHTML = `
              <p class="field-hint" style="font-size:12px;line-height:1.6">
              <b style="color:#e8ecf2">iOS (Capacitor)</b><br/>
              AuraNativeExporter composites with AVFoundation and writes 1080p/4K H.264 or HEVC straight to Photos.
              <br/><br/>
              <b style="color:#e8ecf2">Desktop browser</b><br/>
              WebCodecs + mp4-muxer renders frame-accurate MP4. Safari without WebCodecs falls back to MediaRecorder.
              <br/><br/>
              <b style="color:#e8ecf2">Install on iPhone</b><br/>
              Build the unsigned IPA in GitHub Actions, then install with SideStore / Sideloadly using your free Apple ID.
              </p>`;
            body.appendChild(p);
          });
        });
      }
    }

    return { refresh, bind, render };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     App orchestration
     ──────────────────────────────────────────────────────────────────────── */
  const App = (() => {
    let currentId = null;

    function showHub() {
      dom.viewHub.classList.remove('hidden');
      dom.viewEditor.classList.add('hidden');
      Preview.setPlaying(false);
      Hub.refresh();
    }

    function showEditor() {
      dom.viewHub.classList.add('hidden');
      dom.viewEditor.classList.remove('hidden');
      requestAnimationFrame(() => {
        Preview.layout();
        Timeline.measure();
        Timeline.refresh();
        Timeline.scrollToTime(Store.state.playhead, false);
        Preview.invalidate();
      });
    }

    async function newProject() {
      const p = Store.emptyProject(`Project ${new Date().toLocaleDateString()}`);
      await DB.putProject(p);
      await openProject(p.id);
      toast('New project created');
    }

    async function openProject(id) {
      try {
        const p = await DB.getProject(id);
        if (!p) { toast('Project not found', true); return; }
        // normalise
        p.tracks = p.tracks || { main: [], overlay: [], text: [], audio: [] };
        ['main', 'overlay', 'text', 'audio'].forEach((k) => { p.tracks[k] = p.tracks[k] || []; });
        p.master = p.master || { volume: 1, muted: false };

        // release previous media
        const prevIds = [];
        Media.all().forEach((m, mid) => prevIds.push(mid));
        if (prevIds.length) Media.release(prevIds);

        // reload media used by this project
        const ids = new Set();
        ['main', 'overlay', 'text', 'audio'].forEach((k) => p.tracks[k].forEach((c) => c.mediaId && ids.add(c.mediaId)));
        for (const mid of ids) {
          const rec = await DB.getMedia(mid);
          if (rec) {
            await Media.addRecord(rec);
            if (rec.type === 'audio') {
              const entry = Media.get(mid);
              if (entry) Media.decode(entry).then(() => Timeline.refresh()).catch(() => {});
            }
          }
        }

        currentId = id;
        Store.state.project = p;
        Store.state.selection = null;
        Store.state.playhead = 0;
        Store.state.undo = [];
        Store.state.redo = [];
        Store.state.playing = false;
        Store.state.pps = 64;
        if (dom.zoomRange) dom.zoomRange.value = '64';
        Store.updateUndoButtons();

        dom.projectTitle.value = p.name;
        dom.savedBadge.textContent = 'Saved';
        dom.savedBadge.className = 'saved-badge is-saved';
        setAspect(p.aspect || '9:16');
        Mixer.setMaster((p.master && p.master.volume) || 1);
        Mixer.setMuted(!!(p.master && p.master.muted));

        showEditor();
        Toolbar.render();
        Preview.seek(0);
        Preview.updateTransport();
        updateEmptyStates();
        Timeline.refresh();
        Timeline.follow();
        Preview.invalidate();
      } catch (e) {
        console.error(e);
        toast('Could not open project', true);
      }
    }

    async function closeProject() {
      if (Store.state.project) {
        await Store.saveNow();
        // capture a poster frame
        try {
          const thumb = captureThumb();
          if (thumb && dom.glCanvas) {
            Store.state.project.thumb = thumb;
            await DB.putProject(Store.state.project);
            currentId = null;
          }
        } catch (e) { /* noop */ }
      }
      Store.state.project = null;
      Store.state.selection = null;
      Preview.setPlaying(false);
      Mixer.stopAll();
      showHub();
    }

    function captureThumb() {
      try {
        if (!dom.glCanvas || !dom.glCanvas.width) return null;
        const src = dom.glCanvas;
        const c = document.createElement('canvas');
        c.width = 320;
        c.height = Math.max(1, Math.round((src.height / src.width) * 320));
        const ctx = c.getContext('2d');
        ctx.drawImage(dom.textCanvas, 0, 0, c.width, c.height);
        ctx.drawImage(src, 0, 0, c.width, c.height);
        return c.toDataURL('image/jpeg', 0.7);
      } catch (e) { return null; }
    }

    function setAspect(a) {
      if (!Store.state.project) return;
      Store.state.project.aspect = a;
      dom.stage.dataset.aspect = a;
      dom.aspectChips.forEach((c) => c.classList.toggle('is-active', c.dataset.aspect === a));
      requestAnimationFrame(() => { Preview.layout(); Preview.invalidate(); });
      Store.markDirty('aspect');
    }

    function updateEmptyStates() {
      const hasClips = Store.duration() > 0.01;
      dom.stageEmpty.classList.toggle('hidden', hasClips);
      dom.timelineEmpty.classList.toggle('hidden', hasClips);
      const p = Store.state.project;
      if (!p) return;
      const mainCount = p.tracks.main.length;
      dom.stageEmpty.querySelector('p').textContent = mainCount ? 'Add overlay media' : 'Add media to start';
    }

    function bindGlobal() {
      // hub
      if (dom.btnNewProject) dom.btnNewProject.addEventListener('click', () => newProject());
      if (dom.btnNewProject2) dom.btnNewProject2.addEventListener('click', () => newProject());
      if (dom.btnFab) dom.btnFab.addEventListener('click', () => newProject());
      if (dom.btnImportProject) dom.btnImportProject.addEventListener('click', async () => {
        if (!Store.state.project) await newProject();
        Files.pickMedia();
      });

      // editor chrome
      if (dom.btnBack) dom.btnBack.addEventListener('click', () => closeProject());
      if (dom.btnUndo) dom.btnUndo.addEventListener('click', () => Store.undo());
      if (dom.btnRedo) dom.btnRedo.addEventListener('click', () => Store.redo());
      if (dom.btnExport) dom.btnExport.addEventListener('click', () => Export.openOptions());
      if (dom.btnQuickExport) dom.btnQuickExport.addEventListener('click', () => Export.openOptions());
      if (dom.projectTitle) {
        dom.projectTitle.addEventListener('input', () => {
          if (!Store.state.project) return;
          Store.state.project.name = dom.projectTitle.value || 'Untitled';
          Store.markDirty('rename');
        });
        dom.projectTitle.addEventListener('blur', () => {
          if (!Store.state.project) return;
          if (!dom.projectTitle.value.trim()) {
            dom.projectTitle.value = 'Untitled';
            Store.state.project.name = 'Untitled';
          }
        });
      }

      // play / transport
      if (dom.btnPlay) dom.btnPlay.addEventListener('click', () => {
        Preview.setPlaying(!Store.state.playing);
        haptic();
      });
      if (dom.btnKeyframe) dom.btnKeyframe.addEventListener('click', () => Ops.addKeyframe());
      if (dom.btnFullscreen) dom.btnFullscreen.addEventListener('click', toggleFullscreen);

      dom.aspectChips.forEach((chip) => {
        chip.addEventListener('click', () => setAspect(chip.dataset.aspect));
      });

      // add buttons
      if (dom.btnAddMedia) dom.btnAddMedia.addEventListener('click', () => Files.pickMedia());
      if (dom.btnStageAdd) dom.btnStageAdd.addEventListener('click', () => Files.pickMedia());
      if (dom.btnAddText) dom.btnAddText.addEventListener('click', () => {
        if (!Store.state.project) return;
        const c = addTextClip();
        if (c) Sheets.text();
      });
      if (dom.btnAddAudio) dom.btnAddAudio.addEventListener('click', () => Files.pickAudio());
      if (dom.btnAutoCaption) dom.btnAutoCaption.addEventListener('click', () => Captions.openDialog());
      if (dom.btnAutoCaption2) dom.btnAutoCaption2.addEventListener('click', () => Captions.openDialog());
      if (dom.btnVoiceover) dom.btnVoiceover.addEventListener('click', () => AudioTools.recordVoiceover());
      if (dom.btnMasterAudio) dom.btnMasterAudio.addEventListener('click', () => masterMixer());
      if (dom.btnDelete) dom.btnDelete.addEventListener('click', () => Ops.deleteSelected());

      // keyboard (desktop)
      document.addEventListener('keydown', (ev) => {
        if (!Store.state.project) return;
        if (ev.target.matches('input,textarea')) return;
        if (ev.code === 'Space') { ev.preventDefault(); Preview.setPlaying(!Store.state.playing); }
        else if (ev.key === 'Backspace' || ev.key === 'Delete') { ev.preventDefault(); Ops.deleteSelected(); }
        else if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === 'z') {
          ev.preventDefault();
          if (ev.shiftKey) Store.redo(); else Store.undo();
        } else if (ev.key === 'ArrowLeft') { Preview.seek(Store.state.playhead - (ev.shiftKey ? 1 : 1 / 30)); }
        else if (ev.key === 'ArrowRight') { Preview.seek(Store.state.playhead + (ev.shiftKey ? 1 : 1 / 30)); }
        else if (ev.key.toLowerCase() === 'k') { Ops.addKeyframe(); }
      });

      // store events
      Store.on((reason) => {
        if (reason === 'selection' || reason === 'restore') {
          Toolbar.render();
          Timeline.renderTracks();
          Preview.updateGizmo();
          Preview.invalidate();
          updateEmptyStates();
        }
        if (reason === 'clip' || reason === 'split' || reason === 'delete' || reason === 'duplicate' ||
            reason === 'import' || reason === 'captions' || reason === 'timing' || reason === 'text-add') {
          updateEmptyStates();
          Preview.invalidate();
          Preview.updateTransport();
        }
        if (reason === 'restore') {
          Preview.seek(Math.min(Store.state.playhead, Store.duration()));
          updateEmptyStates();
        }
      });
    }

    function toggleFullscreen() {
      const el = dom.stageFrame;
      if (!el) return;
      if (!document.fullscreenElement) {
        (el.requestFullscreen || el.webkitRequestFullscreen || function () {}).call(el).catch?.(() => {});
      } else {
        (document.exitFullscreen || document.webkitExitFullscreen || function () {}).call(document);
      }
    }

    async function boot() {
      grabDom();
      if (!dom.stage) { console.error('AuraCut markup missing'); return; }
      Store.state.project = null;

      dom.hubDeviceTag.textContent = window.Capacitor && window.Capacitor.isNativePlatform && window.Capacitor.isNativePlatform()
        ? 'iOS'
        : (E.supports.webgl2 ? 'WebGL2' : 'Web');

      Preview.init();
      Timeline.init();
      Sheets.bind();
      Files.bind();
      Export.init();
      Hub.bind();
      bindGlobal();
      Store.updateUndoButtons();
      await Hub.refresh();

      // default aspect chip state
      dom.stage.dataset.aspect = '9:16';
      dom.aspectChips.forEach((c) => c.classList.toggle('is-active', c.dataset.aspect === '9:16'));
      dom.btnZoomIn.style.opacity = '1';

      // deep link: ?project=id
      const params = new URLSearchParams(location.search);
      const pid = params.get('project');
      if (pid) openProject(pid);

      window.addEventListener('beforeunload', () => {
        if (Store.state.project) Store.saveNow();
      });
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden') {
          if (Store.state.project) Store.saveNow();
          if (Store.state.playing) Preview.setPlaying(false);
        }
      });
    }

    return { boot, newProject, openProject, closeProject, showHub, showEditor, setAspect };
  })();

  /* ────────────────────────────────────────────────────────────────────────
     Boot
     ──────────────────────────────────────────────────────────────────────── */
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => { App.boot(); });
  } else {
    App.boot();
  }

  // expose for debugging in devtools
  window.AuraCut = { Store, Timeline, Preview, Export, Media, DB, Ops, Sheets, Captions, AudioTools, App };
})();
