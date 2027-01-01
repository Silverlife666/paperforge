/* Mały podgląd 3D: osobny silnik i scena Babylon z własnymi teksturami.
   Czyta projekt przez window.paperForgeKit i niczego w głównym edytorze nie zmienia. */
(() => {
  const kit = window.paperForgeKit, editor = document.querySelector('#editor');
  const box = document.querySelector('.pf-project-preview'), host = box?.querySelector('.pf-project-preview-paper');
  if (!kit || !window.BABYLON || !editor || !host) return;
  const label = box.querySelector('[data-pf-part]'), spinButton = box.querySelector('[data-pf-spin]');
  const canvas = document.createElement('canvas');
  canvas.setAttribute('aria-label', 'Złożone opakowanie z aktualnym nadrukiem. Przeciągnij, aby obrócić.');
  host.replaceChildren(canvas);

  let engine, scene, camera;
  try {
    engine = new BABYLON.Engine(canvas, true, { preserveDrawingBuffer: true, alpha: true }, true);
  } catch (error) { console.warn('Podgląd 3D niedostępny:', error); host.textContent = 'Brak obsługi WebGL'; return; }
  scene = new BABYLON.Scene(engine);
  scene.clearColor = new BABYLON.Color4(0, 0, 0, 0);
  scene.ambientColor = new BABYLON.Color3(.35, .35, .38);
  camera = new BABYLON.ArcRotateCamera('pf-mini', -Math.PI / 2, 1, .3, BABYLON.Vector3.Zero(), scene);
  camera.minZ = .001; camera.maxZ = 10; camera.fov = .6;
  camera.attachControl(canvas, true);
  camera.inputs.removeByType('ArcRotateCameraMouseWheelInput');
  camera.panningSensibility = 0;
  const hemi = new BABYLON.HemisphericLight('h', new BABYLON.Vector3(0, 1, 0), scene);
  hemi.intensity = .7; hemi.groundColor = new BABYLON.Color3(.45, .45, .46); hemi.specular = BABYLON.Color3.Black();
  const lamp = new BABYLON.DirectionalLight('k', new BABYLON.Vector3(.5, -.55, .72), scene);
  lamp.intensity = .85; lamp.specular = new BABYLON.Color3(.2, .2, .2);
  const keyLocal = new BABYLON.Vector3(.5, -.55, .72);

  const assets = new Map(), surfaces = new Map();
  let current = null, signature = '', timer = 0, busy = false, again = false, frame = 0, spin = 0;

  function render() {
    if (frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      if (!canvas.clientWidth) return;
      engine.resize(); lamp.direction = camera.getDirection(keyLocal); scene.render();
    });
  }
  camera.onViewMatrixChangedObservable.add(render);
  // Render na żądanie: pętla działa tylko podczas przeciągania.
  let dragging = false;
  const dragLoop = () => { if (!dragging) return; camera.update(); render(); requestAnimationFrame(dragLoop); };
  canvas.addEventListener('pointerdown', () => { stopSpin(); dragging = true; dragLoop(); });
  window.addEventListener('pointerup', () => { if (dragging) setTimeout(() => { dragging = false; }, 350); });

  function surface(key, w, h) {
    let item = surfaces.get(key);
    if (item) return item;
    const k = Math.min(1, 1600 / Math.max(w, h)), width = Math.round(w * k), height = Math.round(h * k);
    const texture = new BABYLON.DynamicTexture('mini-' + key, { width, height }, scene, true);
    texture.anisotropicFilteringLevel = 4;
    item = { texture, ctx: texture.getContext(), width, height, mats: [] }; // bez mapy uszlachetnień
    surfaces.set(key, item);
    return item;
  }
  const materials = meshes => [...new Set(meshes.flatMap(m => m.material ? (m.material.subMaterials || [m.material]) : []).filter(Boolean))];
  function apply(material, texture) {
    if (!material) return;
    if ('albedoTexture' in material) { material.albedoTexture = texture; material.albedoColor = BABYLON.Color3.White(); }
    else { material.diffuseTexture = texture; material.diffuseColor = BABYLON.Color3.White(); }
  }

  // which: 'plain' | 'filters' | klucz części z assets/products.json
  function load(which) {
    if (assets.has(which)) return assets.get(which);
    const job = (async () => {
      const P = window.emburnProducts, builtin = which === 'plain' || which === 'filters';
      const file = builtin ? (P.model(which) || (which === 'plain' ? 'papers-front-back.glb' : 'zestaw_2-bletka-przesunieta.glb')) : P.modelFor(which);
      const result = await BABYLON.SceneLoader.ImportMeshAsync('', 'assets/', file, scene);
      const meshes = result.meshes, mats = materials(meshes);
      meshes.forEach(m => m.setEnabled(false));
      mats.forEach(m => {
        if ('roughness' in m) { m.roughness = Math.max(m.roughness ?? 0, .85); m.metallic = 0; }
        m.backFaceCulling = false;
      });
      const asset = { meshes, mats };
      const find = name => mats.find(m => m.name === name);
      const bind = (name, key, w, h) => apply(find(name), surface(key, w, h).texture);
      if (which === 'plain') {
        bind('side1', 'plain_front', 1960, 1494); bind('side2', 'plain_back', 1960, 1494);
        asset.fold = Bigowanie.createPlain(meshes);
      } else if (which === 'filters') {
        bind('okladka_side1', 'cover_front', 2481, 1612); bind('okladka_side2', 'cover_back', 2481, 1612);
        bind('bletka_side1', 'papers_front', 1960, 1494); bind('bletka_side2', 'papers_back', 1960, 1494);
        kit.addFilterGrooves(asset, scene); asset.meshes.slice(-10).forEach(m => m.setEnabled(false));
        asset.fold = Bigowanie.create(meshes);
      } else {
        const S = P.sheetFor(which), product = P.byEngine(which);
        bind('side1', which, S.w, S.h);
        if (S.strony.includes('back')) bind('side2', which + '_b', S.w, S.h);
        if (product?.animacja) {
          const cfg = await (await fetch('assets/' + product.animacja)).json();
          asset.fold = cfg.hinges ? kit.makeFoldG(meshes, cfg) : kit.makeFold(meshes, cfg);
        }
      }
      asset.fold?.setOtwarcie(0);
      return asset;
    })();
    assets.set(which, job);
    job.catch(() => assets.delete(which));
    return job;
  }

  async function paintAll(which, data) {
    const bg = data.backgrounds, U = kit.uv, none = { x: 0, y: 0, sx: 1, sy: 1 };
    const jobs = [];
    const add = (key, w, h, objects, color, t, mask) => jobs.push(kit.paint(surface(key, w, h), objects, color || '#fff', t, mask));
    if (which === 'plain') {
      for (const s of ['front', 'back']) add('plain_' + s, 1960, 1494, data.state.plain?.[s], bg.plain?.[s], U['papers_' + s], 'assets/bleed-mask.svg');
    } else if (which === 'filters') {
      for (const s of ['front', 'back']) {
        add('cover_' + s, 2481, 1612, data.designs['cover_' + s], bg.filters?.[s], s === 'back' ? U.cover_back : none, 'assets/cover-mask.svg');
        add('papers_' + s, 1960, 1494, data.designs['papers_' + s], bg.filters_papers?.[s], U['papers_' + s], 'assets/bleed-mask.svg');
      }
    } else {
      const S = window.emburnProducts.sheetFor(which);
      add(which, S.w, S.h, data.state[which]?.front, bg[which]?.front, none, S.maska);
      if (S.strony.includes('back')) add(which + '_b', S.w, S.h, data.state[which]?.back, bg[which]?.back, none, S.maska);
    }
    await Promise.all(jobs);
  }

  // Kąty dobrane tak, by napisy z awersu były czytelne (sprawdzone siatką testową na modelach).
  const VIEWS = { plain: [1.2, .72], filters: [1.2, .72], display24f: [-2.05, 1.05], default: [-2.1, 1.02] };
  const isBooklet = which => which === 'plain' || which === 'filters';
  function frameModel(asset, which, side) {
    asset.fold?.setOtwarcie(side === 'back' && isBooklet(which) ? 1 : 0);
    const meshes = asset.meshes.filter(m => m.getTotalVertices?.() > 0);
    let min = new BABYLON.Vector3(Infinity, Infinity, Infinity), max = min.scale(-1);
    meshes.forEach(m => {
      m.computeWorldMatrix(true); m.refreshBoundingInfo();
      const b = m.getBoundingInfo().boundingBox;
      min = BABYLON.Vector3.Minimize(min, b.minimumWorld); max = BABYLON.Vector3.Maximize(max, b.maximumWorld);
    });
    const [alpha, beta] = VIEWS[which] || VIEWS.default;
    camera.setTarget(min.add(max).scale(.5));
    camera.radius = max.subtract(min).length() / 2 / Math.sin(camera.fov / 2) * .92;
    // Rewers okładek bletek to wnętrze: widać go dopiero po otwarciu.
    camera.alpha = alpha + (side === 'back' && !isBooklet(which) ? Math.PI : 0); camera.beta = beta;
    if (side === 'back' && which === 'filters') { camera.alpha = -1.9; camera.beta = .75; }
  }

  async function update() {
    if (editor.classList.contains('view-3d')) return; // duży widok 3D zastępuje miniaturę
    if (busy) { again = true; return; }
    busy = true;
    try {
      await window.emburnProducts?.ready;
      const data = kit.snapshot();
      const which = data.isSet ? 'filters' : (data.custom || 'plain');
      const next = JSON.stringify([which, data.side, data.isSet ? data.designs : data.state[which], data.backgrounds, data.filterColor, data.proof]);
      if (next === signature) return render();
      const moved = !current || current.which !== which || current.side !== data.side;
      box.dataset.state = 'loading';
      const asset = await load(which);
      await paintAll(which, data);
      if (current && current.which !== which) (await load(current.which)).meshes.forEach(m => m.setEnabled(false));
      asset.meshes.forEach(m => m.setEnabled(true));
      if (which === 'filters') asset.mats.filter(m => m.name.startsWith('filtry_')).forEach(m => {
        const c = BABYLON.Color3.FromHexString(data.filterColor);
        m.albedoColor = m.name === 'filtry_edge' ? c.scale(.72) : c;
      });
      current = { which, side: data.side }; signature = next;
      if (moved) { stopSpin(); frameModel(asset, which, data.side); }
      const product = window.emburnProducts.byEngine(which), group = window.emburnProducts.group();
      const part = group?.czesci.find(c => c.silnik === which)?.nazwa;
      if (label) label.textContent = part ? 'Część: ' + part : (data.side === 'back' ? (isBooklet(which) ? 'Rewers · wnętrze' : 'Rewers') : 'Awers');
      await scene.whenReadyAsync();
      box.dataset.state = 'ready'; box.dataset.model = which;
      box.dataset.revision = String(1 + Number(box.dataset.revision || 0));
      render();
    } catch (error) {
      signature = ''; box.dataset.state = 'error';
      console.error('Miniatura 3D:', error);
    } finally {
      busy = false;
      if (again) { again = false; schedule(); }
    }
  }
  const schedule = () => { clearTimeout(timer); timer = setTimeout(update, 220); };

  function stopSpin() { if (spin) cancelAnimationFrame(spin); spin = 0; spinButton?.setAttribute('aria-pressed', 'false'); }
  spinButton?.addEventListener('click', () => {
    if (spin) return stopSpin();
    const from = camera.alpha, t0 = performance.now();
    spinButton.setAttribute('aria-pressed', 'true');
    const step = now => {
      const k = Math.min(1, (now - t0) / 4000);
      camera.alpha = from + Math.PI * 2 * k; render();
      if (k < 1) spin = requestAnimationFrame(step); else stopSpin();
    };
    spin = requestAnimationFrame(step);
  });

  ['projectchange', 'paperforge-proof-change', 'click', 'change', 'input', 'pointerup', 'keyup']
    .forEach(type => document.addEventListener(type, schedule, true));
  new MutationObserver(schedule).observe(editor, { attributes: true, attributeFilter: ['class'] });
  new MutationObserver(schedule).observe(document.querySelector('#productTitle'), { childList: true, characterData: true, subtree: true });
  new ResizeObserver(render).observe(host);
  schedule();
})();
