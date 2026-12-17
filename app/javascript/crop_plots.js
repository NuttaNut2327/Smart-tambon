document.addEventListener('DOMContentLoaded', () => {
  const indexPage = document.querySelector('[data-crop-page]');
  const formPage = document.querySelector('[data-crop-form-page]');
  const impactPage = document.querySelector('[data-crop-impact-page]');
  if (!indexPage && !formPage && !impactPage) return;

  const read = id => JSON.parse(document.getElementById(id)?.textContent || 'null');
  const escapeHtml = value => String(value ?? '').replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
  const thaiDate = value => {
    const match = String(value || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
    if (!match) return '—';
    const year = Number(match[1]);
    const month = Number(match[2]);
    const day = Number(match[3]);
    const date = new Date(Date.UTC(year, month - 1, day));
    if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return '—';
    const months = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
    return `${day} ${months[month - 1]} ${year + 543}`;
  };
  const toast = document.querySelector('[data-crop-success-toast]');
  if (toast) {
    const close = () => { toast.hidden = true; };
    toast.querySelector('[data-crop-toast-close]')?.addEventListener('click', close);
    window.setTimeout(close, 4500);
  }

  if (formPage) {
    const form = formPage.querySelector('[data-crop-plot-form]');
    const panels = Array.from(form.querySelectorAll('[data-crop-step-panel]'));
    const steps = Array.from(form.querySelectorAll('[data-crop-step]'));
    const nextButton = form.querySelector('[data-crop-next]');
    const prevButton = form.querySelector('[data-crop-prev]');
    const saveButton = form.querySelector('[data-crop-save]');
    let currentStep = 0;
    const fieldValue = name => form.elements[name]?.value?.trim() || '';
    const updateReview = () => {
      const review = form.querySelector('[data-crop-review]');
      const details = [
        ['รหัสแผนที่ภาษี', fieldValue('crop_plot[parcel_id]') || '—'],
        ['ที่ตั้ง', [fieldValue('crop_plot[village]') && `หมู่ ${fieldValue('crop_plot[village]')}`, fieldValue('crop_plot[subdistrict_name]') && `ต.${fieldValue('crop_plot[subdistrict_name]')}`, fieldValue('crop_plot[district_name]') && `อ.${fieldValue('crop_plot[district_name]')}`].filter(Boolean).join(' ') || '—'],
        ['พื้นที่วัดจากแผนที่', form.querySelector('[data-crop-measured-area]')?.textContent || '—'],
        ['เอกสารสิทธิ์', [fieldValue('crop_plot[right_document_type]'), fieldValue('crop_plot[right_document_number]')].filter(Boolean).join(' เลขที่ ') || '—'],
        ['เจ้าของกรรมสิทธิ์', fieldValue('crop_plot[owner_name]') || '—'],
        ['กิจกรรมเกษตร', `${form.querySelectorAll('[data-crop-activity-row]').length} รายการ`],
        ['สิ่งปลูกสร้าง', `${form.querySelectorAll('[data-crop-building-row]').length} รายการ`],
        ['รอบเพาะปลูกใหม่', `${form.querySelectorAll('[data-crop-cycle-row]').length} รายการ`]
      ];
      review.innerHTML = details.map(([label, value]) => `<div><dt>${escapeHtml(label)}</dt><dd>${escapeHtml(value)}</dd></div>`).join('');
    };
    const setStep = index => {
      currentStep = Math.max(0, Math.min(index, panels.length - 1));
      panels.forEach((panel, position) => { panel.hidden = position !== currentStep; });
      steps.forEach((step, position) => {
        step.classList.toggle('is-current', position === currentStep);
        step.classList.toggle('is-done', position < currentStep);
        if (position === currentStep) step.setAttribute('aria-current', 'step');
        else step.removeAttribute('aria-current');
      });
      prevButton.hidden = currentStep === 0;
      nextButton.hidden = currentStep === panels.length - 1;
      saveButton.hidden = currentStep !== panels.length - 1;
      form.querySelector('[data-crop-step-intro]').textContent = [
        'ระบุที่ตั้ง ขอบเขตแปลง เอกสารสิทธิ์ และผู้ถือครอง',
        'กรอกกิจกรรมทางการเกษตรและสิ่งปลูกสร้าง',
        'เพิ่มรอบเพาะปลูกได้ หรือข้ามขั้นตอนนี้เพื่อบันทึกภายหลัง',
        'แนบหลักฐานและตรวจสอบข้อมูลก่อนบันทึก'
      ][currentStep];
      if (currentStep === 3) updateReview();
      if (currentStep === 0) form.dispatchEvent(new Event('crop:map-visible'));
      form.querySelector('[data-crop-stepper]').scrollIntoView({ behavior: 'smooth', block: 'start' });
    };
    const checkCurrentStep = () => {
      if (currentStep === 0 && !form.querySelector('[data-crop-geometry]').value) {
        const areaLabel = form.querySelector('[data-crop-area]');
        areaLabel.textContent = 'กรุณาวาดขอบเขตแปลงก่อนดำเนินการต่อ';
        areaLabel.setAttribute('role', 'alert');
        form.querySelector('[data-crop-editor-map]').scrollIntoView({ behavior: 'smooth', block: 'center' });
        return false;
      }
      const invalid = Array.from(panels[currentStep].querySelectorAll('input, select')).find(input => !input.checkValidity());
      if (!invalid) return true;
      const row = invalid.closest('.crop-repeat-item');
      if (row) setRowOpen(row, true);
      invalid.reportValidity();
      return false;
    };
    nextButton.addEventListener('click', () => { if (checkCurrentStep()) setStep(currentStep + 1); });
    prevButton.addEventListener('click', () => setStep(currentStep - 1));
    steps.forEach((step, index) => step.addEventListener('click', () => {
      if (index <= currentStep || checkCurrentStep()) setStep(index);
    }));
    form.addEventListener('invalid', event => {
      const panel = event.target.closest('[data-crop-step-panel]');
      if (!panel) return;
      setStep(Number(panel.dataset.cropStepPanel));
      const row = event.target.closest('.crop-repeat-item');
      if (row) setRowOpen(row, true);
    }, true);
    const refreshActivity = row => {
      const category = row.querySelector('[data-crop-activity-category]')?.value;
      const visibleGroup = category === 'ทำสวน' ? 'tree' : category === 'เลี้ยงสัตว์' ? 'animal' : category === 'เพาะเลี้ยงสัตว์น้ำ' ? 'water' : null;
      row.querySelectorAll('[data-crop-activity-field]').forEach(field => {
        field.hidden = field.dataset.cropActivityField !== visibleGroup;
        field.querySelectorAll('input').forEach(input => { input.disabled = field.hidden; });
      });
    };
    const rowValue = (row, field) => row.querySelector(`[name$="[${field}]"]`)?.value.trim() || '';
    const areaSummary = row => [
      ['area_rai', 'ไร่'], ['area_ngan', 'งาน'], ['area_wah', 'ตารางวา']
    ].map(([field, unit]) => rowValue(row, field) ? `${rowValue(row, field)} ${unit}` : '').filter(Boolean).join(' ');
    const refreshRowSummary = row => {
      const activity = row.hasAttribute('data-crop-activity-row');
      if (row.hasAttribute('data-crop-cycle-row')) {
        row.querySelector('[data-crop-row-summary]').textContent = [rowValue(row, 'crop'), rowValue(row, 'planted_on'), rowValue(row, 'expected_harvest_on')].filter(Boolean).join(' · ') || 'รอบเพาะปลูกใหม่';
        return;
      }
      const parts = activity ? [rowValue(row, 'category'), rowValue(row, 'kind'), areaSummary(row)] : [
        rowValue(row, 'kind'),
        rowValue(row, 'width_m') && rowValue(row, 'length_m') ? `${rowValue(row, 'width_m')} × ${rowValue(row, 'length_m')} เมตร` : '',
        rowValue(row, 'built_year') ? `สร้างปี ${rowValue(row, 'built_year')}` : ''
      ];
      row.querySelector('[data-crop-row-summary]').textContent = parts.filter(Boolean).join(' · ') || (activity ? 'กิจกรรมใหม่' : 'สิ่งปลูกสร้างใหม่');
    };
    const setRowOpen = (row, open) => {
      row.querySelector('[data-crop-row-body]').hidden = !open;
      row.querySelector('[data-crop-toggle-row]').setAttribute('aria-expanded', String(open));
      row.querySelector('[data-crop-toggle-label]').textContent = open ? 'ย่อรายการ' : 'แก้ไข';
      row.querySelector('[data-crop-toggle-row] .material-symbols-outlined').textContent = open ? 'expand_less' : 'edit';
      row.classList.toggle('is-open', open);
    };
    const numberRows = list => list.querySelectorAll('.crop-repeat-item').forEach((row, index) => {
      row.querySelector('[data-crop-row-number]').textContent = index + 1;
    });
    form.querySelectorAll('[data-crop-activity-list], [data-crop-building-list], [data-crop-cycle-list]').forEach(list => {
      numberRows(list);
      list.querySelectorAll('.crop-repeat-item').forEach(row => {
        refreshRowSummary(row);
        const hasValues = Array.from(row.querySelectorAll('input, select')).some(input => input.value.trim());
        setRowOpen(row, row.hasAttribute('data-crop-cycle-row') || !hasValues);
      });
    });
    const addRow = (listName, templateId) => {
      const list = form.querySelector(listName);
      const template = document.getElementById(templateId);
      const index = `${Date.now()}${Math.floor(Math.random() * 1000)}`;
      list.querySelectorAll('.crop-repeat-item').forEach(row => setRowOpen(row, false));
      list.insertAdjacentHTML('beforeend', template.innerHTML.replaceAll('__INDEX__', index));
      const row = list.lastElementChild;
      if (listName === '[data-crop-activity-list]') refreshActivity(row);
      numberRows(list);
      refreshRowSummary(row);
      setRowOpen(row, true);
      row.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      row.querySelector('select, input')?.focus({ preventScroll: true });
    };
    form.querySelector('[data-crop-add-activity]').addEventListener('click', () => addRow('[data-crop-activity-list]', 'crop-activity-template'));
    form.querySelector('[data-crop-add-building]').addEventListener('click', () => addRow('[data-crop-building-list]', 'crop-building-template'));
    form.querySelector('[data-crop-add-cycle]').addEventListener('click', () => {
      addRow('[data-crop-cycle-list]', 'crop-cycle-template');
      form.querySelector('[data-crop-cycle-empty]').hidden = true;
    });
    form.addEventListener('click', event => {
      const remove = event.target.closest('[data-crop-remove-row]');
      if (remove) {
        const row = remove.closest('.crop-repeat-item');
        const list = row.parentElement;
        row.remove();
        numberRows(list);
        if (list.matches('[data-crop-cycle-list]')) form.querySelector('[data-crop-cycle-empty]').hidden = !!list.querySelector('[data-crop-cycle-row]');
        return;
      }
      const toggle = event.target.closest('[data-crop-toggle-row]');
      if (toggle) {
        const row = toggle.closest('.crop-repeat-item');
        setRowOpen(row, toggle.getAttribute('aria-expanded') !== 'true');
      }
    });
    form.addEventListener('change', event => {
      if (event.target.matches('[data-crop-activity-category]')) refreshActivity(event.target.closest('[data-crop-activity-row]'));
    });
    form.addEventListener('input', event => {
      const row = event.target.closest('.crop-repeat-item');
      if (row) refreshRowSummary(row);
    });
    form.addEventListener('change', event => {
      const row = event.target.closest('.crop-repeat-item');
      if (row) refreshRowSummary(row);
    });
    form.querySelectorAll('[data-crop-activity-row]').forEach(refreshActivity);
    form.querySelectorAll('[data-crop-signature]').forEach(canvas => {
      const key = canvas.dataset.cropSignature;
      const input = form.querySelector(`[data-crop-signature-input="${key}"]`);
      const context = canvas.getContext('2d');
      context.lineWidth = 2.5;
      context.lineCap = 'round';
      context.strokeStyle = '#2c3930';
      let drawing = false;
      let changed = false;
      const point = event => {
        const rect = canvas.getBoundingClientRect();
        return { x: (event.clientX - rect.left) * canvas.width / rect.width, y: (event.clientY - rect.top) * canvas.height / rect.height };
      };
      canvas.addEventListener('pointerdown', event => {
        event.preventDefault(); drawing = true; changed = true; canvas.setPointerCapture(event.pointerId);
        const { x, y } = point(event); context.beginPath(); context.moveTo(x, y); context.lineTo(x + 0.01, y + 0.01); context.stroke();
      });
      canvas.addEventListener('pointermove', event => {
        if (!drawing) return;
        const { x, y } = point(event); context.lineTo(x, y); context.stroke();
      });
      canvas.addEventListener('pointerup', () => { drawing = false; });
      canvas.addEventListener('pointercancel', () => { drawing = false; });
      form.querySelector(`[data-crop-signature-clear="${key}"]`).addEventListener('click', () => {
        context.clearRect(0, 0, canvas.width, canvas.height); changed = false; input.value = '';
      });
      form.addEventListener('submit', () => { if (changed) input.value = canvas.toDataURL('image/png'); });
    });
  }

  if (!window.ol) return;
  const format = new ol.format.GeoJSON();
  const feature = geometry => format.readFeature({ type: 'Feature', geometry, properties: {} }, { featureProjection: 'EPSG:3857' });
  const boundary = read(formPage || indexPage ? 'crop-boundary-data' : 'crop-impact-boundary');
  const boundaryGeometry = boundary?.geometry;
  const boundaryFeature = boundaryGeometry ? feature(boundaryGeometry) : null;
  const boundaryLayer = () => new ol.layer.Vector({
    source: new ol.source.Vector({ features: boundaryFeature ? [boundaryFeature] : [] }),
    style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#28734c', width: 3 }) })
  });
  const maskLayer = () => {
    if (!boundaryFeature) return new ol.layer.Vector({ source: new ol.source.Vector() });
    const geometry = boundaryFeature.getGeometry();
    const rings = geometry.getType() === 'Polygon' ? [geometry.getCoordinates()[0]] :
      geometry.getType() === 'MultiPolygon' ? geometry.getCoordinates().map(polygon => polygon[0]) : [];
    const world = 20037508.34;
    const mask = new ol.Feature(new ol.geom.Polygon([[[ -world, -world ], [world, -world], [world, world], [-world, world], [-world, -world]], ...rings]));
    return new ol.layer.Vector({ source: new ol.source.Vector({ features: [mask] }),
      style: new ol.style.Style({ fill: new ol.style.Fill({ color: 'rgba(44,57,48,.55)' }) }) });
  };
  const createMap = (target, overlays, satellite = false) => {
    const source = satellite ? new ol.source.XYZ({
      url: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
      attributions: 'Tiles © Esri, Maxar, Earthstar Geographics', maxZoom: 18
    }) : new ol.source.OSM();
    const map = new ol.Map({ target, layers: [new ol.layer.Tile({ source }), maskLayer(), boundaryLayer(), ...overlays],
      view: new ol.View({ center: ol.proj.fromLonLat([100.5, 13.7]), zoom: 6 }) });
    if (boundaryFeature) map.getView().fit(boundaryFeature.getGeometry().getExtent(), { padding: [28, 28, 28, 28], maxZoom: 14 });
    return map;
  };

  if (impactPage) {
    const area = read('crop-impact-area');
    if (!area) return;
    const plots = read('crop-impact-plots') || [];
    const plotLayer = new ol.layer.Vector({ source: new ol.source.Vector({ features: plots.map(plot => feature(plot.geometry)) }),
      style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#23794b', width: 2 }), fill: new ol.style.Fill({ color: 'rgba(53,151,86,.32)' }) }) });
    const impactLayer = new ol.layer.Vector({ source: new ol.source.Vector({ features: [feature(area)] }),
      style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#ba3f32', width: 3 }), fill: new ol.style.Fill({ color: 'rgba(216,61,45,.16)' }) }) });
    createMap(impactPage.querySelector('[data-crop-impact-map]'), [plotLayer, impactLayer]);
    return;
  }

  if (formPage) {
    const form = formPage.querySelector('[data-crop-plot-form]');
    const input = form.querySelector('[data-crop-geometry]');
    const areaLabel = form.querySelector('[data-crop-area]');
    const measured = form.querySelector('[data-crop-measured-area]');
    const drawSource = new ol.source.Vector();
    const drawLayer = new ol.layer.Vector({ source: drawSource, style: new ol.style.Style({
      stroke: new ol.style.Stroke({ color: '#f4c75e', width: 3 }), fill: new ol.style.Fill({ color: 'rgba(244,199,94,.24)' }) }) });
    const map = createMap(form.querySelector('[data-crop-editor-map]'), [drawLayer], true);
    form.addEventListener('crop:map-visible', () => window.setTimeout(() => map.updateSize(), 0));
    const initial = input.value ? JSON.parse(input.value) : null;
    if (initial) {
      const saved = feature(initial); drawSource.addFeature(saved);
      map.getView().fit(saved.getGeometry().getExtent(), { padding: [28, 28, 28, 28], maxZoom: 17 });
      areaLabel.textContent = 'กำหนดขอบเขตแล้ว';
    }
    let draw;
    const stop = () => { if (draw) map.removeInteraction(draw); draw = null; };
    const clear = () => { stop(); drawSource.clear(); input.value = ''; areaLabel.textContent = 'ยังไม่ได้วาดขอบเขต'; measured.textContent = 'ยังไม่ได้วาดแปลง'; };
    form.querySelector('[data-crop-clear]').addEventListener('click', clear);
    form.querySelector('[data-crop-draw]').addEventListener('click', () => {
      clear();
      draw = new ol.interaction.Draw({ source: drawSource, type: 'Polygon' });
      map.addInteraction(draw);
      draw.on('drawend', event => {
        const geometry = event.feature.getGeometry();
        input.value = JSON.stringify(format.writeGeometryObject(geometry, { featureProjection: 'EPSG:3857' }));
        const areaRai = ol.sphere.getArea(geometry) / 1600;
        measured.textContent = `${areaRai.toFixed(2)} ไร่`;
        areaLabel.textContent = 'กำหนดขอบเขตแล้ว';
        const [lon, lat] = ol.proj.toLonLat(ol.extent.getCenter(geometry.getExtent()));
        form.querySelector('[data-crop-latitude]').value = lat.toFixed(6);
        form.querySelector('[data-crop-longitude]').value = lon.toFixed(6);
        const rai = form.querySelector('[data-crop-document-rai]');
        const ngan = form.querySelector('[data-crop-document-ngan]');
        const wah = form.querySelector('[data-crop-document-wah]');
        if (![rai, ngan, wah].some(field => Number(field.value) > 0)) {
          const sqw = areaRai * 400;
          rai.value = Math.floor(sqw / 400);
          ngan.value = Math.floor((sqw % 400) / 100);
          wah.value = (sqw % 100).toFixed(2);
        }
        stop();
      });
    });
    form.addEventListener('submit', event => {
      if (input.value) return;
      event.preventDefault();
      form.querySelector('[data-crop-step="0"]').click();
      areaLabel.textContent = 'กรุณาวาดขอบเขตแปลงก่อนบันทึก';
      form.querySelector('[data-crop-editor-map]').scrollIntoView({ behavior: 'smooth', block: 'center' });
    });
    return;
  }

  const plots = read('crop-plots-data') || [];
  const selectedId = read('crop-selected-data');
  const features = plots.map(plot => { const item = feature(plot.geometry); item.set('plotId', plot.id); return item; });
  const plotLayer = new ol.layer.Vector({ source: new ol.source.Vector({ features }), style: new ol.style.Style({
    stroke: new ol.style.Stroke({ color: '#d14a3f', width: 2.5 }), fill: new ol.style.Fill({ color: 'rgba(0,0,0,0)' }) }) });
  const map = createMap(indexPage.querySelector('[data-crop-map]'), [plotLayer], true);
  const detail = indexPage.querySelector('[data-crop-detail]');
  const detailCard = indexPage.querySelector('[data-crop-detail-card]');
  const actions = indexPage.querySelector('[data-crop-plot-actions]');
  const settings = indexPage.querySelector('[data-crop-settings]');
  const settingsTrigger = settings.querySelector('[data-crop-settings-trigger]');
  const settingsOptions = settings.querySelector('[data-crop-settings-options]');
  const deleteForm = settings.querySelector('[data-crop-settings-delete-form]');
  const closeSettings = () => { settingsOptions.hidden = true; settingsTrigger.setAttribute('aria-expanded', 'false'); };
  settingsTrigger.addEventListener('click', event => { event.stopPropagation(); const open = settingsOptions.hidden; settingsOptions.hidden = !open; settingsTrigger.setAttribute('aria-expanded', String(open)); });
  document.addEventListener('click', event => { if (!settings.contains(event.target)) closeSettings(); });
  document.addEventListener('keydown', event => { if (event.key === 'Escape') closeSettings(); });
  deleteForm.addEventListener('submit', event => {
    if (!selectedPlot || !window.confirm(`ยืนยันการลบแปลง ${selectedPlot.display_code} และประวัติรอบเพาะปลูกทั้งหมด?`)) event.preventDefault();
  });
  const dialog = document.querySelector('[data-crop-cycle-dialog]');
  const cycleForm = dialog.querySelector('[data-crop-cycle-form]');
  let selectedPlot;
  const select = id => {
    const plot = plots.find(item => item.id === id);
    if (!plot) return;
    selectedPlot = plot;
    detailCard.hidden = false;
    actions.hidden = false;
    settings.hidden = false;
    closeSettings();
    indexPage.querySelectorAll('[data-crop-row]').forEach(row => {
      row.classList.toggle('is-selected', row.dataset.cropRow === id);
    });
    settings.querySelector('[data-crop-edit-link]').href = `/crop_plots/${encodeURIComponent(plot.id)}/edit`;
    deleteForm.action = `/crop_plots/${encodeURIComponent(plot.id)}`;
    const geometry = feature(plot.geometry).getGeometry();
    const mapWidth = map.getSize()?.[0] || 0;
    map.getView().fit(geometry.getExtent(), { padding: mapWidth > 760 ? [28, Math.min(430, mapWidth * 0.42), 28, 28] : [28, 28, 28, 28], maxZoom: 17 });
    plotLayer.setStyle(item => new ol.style.Style({
      stroke: new ol.style.Stroke({ color: item.get('plotId') === id ? '#df9e27' : '#d14a3f', width: item.get('plotId') === id ? 3 : 2.5 }),
      fill: new ol.style.Fill({ color: item.get('plotId') === id ? 'rgba(223,158,39,.22)' : 'rgba(0,0,0,0)' }) }));
    const cycles = [...plot.crop_cycles].sort((a, b) => String(b.planted_on).localeCompare(String(a.planted_on)));
    const location = [plot.village && `หมู่ ${plot.village}`, plot.subdistrict_name && `ต.${plot.subdistrict_name}`, plot.district_name && `อ.${plot.district_name}`].filter(Boolean).join(' ');
    const metadata = [
      ['ที่ตั้ง', location], ['รหัสแผนที่ภาษี', plot.parcel_id],
      ['ผู้ทำประโยชน์', plot.farmer_name], ['เบอร์ติดต่อ', plot.farmer_phone], ['แหล่งน้ำ', plot.water_source]
    ].filter(([, value]) => value);
    const cycleCards = cycles.map(cycle => {
      const season = cycle.season?.trim() || '';
      const seasonIcon = /ฝน/.test(season) ? 'rainy' : /ร้อน|แล้ง/.test(season) ? 'sunny' : '';
      const icon = seasonIcon ? `<span class="material-symbols-outlined crop-season-icon ${seasonIcon === 'rainy' ? 'rainy' : 'sunny'}" title="${escapeHtml(season)}" aria-label="${escapeHtml(season)}">${seasonIcon}</span>` : '';
      return `<div class="crop-cycle"><div class="crop-cycle-top"><strong>${escapeHtml(cycle.crop || 'ไม่ระบุชนิดพืช')}</strong><div class="crop-cycle-meta">${icon}<span class="crop-cycle-status">${escapeHtml({ planting: 'เตรียมปลูก', growing: 'กำลังเพาะปลูก', harvested: 'เก็บเกี่ยวแล้ว' }[cycle.status] || 'ไม่ระบุสถานะ')}</span></div></div><div class="crop-cycle-dates"><span class="material-symbols-outlined" aria-hidden="true">date_range</span><span>${escapeHtml(thaiDate(cycle.planted_on))} – ${escapeHtml(thaiDate(cycle.expected_harvest_on))}</span></div></div>`;
    }).join('');
    detail.innerHTML = `<div class="crop-detail-header"><small>ข้อมูลแปลงเพาะปลูก</small><h2>${escapeHtml(plot.display_code)}</h2></div><div class="crop-detail-area"><small>พื้นที่จากแผนที่</small><strong>${Number(plot.area_rai).toFixed(2)} <span>ไร่</span></strong></div>${metadata.length ? `<dl>${metadata.map(([label, value]) => `<div><dt>${escapeHtml(label)}</dt><dd>${escapeHtml(value)}</dd></div>`).join('')}</dl>` : ''}<div class="crop-cycle-section"><h3>ประวัติรอบเพาะปลูก <span>${cycles.length}</span></h3><div class="crop-cycle-list">${cycleCards || '<p class="crop-empty-cycles">ยังไม่มีรอบเพาะปลูก</p>'}</div></div>`;
  };
  detailCard.querySelector('[data-crop-detail-close]').addEventListener('click', () => {
    detailCard.hidden = true;
    settings.hidden = true;
    closeSettings();
    selectedPlot = undefined;
    indexPage.querySelectorAll('[data-crop-row]').forEach(row => row.classList.remove('is-selected'));
    plotLayer.setStyle(new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#d14a3f', width: 2.5 }), fill: new ol.style.Fill({ color: 'rgba(0,0,0,0)' }) }));
  });
  indexPage.querySelectorAll('[data-crop-select]').forEach(button => button.addEventListener('click', () => select(button.dataset.cropSelect)));
  map.on('singleclick', event => { const item = map.forEachFeatureAtPixel(event.pixel, found => found); if (item?.get('plotId')) select(item.get('plotId')); });
  actions.querySelector('[data-crop-cycle-open]').addEventListener('click', () => {
    if (!selectedPlot) return;
    cycleForm.reset();
    cycleForm.action = `/crop_plots/${encodeURIComponent(selectedPlot.id)}/crop_cycles`;
    dialog.querySelector('[data-crop-cycle-plot-name]').textContent = `แปลง: ${selectedPlot.display_code}`;
    dialog.showModal();
  });
  dialog.querySelectorAll('[data-crop-cycle-close]').forEach(button => button.addEventListener('click', () => dialog.close()));
  dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
  if (selectedId) select(selectedId);
});
