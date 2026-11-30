// Canvas executes the real jm:ui scene emitted by the Odin application.
// Disk data and application behavior live in WebAssembly, not this renderer.
const canvas = document.querySelector('#leita');
const stage = document.querySelector('#stage');
const status = document.querySelector('#status');
const message = document.querySelector('#message');
const toast = document.querySelector('#demo-toast');
const toastText = document.querySelector('#demo-toast-text');
const toastDismiss = document.querySelector('#demo-toast-dismiss');
const context = canvas.getContext('2d', { alpha: false });
const decoder = new TextDecoder();
let instance, ratio = 1, width = 0, height = 0, lastTime = 0, running = false;
let frameGlyphs = [];
let saveDepth = 0;
let gradient;
const activePointers = new Map();
let toastTimer;
const TOAST_TIMEOUT = 10000;

const diagnostics = window.leitaDemo = {
  ready: false, error: null, frame: 0, state: {}, tags: [], text: [],
  size: { width: 0, height: 0 }, notices: [], toast: { visible: false, text: '' },
};

function dismissToast() {
  clearTimeout(toastTimer);
  const hadFocus = toast.contains(document.activeElement);
  toast.hidden = true;
  diagnostics.toast.visible = false;
  if (hadFocus) canvas.focus({ preventScroll: true });
}
function scheduleToastDismissal() {
  clearTimeout(toastTimer);
  if (!toast.hidden && !toast.matches(':hover') && !toast.contains(document.activeElement)) {
    toastTimer = setTimeout(dismissToast, TOAST_TIMEOUT);
  }
}
function showToast(text) {
  toastText.textContent = text;
  toast.hidden = false;
  diagnostics.toast = { visible: true, text };
  document.documentElement.style.setProperty('--demo-footer-height', `${status.getBoundingClientRect().height}px`);
  scheduleToastDismissal();
}
toastDismiss.addEventListener('click', dismissToast);
toast.addEventListener('mouseenter', () => clearTimeout(toastTimer));
toast.addEventListener('mouseleave', scheduleToastDismissal);
toast.addEventListener('focusin', () => clearTimeout(toastTimer));
toast.addEventListener('focusout', () => queueMicrotask(scheduleToastDismissal));

function readString(pointer, length) {
  return decoder.decode(new Uint8Array(instance.exports.memory.buffer, pointer >>> 0, length >>> 0));
}
function color(packed) {
  const n = packed >>> 0;
  return `rgba(${n >>> 24},${(n >>> 16) & 255},${(n >>> 8) & 255},${(n & 255) / 255})`;
}
function font(face, size) {
  return `${face === 2 ? 600 : face === 1 ? 500 : 400} ${size}px ${face === 3 ? 'ui-monospace, monospace' : 'Arial, Helvetica, sans-serif'}`;
}
function setTransform(a, b, c, d, e, f) {
  context.setTransform(a * ratio, b * ratio, c * ratio, d * ratio, e * ratio, f * ratio);
}
function rectangle(x, y, w, h, radius = 0) {
  context.roundRect(x, y, Math.max(0, w), Math.max(0, h), Math.min(Math.max(0, radius), Math.abs(w) / 2, Math.abs(h) / 2));
}
function fail(error) {
  running = false;
  diagnostics.error = String(error?.stack || error);
  diagnostics.ready = false;
  document.querySelector('#message-title').textContent = 'Leita could not start';
  document.querySelector('#message-detail').textContent = 'The browser demo encountered an error. Reload the page to try again.';
  message.hidden = false;
  status.textContent = 'Demo error · ' + String(error?.message || error);
  console.error(error);
}

const env = {
  begin_frame(w, h) {
    while (saveDepth > 0) { context.restore(); saveDepth--; }
    setTransform(1, 0, 0, 1, 0, 0);
    context.globalAlpha = 1;
    context.fillStyle = '#0d1117';
    context.fillRect(0, 0, w, h);
    diagnostics.tags = [];
    frameGlyphs = [];
  },
  end_frame() {
    diagnostics.frame++;
    diagnostics.text = frameGlyphs;
  },
  save() { context.save(); saveDepth++; },
  restore() { if (saveDepth > 0) { context.restore(); saveDepth--; } },
  transform: setTransform,
  alpha(value) { context.globalAlpha = Math.max(0, Math.min(1, value)); },
  path_begin() { context.beginPath(); },
  path_move(x, y) { context.moveTo(x, y); },
  path_line(x, y) { context.lineTo(x, y); },
  path_quad(x1, y1, x2, y2) { context.quadraticCurveTo(x1, y1, x2, y2); },
  path_cubic(x1, y1, x2, y2, x3, y3) { context.bezierCurveTo(x1, y1, x2, y2, x3, y3); },
  path_close() { context.closePath(); },
  path_rect: rectangle,
  path_ellipse(x, y, w, h) { context.ellipse(x + w / 2, y + h / 2, Math.abs(w) / 2, Math.abs(h) / 2, 0, 0, Math.PI * 2); },
  path_clip(rule = 0) { context.clip(rule ? 'evenodd' : 'nonzero'); },
  path_paint(packed, strokeWidth = 0, cap = 0, join = 0, rule = 0) {
    if (strokeWidth > 0) {
      context.strokeStyle = color(packed);
      context.lineWidth = strokeWidth;
      context.lineCap = ['butt', 'round', 'square'][cap] || 'butt';
      context.lineJoin = ['miter', 'round', 'bevel'][join] || 'miter';
      context.stroke();
    } else {
      context.fillStyle = color(packed);
      context.fill(rule ? 'evenodd' : 'nonzero');
    }
  },
  linear_gradient(x0, y0, x1, y1) { gradient = context.createLinearGradient(x0, y0, x1, y1); },
  radial_gradient(x, y, radius) { gradient = context.createRadialGradient(x, y, 0, x, y, Math.max(0, radius)); },
  gradient_stop(t, packed) { gradient.addColorStop(Math.max(0, Math.min(1, t)), color(packed)); },
  path_gradient(strokeWidth = 0, cap = 0, join = 0, rule = 0) {
    if (strokeWidth > 0) {
      context.strokeStyle = gradient;
      context.lineWidth = strokeWidth;
      context.lineCap = ['butt', 'round', 'square'][cap] || 'butt';
      context.lineJoin = ['miter', 'round', 'bevel'][join] || 'miter';
      context.stroke();
    } else {
      context.fillStyle = gradient;
      context.fill(rule ? 'evenodd' : 'nonzero');
    }
  },
  shadow(x, y, w, h, radius, blur, packed) {
    context.save();
    context.shadowColor = color(packed);
    context.shadowBlur = blur * ratio;
    context.fillStyle = color(packed);
    context.beginPath();
    rectangle(x, y, w, h, radius);
    context.fill();
    context.restore();
  },
  clip_rect(x, y, w, h, radius) { context.beginPath(); rectangle(x, y, w, h, radius); context.clip(); },
  rect(x, y, w, h, radius, packed, strokeWidth) { context.beginPath(); rectangle(x, y, w, h, radius); env.path_paint(packed, strokeWidth); },
  glyph(face, size, codepoint, x, y, packed) {
    const text = String.fromCodePoint(codepoint);
    context.font = font(face, size);
    context.textBaseline = 'alphabetic';
    context.fillStyle = color(packed);
    context.fillText(text, x, y);
    frameGlyphs.push({ text, x, y, size, font: face });
  },
  measure_rune(face, size, codepoint) {
    context.font = font(face, size);
    return context.measureText(String.fromCodePoint(codepoint)).width;
  },
  text(pointer, length, face, size, x, y, packed) {
    const text = readString(pointer, length);
    context.font = font(face, size);
    context.textBaseline = 'alphabetic';
    context.fillStyle = color(packed);
    context.fillText(text, x, y);
    frameGlyphs.push({ text, x, y, size, font: face });
  },
  measure_text(pointer, length, face, size) {
    context.font = font(face, size);
    return context.measureText(readString(pointer, length)).width;
  },
  debug_tag(pointer, length, x, y, w, h) {
    diagnostics.tags.push({ name: readString(pointer, length), x, y, width: w, height: h });
  },
  state(pointer, length) {
    const value = readString(pointer, length);
    try { diagnostics.state = JSON.parse(value); }
    catch { diagnostics.state = { value }; }
  },
  notice(pointer, length) {
    const text = readString(pointer, length);
    diagnostics.notices.push(text);
    if (diagnostics.notices.length > 30) diagnostics.notices.shift();
    status.textContent = text;
    showToast(text);
  },
  cursor(value) {
    canvas.style.cursor = ['default', 'text', 'pointer', 'grab', 'grabbing', 'move', 'ew-resize', 'ns-resize', 'nesw-resize', 'nwse-resize', 'not-allowed', 'crosshair', 'wait', 'progress', 'none'][value] || 'default';
  },
};

function resize() {
  ratio = Math.min(window.devicePixelRatio || 1, 3);
  width = Math.max(480, Math.floor(stage.clientWidth));
  height = Math.max(420, Math.floor(stage.clientHeight));
  canvas.width = Math.round(width * ratio);
  canvas.height = Math.round(height * ratio);
  canvas.style.width = `${width}px`;
  canvas.style.height = `${height}px`;
  diagnostics.size = { width, height };
  document.documentElement.style.setProperty('--demo-footer-height', `${status.getBoundingClientRect().height}px`);
}
function mods(event) {
  return Number(event.shiftKey) | (Number(event.ctrlKey) << 1) | (Number(event.altKey) << 2) | (Number(event.metaKey) << 3);
}
function point(event) {
  const bounds = canvas.getBoundingClientRect();
  return { x: (event.clientX - bounds.left) * width / bounds.width, y: (event.clientY - bounds.top) * height / bounds.height };
}
function pointer(kind, event, dx = 0, dy = 0) {
  if (!diagnostics.ready) return;
  const p = point(event);
  const button = event.button === 2 ? 1 : event.button === 1 ? 2 : 0;
  try { instance.exports.leita_pointer(kind, p.x, p.y, button, dx, dy, mods(event)); }
  catch (error) { fail(error); }
}
function outsideEvent(event = {}) {
  // PointerEvent fields live on its prototype and do not survive object spread.
  return { clientX: -10000, clientY: -10000, button: event.button,
    shiftKey: event.shiftKey, ctrlKey: event.ctrlKey, altKey: event.altKey, metaKey: event.metaKey };
}
function releasePointers() {
  for (const [id, event] of activePointers) {
    pointer(2, outsideEvent(event));
    pointer(1, outsideEvent(event));
    if (canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id);
  }
  activePointers.clear();
}
canvas.addEventListener('pointerdown', event => {
  if (!diagnostics.ready) return;
  canvas.focus({ preventScroll: true });
  canvas.setPointerCapture(event.pointerId);
  activePointers.set(event.pointerId, event);
  pointer(0, event);
  event.preventDefault();
});
canvas.addEventListener('pointerup', event => { pointer(1, event); activePointers.delete(event.pointerId); if (canvas.hasPointerCapture(event.pointerId)) canvas.releasePointerCapture(event.pointerId); });
canvas.addEventListener('pointermove', event => pointer(2, event));
canvas.addEventListener('pointerleave', event => { if (!canvas.hasPointerCapture(event.pointerId)) pointer(2, outsideEvent(event)); });
canvas.addEventListener('pointercancel', releasePointers);
canvas.addEventListener('lostpointercapture', event => {
  if (!activePointers.has(event.pointerId)) return;
  pointer(2, outsideEvent(event));
  pointer(1, outsideEvent(event));
  activePointers.delete(event.pointerId);
});
canvas.addEventListener('contextmenu', event => event.preventDefault());
canvas.addEventListener('wheel', event => {
  const factor = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? height : 1;
  // jm:ui expresses wheel input in 48 point steps.
  pointer(5, event, event.deltaX * factor / 48, event.deltaY * factor / 48);
  event.preventDefault();
}, { passive: false });

const keys = {
  Enter: 1, Escape: 2, Tab: 3, Backspace: 4, Delete: 5,
  ArrowLeft: 6, ArrowRight: 7, ArrowUp: 8, ArrowDown: 9,
  Home: 10, End: 11, PageUp: 12, PageDown: 13, ' ': 14,
  Shift: 63, Control: 64, Alt: 65, Meta: 66, ContextMenu: 69,
};
function keyCode(event) {
  if (keys[event.key] !== undefined) return keys[event.key];
  if (/^[a-z]$/i.test(event.key)) return event.key.toUpperCase().charCodeAt(0) - 65 + 15;
  if (/^[0-9]$/.test(event.key)) return Number(event.key) + 41;
  if (/^F([1-9]|1[0-2])$/.test(event.key)) return Number(event.key.slice(1)) + 50;
  return 0;
}
function keyboard(event, down) {
  if (!diagnostics.ready) return;
  const code = keyCode(event);
  try {
    if (code) instance.exports.leita_key(code, mods(event), down ? 1 : 0);
    if (down && !event.ctrlKey && !event.metaKey && !event.altKey && Array.from(event.key).length === 1 && instance.exports.leita_text) {
      instance.exports.leita_text(event.key.codePointAt(0));
    }
  } catch (error) { fail(error); }
  if (code || event.key.length === 1) event.preventDefault();
}
canvas.addEventListener('keydown', event => keyboard(event, true));
canvas.addEventListener('keyup', event => keyboard(event, false));
function blur() {
  if (!diagnostics.ready) return;
  releasePointers();
  instance.exports.leita_key(0, 0, 0);
}
canvas.addEventListener('blur', blur);
window.addEventListener('blur', blur);
document.addEventListener('visibilitychange', () => { if (document.hidden) blur(); });
canvas.addEventListener('paste', event => {
  if (!diagnostics.ready || !instance.exports.leita_text) return;
  for (const rune of event.clipboardData.getData('text/plain')) instance.exports.leita_text(rune.codePointAt(0));
  event.preventDefault();
});

function animate(time) {
  if (!running) return;
  try {
    instance.exports.leita_frame(width, height, lastTime ? Math.min((time - lastTime) / 1000, 0.05) : 1 / 60);
    lastTime = time;
    requestAnimationFrame(animate);
  } catch (error) { fail(error); }
}

async function start() {
  try {
    if (!context) throw new Error('Canvas2D is unavailable');
    resize();
    new ResizeObserver(resize).observe(stage);
    const response = await fetch('./leita.wasm');
    if (!response.ok) throw new Error(`Loading Leita failed (HTTP ${response.status})`);
    const binary = await response.arrayBuffer();
    const memoryInterface = new window.odin.WasmMemoryInterface();
    const imports = window.odin.setupDefaultImports(memoryInterface, null, null);
    ({ instance } = await WebAssembly.instantiate(binary, { ...imports, env }));
    memoryInterface.setExports(instance.exports);
    memoryInterface.setMemory(instance.exports.memory);
    if (instance.exports._start) instance.exports._start();
    else if (instance.exports._initialize) instance.exports._initialize();
    instance.exports.leita_init(width, height);
    running = diagnostics.ready = true;
    message.hidden = true;
    requestAnimationFrame(animate);
  } catch (error) { fail(error); }
}
start();
