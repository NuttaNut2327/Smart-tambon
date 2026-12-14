(() => {
  function initTaxFields(root) {
    const type = root.querySelector('[data-tax-type]');
    if (!type) return;
    const refresh = () => root.querySelectorAll('[data-tax-fields]').forEach(section => {
      const shown = section.dataset.taxFields === type.value;
      section.hidden = !shown;
      section.querySelectorAll('input,select').forEach(input => { input.disabled = !shown; });
    });
    type.addEventListener('change', refresh);
    refresh();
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
    if (boundary?.geometry) {
      const area = new ol.format.GeoJSON().readFeature(boundary, { featureProjection: 'EPSG:3857' });
      area.setStyle(new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#28734c', width: 3 }), fill: new ol.style.Fill({ color: '#45996a22' }) }));
      features.unshift(area);
    }
    const source = new ol.source.Vector({ features });
    const map = new ol.Map({ target: element, layers: [new ol.layer.Tile({ source: new ol.source.OSM() }), new ol.layer.Vector({ source })], view: new ol.View({ center: ol.proj.fromLonLat([100.5, 13.7]), zoom: 6 }) });
    if (features.length) map.getView().fit(source.getExtent(), { padding: [35, 35, 35, 35], maxZoom: 15, duration: 0 });
    map.on('singleclick', event => {
      const feature = map.forEachFeatureAtPixel(event.pixel, item => item);
      if (feature?.get('point')) window.location.href = feature.get('point').url;
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('.tax-form').forEach(initTaxFields);
    document.querySelectorAll('[data-public-tax]').forEach(initPublic);
    document.querySelectorAll('[data-tax-map]').forEach(initMap);
  });
})();
