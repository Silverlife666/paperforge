/* bigowanie.js - otwieranie klapki bletki i bigowań okładki w modelu zestaw.glb
 *
 * Babylon.js:
 *   const res = await BABYLON.SceneLoader.ImportMeshAsync("", "assets/", "zestaw_v2.glb", scene);
 *   const zestaw = Bigowanie.create(res.meshes);
 *   zestaw.setKlapka(60);                 // klapka bletki, stopnie od poziomu (1 = zamknięta)
 *   zestaw.setOkladka([30,30,30,30,30]);  // kąt każdego z 5 bigów okładki (to jest kształt wyjściowy)
 *   zestaw.setOtwarcie(0.5);              // 0 = zamknięte, 1 = otwarte; steruje całością
 */
(function (root) {
  "use strict";
  const RAD = Math.PI / 180;

  // Profil boczny okładki [z, y] w metrach: początek, 5 bigów, koniec języczka.
  const PROFIL = [[-0.0252, 0], [0.0036, 0], [0.0107, 0.0042], [0.0253, 0.0293],
                  [0.0253, 0.0379], [0.0180, 0.0506], [0.0112, 0.0545]];
  const OTWARTE = [30, 30, 30, 30, 30];     // kąty bigów w pliku GLB
  const ZAMKNIETE = [90, 90, 90, 90, 0];
  const PANEL_FILTRA = 2;                   // filtry są przyklejone do trzeciego panelu
  const ZAWIAS = { y: 0.0045, z: -0.0145 }; // zawias klapki w układzie bletki
  const KLAPKA_OTWARTA = 18, KLAPKA_ZAMKNIETA = 1;
  // Model bletki bez filtra ma własny, pionowy języczek/klapkę.
  const PLAIN_ZAWIAS = { y: 0.0047, z: -0.0012 };

  const SEG = PROFIL.slice(0, -1).map((a, i) => {
    const b = PROFIL[i + 1], dz = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dz, dy);
    return { z: a[0], y: a[1], c: dz / len, s: dy / len, len, h: Math.atan2(dy, dz) };
  });

  const rot = (z, y, a) => [z * Math.cos(a) - y * Math.sin(a), z * Math.sin(a) + y * Math.cos(a)];

  function nowyProfil(katy) {
    let h = SEG[0].h, z = SEG[0].z, y = SEG[0].y;
    return SEG.map((seg, i) => {
      if (i) h += katy[i - 1] * RAD;
      const p = { z, y, d: h - seg.h, h };
      z += seg.len * Math.cos(h);
      y += seg.len * Math.sin(h);
      return p;
    });
  }

  function najblizszy(z, y) {
    let best = 0, dist = Infinity;
    SEG.forEach((g, i) => {
      let u = (z - g.z) * g.c + (y - g.y) * g.s;
      if (i > 0) u = Math.max(u, 0);
      if (i < SEG.length - 1) u = Math.min(u, g.len);
      const d = Math.hypot(z - g.z - u * g.c, y - g.y - u * g.s);
      if (d < dist) { dist = d; best = i; }
    });
    return best;
  }

  // przenosi punkt [z, y] razem z panelem i
  function przenies(z, y, i, nowy) {
    const [rz, ry] = rot(z - SEG[i].z, y - SEG[i].y, nowy[i].d);
    return [nowy[i].z + rz, nowy[i].y + ry];
  }

  function zegnijOkladke(pos0, nor0, katy) {
    const nowy = nowyProfil(katy), pos = Float32Array.from(pos0), nor = Float32Array.from(nor0);
    for (let k = 0; k < pos.length; k += 3) {
      const i = najblizszy(pos0[k + 2], pos0[k + 1]);
      [pos[k + 2], pos[k + 1]] = przenies(pos0[k + 2], pos0[k + 1], i, nowy);
      [nor[k + 2], nor[k + 1]] = rot(nor0[k + 2], nor0[k + 1], nowy[i].d);
    }
    return { pos, nor };
  }

  // węzeł filtrów ma w GLB przesunięcie t i obrót wokół osi X o kąt a
  function przesunFiltry(pos0, nor0, katy, t, a) {
    const nowy = nowyProfil(katy), pos = Float32Array.from(pos0), nor = Float32Array.from(nor0);
    // obrót wokół X zapisany w płaszczyźnie [z, y] ma przeciwny znak
    const d = nowy[PANEL_FILTRA].d;
    for (let k = 0; k < pos.length; k += 3) {
      let [z, y] = rot(pos0[k + 2], pos0[k + 1], -a);
      [z, y] = przenies(z + t.z, y + t.y, PANEL_FILTRA, nowy);
      [pos[k + 2], pos[k + 1]] = rot(z - t.z, y - t.y, a);
      [nor[k + 2], nor[k + 1]] = rot(nor0[k + 2], nor0[k + 1], d);
    }
    return { pos, nor };
  }

  function katKlapki(listaPozycji) {
    let top = -1, suma = 0, n = 0;
    for (const p of listaPozycji)
      for (let k = 0; k < p.length; k += 3)
        if (p[k + 1] > 0.008) { top = Math.max(top, p[k + 1]); suma += p[k + 2]; n++; }
    if (!n) throw new Error("Nie znaleziono klapki: plik musi mieć klapkę otwartą min. 10 stopni");
    return Math.atan2(top - ZAWIAS.y, suma / n - ZAWIAS.z);
  }

  function obrocKlapke(pos0, nor0, teraz, stopnie) {
    const d = stopnie * RAD - teraz, pos = Float32Array.from(pos0), nor = Float32Array.from(nor0);
    for (let k = 0; k < pos.length; k += 3) {
      if (Math.abs(nor0[k + 1] * Math.cos(teraz) - nor0[k + 2] * Math.sin(teraz)) > 0.97)
        [nor[k + 2], nor[k + 1]] = rot(nor0[k + 2], nor0[k + 1], d);
      if (pos0[k + 1] > 0.008) {
        const [z, y] = rot(pos0[k + 2] - ZAWIAS.z, pos0[k + 1] - ZAWIAS.y, d);
        pos[k + 2] = z + ZAWIAS.z;
        pos[k + 1] = y + ZAWIAS.y;
      }
    }
    return { pos, nor };
  }

  // ---- część dla Babylona ----
  function wezel(mesh, nazwa) {
    let n = mesh;
    while (n && n.name !== nazwa) n = n.parent;
    if (!n) throw new Error("Brak węzła " + nazwa);
    return n;
  }

  function create(meshes) {
    // oryginały zapamiętujemy raz; każdą pozę liczymy od nich, więc błędy się nie sumują
    const grupa = (nazwa) => meshes
      .filter((m) => m.material && m.material.name.startsWith(nazwa + "_"))
      .map((m) => {
        m.makeGeometryUnique();
        const pos = Float32Array.from(m.getVerticesData("position"));
        const nor = Float32Array.from(m.getVerticesData("normal"));
        m.setVerticesData("position", Float32Array.from(pos), true);
        m.setVerticesData("normal", Float32Array.from(nor), true);
        return { m, pos, nor };
      });
    const okladka = grupa("okladka"), filtry = grupa("filtry"), bletka = grupa("bletka");
    if (!okladka.length || !filtry.length || !bletka.length)
      throw new Error("To nie jest model zestawu (brak materiałów okladka_/filtry_/bletka_)");
    const teraz = katKlapki(bletka.map((c) => c.pos));
    const wf = wezel(filtry[0].m, "filtry");
    const q = wf.rotationQuaternion;
    const katFiltra = q ? 2 * Math.atan2(q.x, q.w) : wf.rotation.x;
    const t = { y: wf.position.y, z: wf.position.z };

    const zapisz = (c, w) => {
      c.m.updateVerticesData("position", w.pos);
      c.m.updateVerticesData("normal", w.nor);
      c.m.refreshBoundingInfo();
    };
    const api = {
      setOkladka(katy) {
        okladka.forEach((c) => zapisz(c, zegnijOkladke(c.pos, c.nor, katy)));
        filtry.forEach((c) => zapisz(c, przesunFiltry(c.pos, c.nor, katy, t, katFiltra)));
      },
      setKlapka(stopnie) {
        bletka.forEach((c) => zapisz(c, obrocKlapke(c.pos, c.nor, teraz, stopnie)));
      },
      setOtwarcie(x) {
        const p = pozycja(x);
        api.setKlapka(p.klapka);
        api.setOkladka(p.katy);
      },
    };
    return api;
  }

  function createPlain(meshes) {
    const czesci = meshes.filter(m => m.material && /^(side1|side2|edge)$/.test(m.material.name)).map(m => {
      m.makeGeometryUnique();
      const pos = Float32Array.from(m.getVerticesData("position"));
      const nor = Float32Array.from(m.getVerticesData("normal"));
      m.setVerticesData("position", Float32Array.from(pos), true);
      m.setVerticesData("normal", Float32Array.from(nor), true);
      return { m, pos, nor };
    });
    if (!czesci.length) throw new Error("Nie znaleziono siatki bletki bez filtra");
    let sumaY = 0, sumaZ = 0, n = 0;
    czesci.forEach(({ pos }) => { for (let k = 0; k < pos.length; k += 3) if (pos[k + 1] > .008) { sumaY += pos[k + 1]; sumaZ += pos[k + 2]; n++; } });
    if (!n) throw new Error("Nie znaleziono klapki bletki bez filtra");
    const teraz = Math.atan2(sumaY / n - PLAIN_ZAWIAS.y, sumaZ / n - PLAIN_ZAWIAS.z);
    const ustaw = stopnie => czesci.forEach(({ m, pos: pos0, nor: nor0 }) => {
      const d = stopnie * RAD - teraz, pos = Float32Array.from(pos0), nor = Float32Array.from(nor0);
      for (let k = 0; k < pos.length; k += 3) if (pos0[k + 1] > .008) {
        const [z, y] = rot(pos0[k + 2] - PLAIN_ZAWIAS.z, pos0[k + 1] - PLAIN_ZAWIAS.y, d);
        pos[k + 2] = z + PLAIN_ZAWIAS.z; pos[k + 1] = y + PLAIN_ZAWIAS.y;
        [nor[k + 2], nor[k + 1]] = rot(nor0[k + 2], nor0[k + 1], d);
      }
      m.updateVerticesData("position", pos); m.updateVerticesData("normal", nor); m.refreshBoundingInfo();
    });
    return { setOtwarcie(x) { ustaw(1 + Math.max(0, Math.min(1, x)) * (teraz / RAD - 1)); } };
  }

  // najpierw otwiera się okładka, potem klapka (przy zamykaniu odwrotnie)
  function pozycja(x) {
    x = Math.min(1, Math.max(0, x));
    const o = Math.min(1, x / 0.75), k = Math.max(0, (x - 0.75) / 0.25);
    return {
      katy: ZAMKNIETE.map((z, i) => z + (OTWARTE[i] - z) * o),
      klapka: KLAPKA_ZAMKNIETA + (KLAPKA_OTWARTA - KLAPKA_ZAMKNIETA) * k,
    };
  }

  const eksport = { create, createPlain, pozycja, zegnijOkladke, przesunFiltry, obrocKlapke, katKlapki, OTWARTE, ZAMKNIETE };
  if (typeof module !== "undefined" && module.exports) module.exports = eksport;
  else root.Bigowanie = eksport;
})(typeof window !== "undefined" ? window : globalThis);
