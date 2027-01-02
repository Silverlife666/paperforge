(() => {
  const editor = document.querySelector('#editor');
  const top = document.querySelector('.main .top');
  const products = document.querySelector('.products');
  const dock = document.querySelector('#pfDock');
  const artboard = document.querySelector('#artboard');
  if (!editor || !top || !products || !dock || !artboard) return;

  document.body.classList.add('pf-reference-ui');

  const header = document.querySelector('header');
  const brand = document.createElement('span');
  brand.className = 'pf-brand-mark';
  brand.setAttribute('aria-hidden', 'true');
  brand.innerHTML = '<svg viewBox="0 0 32 32"><path d="M8 5h12l5 5v16H8z" fill="#d5e8d9"/><path d="M20 5v6h6" fill="#91c1a0"/><path d="m11 18 5-6 5 6-5 7z" fill="#6fb68b"/></svg>';
  header?.firstElementChild?.prepend(brand);
  const project = document.createElement('div');
  project.className = 'pf-header-project';
  project.innerHTML = '<strong></strong><small>Edytor opakowań</small>';
  header?.firstElementChild?.after(project);
  const updateProject = () => {
    const name = document.querySelector('#projectName')?.value.trim();
    const product = document.querySelector('#productTitle')?.textContent.trim();
    project.querySelector('strong').textContent = name && name !== 'Projekt bez nazwy' ? `Projekt: ${name}` : `Projekt: ${product || 'roboczy'}`;
  };
  updateProject();
  const exportButton = document.createElement('button');
  exportButton.type = 'button';
  exportButton.className = 'pf-export';
  exportButton.textContent = 'Eksportuj do druku';
  exportButton.title = 'Pobierz PDF do druku (znaczniki + wykrojnik)';
  exportButton.addEventListener('click', () => document.querySelector('#downloadPrintPdf')?.click());
  header?.append(exportButton);
  document.querySelector('#projectName')?.addEventListener('input', updateProject);
  new MutationObserver(updateProject).observe(document.querySelector('#productTitle'), {childList:true, characterData:true, subtree:true});

  const actions = document.createElement('div');
  actions.className = 'pf-stage-actions';
  top.append(actions);
  const dieline = document.querySelector('#toggleDieline');
  const zoom = document.querySelector('.pf-zoom');
  if (dieline) actions.append(dieline);
  if (zoom) actions.append(zoom);

  if (zoom) {
    const zoomMore = document.createElement('details');
    zoomMore.className = 'pf-zoom-more';
    zoomMore.innerHTML = '<summary aria-label="Więcej ustawień widoku" title="Więcej ustawień widoku"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1"></circle><circle cx="12" cy="12" r="1"></circle><circle cx="19" cy="12" r="1"></circle></svg></summary><div class="pf-zoom-more-panel"></div>';
    const extra = zoomMore.querySelector('.pf-zoom-more-panel');
    [...zoom.querySelectorAll(':scope > button')].slice(3).forEach(button => extra.append(button));
    zoom.querySelector(':scope > .tb-sep')?.remove();
    zoom.append(zoomMore);
  }

  const toolbar = editor.querySelector('.toolbar');
  if (toolbar) {
    const shape = document.createElement('details');
    shape.className = 'pf-toolbar-shape';
    shape.innerHTML = '<summary aria-label="Kształt"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="3" width="11" height="11" rx="1"></rect><circle cx="16.5" cy="16.5" r="4.5"></circle></svg><span>Kształt</span></summary><div class="pf-toolbar-pop"></div>';
    const shapeMenu = shape.querySelector('.pf-toolbar-pop');
    document.querySelectorAll('.pf-design [data-shape]').forEach(source => {
      const option = document.createElement('button');
      option.type = 'button';
      option.textContent = source.textContent;
      option.addEventListener('click', () => { source.click(); shape.open = false; });
      shapeMenu.append(option);
    });
    toolbar.querySelector('#addLogo')?.after(shape);

    const more = document.createElement('details');
    more.className = 'pf-toolbar-more';
    more.innerHTML = '<summary aria-label="Więcej narzędzi" title="Więcej narzędzi"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1"></circle><circle cx="12" cy="12" r="1"></circle><circle cx="19" cy="12" r="1"></circle></svg></summary><div class="pf-toolbar-pop"></div>';
    const moreMenu = more.querySelector('.pf-toolbar-pop');
    [...toolbar.querySelectorAll(':scope > button.tool')].filter(button => !['addText','addLogo','duplicate','remove'].includes(button.id)).forEach(button => {
      const label = document.createElement('span');
      label.className = 'lbl';
      label.textContent = (button.getAttribute('aria-label') || button.title || '').split(' (')[0];
      button.append(label);
      moreMenu.append(button);
    });
    toolbar.querySelectorAll(':scope > .tb-sep').forEach(sep => sep.remove());
    toolbar.append(more);
    const label = shape.querySelector('summary span'); if (label) label.textContent = 'Kształty';
  }

  const rulerH = document.createElement('div');
  rulerH.className = 'pf-ruler pf-ruler-h';
  rulerH.setAttribute('aria-hidden', 'true');
  const rulerV = document.createElement('div');
  rulerV.className = 'pf-ruler pf-ruler-v';
  rulerV.setAttribute('aria-hidden', 'true');
  editor.append(rulerH, rulerV);
  // Podziałka w % arkusza; zero leży na lewej/górnej krawędzi projektu.
  const drawRuler = (ruler, horizontal) => {
    const box = ruler.getBoundingClientRect(), sheet = artboard.getBoundingClientRect();
    const size = horizontal ? sheet.width : sheet.height, length = horizontal ? box.width : box.height;
    const zero = horizontal ? sheet.left - box.left : sheet.top - box.top;
    if (!size || !length) return;
    const step = size < 260 ? 20 : 10, ticks = [];
    for (let v = Math.ceil(-zero / size * 100 / step) * step; zero + v / 100 * size < length; v += step) {
      const tick = document.createElement('span');
      tick.style[horizontal ? 'left' : 'top'] = `${zero + v / 100 * size}px`;
      tick.textContent = String(v);
      ticks.push(tick);
    }
    ruler.replaceChildren(...ticks);
  };
  let rulerFrame = 0;
  const drawRulers = () => { cancelAnimationFrame(rulerFrame); rulerFrame = requestAnimationFrame(() => { drawRuler(rulerH, true); drawRuler(rulerV, false); }); };
  new ResizeObserver(drawRulers).observe(editor);
  new ResizeObserver(drawRulers).observe(artboard);
  new MutationObserver(drawRulers).observe(artboard, {attributes:true, attributeFilter:['style']});
  window.addEventListener('resize', drawRulers);
  editor.addEventListener('wheel', drawRulers, {passive:true});
  document.addEventListener('pointerup', drawRulers);
  document.addEventListener('click', () => setTimeout(drawRulers, 60));

  const preview = document.createElement('aside');
  preview.className = 'pf-project-preview';
  preview.innerHTML = '<div class="pf-project-preview-head"><strong>Podgląd 3D (Animacja 360°)</strong><button type="button" data-pf-reset title="Wróć do widoku z przodu" aria-label="Wróć do widoku z przodu">⟳</button><button type="button" data-pf-open title="Otwórz duży widok 3D" aria-label="Otwórz duży widok 3D">⤢</button></div><div class="pf-project-preview-paper"></div><div class="pf-project-preview-foot"><span data-pf-part></span><button type="button" data-pf-spin aria-pressed="false"><i aria-hidden="true"></i>Obracaj / Odtwórz</button></div>';
  editor.append(preview);
  preview.querySelector('[data-pf-open]').addEventListener('click', () => {
    const plain = document.querySelector('[data-b-view="3d"]');
    if (plain && !plain.hidden) plain.click(); else document.querySelector('.set3d-button:not([hidden])')?.click();
  });
  const syncPreview = () => preview.hidden = editor.classList.contains('view-3d');
  new MutationObserver(syncPreview).observe(editor, {attributes:true, attributeFilter:['class']});
  syncPreview();

  const caption = document.createElement('div');
  caption.className = 'pf-dock-caption';
  caption.textContent = 'Narzędzia projektanta';
  dock.prepend(caption);
  const tabNames = {tools:'Narzędzia', print:'Druk i eksport', proj:'Projekty i historia'};
  dock.querySelectorAll('.pf-tabs [data-t]').forEach(tab => tab.textContent = tabNames[tab.dataset.t] || tab.textContent);

  const icon = body => `<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;
  const ICONS = {
    tools: '<path d="M4 20l9-9M13 5a4 4 0 0 0 6 5l-2-2 2-3 2 2a4 4 0 0 1-6 5M4 4l5 5M3 6l3-3"/>',
    ai: '<path d="M9 18h6M10 21h4M12 3a6 6 0 0 0-3 11v1h6v-1a6 6 0 0 0-3-11z"/>',
    print: '<path d="M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6"/>',
    proj: '<path d="M4 12a8 8 0 1 0 3-6M4 4v5h5M12 8v5l3 2"/>',
    rect: '<rect x="3" y="6" width="18" height="12"/>', rounded: '<rect x="3" y="6" width="18" height="12" rx="4"/>',
    ellipse: '<ellipse cx="12" cy="12" rx="9" ry="7"/>', line: '<path d="M4 20L20 4"/>',
    wand: '<path d="M4 20L15 9M14 5l1 1M18 4v3M21 9h-3M18 12l1 1"/>',
    barcode: '<path d="M3 5v14M6 5v14M10 5v14M12 5v14M16 5v14M19 5v14M21 5v14"/>'
  };
  dock.querySelectorAll('.pf-tabs [data-t]').forEach(tab => tab.insertAdjacentHTML('afterbegin', icon(ICONS[tab.dataset.t] || ICONS.tools)));
  // Funkcje z projektu graficznego, których jeszcze nie ma — widoczne, ale nieaktywne.
  const soon = (className, iconName, text) => {
    const button = document.createElement('button');
    button.type = 'button'; button.disabled = true; button.className = className; button.title = 'Wkrótce';
    button.innerHTML = `${icon(ICONS[iconName])}<span>${text}</span><em>wkrótce</em>`;
    return button;
  };
  dock.querySelector('.pf-tabs [data-t="tools"]')?.after(soon('pf-soon-tab', 'ai', 'Inspiracje AI'));
  dock.querySelector('#pfAddColor')?.closest('.pf-row')?.after(soon('compact-button pf-soon', 'wand', 'AI Sugestie palet'));
  dock.querySelectorAll('[data-shape]').forEach(button => button.insertAdjacentHTML('afterbegin', icon(ICONS[button.dataset.shape])));
  dock.querySelector('#pfAddEan')?.insertAdjacentHTML('beforeend', icon(ICONS.barcode));
  const fold = dock.querySelector('.pf-fold');
  if (fold) caption.append(fold);
  const design = dock.querySelector('.pf-design');
  if (design) {
    const shapeCard = design.querySelector('details');
    const splitCard = (title, inputSelector, buttonSelector) => {
      const input = design.querySelector(inputSelector);
      const button = design.querySelector(buttonSelector);
      if (!input || !button) return;
      const card = document.createElement('details');
      card.open = true;
      const summary = document.createElement('summary');
      summary.textContent = title;
      card.append(summary, input.previousElementSibling, input, button.parentElement);
      shapeCard.after(card);
      return card;
    };
    const codes = splitCard('Kody QR i kreskowy', '#pfQrText', '#pfAddQr');
    const eanInput = design.querySelector('#pfEanText');
    const eanButton = design.querySelector('#pfAddEan');
    if (codes && eanInput && eanButton) {
      codes.append(eanInput.previousElementSibling, eanInput, eanButton.parentElement);
      design.append(codes);
    }
  }

  /* Zakładki „Druk i eksport” oraz „Projekty i historia”: trzy równe karty o jednym układzie. */
  {
    const q = selector => dock.querySelector(selector);
    const el = (tag, className, text) => { const node = document.createElement(tag); node.className = className; if (text) node.textContent = text; return node; };
    const card = (group, title) => {
      group.classList.add('pf-card');
      let head = group.querySelector(':scope > h3');
      if (!head) { head = el('h3', ''); group.prepend(head); }
      head.textContent = title;
      return group;
    };
    const check = q('#runPreflight')?.closest('.group'), pack = q('#downloadPackage')?.closest('.group'), single = q('#export')?.closest('.group');
    const reset = q('#reset'), history = q('#undoProject')?.closest('.group');
    if (reset && history) { reset.className = 'compact-button'; reset.title = 'Przywraca początkową zawartość bieżącej strony'; history.append(reset); }
    if (check && pack && single) {
      // Karta ZIP zostaje (jej obsługa szuka przycisku wewnątrz niej) i dostaje pozostałe pliki do druku.
      const files = pack;
      const print = q('#downloadPrintPdf'), spec = q('#downloadSpecPdf'), zip = q('#downloadPackage');
      print.textContent = 'PDF do druku'; print.title = 'PDF CMYK ze spadem, znacznikami cięcia i wykrojnikiem';
      spec.textContent = 'Specyfikacja PDF';
      zip.textContent = 'Paczka ZIP'; zip.title = 'PDF CMYK, TIFF CMYK 300 DPI, podgląd SVG i dane projektu';
      files.querySelector('.zip-note')?.remove();
      files.append(print, spec, zip, el('p', 'zip-note', 'PDF ze spadem, znacznikami i wykrojnikiem. ZIP: PDF, TIFF 300 DPI, SVG i dane.'));
      check.querySelector('.zip-note')?.remove();
      check.append(el('p', 'zip-note', 'Sprawdza bieżącą stronę przed pobraniem plików.'));
      const pane = q('.pf-pane[data-p="print"]');
      pane.append(card(check, 'Kontrola przed drukiem'), card(files, 'Pliki do druku'), card(single, 'Pojedyncze pliki'));
      single.querySelectorAll('button').forEach(button => { button.className = 'compact-button'; });
      [q('#runPreflight'), print].forEach(button => { button.className = 'compact-button pf-main'; });
      [spec, zip].forEach(button => { button.className = 'compact-button'; });
    }
    const projects = q('#saveProject')?.closest('.group'), guides = q('#guidesVisible')?.closest('.group');
    if (projects && history && guides) {
      card(projects, 'Zapisane projekty'); card(history, 'Historia zmian'); card(guides, 'Prowadnice i przyciąganie');
      q('#saveProject').classList.add('pf-main');
      q('#deleteProject').classList.add('pf-danger');
    }
  }

  // Produkty z modelem: render z pliku GLB. Pozostałe: ilustracja kategorii (przerywana ramka).
  const ICON_THUMBS = {'1':'plain', '2':'display', '3':'filters', '4':'display-filters', '5':'roll-white', '6':'roll-kraft', '7':'roll-white', '8':'roll-filter', '9':'display-roll', '10':'display-roll-kraft', '11':'display-roll', '12':'display-roll-kraft', '16':'display-carbon', '17':'display-carbon'};
  const DRAWN_THUMBS = {'13':'tray', '14':'carbon-paper', '15':'carbon-roll', '18':'carbon-pack'};
  const decorateProducts = () => {
    products.querySelectorAll('.product').forEach(button => {
      if (button.querySelector('.pf-product-thumb')) return;
      const number = button.querySelector('.num')?.textContent.trim();
      const model = ICON_THUMBS[number];
      const img = document.createElement('img');
      img.alt = '';
      img.src = model ? `assets/thumbs/${model}.png` : `assets/thumbs/${DRAWN_THUMBS[number] || 'tray'}.svg`;
      const thumb = document.createElement('span');
      thumb.className = `pf-product-thumb ${model ? 'is-model' : 'is-drawing'}`;
      thumb.title = 'Ikona poglądowa';
      thumb.append(img);
      button.prepend(thumb);
    });
  };
  decorateProducts();
  new MutationObserver(decorateProducts).observe(products, {childList:true});

  const layerList = document.querySelector('#layerList');
  if (layerList) {
    const icons = {
      hidden:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M2 12s4-6 10-6 10 6 10 6-4 6-10 6S2 12 2 12Z"></path><circle cx="12" cy="12" r="2.5"></circle></svg>',
      locked:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="5" y="10" width="14" height="11" rx="2"></rect><path d="M8 10V7a4 4 0 0 1 8 0v3"></path></svg>'
    };
    const decorateLayers = () => layerList.querySelectorAll('[data-pf-flag]').forEach(button => {
      if (button.dataset.pfIcon) return;
      button.dataset.pfIcon = '1';
      button.setAttribute('aria-label', button.title);
      button.innerHTML = icons[button.dataset.pfFlag] || button.innerHTML;
    });
    decorateLayers();
    new MutationObserver(decorateLayers).observe(layerList, {childList:true, subtree:true});
  }
})();


/* Zwijanie listy produktów i minimalizowanie okna podglądu 3D. Wybór jest zapamiętywany w przeglądarce. */
(() => {
  const remember = (key, value) => { try { if (value === undefined) return localStorage.getItem(key) === '1'; localStorage.setItem(key, value ? '1' : '0'); } catch { return false; } };
  function toggle({ key, className, button, icons }) {
    const apply = on => {
      document.body.classList.toggle(className, on);
      button.textContent = on ? icons[1] : icons[0];
      button.setAttribute('aria-expanded', String(!on));
      window.dispatchEvent(new Event('resize'));
    };
    button.type = 'button';
    button.addEventListener('click', event => { event.stopPropagation(); const on = !document.body.classList.contains(className); remember(key, on); apply(on); });
    apply(remember(key));
  }
  const products = document.querySelector('aside.products');
  if (products) {
    const button = document.createElement('button');
    button.className = 'pf-side-fold'; button.title = 'Zwiń / rozwiń'; button.setAttribute('aria-label', 'Zwiń lub rozwiń listę produktów');
    products.prepend(button);
    toggle({ key: 'paperforge-products-min', className: 'pf-products-min', button, icons: ['◂', '▸'] });
  }
  const head = document.querySelector('.pf-project-preview-head');
  if (head) {
    const button = document.createElement('button');
    button.className = 'pf-preview-fold'; button.title = 'Minimalizuj / przywróć'; button.setAttribute('aria-label', 'Minimalizuj lub przywróć podgląd 3D');
    head.append(button);
    toggle({ key: 'paperforge-preview-min', className: 'pf-preview-min', button, icons: ['—', '▢'] });
  }
})();
