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
  preview.innerHTML = '<div class="pf-project-preview-head"><strong>Podgląd 3D</strong><button type="button" data-pf-open title="Otwórz duży widok 3D" aria-label="Otwórz duży widok 3D">⤢</button></div><div class="pf-project-preview-paper"></div><div class="pf-project-preview-foot"><span data-pf-part></span><button type="button" data-pf-spin aria-pressed="false">↻ Obracaj</button></div>';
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

  // Produkty z modelem: render z pliku GLB. Pozostałe: ilustracja kategorii (przerywana ramka).
  const MODEL_THUMBS = {'1':'plain', '3':'filters', '4':'display24f', '7':'rolls1', '8':'rolls1f'};
  const DRAWN_THUMBS = {'2':'display', '5':'roll', '6':'roll-filter', '9':'display-roll', '10':'display-roll', '11':'display-roll', '12':'display-roll', '13':'tray', '14':'carbon-paper', '15':'carbon-roll', '16':'display-carbon', '17':'display-carbon', '18':'carbon-pack'};
  const decorateProducts = () => {
    products.querySelectorAll('.product').forEach(button => {
      if (button.querySelector('.pf-product-thumb')) return;
      const number = button.querySelector('.num')?.textContent.trim();
      const model = MODEL_THUMBS[number];
      const img = document.createElement('img');
      img.alt = '';
      img.src = model ? `assets/thumbs/${model}.png` : `assets/thumbs/${DRAWN_THUMBS[number] || 'tray'}.svg`;
      const thumb = document.createElement('span');
      thumb.className = `pf-product-thumb ${model ? 'is-model' : 'is-drawing'}`;
      thumb.title = model ? 'Render modelu 3D' : 'Ilustracja — model w przygotowaniu';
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

