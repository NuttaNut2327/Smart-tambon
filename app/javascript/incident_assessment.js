document.addEventListener("DOMContentLoaded", () => {
  const detailMapElement = document.querySelector("[data-contingency-detail-map]");
  if (detailMapElement && window.ol) {
    const parseGeoJSON = (selector) => {
      try { return JSON.parse(document.querySelector(selector)?.textContent || "null"); }
      catch (_error) { return null; }
    };
    const format = new ol.format.GeoJSON();
    const assessedData = parseGeoJSON("[data-contingency-geometry]");
    const boundaryData = parseGeoJSON("[data-contingency-boundary]");
    const assessedFeatures = assessedData ? format.readFeatures(assessedData, { featureProjection: "EPSG:3857" }) : [];
    const boundaryFeatures = boundaryData ? format.readFeatures(boundaryData, { featureProjection: "EPSG:3857" }) : [];
    const boundarySource = new ol.source.Vector({ features: boundaryFeatures });
    const assessedSource = new ol.source.Vector({ features: assessedFeatures });
    const map = new ol.Map({
      target: detailMapElement,
      layers: [
        new ol.layer.Tile({ source: new ol.source.OSM() }),
        new ol.layer.Vector({ source: boundarySource, style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: "#5f9279", width: 3 }), fill: new ol.style.Fill({ color: "rgba(95,146,121,.06)" }) }) }),
        new ol.layer.Vector({ source: assessedSource, style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: "#b96132", width: 4, lineDash: [10, 6] }), fill: new ol.style.Fill({ color: "rgba(185,97,50,.2)" }) }) })
      ],
      view: new ol.View({ center: ol.proj.fromLonLat([100.5, 13.7]), zoom: 10, minZoom: 5, maxZoom: 18 }),
      controls: []
    });
    const focusSource = assessedFeatures.length ? assessedSource : boundarySource;
    if (focusSource.getFeatures().length) map.getView().fit(focusSource.getExtent(), { padding: [45, 45, 45, 45], maxZoom: 15, duration: 0 });
    window.setTimeout(() => map.updateSize(), 0);
  }
  const page = document.querySelector("[data-incident-assessment]");
  const mapElement = page?.querySelector("[data-assessment-map]");
  if (!page || !mapElement || !window.ol) return;

  const escapeHtml = (value) => String(value ?? "").replace(/[&<>'"]/g, (character) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;" })[character]);
  const boundarySource = new ol.source.Vector();
  const villageBoundarySource = new ol.source.Vector();
  const maskSource = new ol.source.Vector();
  const placesSource = new ol.source.Vector();
  const waterSource = new ol.source.Vector();
  const selectionSource = new ol.source.Vector();
  const simulationPointSource = new ol.source.Vector();
  const simulationGridSource = new ol.source.Vector();
  const isCityMap = page.dataset.cityMap === "true";
  const isPlanningMode = page.dataset.planningMode === "true";
  const savedLayerChoices = (() => {
    try { return JSON.parse(page.querySelector("[data-map-layer-preferences]")?.textContent || "{}"); }
    catch (_error) { return {}; }
  })();
  if (isCityMap && !isPlanningMode) {
    page.querySelector("[data-layer-panel]")?.querySelectorAll('input[type="checkbox"]').forEach((input) => {
      const key = input.dataset.layerToggle ? `layer:${input.dataset.layerToggle}`
        : input.dataset.cityDatasetToggle ? `dataset:${input.dataset.cityDatasetToggle}`
        : input.dataset.cityIncidentStatus ? `incident-status:${input.dataset.cityIncidentStatus}`
        : input.dataset.cityIncidentToggle ? `incident-source:${input.dataset.cityIncidentToggle}` : null;
      if (key && Object.prototype.hasOwnProperty.call(savedLayerChoices, key)) input.checked = savedLayerChoices[key] === true;
    });
  }
  const embeddedBoundaryData = (() => {
    try {
      const value = page.querySelector("[data-assessment-boundary]")?.textContent?.trim();
      return value && value !== "null" ? JSON.parse(value) : null;
    } catch (_error) { return null; }
  })();
  const embeddedBoundaryFeature = embeddedBoundaryData
    ? new ol.format.GeoJSON().readFeature(embeddedBoundaryData, { featureProjection: "EPSG:3857" })
    : null;
  const embeddedBoundaryGeometry = embeddedBoundaryFeature?.getGeometry() || null;
  if (embeddedBoundaryFeature && embeddedBoundaryGeometry) {
    boundarySource.addFeature(embeddedBoundaryFeature);
    const worldMask = ol.geom.Polygon.fromExtent(ol.proj.get("EPSG:3857").getExtent());
    const managedPolygons = embeddedBoundaryGeometry.getType() === "Polygon" ? [embeddedBoundaryGeometry] : embeddedBoundaryGeometry.getPolygons();
    managedPolygons.forEach((polygon) => worldMask.appendLinearRing(new ol.geom.LinearRing(polygon.getCoordinates()[0])));
    maskSource.addFeature(new ol.Feature(worldMask));
  }
  let latestAssessmentEntries = [];
  let latestGeometryJSON = null;
  let assessmentCalculationId = 0;
  let cityIncidents = (() => {
    try { return JSON.parse(page.querySelector("[data-city-incidents]")?.textContent || "[]"); }
    catch (_error) { return []; }
  })();
  const incidentSourceNames = [...new Set(cityIncidents.map((incident) => incident.source || "ไม่ระบุแหล่งที่มา"))];
  const hiddenIncidentSources = new Set();
  page.querySelectorAll("[data-city-incident-toggle]").forEach((input) => {
    if (!input.checked) hiddenIncidentSources.add(input.dataset.cityIncidentToggle);
  });
  const placeConfig = {
    government: { color: "#2563a6", icon: "account_balance" }, education: { color: "#d49a18", icon: "school" },
    health: { color: "#d6455d", icon: "heart_plus" }, culture: { color: "#7b57a6", icon: "folded_hands" },
    tourism: { color: "#e06b2d", icon: "star" }, transport: { color: "#168b8b", icon: "directions_car" },
    service: { color: "#a34f85", icon: "local_mall" }, emergency: { color: "#b4232f", icon: "emergency_home" }
  };
  const inactivePlaceColor = "#8a918e";
  const placeMarkerIcon = (color) => {
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="44" viewBox="0 0 42 52"><path d="M21 1C10 1 2 9.5 2 20c0 14.2 19 30.4 19 30.4S40 34.2 40 20C40 9.5 32 1 21 1z" fill="${color}" stroke="#fff" stroke-width="3"/></svg>`;
    return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  };
  const reportedIncidentMarkerIcon = () => {
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="36" height="44" viewBox="0 0 42 52"><path d="M21 1C10 1 2 9.5 2 20c0 14.2 19 30.4 19 30.4S40 34.2 40 20C40 9.5 32 1 21 1z" fill="#b94050" stroke="#a97924" stroke-width="3"/></svg>';
    return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  };
  const datasetColors = { agencies: "#527f9d", resources: "#438a61", workforce: "#567f6d", teams: "#b96132", consumables: "#438a61", population: "#806f5f", custom: "#795f94" };
  const datasetIcons = { agencies: "account_balance", resources: "construction", workforce: "person", teams: "groups", consumables: "inventory_2", population: "home", custom: "location_on" };
  const importedDatasetLayers = new Map([...page.querySelectorAll("[data-city-dataset-toggle]")].map((input) => {
    const source = new ol.source.Vector();
    const color = datasetColors[input.dataset.datasetType] || "#795f94";
    const icon = datasetIcons[input.dataset.datasetType] || "location_on";
    const layer = new ol.layer.Vector({ source, zIndex: 17, style: (feature) => {
      const geometryType = feature.getGeometry()?.getType();
      const highlighted = !lastAssessmentGeometry || geometryType !== "Point" || lastAssessmentGeometry.intersectsCoordinate(feature.getGeometry().getCoordinates());
      const displayColor = highlighted ? color : inactivePlaceColor;
      if (geometryType === "Polygon" || geometryType === "MultiPolygon") return new ol.style.Style({ stroke: new ol.style.Stroke({ color: displayColor, width: 2.5 }), fill: new ol.style.Fill({ color: `${displayColor}22` }) });
      return new ol.style.Style({
        image: new ol.style.Icon({ src: placeMarkerIcon(displayColor), anchor: [0.5, 1], anchorXUnits: "fraction", anchorYUnits: "fraction" }),
        text: new ol.style.Text({ text: icon, font: '18px "Material Symbols Outlined"', fill: new ol.style.Fill({ color: "#fff" }), offsetY: -25 })
      });
    } });
    layer.setVisible(input.checked);
    return [input.dataset.cityDatasetToggle, { input, source, layer, color }];
  }));
  const placeStyleCache = {};
  const visiblePlaceCategories = new Set(Object.keys(placeConfig));
  const cityPlaceStyle = (category, highlighted) => {
    if (!visiblePlaceCategories.has(category)) return null;
    const config = placeConfig[category] || placeConfig.service;
    const key = `${category}:${highlighted}`;
    const displayColor = highlighted ? config.color : inactivePlaceColor;
    if (!placeStyleCache[key]) placeStyleCache[key] = new ol.style.Style({
      image: new ol.style.Icon({ src: placeMarkerIcon(displayColor), anchor: [0.5, 1], anchorXUnits: "fraction", anchorYUnits: "fraction" }),
      text: new ol.style.Text({ text: config.icon, font: '20px "Material Symbols Outlined"', fill: new ol.style.Fill({ color: "#fff" }), offsetY: -25 })
    });
    return placeStyleCache[key];
  };
  const boundaryLayer = new ol.layer.Vector({ source: boundarySource, style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: "#5f9279", width: 3 }), fill: new ol.style.Fill({ color: "rgba(0,0,0,0)" }) }) });
  const villageBoundaryLayer = new ol.layer.Vector({ source: villageBoundarySource, style: (feature) => new ol.style.Style({
    stroke: new ol.style.Stroke({ color: "#355f7a", width: 2.5 }),
    fill: new ol.style.Fill({ color: "rgba(86,127,109,0)" }),
    text: new ol.style.Text({ text: feature.get("village_name") || `หมู่ ${feature.get("village_number") || ""}`, font: '600 11px "Google Sans",sans-serif', fill: new ol.style.Fill({ color: "#674427" }), stroke: new ol.style.Stroke({ color: "#fff", width: 3 }), overflow: true })
  }) });
  const maskLayer = new ol.layer.Vector({ source: maskSource, style: new ol.style.Style({ fill: new ol.style.Fill({ color: "rgba(44,57,48,.55)" }) }) });
  const placesLayer = new ol.layer.Vector({ source: placesSource, declutter: true, style: (feature) => {
    const selectedGeometry = lastAssessmentGeometry;
    const highlighted = !selectedGeometry || selectedGeometry.intersectsCoordinate(feature.getGeometry().getCoordinates());
    return cityPlaceStyle(feature.get("category"), highlighted);
  } });
  const waterLayer = new ol.layer.Vector({ source: waterSource, style: new ol.style.Style({ image: new ol.style.Circle({ radius: 6, fill: new ol.style.Fill({ color: "#438f86" }), stroke: new ol.style.Stroke({ color: "#fff", width: 2 }) }) }) });
  const selectionLayer = new ol.layer.Vector({ source: selectionSource, style: new ol.style.Style({ stroke: new ol.style.Stroke({ color: "#b96132", width: 3, lineDash: [8, 5] }), fill: new ol.style.Fill({ color: "rgba(185,97,50,.18)" }) }) });
  const simulationGridLayer = new ol.layer.Vector({ source: simulationGridSource, zIndex: 18, style: (feature) => {
    const severity = Number(feature.get("severity") || 1);
    const colors = severity >= .67 ? ["#b7474d", "rgba(183,71,77,.58)"] : severity >= .34 ? ["#a97924", "rgba(169,121,36,.5)"] : ["#567f6d", "rgba(86,127,109,.42)"];
    return new ol.style.Style({ stroke: new ol.style.Stroke({ color: colors[0], width: 1 }), fill: new ol.style.Fill({ color: colors[1] }) });
  } });
  const simulationPointSvg = '<svg xmlns="http://www.w3.org/2000/svg" width="46" height="58" viewBox="0 0 46 58"><defs><filter id="s" x="-60%" y="-40%" width="220%" height="220%"><feDropShadow dx="0" dy="3" stdDeviation="3" flood-color="#173d29" flood-opacity=".55"/></filter></defs><circle cx="23" cy="22" r="21" fill="#2e8b57" opacity=".22"/><path d="M23 55S5 38.5 5 22a18 18 0 1 1 36 0c0 16.5-18 33-18 33Z" fill="#2e8b57" stroke="#fff" stroke-width="3" filter="url(#s)"/><circle cx="23" cy="22" r="7" fill="#fff"/></svg>';
  const simulationPointLayer = new ol.layer.Vector({ source: simulationPointSource, zIndex: 28, style: new ol.style.Style({ image: new ol.style.Icon({ src: `data:image/svg+xml;charset=UTF-8,${encodeURIComponent(simulationPointSvg)}`, anchor: [0.5, 1], scale: 0.9 }) }) });
  const parseOptionalCoordinate = (value) => {
    if (value === undefined || value === null || String(value).trim() === "") return null;
    const coordinate = Number(value);
    return Number.isFinite(coordinate) ? coordinate : null;
  };
  const longitude = parseOptionalCoordinate(mapElement.dataset.incidentLongitude);
  const latitude = parseOptionalCoordinate(mapElement.dataset.incidentLatitude);
  const hasIncidentCoordinates = longitude !== null && latitude !== null;
  const initialExtent = (mapElement.dataset.initialExtent || "").split(",").map(parseFloat);
  const incidentMarkerSvg = '<svg xmlns="http://www.w3.org/2000/svg" width="56" height="70" viewBox="-7 -7 56 70"><defs><filter id="shadow" x="-60%" y="-50%" width="220%" height="230%"><feDropShadow dx="0" dy="4" stdDeviation="3.5" flood-color="#923a4d" flood-opacity=".5"/></filter></defs><circle cx="21" cy="21" r="25" fill="#a97924" opacity=".24"/><path fill="#b94050" stroke="#fff" stroke-width="6" stroke-linejoin="round" filter="url(#shadow)" d="M21 1.5C10.2 1.5 1.5 10.2 1.5 21c0 15.2 19.5 31.5 19.5 31.5S40.5 36.2 40.5 21C40.5 10.2 31.8 1.5 21 1.5z"/><path fill="#b94050" stroke="#a97924" stroke-width="2.5" stroke-linejoin="round" d="M21 1.5C10.2 1.5 1.5 10.2 1.5 21c0 15.2 19.5 31.5 19.5 31.5S40.5 36.2 40.5 21C40.5 10.2 31.8 1.5 21 1.5z"/><path fill="#ffffff" stroke="#ffffff" stroke-width="18" stroke-linejoin="round" transform="translate(10 33) scale(.023)" d="M720-440v-80h160v80H720Zm48 280-128-96 48-64 128 96-48 64Zm-80-480-48-64 128-96 48 64-128 96ZM200-200v-160h-40q-33 0-56.5-23.5T80-440v-80q0-33 23.5-56.5T160-600h160l200-120v480L320-360h-40v160h-80Zm240-182v-196l-98 58H160v80h182l98 58Zm120 36v-268q27 24 43.5 58.5T620-480q0 41-16.5 75.5T560-346ZM300-480Z"/></svg>';
  const incidentMarkerUrl = `data:image/svg+xml;charset=UTF-8,${encodeURIComponent(incidentMarkerSvg)}`;
  const incidentSource = new ol.source.Vector();
  if (hasIncidentCoordinates) incidentSource.addFeature(new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([longitude, latitude]))));
  const incidentLayer = new ol.layer.Vector({ source: incidentSource, zIndex: 30, style: new ol.style.Style({ image: new ol.style.Icon({ src: incidentMarkerUrl, anchor: [0.5, 1], scale: 1 }) }) });
  // Reported incidents: one layer coloured by status. New reports (pending, last 24 h, or arrived while the page is
  // open) get a halo and a "ใหม่" badge; the incident opened from the incidents page is always shown and enlarged.
  const incidentStatusConfig = {
    pending: { label: "รอรับเรื่อง", color: "#c0392b", icon: "campaign" },
    in_progress: { label: "กำลังดำเนินการ", color: "#d08a1f", icon: "construction" },
    completed: { label: "เสร็จสิ้น", color: "#4f8a63", icon: "check_circle" }
  };
  const incidentStatusKey = (status) => (status === "assessing" ? "in_progress" : (incidentStatusConfig[status] ? status : "pending"));
  const statusInputs = [...page.querySelectorAll("[data-city-incident-status]")];
  const visibleIncidentStatuses = new Set(statusInputs.length ? statusInputs.filter((input) => input.checked).map((input) => input.dataset.cityIncidentStatus) : Object.keys(incidentStatusConfig));
  const freshIncidentIds = new Set();
  let focusedIncidentId = "";
  const isIncidentNew = (incident) => freshIncidentIds.has(incident.id) ||
    (incidentStatusKey(incident.status) === "pending" && incident.created_at && Date.now() - Date.parse(incident.created_at) < 24 * 3600 * 1000);
  const isIncidentShown = (incident) => incident.id === focusedIncidentId ||
    (visibleIncidentStatuses.has(incidentStatusKey(incident.status)) && !hiddenIncidentSources.has(incident.source || "ไม่ระบุแหล่งที่มา"));
  const incidentPinIcon = (color) => {
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="44" viewBox="0 0 42 52"><path d="M21 1C10 1 2 9.5 2 20c0 14.2 19 30.4 19 30.4S40 34.2 40 20C40 9.5 32 1 21 1z" fill="${color}" stroke="#fff" stroke-width="3"/></svg>`;
    return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  };
  const incidentStyleCache = {};
  const cityIncidentStyle = (feature) => {
    const incident = feature.get("cityIncident");
    if (!incident || !isIncidentShown(incident)) return null;
    const status = incidentStatusKey(incident.status);
    const fresh = isIncidentNew(incident);
    const focused = incident.id === focusedIncidentId;
    const key = `${status}:${fresh}:${focused}`;
    if (incidentStyleCache[key]) return incidentStyleCache[key];
    const { color, icon } = incidentStatusConfig[status];
    const scale = focused ? 1.15 : 0.9;
    const styles = [];
    if (fresh || focused) styles.push(new ol.style.Style({ image: new ol.style.Circle({ radius: focused ? 24 : 18, displacement: [0, 22 * scale], fill: new ol.style.Fill({ color: `${color}33` }), stroke: new ol.style.Stroke({ color, width: 2 }) }) }));
    styles.push(new ol.style.Style({
      image: new ol.style.Icon({ src: incidentPinIcon(color), anchor: [0.5, 1], scale }),
      text: new ol.style.Text({ text: icon, font: `${Math.round(18 * scale / 0.9)}px "Material Symbols Outlined"`, fill: new ol.style.Fill({ color: "#fff" }), offsetY: -25 * scale })
    }));
    if (fresh) styles.push(new ol.style.Style({ text: new ol.style.Text({ text: "ใหม่", font: '700 10px "Google Sans", sans-serif', fill: new ol.style.Fill({ color: "#fff" }), backgroundFill: new ol.style.Fill({ color: "#c0392b" }), padding: [1, 4, 1, 4], offsetX: 16, offsetY: -44 * scale }) }));
    styles.forEach((style) => style.setZIndex(focused ? 3 : fresh ? 2 : 1));
    return (incidentStyleCache[key] = styles);
  };
  const cityIncidentSource = new ol.source.Vector();
  const cityIncidentLayer = new ol.layer.Vector({ source: cityIncidentSource, zIndex: 27, style: cityIncidentStyle });
  const cctvSource = new ol.source.Vector();
  const activitySource = new ol.source.Vector();
  const activityLayer = new ol.layer.Vector({ source: activitySource, zIndex: 26, style: (feature) => window.SmartTambonActivities?.markerStyle(feature.get("activity"), () => activityLayer.changed()) });
  const cropPlotSource = new ol.source.Vector();
  const cropPlotLayer = new ol.layer.Vector({ source: cropPlotSource, zIndex: 18, visible: page.querySelector('[data-layer-toggle="crop-plots"]')?.checked === true, style: new ol.style.Style({
    stroke: new ol.style.Stroke({ color: "#168a45", width: 2.5 }),
    fill: new ol.style.Fill({ color: "rgba(22,138,69,.20)" })
  }) });
  const cropImpactSource = new ol.source.Vector();
  const cropImpactLayer = new ol.layer.Vector({ source: cropImpactSource, zIndex: 20, style: new ol.style.Style({
    stroke: new ol.style.Stroke({ color: "#e14b2d", width: 3 }),
    fill: new ol.style.Fill({ color: "rgba(225,75,45,.28)" })
  }) });
  const hotspotSource = new ol.source.Vector();
  const hotspotLayer = new ol.layer.Vector({ source: hotspotSource, zIndex: 24, style: (feature) => window.SmartTambonHotspots?.markerStyle(feature.get("fireHotspot")) });
  const cctvLayer = new ol.layer.Vector({ source: cctvSource, zIndex: 25, style: (feature) => window.SmartTambonCctv?.markerStyle(feature.get("cctvCamera")?.status) });
  const maptilerKey = page.closest(".shell")?.dataset.maptilerKey?.trim();
  const esriSatelliteUrl = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}";
  const maptilerSatelliteUrl = maptilerKey ? `https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key=${maptilerKey}` : null;
  const roadLayer = new ol.layer.Tile({ source: new ol.source.OSM() });
  const satelliteSource = new ol.source.XYZ({
    url: maptilerSatelliteUrl || esriSatelliteUrl,
    attributions: maptilerKey ? "© MapTiler © OpenStreetMap contributors" : "Tiles © Esri",
    maxZoom: maptilerKey ? 19 : 18,
    wrapX: false
  });
  let satelliteFallbackEnabled = false;
  satelliteSource.on("tileloaderror", () => {
    if (!maptilerSatelliteUrl || satelliteFallbackEnabled) return;
    satelliteFallbackEnabled = true;
    satelliteSource.setUrl(esriSatelliteUrl);
    satelliteSource.setAttributions("Tiles © Esri, Maxar, Earthstar Geographics");
  });
  const satelliteLayer = new ol.layer.Tile({ source: satelliteSource, visible: false });
  const initialMapCenter = hasIncidentCoordinates
    ? ol.proj.fromLonLat([longitude, latitude])
    : embeddedBoundaryGeometry
      ? ol.extent.getCenter(embeddedBoundaryGeometry.getExtent())
      : ol.proj.fromLonLat([100.5, 13.7]);
  const initialMapZoom = embeddedBoundaryGeometry ? Number(window.SMART_TAMBON_MAP_DEFAULTS?.area_zoom || 12) : 13;
  const managedViewExtent = embeddedBoundaryGeometry
    ? ol.extent.buffer(embeddedBoundaryGeometry.getExtent(), Math.max(ol.extent.getWidth(embeddedBoundaryGeometry.getExtent()), ol.extent.getHeight(embeddedBoundaryGeometry.getExtent())) * 0.2)
    : ol.proj.get("EPSG:3857").getExtent();
  const map = new ol.Map({ target: mapElement, layers: [roadLayer, satelliteLayer, maskLayer, boundaryLayer, villageBoundaryLayer, placesLayer, waterLayer, cropPlotLayer, cropImpactLayer, hotspotLayer, cctvLayer, activityLayer, ...importedDatasetLayers.values()].map((entry) => entry.layer || entry).concat([cityIncidentLayer, selectionLayer, simulationGridLayer, simulationPointLayer, incidentLayer]), view: new ol.View({ center: initialMapCenter, zoom: initialMapZoom, minZoom: 5, maxZoom: 18, extent: managedViewExtent }), controls: [] });
  window.smartCityAssessmentMap = map;
  let active2dBasemap = "road";
  const show2dBasemap = (mode = active2dBasemap) => {
    active2dBasemap = mode === "satellite" ? "satellite" : "road";
    mapWrap.classList.remove("is-3d");
    roadLayer.setVisible(active2dBasemap === "road");
    satelliteLayer.setVisible(active2dBasemap === "satellite");
    page.querySelectorAll("[data-basemap]").forEach((button) => button.classList.toggle("active", button.dataset.basemap === active2dBasemap));
    window.setTimeout(() => map.updateSize(), 0);
  };
  if (embeddedBoundaryGeometry) {
    map.getView().fit(embeddedBoundaryGeometry.getExtent(), { padding: [48, 48, 48, 48], maxZoom: 15, duration: 0 });
  } else if (!hasIncidentCoordinates && initialExtent.length === 4 && initialExtent.every(Number.isFinite)) {
    map.getView().fit(ol.proj.transformExtent(initialExtent, "EPSG:4326", "EPSG:3857"), { size: [mapElement.clientWidth || 800, mapElement.clientHeight || 600], padding: [30, 30, 30, 30], maxZoom: 15 });
  }
  const lazyLayerLoaders = {};
  const loadedLayers = new Set();
  const ensureLayerData = (key) => {
    if (loadedLayers.has(key) || !lazyLayerLoaders[key]) return;
    loadedLayers.add(key);
    lazyLayerLoaders[key]();
  };
  const layerToggledOn = (key) => page.querySelector(`[data-layer-toggle="${key}"]`)?.checked !== false;
  let accessBoundary = embeddedBoundaryGeometry;
  let accessAreaSqKm = 0;
  let draw;
  let areaMode = null;
  let areaAnchor = null;
  let areaLine = null;
  let areaPolygon = null;
  let pointClickKey = null;
  let selectedAreaSqKm = null;
  let lastAssessmentGeometry = null;
  let lastAnalysisGeometry = null;
  let lastSimulationGeometry = null;
  let simulationOrigin = null;
  let simulationRunId = 0;
  let assessmentMode = isPlanningMode ? "analysis" : isCityMap ? "map" : "analysis";
  page.classList.add(`mode-${assessmentMode}`);
  let accessBoundaryGeoJSON = embeddedBoundaryData;
  let cesiumViewer = null;
  let cesiumBoundary = null;
  let cesiumVillageBoundaries = null;
  let cesiumSelection = null;
  let cesiumCropImpact = null;
  let latestCropImpactRows = [];
  let cesiumPlaces = null;
  let cesiumWater = null;
  let cesiumIncidentDataSource = null;
  function syncCesiumIncidents() {
    if (!cesiumViewer || !window.Cesium) return;
    const Cesium = window.Cesium;
    if (!cesiumIncidentDataSource) {
      cesiumIncidentDataSource = new Cesium.CustomDataSource("reported-incidents");
      cesiumViewer.dataSources.add(cesiumIncidentDataSource);
    }
    cesiumIncidentDataSource.entities.removeAll();
    cityIncidents.forEach((reportedIncident) => {
      const entity = cesiumIncidentDataSource.entities.add({
        properties: { source: reportedIncident.source || "ไม่ระบุแหล่งที่มา" },
        position: Cesium.Cartesian3.fromDegrees(Number(reportedIncident.longitude), Number(reportedIncident.latitude), 4),
        billboard: { image: incidentPinIcon(incidentStatusConfig[incidentStatusKey(reportedIncident.status)].color), width: 36, height: 44, verticalOrigin: Cesium.VerticalOrigin.BOTTOM, heightReference: Cesium.HeightReference.RELATIVE_TO_GROUND, disableDepthTestDistance: Number.POSITIVE_INFINITY }
      });
      entity.cityIncident = reportedIncident;
      entity.show = isIncidentShown(reportedIncident);
    });
  }
  let placesPayload = [];
  let importedAgencyPlaces = [];
  let waterPayload = [];
  const refreshPlaceLayerStyles = () => {
    placesLayer.changed();
    importedDatasetLayers.forEach((entry) => entry.layer.changed());
  };

  const areaUnit = page.querySelector("[data-area-unit]");
  const areaResult = page.querySelector("[data-result-area]");
  const rulePicker = page.querySelector("[data-rule-picker]");
  const ruleSelect = page.querySelector("[data-rule-select]");
  const disasterTypeSelect = page.querySelector("[data-assessment-disaster-type]");
  const disasterType = () => disasterTypeSelect?.value || page.dataset.disasterType || "other";
  let analysisDisasterType = disasterType();
  const mapWrap = page.querySelector(".assessment-map-wrap");
  const cesiumElement = page.querySelector("[data-assessment-cesium]");
  const placeDetail = page.querySelector("[data-city-place-detail]");
  const placeCategoryLabels = { government: "สถานที่ราชการ", education: "การศึกษา", health: "สาธารณสุข", culture: "ศาสนาและวัฒนธรรม", tourism: "ท่องเที่ยว", transport: "คมนาคม", service: "ร้านค้าและบริการ", emergency: "ความปลอดภัยและฉุกเฉิน" };
  const renderAffectedPlaces = (geometry = lastAssessmentGeometry) => {
    const container = page.querySelector("[data-affected-places]"); const count = page.querySelector("[data-affected-place-count]");
    if (!container || !count) return;
    if (!geometry) { count.textContent = "0 แห่ง"; container.innerHTML = "<p>ยังไม่มีพื้นที่สำหรับตรวจสอบสถานที่</p>"; return; }
    const affected = [...placesPayload, ...importedAgencyPlaces].filter((place, index, allPlaces) => {
      const lon = Number(place.lon); const lat = Number(place.lat);
      const uniqueKey = `${String(place.name || "").trim().toLowerCase()}:${lon.toFixed(5)}:${lat.toFixed(5)}`;
      const firstIndex = allPlaces.findIndex((candidate) => `${String(candidate.name || "").trim().toLowerCase()}:${Number(candidate.lon).toFixed(5)}:${Number(candidate.lat).toFixed(5)}` === uniqueKey);
      return firstIndex === index && Number.isFinite(lon) && Number.isFinite(lat) && geometry.intersectsCoordinate(ol.proj.fromLonLat([lon, lat]));
    });
    count.textContent = `${affected.length.toLocaleString("th-TH")} แห่ง`;
    const grouped = Object.entries(placeCategoryLabels).map(([category, label]) => [category, label, affected.filter((place) => place.assessmentCategory === category)]).filter(([, , places]) => places.length);
    container.innerHTML = affected.length ? grouped.map(([category, label, places]) => `<details class="affected-place-group" open><summary><span class="material-symbols-outlined">${escapeHtml((placeConfig[category] || placeConfig.service).icon)}</span><b>${escapeHtml(label)}</b><small>${places.length.toLocaleString("th-TH")} แห่ง</small><i class="material-symbols-outlined">expand_more</i></summary><div>${places.map((place) => `<article><b>${escapeHtml(place.name || "ไม่ระบุชื่อสถานที่")}</b><small>${place.address ? escapeHtml(place.address) : "ไม่มีรายละเอียดที่อยู่"}</small></article>`).join("")}</div></details>`).join("") : "<p>ไม่พบสถานที่สำคัญในพื้นที่ที่ได้รับผลกระทบ</p>";
  };
  const showPlaceDetail = (place) => {
    if (!placeDetail || !place) return;
    const config = placeConfig[place.assessmentCategory] || placeConfig.service;
    placeDetail.querySelector("[data-place-detail-icon]").textContent = config.icon;
    placeDetail.querySelector("[data-place-detail-icon]").style.backgroundColor = config.color;
    placeDetail.querySelector("[data-place-detail-category]").textContent = placeCategoryLabels[place.assessmentCategory] || "สถานที่สำคัญ";
    placeDetail.querySelector("[data-place-detail-name]").textContent = place.name || "ไม่ระบุชื่อสถานที่";
    const address = placeDetail.querySelector("[data-place-detail-address]");
    address.textContent = place.address || ""; address.hidden = !place.address;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = place.tel ? `โทร. ${place.tel}` : ""; contact.hidden = !place.tel;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    link.removeAttribute("href"); link.textContent = ""; link.hidden = true;
    placeDetail.hidden = false;
  };
  const showIncidentDetail = (incident) => {
    if (!placeDetail || !incident) return;
    const statusInfo = incidentStatusConfig[incidentStatusKey(incident.status)];
    placeDetail.querySelector("[data-place-detail-icon]").textContent = statusInfo.icon;
    placeDetail.querySelector("[data-place-detail-icon]").style.backgroundColor = statusInfo.color;
    placeDetail.querySelector("[data-place-detail-category]").textContent = [incident.reference_code, statusInfo.label, `แจ้งเหตุโดย ${incident.source || "ไม่ระบุแหล่งที่มา"}`].filter(Boolean).join(" · ");
    placeDetail.querySelector("[data-place-detail-name]").textContent = incident.title || "เหตุการณ์";
    const severityLabels = { critical: "วิกฤต", very_urgent: "เร่งด่วนมาก", urgent: "เร่งด่วน", non_urgent: "ไม่เร่งด่วน", general: "ทั่วไป", waiting: "ไม่เร่งด่วน", watch: "เร่งด่วน" };
    const address = placeDetail.querySelector("[data-place-detail-address]");
    address.textContent = `ระดับความเร่งด่วน: ${severityLabels[incident.severity] || "ทั่วไป"}`; address.hidden = false;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = incident.description || "ไม่มีรายละเอียดเพิ่มเติม"; contact.hidden = false;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    if (incident.url) { link.href = incident.url; link.textContent = "เปิดรายการแจ้งเหตุ"; link.removeAttribute("target"); link.hidden = false; }
    else { link.removeAttribute("href"); link.textContent = ""; link.hidden = true; }
    placeDetail.hidden = false;
  };
  const showImportedDatasetDetail = (properties) => {
    if (!placeDetail || !properties) return;
    const dataType = properties.data_type || "custom";
    const titleKeys = { agencies: "agency_name", resources: "resource_name", workforce: "full_name", teams: "team_name", consumables: "name", population: "village_name" };
    const ignored = new Set(["data_type", "dataset_id", "dataset_name", "version"]);
    const titleKey = titleKeys[dataType];
    const title = properties[titleKey] || properties.name || properties.title || properties.dataset_name || "ข้อมูลบนแผนที่";
    const details = Object.entries(properties).filter(([key, value]) => !ignored.has(key) && key !== titleKey && value !== null && value !== "").slice(0, 3).map(([, value]) => value).join(" · ");
    placeDetail.querySelector("[data-place-detail-icon]").textContent = datasetIcons[dataType] || "location_on";
    placeDetail.querySelector("[data-place-detail-icon]").style.backgroundColor = datasetColors[dataType] || "#795f94";
    placeDetail.querySelector("[data-place-detail-category]").textContent = properties.dataset_name || "ชุดข้อมูลบนแผนที่";
    placeDetail.querySelector("[data-place-detail-name]").textContent = title;
    const address = placeDetail.querySelector("[data-place-detail-address]");
    address.textContent = properties.address || properties.location || details || ""; address.hidden = !address.textContent;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = properties.phone ? `โทร. ${properties.phone}` : ""; contact.hidden = !contact.textContent;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    link.removeAttribute("href"); link.textContent = ""; link.hidden = true;
    placeDetail.hidden = false;
  };
  const showCropPlotDetail = (plot) => {
    if (!placeDetail || !plot) return;
    const icon = placeDetail.querySelector("[data-place-detail-icon]");
    icon.textContent = "potted_plant";
    icon.style.backgroundColor = "#168a45";
    placeDetail.querySelector("[data-place-detail-category]").textContent = "พื้นที่เพาะปลูก";
    placeDetail.querySelector("[data-place-detail-name]").textContent = plot.code || "แปลงเพาะปลูก";
    const address = placeDetail.querySelector("[data-place-detail-address]");
    address.textContent = [plot.village, plot.area_rai != null ? `พื้นที่ ${Number(plot.area_rai).toLocaleString("th-TH", { maximumFractionDigits: 2 })} ไร่` : null].filter(Boolean).join(" · ");
    address.hidden = !address.textContent;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = plot.crop ? `พืชรอบล่าสุด: ${plot.crop}` : "";
    contact.hidden = !contact.textContent;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    link.href = `/crop_plots?plot_id=${encodeURIComponent(plot.id)}`;
    link.textContent = "ดูในทะเบียนเพาะปลูก";
    link.removeAttribute("target");
    link.hidden = false;
    placeDetail.hidden = false;
  };
  function updateIncidentStatusCounts() {
    const counts = {};
    cityIncidents.forEach((incident) => { const status = incidentStatusKey(incident.status); counts[status] = (counts[status] || 0) + 1; });
    page.querySelectorAll("[data-city-incident-status-count]").forEach((element) => { element.textContent = `(${counts[element.dataset.cityIncidentStatusCount] || 0})`; });
  }
  function renderCityIncidents() {
    cityIncidentSource.clear();
    cityIncidents.forEach((incident) => {
      const lon = Number(incident.longitude), lat = Number(incident.latitude);
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
      const feature = new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([lon, lat])));
      feature.set("cityIncident", incident);
      cityIncidentSource.addFeature(feature);
    });
    updateIncidentStatusCounts();
    syncCesiumIncidents();
  }
  function refreshIncidentVisibility() {
    cityIncidentLayer.changed();
    cesiumIncidentDataSource?.entities.values.forEach((entity) => { entity.show = isIncidentShown(entity.cityIncident); });
  }
  page.querySelectorAll("[data-city-incident-toggle]").forEach((input) => input.addEventListener("change", () => {
    if (input.checked) hiddenIncidentSources.delete(input.dataset.cityIncidentToggle); else hiddenIncidentSources.add(input.dataset.cityIncidentToggle);
    refreshIncidentVisibility();
  }));
  statusInputs.forEach((input) => input.addEventListener("change", () => {
    if (input.checked) visibleIncidentStatuses.add(input.dataset.cityIncidentStatus); else visibleIncidentStatuses.delete(input.dataset.cityIncidentStatus);
    refreshIncidentVisibility();
  }));
  renderCityIncidents();
  page.querySelectorAll("[data-city-dataset-toggle]").forEach((input) => input.addEventListener("change", () => {
    importedDatasetLayers.get(input.dataset.cityDatasetToggle)?.layer.setVisible(input.checked);
  }));
  const terrainHeights = async (x, y, level) => {
    try {
      const response = await fetch(`/api/terrain_tiles/${level}/${x}/${y}`);
      if (!response.ok) throw new Error("terrain unavailable");
      const image = await createImageBitmap(await response.blob());
      const canvas = document.createElement("canvas");
      canvas.width = 257; canvas.height = 257;
      const context = canvas.getContext("2d", { willReadFrequently: true });
      context.drawImage(image, 0, 0, 257, 257); image.close?.();
      const pixels = context.getImageData(0, 0, 257, 257).data;
      const heights = new Float32Array(257 * 257);
      for (let index = 0; index < heights.length; index += 1) {
        const offset = index * 4;
        heights[index] = pixels[offset] * 256 + pixels[offset + 1] + pixels[offset + 2] / 256 - 32768;
      }
      return heights;
    } catch (_) { return new Float32Array(257 * 257); }
  };
  const terrainTileCache = new Map();
  const terrainHeightAt = async (coordinate, level = 13) => {
    const [lon, lat] = ol.proj.toLonLat(coordinate);
    const count = 2 ** level;
    const tileX = (lon + 180) / 360 * count;
    const latitudeRadians = Math.max(-85.0511, Math.min(85.0511, lat)) * Math.PI / 180;
    const tileY = (1 - Math.log(Math.tan(latitudeRadians) + 1 / Math.cos(latitudeRadians)) / Math.PI) / 2 * count;
    const x = Math.floor(tileX); const y = Math.floor(tileY); const key = `${level}/${x}/${y}`;
    if (!terrainTileCache.has(key)) terrainTileCache.set(key, terrainHeights(x, y, level));
    const heights = await terrainTileCache.get(key);
    const pixelX = Math.max(0, Math.min(256, Math.round((tileX - x) * 256)));
    const pixelY = Math.max(0, Math.min(256, Math.round((tileY - y) * 256)));
    return heights[pixelY * 257 + pixelX];
  };
  const initializeCesium = async () => {
    if (cesiumViewer) return cesiumViewer;
    await window.loadCesium?.();
    if (!window.Cesium) throw new Error("ไม่สามารถโหลดแผนที่ 3D ได้");
    const Cesium = window.Cesium;
    const satelliteImagery = new Cesium.UrlTemplateImageryProvider({
      url: esriSatelliteUrl,
      credit: "Esri, Maxar, Earthstar Geographics",
      maximumLevel: 18
    });
    cesiumViewer = new Cesium.Viewer(cesiumElement, {
      terrainProvider: new Cesium.CustomHeightmapTerrainProvider({ width: 257, height: 257, tilingScheme: new Cesium.WebMercatorTilingScheme(), callback: terrainHeights }),
      baseLayer: new Cesium.ImageryLayer(satelliteImagery),
      animation: false, baseLayerPicker: false, fullscreenButton: false, geocoder: false, homeButton: true, infoBox: false, sceneModePicker: false, selectionIndicator: false, timeline: false, navigationHelpButton: false
    });
    cesiumViewer.scene.globe.depthTestAgainstTerrain = true;
    cesiumViewer.scene.verticalExaggeration = 2.5;
    cesiumViewer.scene.screenSpaceCameraController.enableCollisionDetection = true;
    cesiumViewer.scene.screenSpaceCameraController.minimumZoomDistance = 1_200;
    cesiumViewer.scene.screenSpaceCameraController.maximumZoomDistance = 4_000_000;
    cesiumViewer.scene.globe.baseColor = Cesium.Color.fromCssColorString("#d8cfbd");
    cesiumViewer.scene.backgroundColor = Cesium.Color.fromCssColorString("#d8cfbd");
    if (isCityMap) {
      const placeClickHandler = new Cesium.ScreenSpaceEventHandler(cesiumViewer.scene.canvas);
      placeClickHandler.setInputAction((movement) => {
        const picked = cesiumViewer.scene.pick(movement.position);
        if (picked?.id?.assessmentPlace) showPlaceDetail(picked.id.assessmentPlace);
        else if (picked?.id?.cityIncident) showIncidentDetail(picked.id.cityIncident);
        else if (placeDetail) placeDetail.hidden = true;
      }, Cesium.ScreenSpaceEventType.LEFT_CLICK);
    }
    if (accessBoundaryGeoJSON) {
      cesiumBoundary = await Cesium.GeoJsonDataSource.load(accessBoundaryGeoJSON, { clampToGround: true, stroke: Cesium.Color.fromCssColorString("#5f9279"), fill: Cesium.Color.TRANSPARENT, strokeWidth: 4 });
      cesiumViewer.dataSources.add(cesiumBoundary);
      const boundaryGeometry = accessBoundaryGeoJSON.type === "Feature" ? accessBoundaryGeoJSON.geometry : accessBoundaryGeoJSON;
      const boundaryPolygons = boundaryGeometry?.type === "Polygon" ? [boundaryGeometry.coordinates] : boundaryGeometry?.type === "MultiPolygon" ? boundaryGeometry.coordinates : [];
      boundaryPolygons.forEach((polygon) => polygon.forEach((ring) => {
        const positions = ring.flatMap((coordinate) => [Number(coordinate[0]), Number(coordinate[1])]);
        cesiumBoundary.entities.add({ polyline: { positions: Cesium.Cartesian3.fromDegreesArray(positions), width: 5, material: Cesium.Color.fromCssColorString("#5f9279"), clampToGround: true, arcType: Cesium.ArcType.GEODESIC } });
      }));
      cesiumBoundary.show = page.querySelector('[data-layer-toggle="boundary"]').checked;
      await cesiumViewer.flyTo(cesiumBoundary, { duration: 0.8 });
    }
    if (villageBoundarySource.getFeatures().length) await syncCesiumVillageBoundaries();
    if (Number.isFinite(longitude) && Number.isFinite(latitude)) {
      cesiumViewer.entities.add({ name: "ตำแหน่งเกิดเหตุ", position: Cesium.Cartesian3.fromDegrees(longitude, latitude, 4), billboard: { image: incidentMarkerUrl, width: 56, height: 70, verticalOrigin: Cesium.VerticalOrigin.BOTTOM, heightReference: Cesium.HeightReference.RELATIVE_TO_GROUND, disableDepthTestDistance: Number.POSITIVE_INFINITY } });
    }
    syncCesiumIncidents();
    syncCesiumPointLayers();
    syncCesiumCropImpact(latestCropImpactRows);
    return cesiumViewer;
  };
  const focusCesiumOnManagedArea = async () => {
    if (!cesiumViewer || !window.Cesium || !accessBoundaryGeoJSON) return;
    const geometry = accessBoundaryGeoJSON.type === "Feature" ? accessBoundaryGeoJSON.geometry : accessBoundaryGeoJSON;
    const positions = [];
    const collectCoordinates = (coordinates) => {
      if (!Array.isArray(coordinates)) return;
      if (coordinates.length >= 2 && Number.isFinite(Number(coordinates[0])) && Number.isFinite(Number(coordinates[1]))) {
        positions.push(window.Cesium.Cartographic.fromDegrees(Number(coordinates[0]), Number(coordinates[1])));
        return;
      }
      coordinates.forEach(collectCoordinates);
    };
    collectCoordinates(geometry?.coordinates);
    if (!positions.length) return;
    const rectangle = window.Cesium.Rectangle.fromCartographicArray(positions);
    await cesiumViewer.camera.flyTo({ destination: rectangle, duration: 0.8 });
  };
  const syncCesiumVillageBoundaries = async () => {
    if (!cesiumViewer || !window.Cesium || !villageBoundarySource.getFeatures().length) return;
    const Cesium = window.Cesium;
    if (cesiumVillageBoundaries) cesiumViewer.dataSources.remove(cesiumVillageBoundaries, true);
    const geojson = new ol.format.GeoJSON().writeFeaturesObject(villageBoundarySource.getFeatures(), { featureProjection: "EPSG:3857", dataProjection: "EPSG:4326" });
    cesiumVillageBoundaries = await Cesium.GeoJsonDataSource.load(geojson, { clampToGround: true, stroke: Cesium.Color.fromCssColorString("#355f7a"), fill: Cesium.Color.TRANSPARENT, strokeWidth: 3 });
    cesiumVillageBoundaries.show = page.querySelector('[data-layer-toggle="village-boundaries"]')?.checked !== false;
    cesiumViewer.dataSources.add(cesiumVillageBoundaries);
  };
  const syncCesiumPointLayers = () => {
    if (!cesiumViewer || !window.Cesium) return;
    const Cesium = window.Cesium;
    if (cesiumPlaces) cesiumViewer.dataSources.remove(cesiumPlaces, true);
    if (cesiumWater) cesiumViewer.dataSources.remove(cesiumWater, true);
    cesiumPlaces = new Cesium.CustomDataSource("assessment-places");
    cesiumWater = new Cesium.CustomDataSource("assessment-water-stations");
    placesPayload.forEach((place) => {
      const lon = Number(place.lon); const lat = Number(place.lat);
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
      const config = placeConfig[place.assessmentCategory] || placeConfig.service;
      const marker = { billboard: { image: placeMarkerIcon(config.color), width: 36, height: 44, verticalOrigin: Cesium.VerticalOrigin.BOTTOM, heightReference: Cesium.HeightReference.RELATIVE_TO_GROUND, disableDepthTestDistance: Number.POSITIVE_INFINITY } };
      const entity = cesiumPlaces.entities.add({ properties: { longitude: lon, latitude: lat, category: place.assessmentCategory }, position: Cesium.Cartesian3.fromDegrees(lon, lat, 3), ...marker });
      entity.assessmentPlace = place;
      entity.show = visiblePlaceCategories.has(place.assessmentCategory);
    });
    waterPayload.forEach((station) => {
      const lon = Number(station.lon); const lat = Number(station.lat);
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
      cesiumWater.entities.add({ position: Cesium.Cartesian3.fromDegrees(lon, lat, 3), point: { pixelSize: 12, color: Cesium.Color.fromCssColorString("#438f86"), outlineColor: Cesium.Color.WHITE, outlineWidth: 2, heightReference: Cesium.HeightReference.RELATIVE_TO_GROUND, disableDepthTestDistance: Number.POSITIVE_INFINITY } });
    });
    cesiumViewer.dataSources.add(cesiumPlaces); cesiumViewer.dataSources.add(cesiumWater);
    cesiumPlaces.show = placesLayer.getVisible(); cesiumWater.show = waterLayer.getVisible();
    updateCesiumPlaceEmphasis();
  };
  const updateCesiumPlaceEmphasis = () => {
    if (!cesiumPlaces || !window.Cesium) return;
    const now = window.Cesium.JulianDate.now();
    cesiumPlaces.entities.values.forEach((entity) => {
      const lon = Number(entity.properties?.longitude?.getValue(now)); const lat = Number(entity.properties?.latitude?.getValue(now));
      const highlighted = !lastAssessmentGeometry || lastAssessmentGeometry.intersectsCoordinate(ol.proj.fromLonLat([lon, lat]));
      if (entity.billboard) {
        const category = entity.properties?.category?.getValue(now);
        const config = placeConfig[category] || placeConfig.service;
        entity.billboard.image = placeMarkerIcon(highlighted ? config.color : inactivePlaceColor);
        entity.billboard.color = Cesium.Color.WHITE;
        return;
      }
      entity.point.color = window.Cesium.Color.fromCssColorString(highlighted ? "#567f6d" : inactivePlaceColor);
      entity.label.fillColor = window.Cesium.Color.fromCssColorString(highlighted ? "#674427" : inactivePlaceColor);
    });
  };
  const syncCesiumSelection = async (geometryGeoJSON) => {
    if (!cesiumViewer || !geometryGeoJSON) return;
    const Cesium = window.Cesium;
    if (cesiumSelection) cesiumViewer.dataSources.remove(cesiumSelection, true);
    cesiumSelection = await Cesium.GeoJsonDataSource.load({ type: "Feature", properties: {}, geometry: geometryGeoJSON }, { clampToGround: true, stroke: Cesium.Color.fromCssColorString("#b96132"), fill: Cesium.Color.fromCssColorString("#b96132").withAlpha(0.28), strokeWidth: 4 });
    cesiumViewer.dataSources.add(cesiumSelection);
  };
  const syncCesiumCropImpact = async (plots) => {
    if (!cesiumViewer || !window.Cesium) return;
    if (cesiumCropImpact) cesiumViewer.dataSources.remove(cesiumCropImpact, true);
    cesiumCropImpact = null;
    const features = plots.filter((plot) => plot.geometry).map((plot) => ({ type: "Feature", geometry: plot.geometry, properties: { code: plot.code } }));
    if (!features.length) return;
    const Cesium = window.Cesium;
    cesiumCropImpact = await Cesium.GeoJsonDataSource.load({ type: "FeatureCollection", features }, {
      clampToGround: true, stroke: Cesium.Color.fromCssColorString("#e14b2d"),
      fill: Cesium.Color.fromCssColorString("#e14b2d").withAlpha(.28), strokeWidth: 3
    });
    cesiumViewer.dataSources.add(cesiumCropImpact);
  };
  const formatArea = () => {
    if (!Number.isFinite(selectedAreaSqKm)) {
      areaResult.textContent = "—";
      return;
    }

    const units = {
      sq_km: { multiplier: 1, label: "ตร.กม." },
      rai: { multiplier: 625, label: "ไร่" },
      sq_m: { multiplier: 1_000_000, label: "ตร.ม." }
    };
    const unit = units[areaUnit.value] || units.sq_km;
    const value = selectedAreaSqKm * unit.multiplier;
    areaResult.textContent = `${value.toLocaleString("th-TH", { maximumFractionDigits: value < 10 ? 3 : 2 })} ${unit.label}`;
  };
  const simulationMetrics = () => {
    const metrics = Object.fromEntries([...page.querySelectorAll("[data-simulation-metric]")].filter((input) => !input.closest("[data-simulation-field]")?.hidden && input.value !== "").map((input) => [input.dataset.simulationMetric, Number(input.value)]));
    if (Number.isFinite(metrics.water_rise_cm)) metrics.water_level = metrics.water_rise_cm / 100;
    return metrics;
  };
  const areaDistance = () => Math.max(0, Number(page.querySelector("[data-area-distance]")?.value) || 0);

  const geometryArea = (geometry) => {
    const areaGeometry = geometry.getType() === "Circle"
      ? ol.geom.Polygon.fromCircle(geometry, 96)
      : geometry;

    return ol.sphere.getArea(areaGeometry, { projection: "EPSG:3857" }) / 1_000_000;
  };
  const updateSimulationFields = () => {
    page.querySelectorAll("[data-simulation-field]").forEach((field) => { field.hidden = disasterType() !== "flood"; });
    page.querySelector("[data-simulation-description]").textContent = "ระบุระดับน้ำหรือปริมาณน้ำฝน ระบบจะตรวจระดับความสูงและแสดงกริดพื้นที่ลุ่มต่ำที่น้ำไหลถึง";
  };
  const updateSimulationAvailability = () => {
    const button = page.querySelector('[data-assessment-mode="simulation"]');
    if (!button) return;
    const available = isCityMap || disasterType() === "flood";
    button.disabled = !available;
    button.setAttribute("aria-disabled", String(!available));
    button.title = available ? "จำลองพื้นที่น้ำท่วม" : "ขณะนี้การจำลองสถานการณ์รองรับเฉพาะน้ำท่วม";
    if (!available && assessmentMode === "simulation") page.querySelector('[data-assessment-mode="analysis"]')?.click();
  };
  const makeGridCell = (x, y, size, severity) => {
    const gap = Math.min(1, size * .01);
    const polygon = new ol.geom.Polygon([[[x + gap, y + gap], [x + size - gap, y + gap], [x + size - gap, y + size - gap], [x + gap, y + size - gap], [x + gap, y + gap]]]);
    const feature = new ol.Feature(polygon); feature.set("severity", severity);
    return feature;
  };
  const runSimulation = async (origin) => {
    const runId = ++simulationRunId;
    const type = disasterType(); const metrics = simulationMetrics();
    const hint = page.querySelector("[data-assessment-hint]");
    if (type !== "flood") { hint.textContent = "ขณะนี้การจำลองสถานการณ์รองรับเฉพาะน้ำท่วม"; return; }
    if (!accessBoundary) { hint.textContent = "กำลังโหลดขอบเขตพื้นที่ดูแล กรุณาลองอีกครั้ง"; return; }
    if (type === "flood" && !(Number(metrics.water_rise_cm) > 0 || Number(metrics.rainfall) > 0)) { hint.textContent = "กรุณาระบุระดับน้ำที่เพิ่มขึ้นหรือปริมาณน้ำฝน"; return; }
    if (type === "fire" && !(Number(metrics.hotspot_count) > 0)) { hint.textContent = "กรุณาระบุจำนวน Hotspot"; return; }
    if (type === "wind" && !(Number(metrics.wind_speed) > 0)) { hint.textContent = "กรุณาระบุความเร็วลม"; return; }
    if (accessBoundary && !accessBoundary.intersectsCoordinate(origin)) { hint.textContent = "กรุณาเลือกจุดเริ่มต้นภายในขอบเขตพื้นที่ดูแล"; return; }
    hint.textContent = "กำลังอ่านระดับความสูงทั่วพื้นที่ดูแล…";
    const extent = accessBoundary.getExtent();
    const width = extent[2] - extent[0]; const height = extent[3] - extent[1];
    const cellSize = Math.max(50, Math.max(width, height) / 45);
    const cells = [];
    for (let column = 0, x = extent[0]; x < extent[2]; column += 1, x += cellSize) for (let row = 0, y = extent[1]; y < extent[3]; row += 1, y += cellSize) {
      const center = [x + cellSize / 2, y + cellSize / 2];
      if (!accessBoundary.intersectsCoordinate(center)) continue;
      cells.push({ x, y, center, row, column });
    }
    let affected = [];
    if (type === "flood") {
      const heights = await Promise.all([origin, ...cells.map((cell) => cell.center)].map((coordinate) => terrainHeightAt(coordinate)));
      if (runId !== simulationRunId) return;
      const originHeight = heights[0]; const rise = Math.max(0, Number(metrics.water_rise_cm) || 0) / 100 + Math.max(0, Number(metrics.rainfall) || 0) / 100;
      const waterLevel = originHeight + rise;
      cells.forEach((cell, index) => { cell.height = heights[index + 1]; });
      const byGrid = new Map(cells.map((cell) => [`${cell.row}/${cell.column}`, cell]));
      const seed = cells.reduce((nearest, cell) => !nearest || Math.hypot(cell.center[0] - origin[0], cell.center[1] - origin[1]) < Math.hypot(nearest.center[0] - origin[0], nearest.center[1] - origin[1]) ? cell : nearest, null);
      if (seed) seed.height = Math.min(seed.height, originHeight);
      const flooded = new Set(); const queue = seed ? [seed] : [];
      const neighbors = [[1,0],[-1,0],[0,1],[0,-1],[1,1],[1,-1],[-1,1],[-1,-1]];
      while (queue.length) {
        const cell = queue.shift(); const key = `${cell.row}/${cell.column}`;
        if (flooded.has(key) || !Number.isFinite(cell.height) || cell.height > waterLevel) continue;
        flooded.add(key);
        neighbors.forEach(([row, column]) => { const next = byGrid.get(`${cell.row + row}/${cell.column + column}`); if (next && !flooded.has(`${next.row}/${next.column}`) && next.height <= waterLevel) queue.push(next); });
      }
      affected = [...flooded].map((key) => { const cell = byGrid.get(key); cell.severity = Math.min(1, Math.max(.12, (waterLevel - cell.height) / Math.max(rise, .1))); return cell; });
      hint.textContent = affected.length ? `จุดเริ่มต้นสูง ${originHeight.toFixed(1)} ม. · น้ำเพิ่มขึ้น ${Number(metrics.water_rise_cm || 0).toLocaleString("th-TH")} ซม. · พื้นที่ต่ำที่น้ำไหลต่อเนื่องถึง ${affected.length.toLocaleString("th-TH")} ช่องกริด` : "ไม่พบพื้นที่ต่ำที่น้ำไหลต่อเนื่องถึงจากจุดเริ่มต้น";
    }
    simulationGridSource.clear();
    const features = affected.map((cell) => makeGridCell(cell.x, cell.y, cellSize, cell.severity));
    simulationGridSource.addFeatures(features);
    page.querySelector("[data-simulation-grid-legend]").hidden = features.length === 0;
    if (!features.length) return;
    const geometry = new ol.geom.MultiPolygon(features.map((feature) => feature.getGeometry().getCoordinates()));
    lastSimulationGeometry = geometry;
    page.querySelector("[data-clear-simulation]").disabled = false;
    await calculate(geometry, "", "simulation");
  };
  const showDrawingMap = () => {
    show2dBasemap();
  };
  const bufferedLineGeometry = (line, distance) => {
    const coordinates = line.getCoordinates();
    if (coordinates.length < 2 || distance <= 0) return null;
    const left = []; const right = [];
    coordinates.forEach((coordinate, index) => {
      const previous = coordinates[Math.max(0, index - 1)]; const next = coordinates[Math.min(coordinates.length - 1, index + 1)];
      const dx = next[0] - previous[0]; const dy = next[1] - previous[1]; const length = Math.hypot(dx, dy) || 1;
      const x = -dy / length * distance; const y = dx / length * distance;
      left.push([coordinate[0] + x, coordinate[1] + y]); right.push([coordinate[0] - x, coordinate[1] - y]);
    });
    return new ol.geom.Polygon([[...left, ...right.reverse(), left[0]]]);
  };
  const bufferedPolygonGeometry = (polygon, distance) => {
    if (distance <= 0) return polygon.clone();
    const ring = polygon.getCoordinates()[0];
    if (!ring || ring.length < 4) return polygon.clone();
    const vertices = ring.slice(0, -1);
    const signedArea = vertices.reduce((sum, point, index) => { const next = vertices[(index + 1) % vertices.length]; return sum + point[0] * next[1] - next[0] * point[1]; }, 0);
    const direction = signedArea >= 0 ? 1 : -1;
    const normal = (from, to) => { const dx = to[0] - from[0]; const dy = to[1] - from[1]; const length = Math.hypot(dx, dy) || 1; return direction > 0 ? [dy / length, -dx / length] : [-dy / length, dx / length]; };
    const expanded = vertices.map((point, index) => {
      const previous = vertices[(index - 1 + vertices.length) % vertices.length]; const next = vertices[(index + 1) % vertices.length];
      const before = normal(previous, point); const after = normal(point, next);
      const sumX = before[0] + after[0]; const sumY = before[1] + after[1]; const sumLength = Math.hypot(sumX, sumY) || 1;
      const bisector = [sumX / sumLength, sumY / sumLength];
      const correction = Math.max(0.25, Math.abs(bisector[0] * after[0] + bisector[1] * after[1]));
      return [point[0] + bisector[0] * distance / correction, point[1] + bisector[1] * distance / correction];
    });
    return new ol.geom.Polygon([[...expanded, expanded[0]]]);
  };
  const useSelectedGeometry = (geometry) => {
    if (!geometry) return;
    selectionSource.clear(); selectionSource.addFeature(new ol.Feature(geometry));
    page.querySelector("[data-area-status]").textContent = "เลือกพื้นที่แล้ว กำลังคำนวณผลกระทบ";
    page.querySelector("[data-clear-area]").disabled = false;
    lastAnalysisGeometry = geometry;
    calculate(geometry, "", "analysis");
  };
  const setDrawing = (type) => {
    showDrawingMap();
    if (draw) map.removeInteraction(draw);
    if (pointClickKey) { ol.Observable.unByKey(pointClickKey); pointClickKey = null; }
    areaMode = type; areaAnchor = null; areaLine = null; areaPolygon = null;
    page.querySelectorAll("[data-area-mode]").forEach((button) => button.classList.toggle("active", button.dataset.areaMode === type));
    if (type === "point") {
      page.querySelector("[data-area-status]").textContent = "คลิกจุดบนแผนที่เพื่อเลือกพื้นที่";
      const waitForValidPoint = () => {
        pointClickKey = map.once("singleclick", (event) => {
          pointClickKey = null;
          if (!accessBoundary) {
            page.querySelector("[data-area-status]").textContent = "กำลังโหลดขอบเขตพื้นที่ดูแล กรุณาลองอีกครั้ง";
            waitForValidPoint();
            return;
          }
          if (!accessBoundary.intersectsCoordinate(event.coordinate)) {
            page.querySelector("[data-area-status]").textContent = "จุดอยู่นอกขอบเขตพื้นที่ดูแล กรุณาเลือกจุดภายในพื้นที่";
            waitForValidPoint();
            return;
          }
          areaAnchor = event.coordinate;
          useSelectedGeometry(new ol.geom.Circle(areaAnchor, areaDistance()));
        });
      };
      waitForValidPoint();
      return;
    }
    const temporarySource = new ol.source.Vector();
    draw = new ol.interaction.Draw({ source: temporarySource, type: type === "line" ? "LineString" : "Polygon" });
    map.addInteraction(draw);
    draw.once("drawstart", () => selectionSource.clear());
    draw.once("drawend", (event) => {
      window.setTimeout(() => map.removeInteraction(draw), 0);
      areaLine = type === "line" ? event.feature.getGeometry() : null;
      areaPolygon = type === "polygon" ? event.feature.getGeometry() : null;
      useSelectedGeometry(type === "line" ? bufferedLineGeometry(areaLine, areaDistance()) : bufferedPolygonGeometry(areaPolygon, areaDistance()));
    });
  };

  const calculate = async (geometry, ruleId = "", calculationMode = assessmentMode) => {
    const calculationId = ++assessmentCalculationId;
    const requestedDisasterType = disasterTypeSelect?.value || page.dataset.disasterType || "other";
    lastAssessmentGeometry = geometry;
    if (calculationMode === "simulation") lastSimulationGeometry = geometry; else lastAnalysisGeometry = geometry;
    refreshPlaceLayerStyles();
    updateCesiumPlaceEmphasis();
    renderAffectedPlaces(geometry);
    const area = geometryArea(geometry);
    selectedAreaSqKm = area;
    formatArea();
    const ratio = Math.min(area / Math.max(accessAreaSqKm, area), 1);
    const calculationGeometry = geometry.getType() === "Circle" ? ol.geom.Polygon.fromCircle(geometry, 96) : geometry;
    const geometryGeoJSON = new ol.format.GeoJSON().writeGeometryObject(calculationGeometry, { featureProjection: "EPSG:3857", dataProjection: "EPSG:4326" });
    syncCesiumSelection(geometryGeoJSON);
    const hint = page.querySelector("[data-assessment-hint]");
    hint.textContent = "กำลังคำนวณเฉพาะพื้นที่ภายในขอบเขตดูแล…";
    try {
      const response = await fetch(page.dataset.calculateUrl, { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content }, body: JSON.stringify({ geometry: geometryGeoJSON, area_sq_km: area, coverage_ratio: ratio, rule_id: ruleId, disaster_type: requestedDisasterType, simulation_metrics: calculationMode === "simulation" ? simulationMetrics() : {} }) });
      const responseType = response.headers.get("content-type") || "";
      if (!responseType.includes("application/json")) throw new Error("ระบบประเมินผลขัดข้อง กรุณาลองใหม่อีกครั้ง");
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "คำนวณไม่สำเร็จ");
      if (calculationId !== assessmentCalculationId || assessmentMode !== calculationMode) return;
      if (disasterTypeSelect && disasterTypeSelect.value !== result.disaster_type) return;
      selectedAreaSqKm = Number(result.area_sq_km);
      formatArea();
      const areaStatus = page.querySelector("[data-area-status]");
      if (areaStatus && assessmentMode === "analysis") areaStatus.textContent = `เลือกพื้นที่แล้ว ${result.area_sq_km.toLocaleString("th-TH")} ตร.กม.`;
      page.querySelector("[data-result-population]").textContent = `${result.affected_people.toLocaleString()} คน`;
      page.querySelector("[data-result-households]").textContent = `${result.affected_households.toLocaleString()} ครัวเรือน`;
      page.querySelector("[data-result-villages]").textContent = `${result.affected_villages.toLocaleString()} หมู่บ้าน`;
      const cropImpact = result.crop_impact;
      if (cropImpact) {
        latestCropImpactRows = cropImpact.plots;
        syncCesiumCropImpact(latestCropImpactRows);
        cropImpactSource.clear();
        cropImpactSource.addFeatures(cropImpact.plots.filter((plot) => plot.geometry).map((plot) =>
          new ol.format.GeoJSON().readFeature({ type: "Feature", geometry: plot.geometry, properties: { cropImpact: plot } }, { featureProjection: "EPSG:3857" })));
        page.querySelector("[data-crop-impact-count]").textContent = `${cropImpact.plot_count.toLocaleString("th-TH")} แปลง`;
        page.querySelector("[data-crop-impact-area]").textContent = `${Number(cropImpact.affected_area_rai).toLocaleString("th-TH", { maximumFractionDigits: 2 })} ไร่`;
        page.querySelector("[data-crop-impact-value]").textContent = cropImpact.valued_plot_count
          ? `${Number(cropImpact.estimated_full_loss_baht).toLocaleString("th-TH", { maximumFractionDigits: 2 })} บาท` : "ยังประเมินไม่ได้";
        const agencyName = "สำนักงานเศรษฐกิจการเกษตร กระทรวงเกษตรและสหกรณ์";
        const missingValuation = [...new Set(cropImpact.plots.flatMap((plot) => plot.missing_for_valuation || []))];
        const priceIssues = [...new Set(cropImpact.plots.map((plot) => plot.price_unavailable_reason).filter(Boolean))];
        page.querySelector("[data-crop-impact-coverage]").textContent = cropImpact.plot_count
          ? `คำนวณมูลค่าได้ ${cropImpact.valued_plot_count}/${cropImpact.plot_count} แปลง${missingValuation.length ? ` · ข้อมูลที่ต้องเติม: ${missingValuation.join(" และ ")}` : ""}${priceIssues.length ? ` · ราคา API: ${priceIssues.join("; ")}` : ""}` : "ไม่พบแปลงเพาะปลูกในพื้นที่ที่เลือก";
        page.querySelector("[data-crop-impact-list]").innerHTML = cropImpact.plots.length
          ? cropImpact.plots.map((plot) => {
            const area = Number(plot.area_rai).toLocaleString("th-TH", { maximumFractionDigits: 2 });
            const valuation = plot.estimated_full_loss_baht != null
              ? `${Number(plot.estimated_full_loss_baht).toLocaleString("th-TH", { maximumFractionDigits: 2 })} บาท` : "ยังไม่มีมูลค่า";
            const activities = (plot.activities || []).map((activity) => {
              const amount = activity.estimated_full_loss_baht != null
                ? `${Number(activity.estimated_full_loss_baht).toLocaleString("th-TH", { maximumFractionDigits: 2 })} บาท` : "ยังประเมินไม่ได้";
              const price = activity.price_source
                ? `<small>ราคา ${Number(activity.price_baht_per_unit).toLocaleString("th-TH")} ${escapeHtml(activity.price_unit)}${activity.price_date ? ` · ${escapeHtml(activity.price_date)}` : ""} · ${activity.price_source === "ราคาที่เจ้าหน้าที่ระบุ" ? "ราคาที่เจ้าหน้าที่ระบุ" : escapeHtml(agencyName)}</small>${activity.matched_price_product ? `<small>รายการราคา: ${escapeHtml(activity.matched_price_product)}</small>` : ""}` : "";
              const yieldInfo = activity.expected_yield != null
                ? `<small>ผลผลิต ${Number(activity.expected_yield).toLocaleString("th-TH")} ${escapeHtml(activity.yield_unit)} ${escapeHtml(activity.yield_basis || "")}</small>` : "";
              const missing = activity.missing_for_valuation?.length ? `<small>ต้องเติม: ${escapeHtml(activity.missing_for_valuation.join(" และ "))}</small>` : "";
              const priceIssue = activity.price_unavailable_reason ? `<small>ราคาตลาด: ${escapeHtml(activity.price_unavailable_reason)}</small>` : "";
              return `<div class="assessment-crop-activity"><div><strong>${escapeHtml(activity.activity_kind || activity.crop || "กิจกรรมไม่ระบุ")}</strong>${activity.crop && activity.crop !== activity.activity_kind ? `<small>สินค้า: ${escapeHtml(activity.crop)}</small>` : ""}${yieldInfo}${price}${priceIssue}${missing}</div><b>${amount}</b></div>`;
            }).join("");
            const note = (plot.activities || []).some(activity => activity.allocation_note) ? '<small class="assessment-crop-allocation">พื้นที่หรือจำนวนที่เสี่ยงเป็นการประมาณตามสัดส่วนพื้นที่แปลง</small>' : '';
            return `<a href="/crop_plots?plot_id=${encodeURIComponent(plot.id)}" class="assessment-crop-plot"><div class="assessment-crop-plot-heading"><strong>${escapeHtml(plot.code)}</strong><b>${valuation}</b></div><p>พื้นที่แปลงซ้อนทับ ${area} ไร่</p>${activities}${note}</a>`;
          }).join("")
          : "<p>ไม่พบแปลงเพาะปลูกในพื้นที่ที่เลือก</p>";
      }
      rulePicker.hidden = false;
      ruleSelect.innerHTML = result.available_rules.length
        ? `${result.selected_rule_id ? "" : '<option value="" selected>ไม่มีกฎผ่านเงื่อนไข — เลือกกฎเพื่อประเมินเอง</option>'}${result.available_rules.map((rule) => `<option value="${escapeHtml(rule.id)}" ${rule.id === result.selected_rule_id ? "selected" : ""}>${escapeHtml(rule.name)}${rule.matched ? "" : " (เงื่อนไขไม่ผ่าน)"}</option>`).join("")}`
        : '<option value="">ยังไม่มีกฎสำหรับประเภทภัยนี้</option>';
      ruleSelect.disabled = result.available_rules.length === 0;
      const resourceContainer = page.querySelector("[data-resource-results]");
      latestAssessmentEntries = result.resources.map((resource) => ({ ...resource, required: Number(resource.required), available: Number(resource.available) }));
      latestGeometryJSON = geometryGeoJSON;
      // Area analysis always shows calculated values as read-only. Adjustments
      // belong to the saved plan version on the plan detail page.
      const editableRequirements = false;
      const groupLabels = { teams: "ทีมและหน่วยงาน", resources: "ทรัพยากรที่ต้องใช้", consumables: "วัสดุสิ้นเปลือง" };
      const resourceMarkup = (resource, index) => {
        const shortage = Math.max(resource.required - resource.available, 0);
        const requiredMarkup = editableRequirements
          ? `<label class="resource-required-editor"><input type="number" min="0" step="any" value="${resource.required}" data-plan-required="${index}" aria-label="จำนวนที่ต้องใช้ ${escapeHtml(resource.name)}"><em>${escapeHtml(resource.unit)}</em></label>`
          : `<strong>${resource.required.toLocaleString()} <em>${escapeHtml(resource.unit)}</em></strong>`;
        return `<article data-plan-entry="${index}"><b>${escapeHtml(resource.name)}</b><div class="resource-amount required">${requiredMarkup}</div><div class="resource-amount available"><strong>${resource.available.toLocaleString()} <em>${escapeHtml(resource.unit)}</em></strong></div><span class="resource-comparison ${resource.sufficient ? "enough" : "shortage"}" data-plan-assessment><b>${resource.sufficient ? "เพียงพอ" : `ขาดอีก ${shortage.toLocaleString()} ${escapeHtml(resource.unit)}`}</b></span></article>`;
      };
      resourceContainer.innerHTML = Object.entries(groupLabels).map(([category, label]) => {
        const rows = latestAssessmentEntries.map((resource, index) => ({ resource, index })).filter(({ resource }) => (resource.category || "resources") === category);
        const emptyMessage = ["teams", "consumables"].includes(category) ? "ไม่มีรายการที่ต้องใช้" : "ยังไม่มีรายการที่คำนวณได้";
        return `<section class="assessment-entry-group"><h4>${label}</h4>${rows.length ? `<div class="assessment-resource-table"><div class="assessment-resource-head"><span>รายการ</span><span>ต้องใช้</span><span>มีพร้อมใช้</span><span>ผลประเมิน</span></div>${rows.map(({ resource, index }) => resourceMarkup(resource, index)).join("")}</div>` : `<p class="assessment-entry-empty">${emptyMessage}</p>`}</section>`;
      }).join("");
      const syncPlanEntries = () => {
        resourceContainer.querySelectorAll("[data-plan-required]").forEach((input) => {
          const index = Number(input.dataset.planRequired);
          const entry = latestAssessmentEntries[index];
          if (!entry) return;
          entry.required = Math.max(Number(input.value) || 0, 0);
          entry.sufficient = entry.available >= entry.required;
          const assessment = input.closest("article")?.querySelector("[data-plan-assessment]");
          const shortage = Math.max(entry.required - entry.available, 0);
          if (assessment) { assessment.classList.toggle("enough", entry.sufficient); assessment.classList.toggle("shortage", !entry.sufficient); assessment.querySelector("b").textContent = entry.sufficient ? "เพียงพอ" : `ขาดอีก ${shortage.toLocaleString()} ${entry.unit}`; }
        });
        const saveEntries = page.querySelector("[data-save-entries]");
        if (saveEntries) saveEntries.value = JSON.stringify(latestAssessmentEntries);
      };
      resourceContainer.querySelectorAll("[data-plan-required]").forEach((input) => input.addEventListener("input", syncPlanEntries));
      syncPlanEntries();
      const savePopulation = page.querySelector("[data-save-population]");
      const saveArea = page.querySelector("[data-save-area]");
      const saveHouseholds = page.querySelector("[data-save-households]");
      const saveVillages = page.querySelector("[data-save-villages]");
      const saveGeometry = page.querySelector("[data-save-geometry]");
      const saveResources = page.querySelector("[data-save-resources]");
      const saveButton = page.querySelector("[data-save-button]");
      const planSaveTrigger = page.querySelector("[data-open-plan-save]");
      if (saveArea) saveArea.value = result.area_sq_km;
      const saveAreaGeojson = page.querySelector("[data-save-area-geojson]");
      if (saveAreaGeojson) saveAreaGeojson.value = JSON.stringify(geometryGeoJSON);
      if (savePopulation) savePopulation.value = result.affected_people;
      if (saveHouseholds) saveHouseholds.value = result.affected_households;
      if (saveVillages) saveVillages.value = result.affected_villages;
      if (saveGeometry) saveGeometry.value = JSON.stringify(geometryGeoJSON);
      if (saveResources) saveResources.value = result.resources.map((resource) => `${resource.name} | ${resource.required} | ${resource.available} | ${resource.unit} | ${resource.category || "resources"}`).join("\n");
      if (saveButton) saveButton.disabled = false;
      if (planSaveTrigger) planSaveTrigger.disabled = false;
      hint.textContent = result.rule_names.length ? `คำนวณด้วยกฎที่ผ่านเงื่อนไข: ${result.rule_names.join(", ")}` : result.evaluated_rule_count > 0 ? `ตรวจสอบ ${result.evaluated_rule_count} กฎแล้ว แต่ยังไม่มีเงื่อนไขใดผ่าน` : "ไม่พบกฎที่เปิดใช้งานสำหรับประเภทเหตุการณ์นี้";
    } catch (error) { if (calculationId === assessmentCalculationId) hint.textContent = error.message; }
  };

  page.querySelectorAll("[data-assessment-mode]").forEach((button) => button.addEventListener("click", () => {
    const previousMode = assessmentMode;
    assessmentMode = button.dataset.assessmentMode;
    if (previousMode === "analysis" && assessmentMode === "simulation") {
      selectionSource.clear();
      lastAnalysisGeometry = null;
      areaAnchor = null; areaLine = null; areaPolygon = null;
      page.querySelector("[data-area-status]").textContent = "";
      page.querySelector("[data-clear-area]").disabled = true;
      page.querySelectorAll("[data-area-mode]").forEach((item) => item.classList.remove("active"));
    }
    if (disasterTypeSelect) {
      if (assessmentMode === "simulation") {
        if (previousMode !== "simulation") analysisDisasterType = disasterTypeSelect.value;
        disasterTypeSelect.value = "flood";
        disasterTypeSelect.disabled = true;
      } else {
        disasterTypeSelect.disabled = false;
        if (previousMode === "simulation") disasterTypeSelect.value = analysisDisasterType;
      }
      updateSimulationFields();
    }
    page.classList.toggle("mode-map", assessmentMode === "map");
    page.classList.toggle("mode-analysis", assessmentMode === "analysis");
    page.classList.toggle("mode-simulation", assessmentMode === "simulation");
    const planSaveTrigger = page.querySelector("[data-open-plan-save]");
    if (planSaveTrigger) planSaveTrigger.hidden = assessmentMode === "simulation";
    page.querySelectorAll("[data-assessment-mode]").forEach((item) => { const active = item === button; item.classList.toggle("active", active); item.setAttribute("aria-selected", String(active)); });
    page.querySelectorAll("[data-mode-panel]").forEach((panel) => { panel.hidden = panel.dataset.modePanel !== assessmentMode; });
    if (draw) { map.removeInteraction(draw); draw = null; }
    selectionLayer.setVisible(assessmentMode === "analysis");
    simulationGridLayer.setVisible(assessmentMode === "simulation");
    simulationPointLayer.setVisible(assessmentMode === "simulation");
    const modeGeometry = assessmentMode === "simulation" ? lastSimulationGeometry : assessmentMode === "analysis" ? lastAnalysisGeometry : null;
    lastAssessmentGeometry = modeGeometry;
    refreshPlaceLayerStyles(); updateCesiumPlaceEmphasis();
    page.querySelector("[data-assessment-hint]").textContent = assessmentMode === "simulation" ? "กำหนดค่าจำลองแล้วกดปักจุดบนแผนที่" : "";
    if (modeGeometry) calculate(modeGeometry, "", assessmentMode); else clearDisplayedResults();
    window.setTimeout(() => { map.updateSize(); cesiumViewer?.resize(); }, 0);
  }));
  page.querySelector("[data-pick-simulation-point]").addEventListener("click", () => {
    show2dBasemap();
    page.querySelector("[data-assessment-hint]").textContent = "คลิกตำแหน่งเริ่มต้นสถานการณ์บนแผนที่";
    map.once("singleclick", (event) => {
      simulationOrigin = event.coordinate;
      simulationPointSource.clear(); simulationGridSource.clear();
      simulationPointSource.addFeature(new ol.Feature(new ol.geom.Point(event.coordinate)));
      runSimulation(event.coordinate);
    });
  });
  page.querySelectorAll("[data-simulation-metric],[data-simulation-radius]").forEach((input) => input.addEventListener("change", () => { if (assessmentMode === "simulation" && simulationOrigin) runSimulation(simulationOrigin); }));
  page.querySelectorAll("[data-area-mode]").forEach((button) => button.addEventListener("click", () => setDrawing(button.dataset.areaMode)));
  page.querySelector("[data-area-distance]").addEventListener("input", (event) => {
    page.querySelector("[data-distance-output]").textContent = `${Number(event.target.value).toLocaleString("th-TH")} เมตร`;
    const previewGeometry = areaMode === "point" && areaAnchor ? new ol.geom.Circle(areaAnchor, areaDistance()) : areaMode === "line" && areaLine ? bufferedLineGeometry(areaLine, areaDistance()) : areaMode === "polygon" && areaPolygon ? bufferedPolygonGeometry(areaPolygon, areaDistance()) : null;
    if (!previewGeometry) return;
    selectionSource.clear(); selectionSource.addFeature(new ol.Feature(previewGeometry));
    lastAnalysisGeometry = previewGeometry; lastAssessmentGeometry = previewGeometry;
    refreshPlaceLayerStyles();
    page.querySelector("[data-area-status]").textContent = "กำลังปรับระยะพื้นที่…";
  });
  page.querySelector("[data-area-distance]").addEventListener("change", () => { if (areaMode === "point" && areaAnchor) useSelectedGeometry(new ol.geom.Circle(areaAnchor, areaDistance())); if (areaMode === "line" && areaLine) useSelectedGeometry(bufferedLineGeometry(areaLine, areaDistance())); if (areaMode === "polygon" && areaPolygon) useSelectedGeometry(bufferedPolygonGeometry(areaPolygon, areaDistance())); });
  areaUnit.addEventListener("change", formatArea);
  ruleSelect.addEventListener("change", () => {
    const geometry = assessmentMode === "analysis" ? (lastAnalysisGeometry || lastAssessmentGeometry) : lastAssessmentGeometry;
    if (!geometry || !ruleSelect.value) return;
    assessmentCalculationId += 1;
    latestAssessmentEntries = [];
    const saveEntries = page.querySelector("[data-save-entries]");
    if (saveEntries) saveEntries.value = "[]";
    page.querySelector("[data-resource-results]").innerHTML = "<p>กำลังคำนวณทรัพยากรตามกฎที่เลือก…</p>";
    page.querySelector("[data-assessment-hint]").textContent = "กำลังประเมินพื้นที่เดิมด้วยกฎที่เลือก…";
    const saveButton = page.querySelector("[data-save-button]");
    if (saveButton) saveButton.disabled = true;
    calculate(geometry, ruleSelect.value, assessmentMode);
  });
  disasterTypeSelect?.addEventListener("change", () => {
    assessmentCalculationId += 1;
    if (assessmentMode !== "simulation") analysisDisasterType = disasterTypeSelect.value;
    const saveDisasterType = page.querySelector("[data-save-disaster-type]");
    if (saveDisasterType) saveDisasterType.value = disasterTypeSelect.value;
    rulePicker.hidden = false;
    ruleSelect.innerHTML = '<option value="">กำลังค้นหากฎสำหรับประเภทภัยที่เลือก…</option>';
    ruleSelect.disabled = true;
    latestAssessmentEntries = [];
    const saveEntries = page.querySelector("[data-save-entries]");
    if (saveEntries) saveEntries.value = "[]";
    page.querySelector("[data-assessment-hint]").textContent = "กำลังค้นหากฎและคำนวณทรัพยากรใหม่…";
    updateSimulationFields();
    updateSimulationAvailability();
    simulationGridSource.clear();
    lastSimulationGeometry = null;
    if (assessmentMode === "analysis" && lastAnalysisGeometry) calculate(lastAnalysisGeometry, "", "analysis");
    else {
      rulePicker.hidden = true;
      page.querySelector("[data-assessment-hint]").textContent = "เลือกพื้นที่เพื่อค้นหากฎสำหรับประเภทภัยที่เลือก";
    }
  });
  page.querySelectorAll("[data-basemap]").forEach((button) => button.addEventListener("click", async () => {
    const mode = button.dataset.basemap;
    if (mode !== "3d") {
      show2dBasemap(mode);
      return;
    }

    mapWrap.classList.add("is-3d");
    roadLayer.setVisible(false);
    satelliteLayer.setVisible(false);
    page.querySelectorAll("[data-basemap]").forEach((item) => item.classList.toggle("active", item === button));
    try {
      await initializeCesium();
      if (lastAssessmentGeometry) {
        const geometry = lastAssessmentGeometry.getType() === "Circle" ? ol.geom.Polygon.fromCircle(lastAssessmentGeometry, 96) : lastAssessmentGeometry;
        const geojson = new ol.format.GeoJSON().writeGeometryObject(geometry, { featureProjection: "EPSG:3857", dataProjection: "EPSG:4326" });
        await syncCesiumSelection(geojson);
      }
      cesiumViewer.resize();
      await focusCesiumOnManagedArea();
    } catch (error) {
      show2dBasemap();
      page.querySelector("[data-assessment-hint]").textContent = error.message;
    }
  }));
  const clearDisplayedResults = () => { if (cesiumViewer && cesiumSelection) { cesiumViewer.dataSources.remove(cesiumSelection, true); cesiumSelection = null; } selectedAreaSqKm = null; lastAssessmentGeometry = null; cropImpactSource.clear(); latestCropImpactRows = []; syncCesiumCropImpact([]); refreshPlaceLayerStyles(); renderAffectedPlaces(null); page.querySelector("[data-crop-impact-count]").textContent = "—"; page.querySelector("[data-crop-impact-area]").textContent = "—"; page.querySelector("[data-crop-impact-value]").textContent = "—"; page.querySelector("[data-crop-impact-coverage]").textContent = "ต้องมีรอบปลูก ผลผลิตคาดการณ์ และราคา จึงจะตีมูลค่าได้"; page.querySelector("[data-crop-impact-list]").innerHTML = "<p>เลือกพื้นที่บนแผนที่เพื่อดูแปลงที่ได้รับผลกระทบ</p>"; rulePicker.hidden = true; ruleSelect.innerHTML = '<option value="">ยังไม่มีกฎที่ผ่านเงื่อนไข</option>'; ruleSelect.disabled = true; page.querySelectorAll("[data-result-area],[data-result-population],[data-result-households],[data-result-villages]").forEach((element) => { element.textContent = "—"; }); page.querySelector("[data-resource-results]").innerHTML = "<p>ยังไม่มีผลการคำนวณ</p>"; const saveButton = page.querySelector("[data-save-button]"); const planSaveTrigger = page.querySelector("[data-open-plan-save]"); if (saveButton) saveButton.disabled = true; if (planSaveTrigger) planSaveTrigger.disabled = true; };
  page.querySelector("[data-clear-area]").addEventListener("click", () => { selectionSource.clear(); lastAnalysisGeometry = null; areaAnchor = null; areaLine = null; page.querySelector("[data-area-status]").textContent = ""; page.querySelector("[data-clear-area]").disabled = true; clearDisplayedResults(); });
  page.querySelector("[data-clear-simulation]").addEventListener("click", () => { simulationPointSource.clear(); simulationGridSource.clear(); simulationOrigin = null; lastSimulationGeometry = null; simulationRunId += 1; page.querySelector("[data-simulation-grid-legend]").hidden = true; page.querySelector("[data-clear-simulation]").disabled = true; clearDisplayedResults(); page.querySelector("[data-assessment-hint]").textContent = "กำหนดค่าจำลองแล้วกดปักจุดบนแผนที่"; });
  page.querySelector("[data-clear-area]").addEventListener("click", () => { areaPolygon = null; refreshPlaceLayerStyles(); updateCesiumPlaceEmphasis(); });
  const planSaveDialog = page.querySelector("#save-contingency-plan-dialog");
  page.querySelector("[data-open-plan-save]")?.addEventListener("click", () => {
    if (!lastAnalysisGeometry || !planSaveDialog) return;
    planSaveDialog.showModal();
  });
  planSaveDialog?.querySelectorAll("[data-close-plan-save]").forEach((button) => button.addEventListener("click", () => planSaveDialog.close()));
  planSaveDialog?.addEventListener("click", (event) => { if (event.target === planSaveDialog) planSaveDialog.close(); });
  // Layer list lives in a toolbar dropdown; open state is remembered per browser.
  const layerMenu = page.querySelector("[data-layer-menu]");
  const layerPanel = layerMenu?.querySelector("[data-layer-panel]");
  const layerButton = layerMenu?.querySelector("[data-layer-panel-toggle]");
  const layerCount = layerMenu?.querySelector("[data-layer-count]");
  const layerChoiceKey = (input) => {
    if (input.dataset.layerToggle) return `layer:${input.dataset.layerToggle}`;
    if (input.dataset.cityDatasetToggle) return `dataset:${input.dataset.cityDatasetToggle}`;
    if (input.dataset.cityIncidentStatus) return `incident-status:${input.dataset.cityIncidentStatus}`;
    if (input.dataset.cityIncidentToggle) return `incident-source:${input.dataset.cityIncidentToggle}`;
    return null;
  };
  if (isCityMap && !isPlanningMode) {
    layerPanel?.addEventListener("change", (event) => {
      if (!event.isTrusted || !event.target.matches('input[type="checkbox"]')) return;
      const key = layerChoiceKey(event.target);
      if (!key) return;
      const enabled = event.target.checked;
      fetch("/map_layer_preference", {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" },
        body: JSON.stringify({ key, enabled })
      }).then((response) => { if (!response.ok) throw new Error(response.status); })
        .catch((error) => console.warn("Unable to save map layer preference", error));
    });
  }
  const layerStorageKey = "smart-tambon:city-map-layer-panel";
  const setLayerPanel = (open, remember = true) => {
    if (!layerPanel) return;
    layerPanel.hidden = !open;
    layerButton.setAttribute("aria-expanded", String(open));
    layerMenu.classList.toggle("open", open);
    if (remember) { try { localStorage.setItem(layerStorageKey, open ? "open" : "closed"); } catch (_error) {} }
  };
  const updateLayerCount = () => {
    if (!layerCount) return;
    const inputs = [...layerPanel.querySelectorAll('input[type="checkbox"]')];
    layerCount.textContent = `${inputs.filter((input) => input.checked).length}/${inputs.length}`;
  };
  layerButton?.addEventListener("click", () => setLayerPanel(layerPanel.hidden));
  layerPanel?.addEventListener("change", updateLayerCount);
  document.addEventListener("click", (event) => { if (layerMenu && !layerPanel.hidden && !layerMenu.contains(event.target)) setLayerPanel(false); });
  document.addEventListener("keydown", (event) => { if (event.key === "Escape" && layerPanel && !layerPanel.hidden) { setLayerPanel(false); layerButton.focus(); } });
  try { if (localStorage.getItem(layerStorageKey) === "open") setLayerPanel(true, false); } catch (_error) {}
  updateLayerCount();
  // Layers switched off in the map settings start hidden.
  setTimeout(() => page.querySelectorAll("[data-layer-toggle]").forEach((input) => { if (!input.checked) input.dispatchEvent(new Event("change")); }));
  if (window.SMART_TAMBON_MAP_DEFAULTS?.basemap === "satellite") setTimeout(() => page.querySelector('[data-basemap="satellite"]')?.click());
  page.querySelectorAll("[data-layer-toggle]").forEach((input) => input.addEventListener("change", () => {
    ({ boundary: boundaryLayer, "village-boundaries": villageBoundaryLayer, places: placesLayer, water: waterLayer, "crop-plots": cropPlotLayer, hotspots: hotspotLayer, cctv: cctvLayer, activities: activityLayer }[input.dataset.layerToggle]).setVisible(input.checked);
    if (input.checked) ensureLayerData(input.dataset.layerToggle);
    if (input.dataset.layerToggle === "hotspots" && !input.checked) hotspotPopup.setPosition(undefined);
    if (input.dataset.layerToggle === "boundary" && cesiumBoundary) cesiumBoundary.show = input.checked;
    if (input.dataset.layerToggle === "village-boundaries" && cesiumVillageBoundaries) cesiumVillageBoundaries.show = input.checked;
    if (input.dataset.layerToggle === "places" && cesiumPlaces) cesiumPlaces.show = input.checked;
    if (input.dataset.layerToggle === "water" && cesiumWater) cesiumWater.show = input.checked;
  }));
  if (isPlanningMode) {
    ["boundary", "village-boundaries", "places"].forEach((layerName) => {
      const input = page.querySelector(`[data-layer-toggle="${layerName}"]`);
      if (input) input.checked = true;
    });
    boundaryLayer.setVisible(true);
    villageBoundaryLayer.setVisible(true);
    placesLayer.setVisible(true);
    Object.keys(placeConfig).forEach((category) => visiblePlaceCategories.add(category));
    page.querySelectorAll("[data-city-place-toggle]").forEach((button) => {
      button.classList.add("active");
      button.setAttribute("aria-pressed", "true");
    });
    updateLayerCount();
  }
  updateSimulationFields();
  updateSimulationAvailability();
  page.querySelectorAll("[data-city-place-toggle]").forEach((button) => button.addEventListener("click", () => {
    const category = button.dataset.cityPlaceToggle;
    if (visiblePlaceCategories.has(category)) visiblePlaceCategories.delete(category); else visiblePlaceCategories.add(category);
    const active = visiblePlaceCategories.has(category);
    button.classList.toggle("active", active); button.setAttribute("aria-pressed", String(active));
    placesLayer.changed();
    if (cesiumPlaces) cesiumPlaces.entities.values.forEach((entity) => {
      const value = entity.properties?.category?.getValue(window.Cesium.JulianDate.now());
      if (value === category) entity.show = active;
    });
  }));
  page.querySelector("[data-close-place-detail]")?.addEventListener("click", () => { placeDetail.hidden = true; });
  // Live CCTV player inside the detail panel; stopped whenever the panel closes or shows something else.
  const cctvDetail = placeDetail?.querySelector("[data-place-detail-cctv]");
  let stopCctvDetailPlayer = null;
  let detailCamera = null;
  const stopCctvDetail = () => { stopCctvDetailPlayer?.(); stopCctvDetailPlayer = null; detailCamera = null; if (cctvDetail) cctvDetail.hidden = true; };
  if (placeDetail) new MutationObserver(() => { if (placeDetail.hidden) stopCctvDetail(); }).observe(placeDetail, { attributes: true, attributeFilter: ["hidden"] });
  cctvDetail?.querySelector("[data-cctv-detail-expand]").addEventListener("click", () => {
    const camera = detailCamera;
    if (!camera) return;
    placeDetail.hidden = true;
    window.SmartTambonCctv?.openViewer(camera);
  });
  const showCctvDetail = (camera) => {
    if (!placeDetail || !cctvDetail || !camera) return;
    placeDetail.querySelector("[data-place-detail-icon]").textContent = "videocam";
    placeDetail.querySelector("[data-place-detail-icon]").style.backgroundColor = "#2f6fb0";
    placeDetail.querySelector("[data-place-detail-category]").textContent = `กล้องวงจรปิด · ${camera.status_label || ""}`;
    placeDetail.querySelector("[data-place-detail-name]").textContent = camera.name || "กล้องวงจรปิด";
    const address = placeDetail.querySelector("[data-place-detail-address]");
    const place = [camera.location_name, camera.subdistrict_name && `ต.${camera.subdistrict_name}`].filter(Boolean).join(" ");
    address.textContent = place; address.hidden = !place;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = camera.description || ""; contact.hidden = !camera.description;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    link.removeAttribute("href"); link.textContent = ""; link.hidden = true;
    detailCamera = camera;
    cctvDetail.hidden = false;
    placeDetail.hidden = false;
    stopCctvDetailPlayer = window.SmartTambonCctv?.mount(cctvDetail.querySelector("[data-cctv-detail-player]"), camera);
  };
  const detailImage = placeDetail?.querySelector("[data-place-detail-image]");
  if (placeDetail) new MutationObserver(() => { if (placeDetail.hidden && detailImage) detailImage.hidden = true; }).observe(placeDetail, { attributes: true, attributeFilter: ["hidden"] });
  const showActivityDetail = (activity) => {
    if (!placeDetail || !activity) return;
    placeDetail.querySelector("[data-place-detail-icon]").textContent = activity.icon || "event";
    placeDetail.querySelector("[data-place-detail-icon]").style.backgroundColor = window.SmartTambonActivities.PHASE_COLORS[activity.phase] || "#7a5cc2";
    placeDetail.querySelector("[data-place-detail-category]").textContent = `${activity.activity_type_label} · ${activity.phase_label} · ${activity.status_label}`;
    placeDetail.querySelector("[data-place-detail-name]").textContent = activity.title || "กิจกรรม";
    const address = placeDetail.querySelector("[data-place-detail-address]");
    address.textContent = window.SmartTambonActivities.formatPeriod(activity); address.hidden = false;
    const contact = placeDetail.querySelector("[data-place-detail-contact]");
    contact.textContent = [activity.location_name, activity.organizer].filter(Boolean).join(" · "); contact.hidden = !contact.textContent;
    const link = placeDetail.querySelector("[data-place-detail-link]");
    link.href = activity.url; link.textContent = "ดูรายละเอียดกิจกรรม"; link.removeAttribute("target"); link.hidden = false;
    if (detailImage) { detailImage.hidden = !activity.cover_url; if (activity.cover_url) detailImage.src = activity.cover_url; }
    placeDetail.hidden = false;
  };
  lazyLayerLoaders.activities = () => window.SmartTambonActivities?.load().then((activities) => activities.forEach((activity) => {
    const feature = new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([Number(activity.longitude), Number(activity.latitude)])));
    feature.set("activity", activity);
    activitySource.addFeature(feature);
  })).catch((error) => console.warn("Unable to load activities", error));
  lazyLayerLoaders["crop-plots"] = () => fetch("/api/crop_plots", { headers: { Accept: "application/json" } })
    .then((response) => { if (!response.ok) throw new Error(response.status); return response.json(); })
    .then((payload) => {
      const features = new ol.format.GeoJSON().readFeatures(payload, { featureProjection: "EPSG:3857" });
      features.forEach((feature) => feature.set("cropPlot", feature.getProperties()));
      cropPlotSource.clear();
      cropPlotSource.addFeatures(features);
      const count = page.querySelector("[data-crop-plot-layer-count]");
      if (count) count.textContent = `(${features.length.toLocaleString("th-TH")})`;
    }).catch((error) => {
      loadedLayers.delete("crop-plots");
      const count = page.querySelector("[data-crop-plot-layer-count]");
      if (count) count.textContent = "โหลดไม่สำเร็จ";
      console.warn("Unable to load crop plots", error);
    });
  lazyLayerLoaders.cctv = () => fetch("/api/cctv_cameras", { headers: { Accept: "application/json" } }).then((response) => response.ok ? response.json() : []).then((cameras) => {
    cameras.filter((camera) => Number.isFinite(Number(camera.longitude)) && Number.isFinite(Number(camera.latitude))).forEach((camera) => {
      const feature = new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([Number(camera.longitude), Number(camera.latitude)])));
      feature.set("cctvCamera", camera);
      cctvSource.addFeature(feature);
    });
  }).catch((error) => console.warn("Unable to load CCTV cameras", error));
  // NASA FIRMS hotspots (window.SmartTambonHotspots), shown in a map popup anchored to the clicked point.
  const hotspotCount = page.querySelector("[data-hotspot-layer-count]");
  const hotspotHours = page.querySelector("[data-hotspot-layer-hours]");
  const hotspotSynced = page.querySelector("[data-hotspot-layer-synced]");
  const hotspotPopupElement = document.createElement("div");
  hotspotPopupElement.className = "assessment-hotspot-popup";
  const hotspotPopup = new ol.Overlay({ element: hotspotPopupElement, positioning: "bottom-center", offset: [0, -12], stopEvent: true });
  map.addOverlay(hotspotPopup);
  hotspotPopupElement.addEventListener("click", (event) => { if (event.target.closest("[data-hotspot-popup-close]")) hotspotPopup.setPosition(undefined); });
  let hotspotRequest = 0;
  const loadHotspots = async () => {
    if (!hotspotCount || !window.SmartTambonHotspots) return;
    const request = ++hotspotRequest;
    hotspotCount.textContent = "กำลังโหลด…";
    try {
      const payload = await window.SmartTambonHotspots.load(hotspotHours?.value || 24);
      if (request !== hotspotRequest) return;
      hotspotSource.clear();
      hotspotPopup.setPosition(undefined);
      payload.hotspots.forEach((hotspot) => {
        const feature = new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([Number(hotspot.lon), Number(hotspot.lat)])));
        feature.set("fireHotspot", hotspot);
        hotspotSource.addFeature(feature);
      });
      hotspotCount.textContent = payload.hotspots.length ? `${payload.hotspots.length.toLocaleString("th-TH")} จุด` : "ไม่พบจุด";
      if (hotspotSynced) hotspotSynced.textContent = payload.synced_at ? `ซิงก์ล่าสุด: ${window.SmartTambonHotspots.formatTime(payload.synced_at)}` : "ยังไม่เคยซิงก์ข้อมูล";
    } catch (error) {
      if (request !== hotspotRequest) return;
      hotspotCount.textContent = "โหลดไม่สำเร็จ";
      console.warn("Unable to load fire hotspots", error);
    }
  };
  hotspotHours?.addEventListener("change", () => { if (loadedLayers.has("hotspots")) loadHotspots(); });
  lazyLayerLoaders.hotspots = loadHotspots;
  if (hotspotCount) hotspotCount.textContent = "เปิดชั้นข้อมูลเพื่อโหลด";
  map.on("singleclick", (event) => {
    if (!isCityMap && !isPlanningMode) return;
    stopCctvDetail();
    hotspotPopup.setPosition(undefined);
    const hotspotFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("fireHotspot") ? candidate : null);
    if (hotspotFeature) {
      hotspotPopupElement.innerHTML = `<button type="button" class="assessment-hotspot-popup-close" data-hotspot-popup-close aria-label="ปิด">×</button>${window.SmartTambonHotspots.popupHtml(hotspotFeature.get("fireHotspot"))}`;
      hotspotPopup.setPosition(hotspotFeature.getGeometry().getCoordinates());
      if (placeDetail) placeDetail.hidden = true;
      return;
    }
    if (detailImage) detailImage.hidden = true;
    // Before the camera, because an incident from a camera alert lies exactly on its camera.
    const incidentFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("cityIncident") ? candidate : null);
    if (incidentFeature) { showIncidentDetail(incidentFeature.get("cityIncident")); return; }
    const cctvFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("cctvCamera") ? candidate : null);
    if (cctvFeature) { showCctvDetail(cctvFeature.get("cctvCamera")); return; }
    const activityFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("activity") ? candidate : null);
    if (activityFeature) { showActivityDetail(activityFeature.get("activity")); return; }
    const cropPlotFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("cropPlot") ? candidate : null);
    if (cropPlotFeature) { showCropPlotDetail(cropPlotFeature.get("cropPlot")); return; }
    const cropImpactFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("cropImpact") ? candidate : null);
    if (cropImpactFeature) { showCropPlotDetail(cropImpactFeature.get("cropImpact")); return; }
    const datasetFeature = map.forEachFeatureAtPixel(event.pixel, (candidate) => candidate.get("importedDataset") ? candidate : null);
    if (datasetFeature) { showImportedDatasetDetail(datasetFeature.get("importedDataset")); return; }
    const placeFeature = map.forEachFeatureAtPixel(event.pixel, (candidate, layer) => layer === placesLayer ? candidate : null);
    if (!placeFeature) { if (placeDetail) placeDetail.hidden = true; return; }
    showPlaceDetail(placeFeature.get("place"));
  });

  const focusMapOnFeatures = (features, { mask = false, maxZoom = 15 } = {}) => {
    if (!features.length) return;
    boundarySource.clear();
    boundarySource.addFeatures(features);
    const extent = boundarySource.getExtent();
    map.getView().fit(extent, { padding: [48, 48, 48, 48], maxZoom, duration: 0 });
    if (mask && features.length === 1) {
      accessBoundary = features[0].getGeometry();
      accessAreaSqKm = geometryArea(accessBoundary);
      const world = ol.geom.Polygon.fromExtent(ol.proj.get("EPSG:3857").getExtent());
      const polygons = accessBoundary.getType() === "Polygon" ? [accessBoundary] : accessBoundary.getPolygons();
      polygons.forEach((polygon) => world.appendLinearRing(new ol.geom.LinearRing(polygon.getCoordinates()[0])));
      maskSource.clear();
      maskSource.addFeature(new ol.Feature(world));
      const areaZoom = window.SMART_TAMBON_MAP_DEFAULTS?.area_zoom;
      if (areaZoom) map.getView().setZoom(areaZoom);
    }
  };
  const loadAssessmentBoundary = async () => {
    const format = new ol.format.GeoJSON();
    try {
      if (embeddedBoundaryData) {
        accessBoundaryGeoJSON = embeddedBoundaryData;
        const features = format.readFeatures(embeddedBoundaryData, { featureProjection: "EPSG:3857" });
        focusMapOnFeatures(features, { mask: true, maxZoom: 15 });
        return;
      }
      const response = await fetch("/api/access_area", { headers: { Accept: "application/json" } });
      if (response.ok) {
        const data = await response.json();
        accessBoundaryGeoJSON = data;
        const features = format.readFeatures(data, { featureProjection: "EPSG:3857" });
        focusMapOnFeatures(features, { mask: true, maxZoom: 15 });
        return;
      }
      if (page.closest(".shell")?.dataset.userRole !== "system_admin") throw new Error(`Unable to load access area (${response.status})`);
      const provincesResponse = await fetch("/api/provinces?geometry=1", { headers: { Accept: "application/json" } });
      if (!provincesResponse.ok) throw new Error(`Unable to load national boundary (${provincesResponse.status})`);
      const provinces = format.readFeatures(await provincesResponse.json(), { featureProjection: "EPSG:3857" });
      focusMapOnFeatures(provinces, { maxZoom: 6 });
    } catch (error) {
      console.warn("Unable to focus assessment map on the managed boundary", error);
    } finally {
      window.setTimeout(() => map.updateSize(), 0);
    }
  };
  const assessmentBoundaryReady = loadAssessmentBoundary();
  const loadImportedDatasets = () => fetch("/api/imported_datasets", { headers: { Accept: "application/json" } }).then((response) => response.ok ? response.json() : null).then((data) => {
    if (!data) return;
    const features = new ol.format.GeoJSON().readFeatures(data, { featureProjection: "EPSG:3857" });
    villageBoundarySource.addFeatures(features.filter((feature) => feature.get("data_type") === "village_boundaries"));
    importedAgencyPlaces = features.filter((feature) => feature.get("data_type") === "agencies" && feature.getGeometry()?.getType() === "Point").map((feature) => {
      const properties = feature.getProperties();
      const [lon, lat] = ol.proj.toLonLat(feature.getGeometry().getCoordinates());
      return {
        id: `agency:${properties.dataset_id || "dataset"}:${properties.agency_code || properties.agency_name || `${lon}:${lat}`}`,
        name: properties.agency_name || properties.name || properties.dataset_name || "ไม่ระบุชื่อหน่วยงาน",
        address: properties.address || properties.location || "",
        tel: properties.phone || properties.tel || "",
        lon,
        lat,
        assessmentCategory: "government"
      };
    });
    features.filter((feature) => feature.get("data_type") !== "village_boundaries").forEach((feature) => {
      const datasetId = String(feature.get("dataset_id") || "");
      const entry = importedDatasetLayers.get(datasetId);
      if (!entry) return;
      feature.set("importedDataset", { ...feature.getProperties(), geometry: undefined });
      entry.source.addFeature(feature);
    });
    refreshPlaceLayerStyles();
    renderAffectedPlaces();
    if (cesiumViewer) syncCesiumVillageBoundaries();
  }).catch((error) => console.warn("Unable to load imported map layers", error));
  const placesByCategory = {};
  const savedPlacesByCategory = {};
  const importantPlaceCategory = (value) => {
    const label = String(value || "").toLowerCase();
    if (/ราชการ|อบต|เทศบาล|government|municipality/.test(label)) return "government";
    if (/โรงเรียน|มหาวิทยาลัย|การศึกษา|school|education|university/.test(label)) return "education";
    if (/โรงพยาบาล|คลินิก|สาธารณสุข|health|hospital|clinic/.test(label)) return "health";
    if (/วัด|ศาสนา|วัฒนธรรม|temple|culture|church|mosque/.test(label)) return "culture";
    if (/ท่องเที่ยว|โรงแรม|สวน|tourism|hotel|park/.test(label)) return "tourism";
    if (/ขนส่ง|สถานี|ท่าเรือ|transport|station|pier/.test(label)) return "transport";
    if (/ตำรวจ|ดับเพลิง|กู้ภัย|ฉุกเฉิน|police|fire|rescue|emergency/.test(label)) return "emergency";
    return "service";
  };
  const renderAssessmentPlaces = () => {
    const seen = new Set();
    placesPayload = [placesByCategory, savedPlacesByCategory].flatMap((collection) => Object.entries(collection).flatMap(([category, places]) => places.map((place) => ({ ...place, assessmentCategory: category })))).filter((place) => {
      const key = place.id || `${place.name}:${place.lon}:${place.lat}`;
      if (seen.has(key)) return false;
      seen.add(key); return true;
    });
    renderAffectedPlaces();
    placesSource.clear();
    placesPayload.forEach((place) => {
      const lon = Number(place.lon); const lat = Number(place.lat);
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
      placesSource.addFeature(new ol.Feature({ geometry: new ol.geom.Point(ol.proj.fromLonLat([lon, lat])), name: place.name, category: place.assessmentCategory, place }));
    });
    syncCesiumPointLayers();
  };
  const loadAssessmentPlaces = async (category, loadMore = false, attempt = 0) => {
    try {
      const suffix = loadMore ? "&load_more=1" : "";
      const response = await fetch(`/api/places?category=${category}${suffix}`, { headers: { Accept: "application/json" } });
      if (!response.ok) return;
      const payload = await response.json();
      placesByCategory[category] = payload.data || [];
      renderAssessmentPlaces();
      if (payload.meta?.pagination?.complete === false && attempt < 16) {
        const delay = Math.max(500, Number(payload.meta.pagination.retry_after_seconds || 1) * 1000);
        window.setTimeout(() => loadAssessmentPlaces(category, true, attempt + 1), delay);
      }
    } catch (_) { /* Keep the places already loaded from other categories. */ }
  };
  const loadSavedImportantPlaces = async () => {
    try {
      const response = await fetch("/api/dynamic_layers?layer_key=important_place", { headers: { Accept: "application/json" } });
      if (!response.ok) return;
      const records = await response.json();
      Object.keys(savedPlacesByCategory).forEach((key) => delete savedPlacesByCategory[key]);
      records.forEach((record) => {
        if (!Array.isArray(record.location) || record.location.length < 2) return;
        const lon = Number(record.location[0]); const lat = Number(record.location[1]);
        if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
        const category = importantPlaceCategory(record.payload?.category);
        savedPlacesByCategory[category] ||= [];
        savedPlacesByCategory[category].push({ id: `important:${record._id || `${lon}:${lat}`}`, name: record.name || "สถานที่สำคัญ", lon, lat, address: record.payload?.category ? `ประเภท: ${record.payload.category}` : "", estimated_population: record.payload?.estimated_population });
      });
      renderAssessmentPlaces();
    } catch (error) { console.warn("Unable to load saved important places", error); }
  };
  lazyLayerLoaders.water = () => fetch("/api/water_stations", { headers: { Accept: "application/json" } }).then((response) => response.ok ? response.json() : []).then((stations) => {
    waterPayload = stations;
    waterSource.clear();
    stations.forEach((station) => {
      const lon = Number(station.lon); const lat = Number(station.lat);
      if (!Number.isFinite(lon) || !Number.isFinite(lat)) return;
      waterSource.addFeature(new ol.Feature(new ol.geom.Point(ol.proj.fromLonLat([lon, lat]))));
    });
    syncCesiumPointLayers();
  }).catch(() => {});
  let deferredStarted = false;
  const startDeferredLoads = () => {
    if (deferredStarted) return;
    deferredStarted = true;
    loadImportedDatasets();
    loadSavedImportantPlaces();
    ["government", "education", "health", "culture", "tourism", "transport", "service", "emergency"].forEach((category, index) => window.setTimeout(() => loadAssessmentPlaces(category), 150 + index * 180));
    ["activities", "cctv", "hotspots", "water", "crop-plots"].forEach((key) => { if (layerToggledOn(key)) ensureLayerData(key); });
  };
  assessmentBoundaryReady.finally(startDeferredLoads);
  map.once("rendercomplete", startDeferredLoads);
  window.setTimeout(startDeferredLoads, 2000);

  const incidentToast = page.querySelector("[data-city-incident-toast]");
  const focusIncident = (incident) => {
    focusedIncidentId = incident.id;
    refreshIncidentVisibility();
    map.getView().animate({ center: ol.proj.fromLonLat([Number(incident.longitude), Number(incident.latitude)]), zoom: Math.max(map.getView().getZoom() || 0, 17), duration: 450 });
    showIncidentDetail(incident);
  };
  const showIncidentToast = (html, incident) => {
    if (!incidentToast) return;
    incidentToast.innerHTML = `${html}${incident ? '<button type="button" data-toast-open>ดูตำแหน่ง</button>' : ""}<button type="button" class="close" data-toast-close aria-label="ปิด">×</button>`;
    incidentToast.hidden = false;
    incidentToast.querySelector("[data-toast-open]")?.addEventListener("click", () => { focusIncident(incident); incidentToast.hidden = true; });
    incidentToast.querySelector("[data-toast-close]")?.addEventListener("click", () => { incidentToast.hidden = true; });
  };
  const requestedIncidentId = page.dataset.focusIncidentId;
  if (isCityMap && requestedIncidentId) {
    const target = cityIncidents.find((incident) => incident.id === requestedIncidentId);
    if (target) focusIncident(target);
    else showIncidentToast('<span class="material-symbols-outlined">location_off</span><div><b>ไม่พบตำแหน่งของเหตุการณ์นี้</b><small>เหตุการณ์ยังไม่มีพิกัด หรืออยู่นอกพื้นที่ที่คุณดูได้</small></div>');
  }
  const pointsUrl = page.dataset.incidentPointsUrl;
  let knownIncidentIds = new Set(cityIncidents.map((incident) => incident.id));
  const refreshIncidentPoints = async () => {
    if (!pointsUrl || document.hidden) return;
    try {
      const response = await fetch(pointsUrl, { headers: { Accept: "application/json" } });
      const data = response.ok ? await response.json() : null;
      if (!Array.isArray(data)) return;
      const added = data.filter((incident) => !knownIncidentIds.has(incident.id));
      added.forEach((incident) => freshIncidentIds.add(incident.id));
      knownIncidentIds = new Set(data.map((incident) => incident.id));
      cityIncidents = data;
      renderCityIncidents();
      if (added.length) {
        const first = added[0];
        showIncidentToast(`<span class="material-symbols-outlined">campaign</span><div><b>แจ้งเหตุใหม่${added.length > 1 ? ` ${added.length} รายการ` : ""}</b><small>${escapeHtml(first.title || first.reference_code || "")}</small></div>`, first);
      }
    } catch (_error) { /* Keep the incidents already on the map. */ }
  };
  if (pointsUrl) {
    window.setInterval(refreshIncidentPoints, 30000);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) refreshIncidentPoints(); });
  }
});
