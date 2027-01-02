/* Kolory i pliki źródłowe do druku.
   Ekran pracuje na HEX (podgląd), a druk na CMYK. Wartości wpisane przez użytkownika są zapamiętane
   pod kolorem ekranowym i trafiają do pliku bez żadnego przeliczania. */
(() => {
  const KEY = 'paperforge-cmyk';
  let map = {};
  try { map = JSON.parse(localStorage.getItem(KEY)) || {}; } catch { map = {}; }
  const persist = () => { try { localStorage.setItem(KEY, JSON.stringify(map)); } catch (error) { console.warn('Nie zapisano kolorów CMYK:', error); } };
  const cms = async () => (await import(new URL('assets/color-management.js', document.baseURI).href)).colorManagement();
  const rgbOf = hex => { const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex || ''); return m ? m.slice(1).map(v => parseInt(v, 16)) : [0, 0, 0]; };
  const hexOf = rgb => '#' + Array.from(rgb, v => v.toString(16).padStart(2, '0')).join('');
  /* CMYK w procentach dla koloru ekranowego: wpisane > neutralne jako sam K > profil ISO Coated v2. */
  async function resolve(hex) {
    hex = String(hex).toLowerCase();
    if (map[hex]) return map[hex].slice();
    const rgb = rgbOf(hex);
    if (rgb[0] === rgb[1] && rgb[1] === rgb[2]) return [0, 0, 0, Math.round((255 - rgb[0]) / 2.55)];
    return Array.from((await cms()).toCmyk(Uint8Array.from(rgb)), v => Math.round(v / 2.55));
  }
  /* Kolor ekranowy dla wpisanych wartości CMYK (przybliżony podgląd). */
  async function define(values) {
    const v = values.map(x => Math.min(100, Math.max(0, Math.round(Number(x) || 0))));
    let rgb = v.every(x => !x) ? [255, 255, 255] : Array.from((await cms()).toRgb(Uint8Array.from(v, x => Math.round(x * 2.55))));
    let hex = hexOf(rgb);
    for (let n = 0; map[hex] && map[hex].join() !== v.join() && n < 200; n++) { rgb[2] = rgb[2] < 255 && n < 100 ? rgb[2] + 1 : rgb[2] - 1; hex = hexOf(rgb); }
    if (!(hex === '#ffffff' && v.every(x => !x))) { map[hex] = v; persist(); }
    return hex;
  }
  window.paperForgeColor = { resolve, define, cms, rgbOf, isDefined: hex => !!map[String(hex).toLowerCase()], all: () => ({ ...map }), merge(extra) { if (extra) { Object.assign(map, extra); persist(); } } };

  /* Oryginały wgranych PDF-ów (IndexedDB), potrzebne do druku bez utraty CMYK i wektorów. */
  const openDb = () => new Promise((resolve, reject) => { const r = indexedDB.open('emburn-studio-projects', 1); r.onupgradeneeded = () => { if (!r.result.objectStoreNames.contains('projects')) r.result.createObjectStore('projects', { keyPath: 'name' }); }; r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error); });
  async function tx(mode, run) { const db = await openDb(); return new Promise((resolve, reject) => { const t = db.transaction('projects', mode), request = run(t.objectStore('projects')); t.oncomplete = () => { db.close(); resolve(request.result); }; t.onerror = t.onabort = () => { db.close(); reject(t.error); }; }); }
  const put = (id, data) => tx('readwrite', store => store.put({ name: '__pdf__' + id, value: data, internal: true }));
  const get = async id => (await tx('readonly', store => store.get('__pdf__' + id)))?.value || null;
  async function add(file) {
    const buffer = await file.arrayBuffer();
    const id = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', buffer)).slice(0, 16), v => v.toString(16).padStart(2, '0')).join('');
    const data = await new Promise((resolve, reject) => { const reader = new FileReader(); reader.onload = () => resolve(reader.result); reader.onerror = reject; reader.readAsDataURL(new Blob([buffer], { type: 'application/pdf' })); });
    await put(id, data);
    return id;
  }
  async function collect(...parts) {
    const out = {};
    for (const [, id] of JSON.stringify(parts).matchAll(/"fileId":"([0-9a-f]+)"/g)) { const data = await get(id); if (data) out[id] = data; }
    return out;
  }
  async function restore(item) { window.paperForgeColor.merge(item?.cmyk); for (const [id, data] of Object.entries(item?.files || {})) if (typeof data === 'string' && data.startsWith('data:application/pdf')) await put(id, data); }
  window.paperForgeFiles = { add, get, collect, restore };

  /* Pola C M Y K przy każdym wyborze koloru. */
  const fields = new Map();
  function enhance(input) {
    if (fields.has(input) || !input.isConnected) return;
    const box = document.createElement('div');
    box.className = 'pf-cmyk';
    box.title = 'Wartości CMYK, które trafią do druku';
    box.innerHTML = ['C', 'M', 'Y', 'K'].map(c => `<label><span>${c}</span><input type="number" min="0" max="100" step="1" aria-label="${c} %"></label>`).join('');
    (input.closest('label') || input).after(box);
    const numbers = [...box.querySelectorAll('input')], entry = { box, numbers, shown: '' };
    fields.set(input, entry);
    numbers.forEach(n => {
      n.addEventListener('keydown', e => e.stopPropagation());
      n.addEventListener('change', async () => {
        const hex = await define(numbers.map(x => x.value));
        entry.shown = '';
        input.value = hex;
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
      });
    });
  }
  async function sync() {
    document.querySelectorAll('input[type=color]').forEach(enhance);
    for (const [input, entry] of fields) {
      if (!input.isConnected) { entry.box.remove(); fields.delete(input); continue; }
      entry.box.hidden = !input.offsetParent;
      if (entry.box.hidden) continue;
      if (entry.shown === input.value || entry.box.contains(document.activeElement)) continue;
      entry.shown = input.value;
      const values = await resolve(input.value);
      entry.numbers.forEach((n, i) => n.value = values[i]);
    }
  }
  addEventListener('load', () => setInterval(sync, 350));
})();
