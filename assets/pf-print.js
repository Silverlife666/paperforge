/* Składanie pliku do druku w CMYK.
   – wgrany PDF: wstawiany w oryginale (kolory, wektory i fonty bez zmian),
   – tekst, kształty, kody, tło: płaskie kolory CMYK (maski 1-bit 1200 dpi, bez przeliczania przez RGB),
   – obrazy RGB (PNG/WEBP/JPG): przeliczane profilem ISO Coated v2; JPG CMYK bez zmian. */
(() => {
  const DPI = 300, PT = 72 / DPI, SCALE = 4;
  const images = new Map();
  const image = src => { if (!images.has(src)) images.set(src, new Promise(resolve => { const i = new Image(); i.onload = () => resolve(i); i.onerror = () => resolve(null); i.src = src; })); return images.get(src); };
  const canvasOf = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };
  const color = () => window.paperForgeColor;
  const read = (key, fallback) => { try { return JSON.parse(localStorage.getItem(key)) || fallback; } catch { return fallback; } };
  const f = n => (Math.round(n * 10000) / 10000).toString();

  /* To samo źródło danych, co podgląd w edytorze. */
  function plan() {
    const state = window.emburnEditor.getState();
    const product = document.querySelector('[data-product].active')?.dataset.product || 'plain';
    const side = document.querySelector('[data-side].active')?.dataset.side || 'front';
    const cover = product === 'filters' && document.body.dataset.filterKind !== 'papers';
    const sheet = window.emburnProducts.activeSheet();
    const backgrounds = read('emburn-bletki-backgrounds', state.backgrounds || {});
    const bgKey = product === 'filters' && !cover ? 'filters_papers' : product;
    return {
      W: sheet?.w || (cover ? 2481 : 1960), H: sheet?.h || (cover ? 1612 : 1494),
      maskSrc: sheet?.maska || (cover ? 'assets/cover-mask.svg' : 'assets/bleed-mask.svg'),
      objects: (state?.[product]?.[side] || []).filter(o => !o.hidden),
      background: backgrounds?.[bgKey]?.[side] || '#ffffff'
    };
  }

  /* Gładki kontur maski (marching squares + uproszczenie do 0,4 px ≈ 0,03 mm). */
  function contours(d, W, H, level = 128) {
    const S = W + 2, a = (x, y) => x < 0 || y < 0 || x >= W || y >= H ? 0 : d[(y * W + x) * 4 + 3];
    const points = new Map(), links = new Map();
    const cross = (x, y, vertical) => {
      const key = ((y + 1) * S + x + 1) * 2 + vertical;
      if (!points.has(key)) { const p = a(x, y), q = vertical ? a(x, y + 1) : a(x + 1, y), t = (level - p) / (q - p); points.set(key, vertical ? [x + .5, y + .5 + t] : [x + .5 + t, y + .5]); }
      return key;
    };
    const join = (i, j) => { for (const [m, n] of [[i, j], [j, i]]) { const list = links.get(m); if (list) list.push(n); else links.set(m, [n]); } };
    for (let y = -1; y < H; y++) for (let x = -1; x < W; x++) {
      const tl = a(x, y) >= level, tr = a(x + 1, y) >= level, br = a(x + 1, y + 1) >= level, bl = a(x, y + 1) >= level;
      if (tl === tr && tr === br && br === bl) continue;
      const e = [];
      if (tl !== tr) e.push(cross(x, y, 0));
      if (tr !== br) e.push(cross(x + 1, y, 1));
      if (br !== bl) e.push(cross(x, y + 1, 0));
      if (bl !== tl) e.push(cross(x, y, 1));
      if (e.length === 2) join(e[0], e[1]);
      else if (tl) { join(e[0], e[1]); join(e[2], e[3]); }
      else { join(e[3], e[0]); join(e[1], e[2]); }
    }
    const seen = new Set(), out = [];
    for (const start of links.keys()) {
      if (seen.has(start)) continue;
      const loop = [];
      for (let key = start, from = null; key !== undefined && !seen.has(key);) {
        seen.add(key); loop.push(points.get(key));
        const [m, n] = links.get(key), next = m === from ? n : m; from = key; key = next;
      }
      if (loop.length > 2) { const half = loop.length >> 1; out.push([...simplify(loop.slice(0, half + 1)).slice(0, -1), ...simplify([...loop.slice(half), loop[0]]).slice(0, -1)]); }
    }
    return out;
  }
  function simplify(line, tolerance = .4) {
    const keep = new Uint8Array(line.length), stack = [[0, line.length - 1]];
    keep[0] = keep[line.length - 1] = 1;
    while (stack.length) {
      const [i, j] = stack.pop(), [x, y] = line[i], dx = line[j][0] - x, dy = line[j][1] - y, len = Math.hypot(dx, dy) || 1;
      let far = 0, at = 0;
      for (let k = i + 1; k < j; k++) { const e = Math.abs((line[k][0] - x) * dy - (line[k][1] - y) * dx) / len; if (e > far) { far = e; at = k; } }
      if (far > tolerance) { keep[at] = 1; stack.push([i, at], [at, j]); }
    }
    return line.filter((_, i) => keep[i]);
  }

  /* Maska spadu → prostokąt przycięcia, kontury (PDF) i poziome paski (TIFF). */
  async function bleed(p) {
    const mask = await image(p.maskSrc);
    const full = { x0: 0, y0: 0, x1: p.W, y1: p.H, rects: [[0, 0, p.W, p.H]], paths: [[[0, 0], [p.W, 0], [p.W, p.H], [0, p.H]]] };
    if (!mask) return full;
    const c = canvasOf(p.W, p.H), g = c.getContext('2d', { willReadFrequently: true });
    g.drawImage(mask, 0, 0, p.W, p.H);
    const d = g.getImageData(0, 0, p.W, p.H).data;
    let x0 = p.W, y0 = p.H, x1 = 0, y1 = 0, open = new Map();
    const rects = [];
    for (let y = 0; y <= p.H; y++) {
      const next = new Map();
      for (let x = 0; y < p.H && x < p.W;) {
        if (d[(y * p.W + x) * 4 + 3] <= 8) { x++; continue; }
        const start = x; while (x < p.W && d[(y * p.W + x) * 4 + 3] > 8) x++;
        const key = start + ':' + x;
        next.set(key, open.get(key) || [start, y, x, y]); open.delete(key);
        next.get(key)[3] = y + 1;
        x0 = Math.min(x0, start); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y + 1);
      }
      rects.push(...open.values()); open = next;
    }
    return x1 > x0 ? { x0, y0, x1, y1, rects, paths: contours(d, p.W, p.H) } : full;
  }

  /* Punkt (u,v) jednostkowego kwadratu obiektu (v w górę) → piksele arkusza. */
  function placer(o, p, dw, dh) {
    const cx = (o.x + o.w / 2) / 100 * p.W, cy = (o.y + o.h / 2) / 100 * p.H;
    const a = (o.rotate || 0) * Math.PI / 180, s = (o.scale || 100) / 100;
    return (u, v) => { const x = (u - .5) * dw * s, y = (.5 - v) * dh * s; return [cx + x * Math.cos(a) - y * Math.sin(a), cy + x * Math.sin(a) + y * Math.cos(a)]; };
  }
  function boxSize(o, p, img) {
    const w = o.w / 100 * p.W, h = o.h / 100 * p.H;
    if (o.isProjectArtwork) return [w, h];
    const k = Math.min(w / img.width, h / img.height);
    return [img.width * k, img.height * k];
  }

  /* Element rysowany w edytorze → warstwy {kolor, alfa} w układzie arkusza. */
  async function elementLayers(o, p, k) {
    let parts = [], draw;
    const w = o.w / 100 * p.W, h = o.h / 100 * p.H;
    if (o.type === 'text') {
      if (o.textBox) parts.push({ hex: o.boxColor || '#ffffff', paint: g => { g.fillStyle = '#000'; g.fillRect(-w / 2, -h / 2, w, h); } });
      parts.push({ hex: o.color || '#18243d', paint: g => window.paperForgeText(g, { ...o, textBox: false, color: '#000000' }, p.W, w, h) });
    } else {
      /* Kształt / QR / EAN: ten sam rysunek z kolorami znacznikowymi (czerwony = główny, niebieski = drugi). */
      const q = { ...o.params };
      const colors = o.kind === 'shape'
        ? { red: q.fill === 'none' ? null : q.fill, blue: q.stroke ? q.strokeColor : null }
        : { red: q.dark, blue: o.kind === 'qr' ? q.light : null, white: '#ffffff' };
      if (o.kind === 'shape') { if (q.fill !== 'none') q.fill = '#ff0000'; q.strokeColor = '#0000ff'; }
      else { q.dark = '#ff0000'; if (o.kind === 'qr') q.light = '#0000ff'; }
      const svg = window.emburnDesign.svgFor({ ...o, params: q });
      const img = await image('data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg));
      if (!img) throw new Error('Nie można narysować elementu „' + (o.name || o.kind) + '”');
      const [dw, dh] = boxSize(o, p, img);
      for (const [channel, hex] of Object.entries(colors)) if (hex) parts.push({ hex, channel, paint: g => g.drawImage(img, -dw / 2, -dh / 2, dw, dh) });
    }
    /* Prostokąt otaczający element po obrocie i skali. */
    const s = (o.scale || 100) / 100, a = (o.rotate || 0) * Math.PI / 180, cx = (o.x + o.w / 2) / 100 * p.W, cy = (o.y + o.h / 2) / 100 * p.H;
    const probe = canvasOf(1, 1).getContext('2d');
    let tw = w, th = h;
    if (o.type === 'text') {
      probe.font = (o.bold === false ? '400 ' : '800 ') + p.W * .02 + 'px "' + (o.fontFamily || 'Arial').replace(/["\\]/g, '') + '"';
      const rows = String(o.text || '').split(/\r?\n/), spacing = (Number(o.letterSpacing) || 0) * p.W / 1960;
      tw = Math.max(w, ...rows.map(r => probe.measureText(r).width + r.length * Math.max(0, spacing))) + p.W * .04;
      th = Math.max(h, (rows.length + 2) * p.W * .025);
      if (o.align === 'left' || o.align === 'right') tw = tw * 2;
    }
    const hw = (Math.abs(tw * Math.cos(a)) + Math.abs(th * Math.sin(a))) * s / 2 + 2, hh = (Math.abs(tw * Math.sin(a)) + Math.abs(th * Math.cos(a))) * s / 2 + 2;
    const left = Math.max(0, Math.floor(cx - hw)), top = Math.max(0, Math.floor(cy - hh)), right = Math.min(p.W, Math.ceil(cx + hw)), bottom = Math.min(p.H, Math.ceil(cy + hh));
    if (right <= left || bottom <= top) return [];
    k = Math.min(k, 8000 / (right - left), 8000 / (bottom - top), Math.sqrt(36e6 / ((right - left) * (bottom - top))));
    const W = Math.max(1, Math.round((right - left) * k)), H = Math.max(1, Math.round((bottom - top) * k));
    const layers = [];
    for (const part of parts) {
      const c = canvasOf(W, H), g = c.getContext('2d', { willReadFrequently: true });
      g.scale(W / (right - left), H / (bottom - top)); g.translate(cx - left, cy - top); g.rotate(a); g.scale(s, s);
      part.paint(g);
      const data = g.getImageData(0, 0, W, H).data, alpha = new Uint8Array(W * H);
      for (let i = 0; i < W * H; i++) {
        const r = data[i * 4], gr = data[i * 4 + 1], b = data[i * 4 + 2];
        const kind = r > 128 && gr > 128 && b > 128 ? 'white' : r >= b ? 'red' : 'blue';
        alpha[i] = !part.channel || kind === part.channel ? data[i * 4 + 3] : 0;
      }
      layers.push({ cmyk: await color().resolve(part.hex), alpha, W, H, left, top, right, bottom });
    }
    return layers;
  }

  /* Obraz rastrowy → CMYK w natywnej rozdzielczości + alfa. Czyste czarne piksele (#000) jako sam K. */
  async function rasterCmyk(img, w = img.naturalWidth, h = img.naturalHeight) {
    const c = canvasOf(w, h), g = c.getContext('2d', { willReadFrequently: true });
    g.drawImage(img, 0, 0, w, h);
    const d = g.getImageData(0, 0, w, h).data, rgb = new Uint8Array(w * h * 3), alpha = new Uint8Array(w * h);
    for (let i = 0; i < w * h; i++) { rgb[i * 3] = d[i * 4]; rgb[i * 3 + 1] = d[i * 4 + 1]; rgb[i * 3 + 2] = d[i * 4 + 2]; alpha[i] = d[i * 4 + 3]; }
    const cmyk = (await color().cms()).toCmyk(rgb);
    for (let i = 0; i < w * h; i++) if (!rgb[i * 3] && !rgb[i * 3 + 1] && !rgb[i * 3 + 2]) { cmyk[i * 4] = cmyk[i * 4 + 1] = cmyk[i * 4 + 2] = 0; cmyk[i * 4 + 3] = 255; }
    return { cmyk, alpha, w, h };
  }
  const dataBytes = async src => new Uint8Array(await (await fetch(src)).arrayBuffer());
  function isCmykJpeg(b) {
    if (b[0] !== 0xff || b[1] !== 0xd8) return false;
    for (let i = 2; i + 9 < b.length;) {
      if (b[i] !== 0xff) return false;
      const m = b[i + 1];
      if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) return b[i + 9] === 4;
      i += 2 + (b[i + 2] << 8) + b[i + 3];
    }
    return false;
  }
  const isPdfArtwork = o => o.type === 'logo' && o.isProjectArtwork && o.pdfMeta;
  /* Elementy, których CMYK da się zachować tylko w PDF. */
  async function keepsOriginal(p = plan()) {
    for (const o of p.objects) if (isPdfArtwork(o) || (o.type === 'logo' && !o.kind && /^data:image\/jpe?g/i.test(o.src || '') && isCmykJpeg(await dataBytes(o.src)))) return true;
    return false;
  }
  async function originalPdf(o) {
    const data = o.pdfMeta.fileId && await window.paperForgeFiles.get(o.pdfMeta.fileId);
    if (!data) throw new Error('Brak oryginału wgranego PDF-a. Wgraj ten plik jeszcze raz („Wybierz projekt PDF…”), żeby zachować jego kolory CMYK.');
    return dataBytes(data);
  }

  /* Wynik: PDF ze spadem; z opcją marks także wykrojnik (kolory dodatkowe), znaczniki i TrimBox. */
  async function build({ marks = false, diel = null, spotColors = {} } = {}) {
    const L = window.PDFLib, { PDFName, PDFString } = L;
    const p = plan(), area = await bleed(p), doc = await L.PDFDocument.create(), ctx = doc.context;
    const M = marks ? 20 : 0, iw = (area.x1 - area.x0) * PT, ih = (area.y1 - area.y0) * PT;
    const page = doc.addPage([iw + 2 * M, ih + 2 * M]);
    const P = (x, y) => [M + (x - area.x0) * PT, M + ih - (y - area.y0) * PT];
    const resources = { XObject: {}, ExtGState: {}, ColorSpace: {}, Properties: {} };
    let count = 0, ops = '';
    const xobject = ref => { const name = 'X' + (++count); resources.XObject[name] = ref; return name; };
    const stream = (data, dict) => ctx.register(ctx.flateStream(data, dict));
    const matrix = (e, a, c) => [a[0] - e[0], a[1] - e[1], c[0] - e[0], c[1] - e[1], e[0], e[1]].map(f).join(' ');
    const shape = area.paths.map(line => line.map(([x, y], j) => P(x, y).map(f).join(' ') + (j ? ' l' : ' m')).join('\n') + '\nh').join('\n') + '\n';
    const ink = values => values.map(v => f(v / 100)).join(' ') + ' k\n';

    /* tło */
    if (p.background.toLowerCase() !== '#ffffff') ops += 'q\n' + ink(await color().resolve(p.background)) + shape + 'f*\nQ\n';
    let art = '';

    const place = (o, dw, dh, name) => { const at = placer(o, p, dw, dh); return 'q ' + matrix(P(...at(0, 0)), P(...at(1, 0)), P(...at(0, 1))) + ' cm /' + name + ' Do Q\n'; };
    for (const o of p.objects) {
      let body = '';
      if (isPdfArtwork(o)) {
        const source = await L.PDFDocument.load(await originalPdf(o), { ignoreEncryption: true, updateMetadata: false });
        const first = source.getPages()[0], crop = first.getCropBox(), media = first.getMediaBox();
        const box = { left: Math.max(crop.x, media.x), bottom: Math.max(crop.y, media.y), right: Math.min(crop.x + crop.width, media.x + media.width), top: Math.min(crop.y + crop.height, media.y + media.height) };
        const form = await doc.embedPage(first, box), bw = box.right - box.left, bh = box.top - box.bottom;
        const turn = ((first.getRotation().angle % 360) + 360) % 360;
        const uv = (x, y) => turn === 90 ? [y / bh, 1 - x / bw] : turn === 180 ? [1 - x / bw, 1 - y / bh] : turn === 270 ? [1 - y / bh, x / bw] : [x / bw, y / bh];
        const at = placer(o, p, o.w / 100 * p.W, o.h / 100 * p.H), to = (x, y) => P(...at(...uv(x, y)));
        const e = to(0, 0), a = to(bw, 0), c = to(0, bh);
        const m = [(a[0] - e[0]) / bw, (a[1] - e[1]) / bw, (c[0] - e[0]) / bh, (c[1] - e[1]) / bh, e[0], e[1]].map(v => v.toFixed(8)).join(' ');
        body = 'q ' + m + ' cm /' + xobject(form.ref) + ' Do Q\n';
      } else if (o.type === 'logo' && !o.kind) {
        const img = o.src && await image(o.src); if (!img) continue;
        const [dw, dh] = boxSize(o, p, img), raw = /^data:image\/jpe?g/i.test(o.src) ? await dataBytes(o.src) : null;
        if (raw && isCmykJpeg(raw)) {
          /* Bajty JPG bez zmian. Pliki Adobe mają farby zapisane odwrotnie. */
          const dict = { Type: 'XObject', Subtype: 'Image', Width: img.naturalWidth, Height: img.naturalHeight, ColorSpace: 'DeviceCMYK', BitsPerComponent: 8, Filter: 'DCTDecode' };
          if (new TextDecoder('latin1').decode(raw.subarray(0, 65536)).includes('Adobe')) dict.Decode = [1, 0, 1, 0, 1, 0, 1, 0];
          body = place(o, dw, dh, xobject(ctx.register(ctx.stream(raw, dict))));
        } else {
          /* DeviceCMYK (profil w OutputIntent): RIP nie przelicza wartości, więc sam K zostaje samym K. */
          const r = await rasterCmyk(img);
          const dict = { Type: 'XObject', Subtype: 'Image', Width: r.w, Height: r.h, ColorSpace: 'DeviceCMYK', BitsPerComponent: 8 };
          if (r.alpha.some(v => v < 255)) dict.SMask = stream(r.alpha, { Type: 'XObject', Subtype: 'Image', Width: r.w, Height: r.h, ColorSpace: 'DeviceGray', BitsPerComponent: 8 });
          body = place(o, dw, dh, xobject(stream(r.cmyk, dict)));
        }
      } else {
        for (const layer of await elementLayers(o, p, SCALE)) {
          const row = Math.ceil(layer.W / 8), bits = new Uint8Array(row * layer.H);
          for (let y = 0; y < layer.H; y++) for (let x = 0; x < layer.W; x++) if (layer.alpha[y * layer.W + x] >= 128) bits[y * row + (x >> 3)] |= 128 >> (x & 7);
          const ref = stream(bits, { Type: 'XObject', Subtype: 'Image', Width: layer.W, Height: layer.H, ImageMask: true, BitsPerComponent: 1, Decode: [1, 0] });
          const [x, y] = P(layer.left, layer.bottom);
          body += 'q\n' + ink(layer.cmyk) + f((layer.right - layer.left) * PT) + ' 0 0 ' + f((layer.bottom - layer.top) * PT) + ' ' + f(x) + ' ' + f(y) + ' cm /' + xobject(ref) + ' Do\nQ\n';
        }
      }
      art += body;
    }
    /* Jedna wspólna maska dla całej grafiki. */
    if (art) ops += 'q\n' + shape + 'W* n\n' + art + 'Q\n';

    const result = { trimMm: null, bleedMm: [(area.x1 - area.x0) / DPI * 25.4, (area.y1 - area.y0) / DPI * 25.4], spots: [] };
    let trim = [M, M, M + iw, M + ih];
    if (marks) {
      const strokes = diel?.strokes || [], spots = [...new Set(strokes.map(s => s.spot).filter(s => s !== 'Spad'))];
      const groups = [];
      const group = name => { const ref = ctx.register(ctx.obj({ Type: 'OCG', Name: PDFString.of(name) })); const key = 'oc' + groups.length; groups.push(ref); resources.Properties[key] = ref; return key; };
      resources.ExtGState.GS0 = ctx.register(ctx.obj({ Type: 'ExtGState', OP: true, op: true, OPM: 1 }));
      spots.forEach((name, i) => {
        const fn = ctx.register(ctx.obj({ FunctionType: 2, Domain: [0, 1], C0: [0, 0, 0, 0], C1: spotColors[name] || [0, 0, 0, 1], N: 1 }));
        resources.ColorSpace['CS' + i] = ctx.register(ctx.obj([PDFName.of('Separation'), PDFName.of(name), PDFName.of('DeviceCMYK'), fn]));
        ops += '/OC /' + group(name) + ' BDC\nq\n/GS0 gs\n/CS' + i + ' CS 1 SCN\n1 j 1 J\n';
        strokes.filter(s => s.spot === name).forEach(s => {
          ops += f(s.width * PT) + ' w [' + s.dash.map(v => f(v * PT)).join(' ') + '] 0 d\n';
          s.lines.forEach(line => { ops += line.map(([x, y], j) => P(x, y).map(f).join(' ') + (j ? ' l' : ' m')).join('\n') + '\nS\n'; });
        });
        ops += 'Q\nEMC\n';
      });
      if (diel?.cut) {
        const [tl, tb] = P(diel.cut.x0, diel.cut.y1), [tr, tt] = P(diel.cut.x1, diel.cut.y0);
        trim = [tl, tb, tr, tt];
        const gap = 2, len = 9; let k = '';
        [[tl, tb], [tr, tb], [tl, tt], [tr, tt]].forEach(([x, y]) => {
          const hx = x <= (tl + tr) / 2 ? [M - gap, M - gap - len] : [M + iw + gap, M + iw + gap + len], vy = y <= (tb + tt) / 2 ? [M - gap, M - gap - len] : [M + ih + gap, M + ih + gap + len];
          k += f(hx[0]) + ' ' + f(y) + ' m ' + f(hx[1]) + ' ' + f(y) + ' l S\n' + f(x) + ' ' + f(vy[0]) + ' m ' + f(x) + ' ' + f(vy[1]) + ' l S\n';
        });
        ops += '/OC /' + group('Znaczniki') + ' BDC\nq 1 1 1 1 K 0.25 w\n' + k + 'Q\nEMC\n';
        result.trimMm = [(diel.cut.x1 - diel.cut.x0) / DPI * 25.4, (diel.cut.y1 - diel.cut.y0) / DPI * 25.4];
      }
      doc.catalog.set(PDFName.of('OCProperties'), ctx.obj({ OCGs: groups, D: { Order: groups, ON: groups } }));
      result.spots = spots;
    }
    const icc = (await color().cms()).icc;
    doc.catalog.set(PDFName.of('OutputIntents'), ctx.obj([{ Type: 'OutputIntent', S: 'GTS_PDFX', OutputConditionIdentifier: PDFString.of('FOGRA39'), Info: PDFString.of('ISO Coated v2 (ECI)'), DestOutputProfile: stream(icc, { N: 4, Alternate: 'DeviceCMYK' }) }]));
    page.node.set(PDFName.of('Resources'), ctx.obj(resources));
    page.node.set(PDFName.of('Contents'), ctx.register(ctx.flateStream(ops)));
    page.setBleedBox(M, M, iw, ih);
    page.setTrimBox(trim[0], trim[1], trim[2] - trim[0], trim[3] - trim[1]);
    result.blob = new Blob([await doc.save()], { type: 'application/pdf' });
    return result;
  }

  /* Płaska bitmapa CMYK 300 dpi (TIFF, pokrycie farbą). Nie dla projektów z PDF-em: jego CMYK nie da się tu zrasteryzować. */
  async function flatten() {
    const p = plan(), area = await bleed(p);
    if (await keepsOriginal(p)) { const error = new Error('Ten projekt zawiera wgrany plik CMYK (PDF lub JPG). TIFF zmieniłby jego kolory, dlatego do druku użyj PDF-a.'); error.hasPdf = true; throw error; }
    const w = area.x1 - area.x0, h = area.y1 - area.y0, out = new Uint8Array(w * h * 4);
    const inside = new Uint8Array(w * h);
    for (const [x0, y0, x1, y1] of area.rects) for (let y = y0; y < y1; y++) inside.fill(1, (y - area.y0) * w + x0 - area.x0, (y - area.y0) * w + x1 - area.x0);
    const blend = (i, values, at, a) => { for (let n = 0; n < 4; n++) out[i * 4 + n] = Math.round(out[i * 4 + n] * (1 - a) + values[at + n] * a); };
    const bytesOf = v => v.map(x => Math.round(x * 2.55));
    if (p.background.toLowerCase() !== '#ffffff') { const v = bytesOf(await color().resolve(p.background)); for (let i = 0; i < w * h; i++) if (inside[i]) out.set(v, i * 4); }
    for (const o of p.objects) {
      if (o.type === 'logo' && !o.kind) {
        const img = o.src && await image(o.src); if (!img) continue;
        const [dw, dh] = boxSize(o, p, img), at = placer(o, p, dw, dh), e = at(0, 1), a = at(1, 1), c = at(0, 0);
        const source = await rasterCmyk(img), det = (a[0] - e[0]) * (c[1] - e[1]) - (c[0] - e[0]) * (a[1] - e[1]);
        const xs = [at(0, 0), at(1, 0), at(0, 1), at(1, 1)];
        for (let y = Math.max(area.y0, Math.floor(Math.min(...xs.map(q => q[1])))); y < Math.min(area.y1, Math.ceil(Math.max(...xs.map(q => q[1])))); y++)
          for (let x = Math.max(area.x0, Math.floor(Math.min(...xs.map(q => q[0])))); x < Math.min(area.x1, Math.ceil(Math.max(...xs.map(q => q[0])))); x++) {
            const u = ((x + .5 - e[0]) * (c[1] - e[1]) - (y + .5 - e[1]) * (c[0] - e[0])) / det, v = ((a[0] - e[0]) * (y + .5 - e[1]) - (a[1] - e[1]) * (x + .5 - e[0])) / det;
            const i = (y - area.y0) * w + x - area.x0;
            if (u < 0 || u >= 1 || v < 0 || v >= 1 || !inside[i]) continue;
            const s = Math.floor(v * source.h) * source.w + Math.floor(u * source.w);
            blend(i, source.cmyk, s * 4, source.alpha[s] / 255);
          }
      } else {
        for (const layer of await elementLayers(o, p, 1)) {
          const v = bytesOf(layer.cmyk);
          for (let y = 0; y < layer.H; y++) for (let x = 0; x < layer.W; x++) {
            const sx = layer.left + x - area.x0, sy = layer.top + y - area.y0, a = layer.alpha[y * layer.W + x];
            if (a && sx >= 0 && sy >= 0 && sx < w && sy < h && inside[sy * w + sx]) blend(sy * w + sx, v, 0, a / 255);
          }
        }
      }
    }
    return { cmyk: out, width: w, height: h };
  }
  window.paperForgePrint = { build, flatten, keepsOriginal };
})();
