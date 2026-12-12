/* bigowanie.js - bigowanie (zginanie siatki) modeli produktów w Babylon.js
 *
 * Plik ma trzy części, które się nie mieszają:
 *   1. RDZEŃ      - czysta geometria. Żadnych stałych modelu: wszystko dostaje jako cfg.
 *   2. WARIANTY   - opisy mechanizmów (np. "zestaw", "bletka_plain"): z jakich modułów się składają,
 *                   jakie mają wymiary, kąty i w której fazie ruchu pracują.
 *   3. PRODUKTY   - lista 14 produktów: który wariant, który plik GLB, ewentualne nadpisania.
 *
 * Użycie:
 *   const res = await BABYLON.SceneLoader.ImportMeshAsync("", "assets/", "sama_bletka.glb", scene);
 *   const model = Bigowanie.produkt("bletka-bez-filtra", res.meshes);   // po kluczu lub numerze (1..14)
 *   model.setOtwarcie(0.5);                                             // 0 = zamknięte, 1 = otwarte
 *
 * Bez listy produktów:  Bigowanie.utworz(res.meshes, "bletka_plain", { klapka: { zamknieta: 3.5 } });
 * Stare API działa dalej: create(meshes), createPlain(meshes), pozycja(x) itd.
 *
 * Jak dodać nowy produkt:
 *   - ten sam mechanizm co istniejący  -> wpis w PRODUKTY (wariant + ewentualnie "nadpisz"),
 *   - nowy mechanizm                   -> Bigowanie.rejestruj("nazwa", { moduly: [...] }) i wpis w PRODUKTY.
 * Istniejących wariantów nie ruszamy, więc zmiana jednego produktu nie wpływa na pozostałe.
 */
(function (root) {
  "use strict";

  // ======================================================================================
  // 1. RDZEŃ
  // ======================================================================================
  const RAD = Math.PI / 180;
  const rot = (z, y, a) => [z * Math.cos(a) - y * Math.sin(a), z * Math.sin(a) + y * Math.cos(a)];
  const wokol = (z, y, c, a) => { const [rz, ry] = rot(z - c.z, y - c.y, a); return [c.z + rz, c.y + ry]; };
  const klamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const miekko = (t) => { t = klamp(t, 0, 1); return t * t * (3 - 2 * t); };

  const jestObiekt = (v) => v !== null && typeof v === "object" && !Array.isArray(v) && !(v instanceof RegExp);
  function kopia(v) {
    if (Array.isArray(v)) return v.map(kopia);
    if (jestObiekt(v)) { const o = {}; for (const k of Object.keys(v)) o[k] = kopia(v[k]); return o; }
    return v;
  }
  // kopia bazy z nałożonymi nadpisaniami (obiekty łączone rekurencyjnie, reszta podmieniana)
  function scal(baza, nad) {
    const w = kopia(baza);
    if (!nad) return w;
    for (const k of Object.keys(nad))
      w[k] = jestObiekt(w[k]) && jestObiekt(nad[k]) ? scal(w[k], nad[k]) : kopia(nad[k]);
    return w;
  }
  // nadpisanie może zmieniać tylko pola, które istnieją w opisie (literówka = błąd, nie cicha pomyłka)
  function sprawdzKlucze(baza, nad, sciezka) {
    for (const k of Object.keys(nad)) {
      if (!(k in baza)) throw new Error('Nadpisanie: nieznane pole "' + sciezka + k + '"');
      if (jestObiekt(baza[k]) && jestObiekt(nad[k])) sprawdzKlucze(baza[k], nad[k], sciezka + k + ".");
    }
  }

  // ---- okładka: profil boczny [z, y] w metrach, panele zginane wokół bigów ----
  function profilOkladki(PROFIL, panelFiltra) {
    const SEG = PROFIL.slice(0, -1).map((a, i) => {
      const b = PROFIL[i + 1], dz = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dz, dy);
      return { z: a[0], y: a[1], c: dz / len, s: dy / len, len, h: Math.atan2(dy, dz) };
    });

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

    function zegnij(pos0, nor0, katy) {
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
      const d = nowy[panelFiltra].d;
      for (let k = 0; k < pos.length; k += 3) {
        let [z, y] = rot(pos0[k + 2], pos0[k + 1], -a);
        [z, y] = przenies(z + t.z, y + t.y, panelFiltra, nowy);
        [pos[k + 2], pos[k + 1]] = rot(z - t.z, y - t.y, a);
        [nor[k + 2], nor[k + 1]] = rot(nor0[k + 2], nor0[k + 1], d);
      }
      return { pos, nor };
    }
    return { zegnij, przesunFiltry };
  }

  // ---- klapka z dwoma bigami (korpus --[H1]-- skośny pasek --[H2]-- klapka) ----
  // cfg: { H1, H2, otwarta (stopnie), zamknieta (stopnie), paskoZamkniety (stopnie), progi }
  const pasekOtwarty = (cfg) => Math.atan2(cfg.H2.y - cfg.H1.y, cfg.H2.z - cfg.H1.z);

  // kąt klapki (rad, od poziomu) w pliku: środek czoła klapki widziany z H2
  function katKlapkiCfg(cfg, listaPozycji) {
    let sy = 0, sz = 0, n = 0;
    for (const p of listaPozycji)
      for (let k = 0; k < p.length; k += 3)
        if (p[k + 1] > cfg.progi.czolo) { sy += p[k + 1]; sz += p[k + 2]; n++; }
    if (!n) throw new Error("Nie znaleziono klapki: plik musi mieć klapkę otwartą min. 10 stopni");
    return Math.atan2(sy / n - cfg.H2.y, sz / n - cfg.H2.z);
  }

  // teraz = kąt klapki w pliku (rad), stopnie = kąt docelowy klapki.
  // Pasek jest sprzężony z klapką liniowo: przy kącie cfg.otwarta ma pozycję z pliku (120°),
  // przy cfg.zamknieta stoi pionowo. Dzięki temu oba bigi ruszają i kończą razem.
  function obrocKlapkeCfg(cfg, pos0, nor0, teraz, stopnie) {
    const { H1, H2, progi } = cfg;
    const otw = pasekOtwarty(cfg), zamP = cfg.paskoZamkniety * RAD;
    const zam = cfg.zamknieta * RAD, cel = stopnie * RAD, ref = cfg.otwarta * RAD;
    const k = klamp((ref - cel) / (ref - zam), 0, 1);       // 0 = otwarta, 1 = zamknięta
    const d1 = (zamP - otw) * k;                            // obrót paska wokół H1
    const d2 = cel - teraz - d1;                            // dodatkowy obrót klapki wokół H2
    const ns = [-Math.sin(otw), Math.cos(otw)];             // normalna ścianki paska [z, y]
    const nf = [-Math.sin(teraz), Math.cos(teraz)];         // normalna ścianki klapki [z, y]
    const pos = Float32Array.from(pos0), nor = Float32Array.from(nor0);
    for (let k3 = 0; k3 < pos.length; k3 += 3) {
      const z = pos0[k3 + 2], y = pos0[k3 + 1], nz = nor0[k3 + 2], ny = nor0[k3 + 1];
      const naKlapce = Math.abs(nz * nf[0] + ny * nf[1]) > progi.normalna;
      const naPasku = Math.abs(nz * ns[0] + ny * ns[1]) > progi.normalna;
      let w = null, an = 0;
      if (y > progi.czolo) {                                // czoło klapki: obrót wokół H2, potem wokół H1
        w = wokol(...wokol(z, y, H2, d2), H1, d1); an = d1 + d2;
      } else if (z < progi.koniecPaskaZ) {                  // początek klapki / koniec paska
        w = wokol(z, y, H1, d1); an = naKlapce ? d1 + d2 : d1;
      } else if (z > progi.poczPaskaZ[0] && z < progi.poczPaskaZ[1] && y < progi.poczPaskaY && naPasku) {
        w = wokol(z, y, H1, d1); an = d1;                   // początek paska przy H1
      }
      if (w) { pos[k3 + 2] = w[0]; pos[k3 + 1] = w[1]; [nor[k3 + 2], nor[k3 + 1]] = rot(nz, ny, an); }
    }
    return { pos, nor };
  }

  // ---- krzywe ruchu (p = postęp zamykania modułu, 0 = otwarte, 1 = zamknięte) ----
  const postep = (c, faza) => klamp((c - faza[0]) / (faza[1] - faza[0]), 0, 1);
  const katKlapkiPoz = (otw, zam, p) => otw + (zam - otw) * miekko(p);
  const katyOkladkiPoz = (cfg, p) =>
    cfg.otwarte.map((a, i) => a + (cfg.zamkniete[i] - a) * miekko((p - cfg.startBig[i]) / cfg.czasBig));

  // ---- obsługa meshy Babylona ----
  function wezel(mesh, nazwa) {
    let n = mesh;
    while (n && n.name !== nazwa) n = n.parent;
    if (!n) throw new Error("Brak węzła " + nazwa);
    return n;
  }
  const pasuje = (m, wzorzec) => !!m.material &&
    (wzorzec instanceof RegExp ? wzorzec.test(m.material.name) : m.material.name.startsWith(wzorzec));

  // oryginały zapamiętujemy raz; każdą pozę liczymy od nich, więc błędy się nie sumują
  function przygotuj(grupa) {
    return grupa.map((m) => {
      m.makeGeometryUnique();
      const pos = Float32Array.from(m.getVerticesData("position"));
      const nor = Float32Array.from(m.getVerticesData("normal"));
      m.setVerticesData("position", Float32Array.from(pos), true);
      m.setVerticesData("normal", Float32Array.from(nor), true);
      return { m, pos, nor };
    });
  }
  const zapisz = (c, w) => {
    c.m.updateVerticesData("position", w.pos);
    c.m.updateVerticesData("normal", w.nor);
    c.m.refreshBoundingInfo();
  };

  // ---- typy modułów: (cfg, czesci, ctx) => { ustaw(p, ctx), ... } ----
  // Moduł pisze tylko do własnych meshy. Zależności między modułami idą wyłącznie przez ctx.
  const TYPY = {
    klapka(cfg, czesci) {
      const teraz = katKlapkiCfg(cfg, czesci.map((c) => c.pos));
      const otwarta = cfg.otwarta === "plik" ? teraz / RAD : cfg.otwarta;
      if (!(otwarta > cfg.zamknieta))
        throw new Error("Klapka: kąt otwarcia (" + otwarta.toFixed(1) + "°) musi być większy niż zamknięcia (" + cfg.zamknieta + "°)");
      const rez = Object.assign({}, cfg, { otwarta });
      const ustawKat = (stopnie) => czesci.forEach((c) => zapisz(c, obrocKlapkeCfg(rez, c.pos, c.nor, teraz, stopnie)));
      return { ustawKat, katPlik: teraz / RAD, katOtwarcia: otwarta, ustaw: (p) => ustawKat(katKlapkiPoz(otwarta, cfg.zamknieta, p)) };
    },
    okladka(cfg, czesci, ctx) {
      const pr = profilOkladki(cfg.profil, cfg.panelFiltra);
      ctx.okladka = { profil: cfg.profil, panelFiltra: cfg.panelFiltra, katy: cfg.otwarte.slice() };
      const ustawKaty = (katy) => {
        ctx.okladka.katy = katy;
        czesci.forEach((c) => zapisz(c, pr.zegnij(c.pos, c.nor, katy)));
      };
      return { ustawKaty, ustaw: (p) => ustawKaty(katyOkladkiPoz(cfg, p)) };
    },
    filtry(cfg, czesci, ctx) {
      const ok = ctx[cfg.zalezyOd];
      const pr = profilOkladki(ok.profil, ok.panelFiltra);
      const wf = wezel(czesci[0].m, cfg.wezel);
      const q = wf.rotationQuaternion;
      const katFiltra = q ? 2 * Math.atan2(q.x, q.w) : wf.rotation.x;
      const t = { y: wf.position.y, z: wf.position.z };
      const ustawKaty = (katy) => czesci.forEach((c) => zapisz(c, pr.przesunFiltry(c.pos, c.nor, katy, t, katFiltra)));
      return { ustawKaty, ustaw: (p, c) => ustawKaty(c[cfg.zalezyOd].katy) };
    },
  };
  const TYPY_Z_FAZA = { klapka: true, okladka: true };

  // ======================================================================================
  // 2. WARIANTY
  // ======================================================================================
  const WARIANTY = {};

  function rejestruj(nazwa, opis) {
    if (WARIANTY[nazwa]) throw new Error('Wariant "' + nazwa + '" już istnieje (nie nadpisujemy istniejących)');
    if (!opis || !Array.isArray(opis.moduly) || !opis.moduly.length) throw new Error('Wariant "' + nazwa + '": brak modułów');
    const ids = [];
    opis.moduly.forEach((m) => {
      const id = m.id || m.typ;
      if (!TYPY[m.typ]) throw new Error('Wariant "' + nazwa + '": nieznany typ modułu "' + m.typ + '"');
      if (ids.includes(id)) throw new Error('Wariant "' + nazwa + '": powtórzony moduł "' + id + '"');
      if (!m.material) throw new Error('Wariant "' + nazwa + '", moduł "' + id + '": brak pola material');
      if (TYPY_Z_FAZA[m.typ]) {
        const f = m.faza;
        if (!Array.isArray(f) || !(f[0] >= 0 && f[1] <= 1 && f[0] < f[1]))
          throw new Error('Wariant "' + nazwa + '", moduł "' + id + '": faza musi być [od, do], 0 <= od < do <= 1');
      }
      if (m.zalezyOd && !ids.includes(m.zalezyOd))
        throw new Error('Wariant "' + nazwa + '", moduł "' + id + '": zalezyOd "' + m.zalezyOd + '" musi stać wcześniej na liście');
      ids.push(id);
    });
    WARIANTY[nazwa] = scal(opis);
    WARIANTY[nazwa].moduly.forEach((m) => { m.id = m.id || m.typ; });
  }

  // wspólna baza geometrii klapki z dwoma bigami (profil bletki; kopiowana do każdego wariantu osobno)
  const KLAPKA_BAZA = {
    typ: "klapka",
    H1: { z: -0.01206, y: 0.00016 },          // środek pierwszego biga (grzbiet)
    H2: { z: -0.01444, y: 0.00428 },          // środek drugiego biga (góra paska); pasek ma w pliku 120°
    paskoZamkniety: 90,                       // pasek stoi pionowo
    progi: {
      czolo: 0.0049,                          // wierzchołki powyżej tej wysokości to czoło klapki
      koniecPaskaZ: -0.0135,                  // z poniżej: początek klapki / koniec paska
      poczPaskaZ: [-0.0123, -0.0118],         // przedział z początku paska przy H1
      poczPaskaY: 0.0004,
      normalna: 0.97,                         // tolerancja dopasowania normalnej do ścianki
    },
  };

  // Wariant "zestaw": bletka z filtrem w okładce. Najpierw zamyka się klapka (30% czasu),
  // potem okładka (bigi kaskadowo od grzbietu); filtry jadą za trzecim panelem okładki.
  rejestruj("zestaw", {
    blad: "To nie jest model zestawu (brak materiałów okladka_/filtry_/bletka_)",
    moduly: [
      scal(KLAPKA_BAZA, { id: "klapka", material: "bletka_", otwarta: 50, zamknieta: 1, faza: [0, 0.30] }),
      {
        id: "okladka", typ: "okladka", material: "okladka_",
        // profil boczny [z, y] w metrach: początek, 5 bigów, koniec języczka
        profil: [[-0.0252, 0], [0.0036, 0], [0.0107, 0.0042], [0.0253, 0.0293],
                 [0.0253, 0.0379], [0.0180, 0.0506], [0.0112, 0.0545]],
        panelFiltra: 2,                       // filtry są przyklejone do trzeciego panelu
        otwarte: [30, 30, 30, 30, 30],        // kąty bigów w pliku GLB
        zamkniete: [90, 90, 90, 90, 0],
        startBig: [0, 0.08, 0.30, 0.38, 0.40],// początek ruchu każdego biga (w czasie okładki)
        czasBig: 0.60,                        // czas ruchu jednego biga (w czasie okładki)
        faza: [0.30, 1],
      },
      { id: "filtry", typ: "filtry", material: "filtry_", zalezyOd: "okladka", wezel: "filtry" },
    ],
  });

  // Wariant "bletka_plain": sama bletka bez filtra i okładki (materiały side1, side2, edge).
  // Jeden płynny ruch: pasek 120° -> 90° i klapka -> zamknieta jednocześnie. Kąt otwarcia z pliku.
  rejestruj("bletka_plain", {
    blad: "Nie znaleziono siatki bletki bez filtra",
    moduly: [
      scal(KLAPKA_BAZA, { id: "klapka", material: /^(side1|side2|edge)$/, otwarta: "plik", zamknieta: 1, faza: [0, 1] }),
    ],
  });

  // ---- budowa modelu z wariantu ----
  function utworz(meshes, nazwa, nadpisz) {
    const w = WARIANTY[nazwa];
    if (!w) throw new Error('Nieznany wariant "' + nazwa + '" (dostępne: ' + Object.keys(WARIANTY).join(", ") + ")");
    nadpisz = nadpisz || {};
    const ids = w.moduly.map((m) => m.id);
    Object.keys(nadpisz).forEach((id) => {
      if (!ids.includes(id)) throw new Error('Wariant "' + nazwa + '": nadpisanie nieznanego modułu "' + id + '" (dostępne: ' + ids.join(", ") + ")");
      const baza = w.moduly[ids.indexOf(id)];
      if ("typ" in nadpisz[id] || "id" in nadpisz[id]) throw new Error("Nadpisanie nie może zmieniać pól typ ani id");
      sprawdzKlucze(baza, nadpisz[id], id + ".");
    });
    const cfgs = w.moduly.map((m) => scal(m, nadpisz[m.id]));

    // każdy mesh należy do najwyżej jednego modułu, a każdy moduł musi coś znaleźć
    const zajete = new Set();
    const grupy = cfgs.map((cfg) => {
      const g = meshes.filter((m) => pasuje(m, cfg.material));
      if (!g.length) throw new Error(w.blad || 'Wariant "' + nazwa + '": brak meshy dla modułu "' + cfg.id + '"');
      g.forEach((m) => {
        if (zajete.has(m)) throw new Error('Wariant "' + nazwa + '": mesh "' + m.name + '" pasuje do dwóch modułów');
        zajete.add(m);
      });
      return g;
    });

    const ctx = {};
    const moduly = {}, kolejnosc = [];
    cfgs.forEach((cfg, i) => {
      const obj = TYPY[cfg.typ](cfg, przygotuj(grupy[i]), ctx);
      moduly[cfg.id] = obj;
      kolejnosc.push({ cfg, obj });
    });

    return {
      wariant: nazwa,
      moduly,
      // x = 1 otwarta, x = 0 zamknięta; każdy moduł liczy własny postęp z własnej fazy
      setOtwarcie(x) {
        const c = 1 - klamp(x, 0, 1);
        kolejnosc.forEach(({ cfg, obj }) => obj.ustaw(cfg.faza ? postep(c, cfg.faza) : null, ctx));
      },
    };
  }

  // ======================================================================================
  // 3. PRODUKTY
  // ======================================================================================
  // wariant: null = w przygotowaniu. "nadpisz": { idModułu: { pole: wartość } } tylko dla tego produktu.
  const PRODUKTY = [
    { nr: 1,  klucz: "bletka-bez-filtra",        nazwa: "Bletka bez filtra",        		glb: "papers-front-back.glb",			wariant: "bletka_plain", 		nadpisz: {} },
    { nr: 2,  klucz: "bletka-z-filtrem",         nazwa: "Bletka z filtrem",         		glb: "zestaw_2-bletka-przesunieta.glb",		wariant: "zestaw",       		nadpisz: {} },
    { nr: 3,  klucz: "rolls",                    nazwa: "Rolls",                    		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 4,  klucz: "rolls-z-filtrem",          nazwa: "Rolls z filtrem",          		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 5,  klucz: "display-bletka",           nazwa: "Display Bletka",           		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 6,  klucz: "display-bletka-z-filtrem", nazwa: "Display Bletka z filtrem", 		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 7,  klucz: "display-rolls",            nazwa: "Display Rolls",            		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 8,  klucz: "display-rolls-z-filtrem",  nazwa: "Display Rolls z filtrem",  		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 9,  klucz: "tray",                     nazwa: "Tray (Tacka)",             		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 10, klucz: "bletka-carbon",            nazwa: "Bletka + Carbon Filter",   		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 11, klucz: "rolls-carbon",             nazwa: "Rolls + Carbon Filter",    		glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 12, klucz: "display-bletka-carbon",    nazwa: "Display Bletka + Carbon Filter", 	glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 13, klucz: "display-rolls-carbon",     nazwa: "Display Rolls + Carbon Filter",  	glb: null, 					wariant: null, 				nadpisz: {} },
    { nr: 14, klucz: "carbon-10pack",            nazwa: "Carbon Filter 10 pack",    		glb: null, 					wariant: null, 				nadpisz: {} },
  ];

  function produkt(idLubNr, meshes, nadpisz) {
    const p = PRODUKTY.find((x) => x.nr === idLubNr || x.klucz === idLubNr);
    if (!p) throw new Error('Nieznany produkt "' + idLubNr + '"');
    if (!p.wariant) throw new Error('Produkt "' + p.nazwa + '" jest w przygotowaniu (brak wariantu bigowania)');
    return utworz(meshes, p.wariant, scal(p.nadpisz, nadpisz));
  }

  // ======================================================================================
  // STARE API (zgodność wsteczna)
  // ======================================================================================
  const zestawModul = (id) => WARIANTY.zestaw.moduly.find((m) => m.id === id);

  function create(meshes) {
    const api = utworz(meshes, "zestaw");
    const kl = api.moduly.klapka, ok = api.moduly.okladka, fi = api.moduly.filtry;
    api.setKlapka = (stopnie) => kl.ustawKat(stopnie);            // klapka bletki, stopnie od poziomu
    api.setOkladka = (katy) => { ok.ustawKaty(katy); fi.ustawKaty(katy); };  // kąty 5 bigów okładki
    return api;
  }

  function createPlain(meshes, katOtwarcia) {
    return utworz(meshes, "bletka_plain", katOtwarcia == null ? undefined : { klapka: { otwarta: katOtwarcia } });
  }

  function pozycja(x) {
    const c = 1 - klamp(x, 0, 1), kl = zestawModul("klapka"), ok = zestawModul("okladka");
    return {
      katy: katyOkladkiPoz(ok, postep(c, ok.faza)),
      klapka: katKlapkiPoz(kl.otwarta, kl.zamknieta, postep(c, kl.faza)),
    };
  }

  const okl = zestawModul("okladka");
  const prDomyslny = profilOkladki(okl.profil, okl.panelFiltra);
  const zegnijOkladke = prDomyslny.zegnij;
  const przesunFiltry = prDomyslny.przesunFiltry;
  const obrocKlapke = (pos0, nor0, teraz, stopnie, otwarta) =>
    obrocKlapkeCfg(scal(zestawModul("klapka"), otwarta == null ? null : { otwarta }), pos0, nor0, teraz, stopnie);
  const katKlapki = (listaPozycji) => katKlapkiCfg(zestawModul("klapka"), listaPozycji);

  const eksport = {
    // stare
    create, createPlain, pozycja, zegnijOkladke, przesunFiltry, obrocKlapke, katKlapki,
    OTWARTE: okl.otwarte.slice(), ZAMKNIETE: okl.zamkniete.slice(),
    // nowe
    utworz, rejestruj, produkt, PRODUKTY,
    warianty: () => Object.keys(WARIANTY),
  };
  if (typeof module !== "undefined" && module.exports) module.exports = eksport;
  else root.Bigowanie = eksport;
})(typeof window !== "undefined" ? window : globalThis);
