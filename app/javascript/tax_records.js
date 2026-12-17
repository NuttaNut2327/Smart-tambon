(() => {
  function initTaxFields(root) {
    const type = root.querySelector('[data-tax-type]');
    if (!type) return;
    const refresh = () => {
      root.querySelectorAll('[data-tax-fields]').forEach(section => {
        const shown = section.dataset.taxFields === type.value;
        section.hidden = !shown;
        section.querySelectorAll('input,select').forEach(input => { input.disabled = !shown; });
      });
      const assessed = root.querySelector('[data-tax-assessed-amount]');
      if (assessed) assessed.readOnly = type.value === 'sign';
      const label = root.querySelector('[data-tax-assessed-label]');
      if (label) label.textContent = type.value === 'sign' ? 'ยอดประเมินภาษีป้าย (บาท)' : 'ยอดประเมิน (บาท)';
      const hint = root.querySelector('[data-tax-assessed-hint]');
      if (hint) hint.hidden = type.value !== 'sign';
    };
    type.addEventListener('change', refresh);
    refresh();
  }

  function initSignItems(form) {
    const list = form.querySelector('[data-tax-sign-list]');
    if (!list) return;
    const renumber = () => list.querySelectorAll('[data-tax-sign-number]').forEach((number, index) => { number.textContent = index + 1; });
    let estimatedTotal = null;
    let lastAutoAmount = null;
    const refreshEstimate = () => {
      const rates = { thai: 5, mixed: 26, foreign: 50 };
      const year = Number(form.querySelector('#tax_record_tax_year')?.value);
      const amounts = [...list.querySelectorAll('[data-tax-sign-item]')].map(item => {
        const kind = item.querySelector('[data-sign-kind]').value;
        const width = Number(item.querySelector('[data-sign-width]').value);
        const height = Number(item.querySelector('[data-sign-height]').value);
        const installed = item.querySelector('[data-sign-installed-on]').value;
        let factor = 1;
        if (installed) {
          const [installedYear, month] = installed.split('-').map(Number);
          if (installedYear + 543 > year) return null;
          if (installedYear + 543 === year) factor = (5 - Math.ceil(month / 3)) / 4;
        }
        if (!rates[kind] || width <= 0 || height <= 0) return null;
        const amount = Math.max(200, width * height / 500 * rates[kind] * factor);
        item.querySelector('[data-sign-estimate]').textContent = `${amount.toLocaleString('th-TH', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} บาท`;
        return amount;
      });
      list.querySelectorAll('[data-tax-sign-item]').forEach((item, index) => { if (amounts[index] === null) item.querySelector('[data-sign-estimate]').textContent = '—'; });
      estimatedTotal = amounts.length && amounts.every(amount => amount !== null) ? amounts.reduce((sum, amount) => sum + amount, 0) : null;
      const assessed = form.querySelector('[data-tax-assessed-amount]');
      if (form.querySelector('[data-tax-type]').value === 'sign') {
        assessed.value = estimatedTotal === null ? '' : estimatedTotal.toFixed(2);
        lastAutoAmount = assessed.value;
      } else if (lastAutoAmount !== null && assessed.value === lastAutoAmount) {
        assessed.value = '';
        lastAutoAmount = null;
      }
    };
    list.addEventListener('input', refreshEstimate);
    list.addEventListener('change', refreshEstimate);
    form.querySelector('#tax_record_tax_year')?.addEventListener('input', refreshEstimate);
    form.querySelector('[data-tax-type]')?.addEventListener('change', refreshEstimate);
    form.querySelector('[data-add-tax-sign]')?.addEventListener('click', () => {
      const item = list.querySelector('[data-tax-sign-item]').cloneNode(true);
      const oldId = item.querySelector('input[type="hidden"]').value;
      const newId = `sign_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
      item.querySelectorAll('input,select').forEach(input => {
        input.name = input.name.replaceAll(`[${oldId}]`, `[${newId}]`);
        if (input.type === 'checkbox') input.checked = false;
        else input.value = input.type === 'hidden' ? newId : '';
      });
      item.querySelectorAll('.tax-photo-item').forEach(photo => photo.remove());
      item.querySelector('[data-sign-preview]').removeAttribute('src');
      item.querySelector('[data-sign-preview]').hidden = true;
      item.querySelector('[data-sign-analysis-status]').textContent = 'เลือกรูปแล้วกดวิเคราะห์ หรือกรอกข้อมูลเอง';
      list.append(item);
      renumber();
      refreshEstimate();
    });
    list.addEventListener('click', async event => {
      const remove = event.target.closest('[data-remove-tax-sign]');
      if (remove) {
        if (list.querySelectorAll('[data-tax-sign-item]').length === 1) return;
        remove.closest('[data-tax-sign-item]').remove();
        renumber();
        refreshEstimate();
        return;
      }
      const button = event.target.closest('[data-analyze-tax-sign]');
      if (!button) return;
      const item = button.closest('[data-tax-sign-item]');
      const photo = item.querySelector('[data-sign-photo]')?.files[0];
      const status = item.querySelector('[data-sign-analysis-status]');
      if (!photo) { status.textContent = 'กรุณาเลือกรูปป้ายก่อนวิเคราะห์'; return; }
      const body = new FormData();
      body.append('photo', photo);
      button.disabled = true;
      status.textContent = 'กำลังวิเคราะห์รูปป้าย…';
      try {
        const response = await fetch(button.dataset.url, { method: 'POST', headers: { 'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content || '' }, body });
        const result = await response.json();
        if (!response.ok) throw new Error(result.error || 'วิเคราะห์รูปไม่สำเร็จ');
        item.querySelector('[data-sign-kind]').value = result.kind;
        if (result.width_cm) item.querySelector('[data-sign-width]').value = result.width_cm;
        if (result.height_cm) item.querySelector('[data-sign-height]').value = result.height_cm;
        refreshEstimate();
        status.textContent = result.width_cm && result.height_cm ? 'AI เติมข้อมูลเบื้องต้นแล้ว กรุณาตรวจสอบขนาดจริง' : 'AI ระบุประเภทแล้ว กรุณาวัดและกรอกขนาดจริงของป้าย';
      } catch (error) { status.textContent = error.message; }
      finally { button.disabled = false; }
    });
    list.addEventListener('change', event => {
      if (!event.target.matches('[data-sign-photo]')) return;
      const preview = event.target.closest('[data-tax-sign-item]').querySelector('[data-sign-preview]');
      if (preview.dataset.objectUrl) URL.revokeObjectURL(preview.dataset.objectUrl);
      const file = event.target.files[0];
      preview.hidden = !file;
      if (file) { preview.src = URL.createObjectURL(file); preview.dataset.objectUrl = preview.src; }
      else preview.removeAttribute('src');
    });
    refreshEstimate();
  }

  function initTaxAddress(form) {
    const address = form.querySelector('[data-tax-address]');
    const lat = form.querySelector('#tax_record_latitude');
    const lon = form.querySelector('#tax_record_longitude');
    const status = form.querySelector('[data-tax-address-status]');
    if (!address || !lat || !lon) return;
    let timer;
    let lastPoint = `${lat.value},${lon.value}`;
    [lat, lon].forEach(input => input.addEventListener('input', () => {
      clearTimeout(timer);
      const point = `${lat.value},${lon.value}`;
      if (!lat.value || !lon.value || point === lastPoint) return;
      lastPoint = point;
      timer = setTimeout(async () => {
        try {
          const response = await fetch(`/api/reverse_geocode?lat=${encodeURIComponent(lat.value)}&lon=${encodeURIComponent(lon.value)}`);
          if (!response.ok) return;
          const result = await response.json();
          if (result.address) { address.value = result.address; status.textContent = 'เติมที่อยู่จากตำแหน่งที่ปักหมุดแล้ว'; }
        } catch (_) { status.textContent = 'ไม่พบที่อยู่อัตโนมัติ กรุณากรอกด้วยตนเอง'; }
      }, 350);
    }));
    address.addEventListener('change', async () => {
      if (!address.value.trim() || !window.SmartTambonLocation) return;
      status.textContent = 'กำลังค้นหาตำแหน่งจากที่อยู่…';
      try {
        const results = await window.SmartTambonLocation.search(address.value.trim());
        if (!results.length) { status.textContent = 'ไม่พบตำแหน่ง กรุณาปักหมุดบนแผนที่'; return; }
        lat.value = results[0].lat;
        lon.value = results[0].lon;
        lastPoint = `${lat.value},${lon.value}`;
        lat.dispatchEvent(new Event('change', { bubbles: true }));
        lon.dispatchEvent(new Event('change', { bubbles: true }));
        status.textContent = 'ปักหมุดจากที่อยู่แล้ว กรุณาตรวจสอบตำแหน่งบนแผนที่';
      } catch (_) { status.textContent = 'ค้นหาตำแหน่งไม่สำเร็จ กรุณาปักหมุดด้วยตนเอง'; }
    });
  }

  async function initPublic(page) {
    const status = page.querySelector('[data-tax-line-status]');
    const token = page.querySelector('[data-tax-line-token]');
    const submit = page.querySelector('[data-tax-submit]');
    if (!status || !token || !submit) return;
    try {
      if (!window.liff) throw new Error('ไม่พบ LINE LIFF');
      await window.liff.init({ liffId: page.dataset.liffId });
      if (!window.liff.isLoggedIn()) { window.liff.login(); return; }
      token.value = window.liff.getIDToken() || '';
      if (!token.value) throw new Error('ไม่สามารถยืนยันตัวตน LINE');
      status.textContent = 'ยืนยันบัญชี LINE แล้ว สามารถส่งข้อมูลได้';
      submit.disabled = false;
    } catch (error) {
      status.textContent = `${error.message} กรุณาเปิดแบบฟอร์มผ่าน LINE อีกครั้ง`;
    }
    page.querySelector('[data-tax-geolocate]')?.addEventListener('click', () => {
      navigator.geolocation?.getCurrentPosition(position => {
        page.querySelector('[name="tax_record[latitude]"]').value = position.coords.latitude;
        page.querySelector('[name="tax_record[longitude]"]').value = position.coords.longitude;
      });
    });
  }

  function initMap(element) {
    if (!window.ol) { setTimeout(() => initMap(element), 200); return; }
    const points = JSON.parse(document.getElementById('tax-map-points')?.textContent || '[]');
    const boundary = JSON.parse(document.getElementById('tax-map-boundary')?.textContent || 'null');
    const features = points.map(point => {
      const feature = new ol.Feature({ geometry: new ol.geom.Point(ol.proj.fromLonLat([point.lon, point.lat])), point });
      feature.setStyle(new ol.style.Style({ image: new ol.style.Circle({ radius: 8, fill: new ol.style.Fill({ color: point.status === 'เกินกำหนด' ? '#c24b2a' : point.status === 'ชำระครบ' ? '#2c8451' : '#d69b27' }), stroke: new ol.style.Stroke({ color: '#fff', width: 2 }) }) }));
      return feature;
    });
    const maskSource = new ol.source.Vector();
    if (boundary?.geometry) {
      const area = new ol.format.GeoJSON().readFeature(boundary, { featureProjection: 'EPSG:3857' });
      area.setStyle(new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#28734c', width: 3 }), fill: new ol.style.Fill({ color: 'rgba(0, 0, 0, 0)' }) }));
      features.unshift(area);
      const geometry = area.getGeometry();
      const rings = geometry.getType() === 'Polygon' ? [geometry.getCoordinates()[0]] :
        geometry.getType() === 'MultiPolygon' ? geometry.getCoordinates().map(polygon => polygon[0]) : [];
      const world = 20037508.34;
      if (rings.length) maskSource.addFeature(new ol.Feature(new ol.geom.Polygon([
        [[-world, -world], [world, -world], [world, world], [-world, world], [-world, -world]], ...rings
      ])));
    }
    const source = new ol.source.Vector({ features });
    const map = new ol.Map({ target: element, layers: [
      new ol.layer.Tile({ source: new ol.source.OSM() }),
      new ol.layer.Vector({ source: maskSource, style: new ol.style.Style({ fill: new ol.style.Fill({ color: 'rgba(44, 57, 48, 0.58)' }) }) }),
      new ol.layer.Vector({ source })
    ], view: new ol.View({ center: ol.proj.fromLonLat([100.5, 13.7]), zoom: 6 }) });
    if (features.length) map.getView().fit(source.getExtent(), { padding: [35, 35, 35, 35], maxZoom: 15, duration: 0 });
    map.on('singleclick', event => {
      const feature = map.forEachFeatureAtPixel(event.pixel, item => item);
      if (feature?.get('point')) {
        const url = feature.get('point').url;
        if (document.querySelector('[data-tax-detail-dialog]')) document.dispatchEvent(new CustomEvent('tax:open-detail', { detail: { url } }));
        else window.location.href = url;
      }
    });
  }

  function initScheduleDialog() {
    const dialog = document.querySelector('[data-tax-schedule-dialog]');
    if (!dialog) return;
    const form = dialog.querySelector('[data-tax-schedule-form]');
    if (form?.dataset.scheduleExisting === 'true') {
      const original = JSON.parse(form.dataset.scheduleOriginal || '{}');
      const reason = form.querySelector('[data-tax-schedule-reason]');
      const reasonInput = reason?.querySelector('textarea');
      const dateInputs = [...form.querySelectorAll('input[type="date"]')];
      const refreshReason = () => {
        const changed = dateInputs.some(input => {
          const field = input.name.match(/\[([^\]]+)\]$/)?.[1];
          return field && input.value !== (original[field] || '');
        });
        if (reason) reason.hidden = !changed;
        if (reasonInput) reasonInput.required = changed;
      };
      dateInputs.forEach(input => {
        input.addEventListener('input', refreshReason);
        input.addEventListener('change', refreshReason);
      });
      refreshReason();
    }
    const selectTab = name => {
      dialog.querySelectorAll('[data-tax-schedule-tab]').forEach(button => {
        button.classList.toggle('active', button.dataset.taxScheduleTab === name);
      });
      dialog.querySelectorAll('[data-tax-schedule-panel]').forEach(panel => {
        panel.hidden = panel.dataset.taxSchedulePanel !== name;
      });
    };
    document.querySelectorAll('[data-tax-schedule-open]').forEach(button => {
      button.addEventListener('click', () => {
        selectTab(button.dataset.taxScheduleOpen);
        dialog.showModal();
      });
    });
    dialog.querySelectorAll('[data-tax-schedule-tab]').forEach(button => {
      button.addEventListener('click', () => selectTab(button.dataset.taxScheduleTab));
    });
    dialog.querySelectorAll('[data-tax-schedule-close]').forEach(button => {
      button.addEventListener('click', () => dialog.close());
    });
    dialog.addEventListener('click', event => {
      if (event.target === dialog) dialog.close();
    });
    if (dialog.dataset.autoOpen === 'true') {
      selectTab('edit');
      dialog.showModal();
    }
  }

  function initEntryDialog() {
    const dialog = document.querySelector('[data-tax-entry-dialog]');
    if (!dialog) return;
    const open = () => {
      dialog.showModal();
      requestAnimationFrame(() => dialog.querySelector('[data-location-picker]')?.smartTambonMap?.updateSize());
    };
    document.querySelector('[data-tax-entry-open]')?.addEventListener('click', open);
    dialog.querySelectorAll('[data-tax-entry-close]').forEach(button => button.addEventListener('click', () => dialog.close()));
    dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
    if (dialog.dataset.autoOpen === 'true') open();
  }

  function initDetailDialog() {
    const dialog = document.querySelector('[data-tax-detail-dialog]');
    if (!dialog) return;
    const content = dialog.querySelector('[data-tax-detail-content]');
    let requestId = 0;
    const open = async url => {
      const currentRequest = ++requestId;
      content.innerHTML = '<p class="tax-detail-loading">กำลังโหลดรายละเอียด...</p>';
      if (!dialog.open) dialog.showModal();
      try {
        const response = await fetch(url, { credentials: 'same-origin', headers: { Accept: 'text/html' } });
        if (!response.ok || response.redirected) throw new Error('Unable to load tax details');
        const page = new DOMParser().parseFromString(await response.text(), 'text/html');
        const details = page.querySelector('.tax-page');
        if (!details) throw new Error('Tax details not found');
        if (currentRequest !== requestId) return;
        details.querySelector('.tax-form-actions a[href]')?.remove();
        content.replaceChildren(details);
        dialog.scrollTop = 0;
      } catch (_) {
        if (currentRequest === requestId) content.innerHTML = '<p class="tax-message error">โหลดรายละเอียดไม่สำเร็จ กรุณาลองอีกครั้ง</p>';
      }
    };
    document.querySelectorAll('[data-tax-detail-open]').forEach(link => link.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
      event.preventDefault();
      open(link.href);
    }));
    document.addEventListener('tax:open-detail', event => open(event.detail.url));
    dialog.querySelector('[data-tax-detail-close]').addEventListener('click', () => dialog.close());
    dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
  }

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('.tax-form').forEach(form => { initTaxFields(form); initSignItems(form); initTaxAddress(form); });
    document.querySelectorAll('[data-public-tax]').forEach(initPublic);
    document.querySelectorAll('[data-tax-map]').forEach(initMap);
    initScheduleDialog();
    initEntryDialog();
    initDetailDialog();
  });
})();
