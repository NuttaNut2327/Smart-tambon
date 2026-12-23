// User forms can be injected into a modal after the page has loaded. Delegate
// subdistrict filtering from the document so it also survives form re-renders.
document.addEventListener("input", event => {
  const search = event.target.closest?.("[data-subdistrict-search]");
  if (!search) return;

  const form = search.closest("form");
  if (!form) return;

  const query = search.value.trim().toLocaleLowerCase();
  form.querySelectorAll("[data-subdistrict-option]").forEach(option => {
    option.hidden = query.length > 0 && !option.dataset.searchText.toLocaleLowerCase().includes(query);
  });
});

// Export menus can be added after the page loads; keep only the clicked menu open.
document.addEventListener("click", event => {
  const clickedMenu = event.target.closest?.(".dataset-export-menu");
  document.querySelectorAll(".dataset-export-menu[open]").forEach(menu => {
    if (menu !== clickedMenu || event.target.closest?.(".dataset-export-menu-options a")) menu.open = false;
  });
});

document.addEventListener("DOMContentLoaded", () => {
  const rulesList = document.querySelector("[data-rules-list]");
  if (rulesList) {
    const search = document.querySelector("[data-rule-search]");
    const filters = [...document.querySelectorAll("[data-rule-filter]")];
    const count = document.querySelector("[data-rule-count]");
    let activeType = "all";
    const applyRuleFilters = () => {
      const query = search.value.trim().toLowerCase();
      let visible = 0;
      rulesList.querySelectorAll("[data-rule-card]").forEach(card => {
        card.hidden = (activeType !== "all" && card.dataset.ruleType !== activeType) || !card.dataset.ruleSearch.includes(query);
        if (!card.hidden) visible += 1;
      });
      count.textContent = `แสดง ${visible} กฎ`;
    };
    search.addEventListener("input", applyRuleFilters);
    filters.forEach(button => button.addEventListener("click", () => {
      filters.forEach(item => item.classList.toggle("active", item === button));
      activeType = button.dataset.ruleFilter;
      applyRuleFilters();
    }));
  }
});

document.addEventListener("DOMContentLoaded", () => {
  if (!document.querySelector("#map") || !window.ol) return;
  const key = document.querySelector(".shell").dataset.maptilerKey?.trim();
  const esriSatelliteUrl = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}";
  const maptilerSatelliteUrl = key ? `https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key=${key}` : null;
  const street = new ol.layer.Tile({ source: new ol.source.OSM() });
  const satelliteSource = new ol.source.XYZ({
    url: maptilerSatelliteUrl || esriSatelliteUrl,
    attributions: key ? "© MapTiler © OpenStreetMap contributors" : "Tiles © Esri, Maxar, Earthstar Geographics",
    maxZoom: key ? 19 : 18,
    wrapX: false
  });
  let satelliteFallbackEnabled = false;
  satelliteSource.on("tileloaderror", () => {
    if (!maptilerSatelliteUrl || satelliteFallbackEnabled) return;
    satelliteFallbackEnabled = true;
    satelliteSource.setUrl(esriSatelliteUrl);
    satelliteSource.setAttributions("Tiles © Esri, Maxar, Earthstar Geographics");
  });
  const satellite = new ol.layer.Tile({ visible: false, source: satelliteSource });
  const highlight = new ol.layer.Vector({ source: new ol.source.Vector(), style: new ol.style.Style({
    stroke: new ol.style.Stroke({color:"#5f9279",width:5}), fill:new ol.style.Fill({color:"rgba(0,0,0,0)"}),
    image:new ol.style.Circle({radius:8,fill:new ol.style.Fill({color:"#438a61"}),stroke:new ol.style.Stroke({color:"white",width:3})})
  })});
  const siblingBoundaryStyle=new ol.style.Style({
      stroke:new ol.style.Stroke({color:"rgba(44,57,48,.9)",width:1.5}),
      fill:new ol.style.Fill({color:"rgba(44,57,48,.25)"})
    });
  const districtSubdistrictStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(44,57,48,.88)",width:1.25}),fill:new ol.style.Fill({color:"rgba(0,0,0,0)"})});
  const siblingBoundaries = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:feature=>feature.get("districtOnly") ? districtSubdistrictStyle : siblingBoundaryStyle
  });
  const districtBoundaryStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(44,57,48,.9)",width:2}),fill:new ol.style.Fill({color:"rgba(0,0,0,0)"})});
  const dimmedDistrictStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(44,57,48,.9)",width:1.5}),fill:new ol.style.Fill({color:"rgba(44,57,48,.22)"})});
  const districtBoundaries = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:feature=>selectedFeatureData?.properties?.level==="district" && String(feature.getId())!==String(selectedDistrictCode) ? dimmedDistrictStyle : districtBoundaryStyle
  });
  const overviewBoundaryStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(95,146,121,.8)",width:1.2}),fill:new ol.style.Fill({color:"rgba(95,146,121,.05)"})});
  const selectedProvinceOverviewStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(95,146,121,.8)",width:1.2}),fill:new ol.style.Fill({color:"rgba(0,0,0,0)"})});
  const dimmedProvinceStyle=new ol.style.Style({stroke:new ol.style.Stroke({color:"rgba(44,57,48,.78)",width:1.1}),fill:new ol.style.Fill({color:"rgba(44,57,48,.26)"})});
  const overviewBoundaries = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:feature=>{
      if(String(feature.getId())===String(selectedProvinceId)) return selectedProvinceOverviewStyle;
      return selectedFeatureData?.properties?.level==="province" ? dimmedProvinceStyle : overviewBoundaryStyle;
    }
  });
  // This only represents the temporary, user-drawn selection tool.  It is
  // intentionally separate from the selected province/district/subdistrict.
  let areaSelectionFilterGeometry=null;
  const placeConfig = {
    government:{color:"#2563a6",glyph:"building",icon:"account_balance"}, education:{color:"#d49a18",glyph:"ส",icon:"school"}, health:{color:"#d6455d",glyph:"+",icon:"heart_plus"}, culture:{color:"#7b57a6",glyph:"♜",icon:"folded_hands"}, tourism:{color:"#e06b2d",glyph:"★",icon:"star"}, transport:{color:"#168b8b",glyph:"↔",icon:"directions_car"}, service:{color:"#a34f85",glyph:"●",icon:"local_mall"}, emergency:{color:"#b4232f",glyph:"!",icon:"emergency_home"}
  };
  const placeCategoryTags={government:["government","municipality"],education:["school","university","library"],health:["hospital","clinic","pharmacy"],culture:["temple","mosque","church","museum"],tourism:["tourist attraction","hotel","park","viewpoint"],transport:["bus station","train station","pier","parking"],service:["restaurant","cafe","shopping","convenience"],emergency:["police","fire_station","rescue"]};
  const placeMarkerIcon = (color, glyph) => {
    const symbol = glyph === "building"
      ? '<path d="M13 27V14h16v13h-4v-5h-3v5h-3v-5h-3v5zm3-10h2v2h-2zm4 0h2v2h-2zm4 0h2v2h-2z" fill="#fff"/>'
      : `<text x="21" y="25" fill="#fff" font-family="Arial,sans-serif" font-size="15" font-weight="700" text-anchor="middle">${glyph}</text>`;
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="36" height="44" viewBox="0 0 42 52"><path d="M21 1C10 1 2 9.5 2 20c0 14.2 19 30.4 19 30.4S40 34.2 40 20C40 9.5 32 1 21 1z" fill="${color}" stroke="#fff" stroke-width="3"/>${symbol}</svg>`;
    return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  };
  const isPlaceInsideManualSelection = feature => !areaSelectionFilterGeometry || areaSelectionFilterGeometry.intersectsCoordinate(feature.getGeometry().getCoordinates());
  const placeMarkerStyle = config => {
    const selectedStyle=new ol.style.Style({image:new ol.style.Icon({src:placeMarkerIcon(config.color,""),anchor:[0.5,1],anchorXUnits:"fraction",anchorYUnits:"fraction"}),text:new ol.style.Text({text:config.icon,font:'20px "Material Symbols Outlined"',fill:new ol.style.Fill({color:"#fff"}),offsetY:-25})});
    const mutedStyle=new ol.style.Style({image:new ol.style.Icon({src:placeMarkerIcon(config.color,""),opacity:.58,anchor:[0.5,1],anchorXUnits:"fraction",anchorYUnits:"fraction"}),text:new ol.style.Text({text:config.icon,font:'20px "Material Symbols Outlined"',fill:new ol.style.Fill({color:"rgba(255,255,255,.72)"}),offsetY:-25})});
    return feature=>isPlaceInsideManualSelection(feature) ? selectedStyle : mutedStyle;
  };
  const placeLayers = {};
  Object.entries(placeConfig).forEach(([category, config]) => {
    placeLayers[category] = new ol.layer.Vector({
      source:new ol.source.Vector(),
      style:placeMarkerStyle(config)
    });
  });
  const importedSelectedStyle=new ol.style.Style({image:new ol.style.Icon({src:placeMarkerIcon("#5f9279","+"),anchor:[0.5,1],anchorXUnits:"fraction",anchorYUnits:"fraction"})});
  const importedMutedStyle=new ol.style.Style({image:new ol.style.Icon({src:placeMarkerIcon("#89796a","+"),anchor:[0.5,1],anchorXUnits:"fraction",anchorYUnits:"fraction"})});
  const importedPlacesLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:feature=>isPlaceInsideManualSelection(feature) ? importedSelectedStyle : importedMutedStyle
  });
  const importedDatasetLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:feature=>feature.get("data_type")==="agencies"
      ? placeMarkerStyle(placeConfig.government)(feature)
      : feature.get("data_type")==="location_trackers"
      ? new ol.style.Style({image:new ol.style.Circle({radius:9,fill:new ol.style.Fill({color:"#2f7fb8"}),stroke:new ol.style.Stroke({color:"#fff",width:3})}),text:new ol.style.Text({text:feature.get("name") || feature.get("sensor_id") || "",offsetY:-18,font:"600 11px sans-serif",fill:new ol.style.Fill({color:"#1f4f73"}),stroke:new ol.style.Stroke({color:"#fff",width:3})})})
      : new ol.style.Style({image:new ol.style.Circle({radius:8,fill:new ol.style.Fill({color:"#795f94"}),stroke:new ol.style.Stroke({color:"#fff",width:2})})})
  });
  const villageBoundaryLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:new ol.style.Style({
      stroke:new ol.style.Stroke({color:"#355f7a",width:3}),
      fill:new ol.style.Fill({color:"rgba(53,95,122,0)"}),
      text:new ol.style.Text({font:"600 11px sans-serif",fill:new ol.style.Fill({color:"#674427"}),stroke:new ol.style.Stroke({color:"#fff",width:3}),overflow:true})
    })
  });
  const waterStationLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:new ol.style.Style({
      image:new ol.style.Circle({radius:7,fill:new ol.style.Fill({color:"#438f86"}),stroke:new ol.style.Stroke({color:"#fff",width:2})})
    })
  });
  const cctvLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    zIndex:20,
    style:feature=>window.SmartTambonCctv?.markerStyle(feature.get("cctv_camera")?.status)
  });
  const activityLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    zIndex:21,
    style:feature=>window.SmartTambonActivities?.markerStyle(feature.get("activity"),()=>activityLayer.changed())
  });
  const hotspotLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    zIndex:18,
    style:feature=>window.SmartTambonHotspots?.markerStyle(feature.get("fire_hotspot"))
  });
  // GISTDA disaster layers: drought (DRI+) and flood map tiles, flood polygons and VIIRS hotspots.
  const gistdaDroughtLayer = new ol.layer.Tile({ visible:false, opacity:.7, zIndex:12, source:window.SmartTambonGistda?.tileSource("drought") });
  const gistdaFloodTileLayer = new ol.layer.Tile({ visible:false, opacity:.75, zIndex:13 });
  const gistdaFloodLayer = new ol.layer.Vector({ source:new ol.source.Vector(), visible:false, zIndex:14, style:()=>window.SmartTambonGistda?.floodStyle });
  const gistdaHotspotLayer = new ol.layer.Vector({ source:new ol.source.Vector(), visible:false, zIndex:17, style:()=>window.SmartTambonGistda?.hotspotStyle });
  // Building footprints (vector tiles from the tile server set in system settings); drawn only when zoomed in.
  const buildingTilesConfig=(()=>{ try { return JSON.parse(document.querySelector(".dashboard-shell")?.dataset.buildingTiles || "null"); } catch(_error) { return null; } })();
  const buildings=window.SmartTambonBuildings?.createLayer(buildingTilesConfig) || { layer:new ol.layer.Vector({ visible:false }), ready:Promise.reject(new Error("ไม่พบโมดูลชั้นอาคาร")), select:()=>{}, minZoom:15 };
  buildings.ready.catch(()=>{});
  const buildingLayer=buildings.layer;
  const disasterEventColors=JSON.parse(document.querySelector("[data-disaster-event-toggle]")?.dataset.colors || "{}");
  const disasterEventLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    visible:false,
    zIndex:15,
    // Draw large footprints first so small ones on top stay visible and clickable.
    renderOrder:(a,b)=>ol.extent.getArea(b.getGeometry().getExtent())-ol.extent.getArea(a.getGeometry().getExtent()),
    style:feature=>window.SmartTambonDisasterEvents?.style(feature.get("disaster_event"),disasterEventColors)
  });
  const projectLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    zIndex:19,
    style:feature=>window.SmartTambonProjects?.markerStyle(feature.get("project")?.status)
  });
  const cropPlotLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    visible:false,
    zIndex:16,
    style:new ol.style.Style({
      stroke:new ol.style.Stroke({color:"#d14a3f",width:2.5}),
      fill:new ol.style.Fill({color:"rgba(209,74,63,.12)"})
    })
  });
  const areaSelectionLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:new ol.style.Style({
      stroke:new ol.style.Stroke({color:"#438a61",width:3,lineDash:[8,5]}),
      fill:new ol.style.Fill({color:"rgba(95,146,121,.16)"}),
      image:new ol.style.Circle({radius:7,fill:new ol.style.Fill({color:"#438a61"}),stroke:new ol.style.Stroke({color:"white",width:2})})
    })
  });
  const areaSelectionDimLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:new ol.style.Style({fill:new ol.style.Fill({color:"rgba(44,57,48,.48)"})})
  });
  const areaSelectionEndpointsLayer = new ol.layer.Vector({
    source:new ol.source.Vector(),
    style:new ol.style.Style({image:new ol.style.Circle({radius:7,fill:new ol.style.Fill({color:"#438a61"}),stroke:new ol.style.Stroke({color:"white",width:3})})})
  });
  const map = new ol.Map({ target:"map", layers:[street,satellite,overviewBoundaries,districtBoundaries,siblingBoundaries,highlight,villageBoundaryLayer,...Object.values(placeLayers),importedPlacesLayer,importedDatasetLayer,waterStationLayer,buildingLayer,gistdaDroughtLayer,gistdaFloodTileLayer,gistdaFloodLayer,disasterEventLayer,cropPlotLayer,gistdaHotspotLayer,hotspotLayer,projectLayer,cctvLayer,activityLayer,areaSelectionDimLayer,areaSelectionLayer,areaSelectionEndpointsLayer], view:new ol.View({center:ol.proj.fromLonLat([100.5018,13.7563]),zoom:6,minZoom:5,maxZoom:19,extent:ol.proj.get("EPSG:3857").getExtent()}) });
  window.smartCityMap=map;
  fetch("/api/imported_datasets",{headers:{Accept:"application/json"}}).then(response=>response.ok?response.json():null).then(data=>{
    if(!data)return;
    const features=new ol.format.GeoJSON().readFeatures(data,{featureProjection:"EPSG:3857"});
    const villageBoundaries=features.filter(feature=>feature.get("data_type")==="village_boundaries");
    villageBoundaryGeoJson={type:"FeatureCollection",features:data.features.filter(feature=>feature.properties?.data_type==="village_boundaries")};
    villageBoundaries.forEach(feature=>feature.setStyle(new ol.style.Style({stroke:new ol.style.Stroke({color:"#355f7a",width:3}),fill:new ol.style.Fill({color:"rgba(53,95,122,0)"}),text:new ol.style.Text({text:feature.get("village_name") || `หมู่ ${feature.get("village_number") || ""}`,font:"600 11px sans-serif",fill:new ol.style.Fill({color:"#674427"}),stroke:new ol.style.Stroke({color:"#fff",width:3}),overflow:true})})));
    villageBoundaryLayer.getSource().addFeatures(villageBoundaries);
    importedDatasetLayer.getSource().addFeatures(features.filter(feature=>feature.get("data_type")!=="village_boundaries"));
    if(cesiumMode) syncCesiumVillageBoundaries();
    const trackerDatasetIds=new Set((data.datasets || []).filter(dataset=>dataset.data_type==="location_trackers").map(dataset=>dataset.id));
    if(trackerDatasetIds.size) startLocationTrackerRefresh(trackerDatasetIds);
  }).catch(error=>console.warn("Unable to load imported dataset layers",error));
  // ข้อมูลตำแหน่งเป็นชั้นข้อมูลแบบ Realtime: ดึงตำแหน่งล่าสุดของอุปกรณ์มาขยับหมุดบนแผนที่เป็นระยะ
  function startLocationTrackerRefresh(datasetIds){
    const refresh=()=>fetch("/api/sensors?type=location",{headers:{Accept:"application/json"}}).then(response=>response.ok?response.json():[]).then(trackers=>{
      const source=importedDatasetLayer.getSource();
      trackers.forEach(tracker=>{
        if(!datasetIds.has(tracker.dataset_id) || tracker.latitude==null || tracker.longitude==null) return;
        const coordinate=ol.proj.fromLonLat([Number(tracker.longitude),Number(tracker.latitude)]);
        const feature=source.getFeatures().find(item=>item.get("data_type")==="location_trackers" && item.get("dataset_id")===tracker.dataset_id && String(item.get("sensor_id"))===tracker.sensor_id);
        if(feature){
          feature.getGeometry().setCoordinates(coordinate);
          feature.set("observed_at",tracker.latest?.observed_at);
          feature.set("speed_kmh",tracker.latest?.speed_kmh);
        }else{
          source.addFeature(new ol.Feature({geometry:new ol.geom.Point(coordinate),data_type:"location_trackers",dataset_id:tracker.dataset_id,sensor_id:tracker.sensor_id,observed_at:tracker.latest?.observed_at,speed_kmh:tracker.latest?.speed_kmh}));
        }
      });
    }).catch(error=>console.warn("Unable to refresh location trackers",error));
    setInterval(()=>{ if(!document.hidden) refresh(); },15000);
  }
  const mapLayerList=document.querySelector(".layer-list");
  if(mapLayerList && !mapLayerList.querySelector("[data-village-boundary-toggle]")){
    const label=document.createElement("label");
    label.innerHTML='<input type="checkbox" checked data-village-boundary-toggle><span class="layer-dot village-boundary"></span><b>ขอบเขตหมู่บ้าน</b><small>ข้อมูลที่บันทึก</small>';
    mapLayerList.append(label);
    label.querySelector("input").addEventListener("change",event=>{villageBoundaryVisible=event.target.checked;villageBoundaryLayer.setVisible(villageBoundaryVisible);if(cesiumVillageBoundaryDataSource)cesiumVillageBoundaryDataSource.show=villageBoundaryVisible;});
  }
  const disasterWorkspace=document.querySelector(".disaster-workspace");
  if(disasterWorkspace){
    const disasterEventList=disasterWorkspace.querySelector(".disaster-event-list");
    document.querySelector("#overview")?.remove();
    const disasterMapSection=document.querySelector("#map-section");
    if(disasterEventList && disasterMapSection){
      disasterMapSection.append(disasterEventList);
      disasterMapSection.classList.add("disaster-map-with-events");
    }
    const [lon,lat]=disasterWorkspace.dataset.disasterCenter.split(",").map(Number);
    const events={flood:{title:"น้ำเอ่อล้นตลิ่ง ชุมชนริมแม่น้ำ",location:"พื้นที่ริมน้ำ · วันนี้ 13:42",severity:"เร่งด่วน",point:[lon+.008,lat+.004],people:"1,840 คน",households:"612 หลัง",places:"8 แห่ง",shelters:"3 แห่ง",pumps:"12 เครื่อง",staff:"48 คน",water:"5,520 ลิตร",food:"5,520 มื้อ",kits:"612 ชุด",note:"เตรียมรองรับการอพยพและการช่วยเหลือภายใน 24 ชั่วโมง"},rain:{title:"ฝนตกหนักต่อเนื่อง",location:"เขตพื้นที่ลุ่มต่ำ · วันนี้ 11:15",severity:"เฝ้าระวัง",point:[lon-.01,lat+.006],people:"760 คน",households:"248 หลัง",places:"4 แห่ง",shelters:"1 แห่ง",pumps:"6 เครื่อง",staff:"24 คน",water:"2,280 ลิตร",food:"2,280 มื้อ",kits:"248 ชุด",note:"ติดตามฝนสะสมและเปิดเครื่องสูบน้ำในจุดเสี่ยง"},fire:{title:"ไฟไหม้หญ้าพื้นที่ว่าง",location:"แนวชุมชน · 2 ก.ย. 18:40",severity:"ติดตาม",point:[lon+.006,lat-.008],people:"120 คน",households:"36 หลัง",places:"1 แห่ง",shelters:"-",pumps:"-",staff:"18 คน",water:"1,000 ลิตร",food:"360 มื้อ",kits:"36 ชุด",note:"กันแนวไฟและเตรียมหน่วยสนับสนุนใกล้เคียง"}};
    const source=new ol.source.Vector(), layer=new ol.layer.Vector({source,style:new ol.style.Style({image:new ol.style.Circle({radius:15,fill:new ol.style.Fill({color:"#b94050"}),stroke:new ol.style.Stroke({color:"#fff",width:3})}),text:new ol.style.Text({text:"!",font:"700 16px sans-serif",fill:new ol.style.Fill({color:"#fff"})})})});map.addLayer(layer);
    Object.entries(events).forEach(([id,event])=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat(event.point)),event:id})));
    const set=(id)=>{const event=events[id];document.querySelectorAll(".disaster-event").forEach(button=>button.classList.toggle("active",button.dataset.event===id));[["disaster-title",event.title],["disaster-location",event.location],["disaster-severity",event.severity],["impact-people",event.people],["impact-households",event.households],["impact-places",event.places],["resource-shelters",event.shelters],["resource-pumps",event.pumps],["resource-staff",event.staff],["resource-water",event.water],["resource-food",event.food],["resource-kits",event.kits],["preparedness-note",event.note],["disaster-map-note",`กำลังโฟกัส: ${event.location}`]].forEach(([key,value])=>{const node=document.querySelector(`#${key}`);if(node)node.textContent=value});map.getView().animate({center:ol.proj.fromLonLat(event.point),zoom:15,duration:500});};
    document.querySelectorAll(".disaster-event").forEach(button=>button.addEventListener("click",()=>set(button.dataset.event)));set("flood");
  }
  const overviewPage=document.querySelector(".page-overview");
  if(overviewPage){
    const overviewData=JSON.parse(document.querySelector("#overview-dashboard-data")?.textContent || "{}");
    const taskItems=overviewData.tasks || [];
    const taskFilterLabels={pending:"รอรับเรื่อง",in_progress:"กำลังดำเนินการ"};
    const escapeOverview=(value)=>String(value ?? "").replace(/[&<>'"]/g,character=>({"&":"&amp;","<":"&lt;",">":"&gt;","'":"&#39;",'"':"&quot;"})[character]);
    const mapSection=document.querySelector("#map-section");
    if(mapSection){
      const taskPanel=document.createElement("section");
      taskPanel.className="overview-task-panel";
      const taskRows=taskItems.length ? taskItems.map((task,index)=>`<button type="button" class="overview-task ${task.level}" data-task-status="${task.status}" data-task-index="${index}"><span class="task-status-dot"></span><span class="task-content"><b>${escapeOverview(task.title)}</b><small class="task-location"><span class="material-symbols-outlined">location_on</span><span data-task-address>${escapeOverview(task.place)}</span></small><small class="task-time">แจ้งเมื่อ ${escapeOverview(task.time)}</small></span><span class="task-card-meta"><em class="task-severity ${task.level}">${escapeOverview(task.severity_label)}</em><strong class="task-state">${escapeOverview(task.status_label)}</strong></span></button>`).join("") : '<div class="overview-task-empty"><span class="material-symbols-outlined">task_alt</span><b>ไม่มีงานที่รอดำเนินการ</b><small>เหตุการณ์ทั้งหมดดำเนินการเรียบร้อยแล้ว</small></div>';
      const taskFilters=Object.entries(taskFilterLabels).map(([status,label])=>`<button data-task-filter="${status}">${label} (${taskItems.filter(task=>task.status===status).length})</button>`).join("");
      taskPanel.innerHTML=`<div class="overview-panel-heading"><div><h2>งานที่ต้องดำเนินการ</h2><p>รอรับเรื่องก่อน แล้วเรียงตามระดับความเร่งด่วน</p></div><b>${taskItems.length} งาน</b></div><div class="overview-task-filters"><button class="active" data-task-filter="all">ทั้งหมด (${taskItems.length})</button>${taskFilters}</div><div class="overview-task-list">${taskRows}</div>`;
      mapSection.prepend(taskPanel);
      taskPanel.classList.toggle("has-scroll",taskItems.length>4);
      if(taskItems.length>4){
        const mapCard=mapSection.querySelector(".map-card");
        const mapWrap=mapCard?.querySelector(".map-wrap");
        const syncTaskPanelHeight=()=>{
          if(!mapCard || !mapWrap) return;
          const toolbarHeight=mapCard.querySelector(".map-toolbar")?.getBoundingClientRect().height || 0;
          taskPanel.style.height=`${Math.ceil(mapWrap.getBoundingClientRect().height+toolbarHeight)}px`;
        };
        requestAnimationFrame(syncTaskPanelHeight);
        window.ResizeObserver && mapWrap && new ResizeObserver(syncTaskPanelHeight).observe(mapWrap);
      }
      mapSection.classList.add("overview-map-workspace");
      const baseline=document.createElement("section");
      baseline.className="overview-baseline";
      const overviewAreaName=overviewPage.dataset.areaName || "พื้นที่รับผิดชอบ";
      const baselineData=overviewData.baseline || {};
      const numberText=(value)=>Number(value || 0).toLocaleString("th-TH");
      const populationAreas=baselineData.population_by_area || [];
      const jurisdictionAreas=baselineData.jurisdiction || [];
      const districtNames=[...new Set(jurisdictionAreas.map(area=>area.district_name).filter(Boolean))];
      const subdistrictNames=[...new Set(jurisdictionAreas.flatMap(area=>(area.subdistricts || []).map(subdistrict=>subdistrict.name)).filter(Boolean))];
      const jurisdictionSubdistrictCount=jurisdictionAreas.reduce((total,area)=>total+(area.subdistricts || []).length,0);
      const villageNames=populationAreas.flatMap(area=>(area.villages || []).map(village=>`${village.village_number ? `หมู่ ${numberText(village.village_number)} ` : ""}${village.village_name || "ไม่ระบุชื่อหมู่บ้าน"}`));
      const jurisdictionRows=`<div><dt>อำเภอ</dt><dd>${districtNames.length ? districtNames.map(escapeOverview).join(", ") : "ไม่ระบุ"}</dd></div><div><dt>ตำบล</dt><dd>${subdistrictNames.length ? subdistrictNames.map(escapeOverview).join(", ") : "ไม่ระบุ"}</dd></div><div><dt>หมู่บ้าน</dt><dd>${villageNames.length ? villageNames.map(escapeOverview).join(", ") : "ยังไม่มีข้อมูลหมู่บ้าน"}</dd></div>`;
      const populationAreaRows=populationAreas.map((area,areaIndex)=>{const villages=area.villages || [];const totalSubdistrictPopulation=Math.max(Number(area.population)||0,1);return `<details class="population-subdistrict" ${areaIndex===0?"open":""}><summary><span><small>ตำบล</small><b>${escapeOverview(area.subdistrict_name)}</b></span><strong>${numberText(area.population)} <small>คน</small></strong><i class="material-symbols-outlined">expand_more</i></summary><div class="population-subdistrict-bars">${villages.map((village,index)=>`<div class="population-bar-row"><div><span>${village.village_number ? `หมู่ ${numberText(village.village_number)} · ` : ""}${escapeOverview(village.village_name)}</span><b>${numberText(village.population)} <small>คน</small></b></div><span class="population-bar-track"><i class="bar-color-${index%5}" style="width:${Math.max(2,(Number(village.population)||0)/totalSubdistrictPopulation*100)}%"></i></span></div>`).join("")}</div></details>`}).join("") || '<p class="overview-data-empty">ยังไม่มีชุดข้อมูลประชากรที่นำเข้า</p>';
      const resourceRows=(baselineData.resources || []).map(row=>`<li><span>${escapeOverview(row.name)}</span><b><span class="resource-total">ทั้งหมด ${numberText(row.total)} ${escapeOverview(row.unit)}</span><small>ไม่พร้อม ${numberText(row.unavailable)} ${escapeOverview(row.unit)}</small><strong>พร้อม ${numberText(row.ready)} ${escapeOverview(row.unit)}</strong></b></li>`).join("") || '<li class="overview-data-empty">ยังไม่มีข้อมูลทรัพยากร</li>';
      const teamRows=(baselineData.teams || []).map(row=>`<li><span>${escapeOverview(row.name)}</span><b><span class="team-total">ทั้งหมด ${numberText(row.total)} คน</span><small>ไม่พร้อม ${numberText(row.unavailable)} คน</small><strong>พร้อม ${numberText(row.ready)} คน</strong></b></li>`).join("") || '<li class="overview-data-empty">ยังไม่มีข้อมูลทีมปฏิบัติงาน</li>';
      baseline.innerHTML=`<div class="overview-baseline-heading"><div><h2>ข้อมูลพื้นฐานของตำบล</h2><p>ข้อมูลจริงจากชุดข้อมูลที่เปิดใช้งานล่าสุด</p></div></div><div class="overview-baseline-grid"><article class="area-facts"><h3 data-overview-area-heading>ข้อมูลทั่วไปของพื้นที่</h3><div class="fact-kpis"><div><b>${numberText(baselineData.area_sq_km)}</b><small>ตร.กม.<br>พื้นที่ทั้งหมด</small></div><div><b>${numberText(jurisdictionSubdistrictCount)}</b><small>ตำบล<br>พื้นที่รับผิดชอบ</small></div><div><b>${numberText(baselineData.villages)}</b><small>หมู่บ้าน<br>พื้นที่ดูแล</small></div></div><dl><div><dt>ประเภทองค์กร</dt><dd>${escapeOverview(baselineData.organization_type || "ยังไม่ระบุ")}</dd></div><div><dt>พื้นที่ติดต่อ</dt><dd data-overview-area-name></dd></div>${jurisdictionRows}</dl></article><article class="population-facts population-dashboard"><h3>ประชากรในพื้นที่รับผิดชอบ</h3><strong class="population-grand-total">${numberText(baselineData.population)} <small>คนทั้งหมด</small></strong><div class="population-bar-list">${populationAreaRows}</div></article><article class="resource-facts"><h3>ทรัพยากรในตำบล</h3><ul>${resourceRows}</ul></article><article class="team-facts"><h3>ทีมงานในพื้นที่</h3><ul>${teamRows}</ul></article></div>`;
      baseline.querySelector("[data-overview-area-heading]").textContent=`ข้อมูลทั่วไปของ${overviewAreaName}`;
      baseline.querySelector("[data-overview-area-name]").textContent=overviewAreaName;
      const environmentData=overviewData.environment || [];
      const observedTime=(value)=>{
        if(!value) return "ไม่ระบุเวลา";
        const parts=Object.fromEntries(new Intl.DateTimeFormat("th-TH-u-nu-latn",{day:"numeric",month:"short",year:"numeric",hour:"2-digit",minute:"2-digit",hourCycle:"h23",timeZone:"Asia/Bangkok"}).formatToParts(new Date(value)).map(part=>[part.type,part.value]));
        return `${parts.day} ${parts.month} ${parts.year} ${parts.hour}:${parts.minute} น.`;
      };
      const hasMetricValue=(row,key)=>row[key]!==null&&row[key]!==undefined&&row[key]!==""&&Number.isFinite(Number(row[key]));
      const metricSummary=(key)=>environmentData.filter(row=>hasMetricValue(row,key)).sort((a,b)=>Number(b[key])-Number(a[key]));
      const pm25Rows=environmentData.filter(row=>hasMetricValue(row,"pm25")).sort((a,b)=>{
        const sourceRank=row=>({own_sensor:0,thaiwater:1,gistda:2}[row.pm25_source]??3);
        return sourceRank(a)-sourceRank(b)||Number(b.pm25)-Number(a.pm25);
      });
      const temperatureRows=metricSummary("temperature_c");
      const rainRows=environmentData.filter(row=>hasMetricValue(row,"rain_24h_mm")).sort((a,b)=>{
        const sourceRank=row=>row.rain_source==="dwr"?0:1;
        return sourceRank(a)-sourceRank(b)||Number(b.rain_24h_mm)-Number(a.rain_24h_mm);
      });
      const pm25Status=(value)=>value>75?["มีผลกระทบต่อสุขภาพมาก","pm-danger"]:value>37.5?["มีผลกระทบต่อสุขภาพ","pm-unhealthy"]:value>25?["ปานกลาง","pm-moderate"]:value>15?["ดี","pm-good"]:["ดีมาก","pm-very-good"];
      const temperatureStatus=(value)=>value>=40?["ร้อนจัด","danger"]:value>=35?["อากาศร้อน","watch"]:["ปกติ","safe"];
      const rainStatus=(value)=>value>90?["ฝนตกหนักมาก","danger"]:value>35?["ฝนตกหนัก","danger"]:value>10?["ฝนปานกลาง","watch"]:value>0?["ฝนเล็กน้อย","safe"]:["ไม่มีฝน","safe"];
      const environmentMetric=(options)=>{
        const rows=options.rows, highest=rows[0];
        if(!highest) return `<article class="environment-summary-card unavailable"><span class="material-symbols-outlined">${options.icon}</span><div><h3>${options.title}</h3><strong>ยังไม่มีข้อมูล</strong><p>ระบบจะลองดึงข้อมูลอีกครั้งในรอบถัดไป</p></div></article>`;
        const [status,tone]=options.status(Number(highest[options.key]));
        const stationName=options.stationKey&&highest[options.stationKey];
        const measuredSource=options.sourceKey&&["dwr","thaiwater","own_sensor"].includes(highest[options.sourceValueKey]);
        const areaLabel=measuredSource ? `สถานีในตำบล${escapeOverview(highest.subdistrict_name)}` : environmentData.length===1 ? `ตำบล${escapeOverview(highest.subdistrict_name)}` : `สูงสุดที่ตำบล${escapeOverview(highest.subdistrict_name)}`;
        const sourceLabel=options.sourceKey&&highest[options.sourceKey] ? `<small class="environment-source">${escapeOverview(highest[options.sourceKey])}${stationName?` · ${escapeOverview(stationName)}`:""}</small>` : "";
        const viewAll=environmentData.length>1 ? `<button type="button" class="environment-view-all" data-environment-metric="${options.key}">ดูข้อมูลทั้งหมด <i class="material-symbols-outlined">arrow_forward</i></button>` : "";
        return `<article class="environment-summary-card ${tone}"><span class="material-symbols-outlined">${options.icon}</span><div class="environment-card-content"><h3>${options.title}</h3><strong>${numberText(highest[options.key])} <small>${options.unit}</small></strong><p>${areaLabel}</p>${sourceLabel}</div><aside class="environment-card-meta"><em>${status}</em><small class="environment-updated">อัปเดต ${observedTime(highest[options.timeKey])}${highest.stale&&highest.rain_source!=="dwr"?" · ข้อมูลล่าสุดที่มี":""}</small></aside>${viewAll}</article>`;
      };
      const environmentMetrics=[
        {title:"PM2.5 ชั่วโมงล่าสุด",icon:"air",rows:pm25Rows,key:"pm25",unit:"µg/m³",timeKey:"pm25_observed_at",sourceKey:"pm25_source_label",sourceValueKey:"pm25_source",stationKey:"pm25_station_name",status:pm25Status},
        {title:"อุณหภูมิ",icon:"thermostat",rows:temperatureRows,key:"temperature_c",unit:"°C",timeKey:"temperature_observed_at",sourceKey:"temperature_source_label",sourceValueKey:"temperature_source",stationKey:"temperature_station_name",status:temperatureStatus},
        {title:"ปริมาณฝน",icon:"rainy",rows:rainRows,key:"rain_24h_mm",unit:"มม.",timeKey:"rain_observed_at",sourceKey:"rain_source_label",sourceValueKey:"rain_source",stationKey:"rain_station_name",status:rainStatus}
      ];
      const environmentalSection=document.createElement("section");
      environmentalSection.className="overview-environment";
      environmentalSection.innerHTML=`<div class="overview-environment-heading"><div><h2>สภาพอากาศและคุณภาพอากาศในพื้นที่</h2><p>ข้อมูลรายตำบล อัปเดตทุก 15 นาที</p></div><small>แหล่งข้อมูลระบุแยกในการ์ดแต่ละรายการ</small></div><div class="overview-environment-grid">${environmentMetrics.map(environmentMetric).join("")}</div>`;
      const environmentDialog=document.createElement("dialog");
      environmentDialog.className="environment-dialog";
      document.body.append(environmentDialog);
      environmentDialog.addEventListener("click",event=>{
        if(event.target!==environmentDialog)return;
        const bounds=environmentDialog.getBoundingClientRect();
        const clickedOutside=event.clientX<bounds.left||event.clientX>bounds.right||event.clientY<bounds.top||event.clientY>bounds.bottom;
        if(clickedOutside)environmentDialog.close();
      });
      const showEnvironmentDetails=(metric)=>{
        const rows=[...environmentData].sort((a,b)=>String(a.subdistrict_name).localeCompare(String(b.subdistrict_name),"th"));
        environmentDialog.innerHTML=`<div class="environment-dialog-heading"><div><span class="material-symbols-outlined">${metric.icon}</span><div><h2>${metric.title}</h2><p>ข้อมูลทุกตำบลในพื้นที่รับผิดชอบ</p></div></div><button type="button" aria-label="ปิด">×</button></div><div class="environment-dialog-list">${rows.map(row=>{const available=hasMetricValue(row,metric.key);const value=available?Number(row[metric.key]):null;const status=available?metric.status(value):["ไม่มีข้อมูล","unavailable"];const stationName=metric.stationKey&&row[metric.stationKey];const stationId=metric.key==="pm25"?row.pm25_station_id:row.rain_station_code;const source=metric.sourceKey&&row[metric.sourceKey]?`<small class="environment-dialog-source">${escapeOverview(row[metric.sourceKey])}${stationName?` · ${escapeOverview(stationName)}${stationId?` (${escapeOverview(stationId)})`:""}`:""}</small>`:"";return `<article><div><b>ตำบล${escapeOverview(row.subdistrict_name)}</b><small>อัปเดต ${observedTime(row[metric.timeKey])}${row.stale&&!["dwr","thaiwater","own_sensor"].includes(row[metric.sourceValueKey])?" · ข้อมูลล่าสุดที่มี":""}</small>${source}</div><strong>${available?numberText(value):"—"} <small>${available?metric.unit:""}</small></strong><em class="${status[1]}">${status[0]}</em></article>`}).join("")}</div>`;
        environmentDialog.showModal();
        environmentDialog.querySelector(".environment-dialog-heading button")?.addEventListener("click",()=>environmentDialog.close());
      };
      environmentalSection.querySelectorAll("[data-environment-metric]").forEach(button=>button.addEventListener("click",()=>{const metric=environmentMetrics.find(item=>item.key===button.dataset.environmentMetric);if(metric)showEnvironmentDetails(metric)}));
      const dailyStatus=document.createElement("section");
      dailyStatus.className="daily-status-card";
      const hazardRows=(overviewData.hazards || []).map(hazard=>`<article class="${hazard.tone}"><i class="material-symbols-outlined">${hazard.icon}</i><div><b>${escapeOverview(hazard.name)}</b><small>${escapeOverview(hazard.detail || (hazard.count ? `${numberText(hazard.count)} เหตุการณ์` : "ไม่มีรายงานเหตุ"))}</small><em>${escapeOverview(hazard.status_label || (hazard.count ? "มีเหตุการณ์" : "ปกติ"))}</em></div></article>`).join("");
      dailyStatus.innerHTML=`<div class="daily-status-heading"><div><h2>สถานะภัยในพื้นที่ตอนนี้</h2></div></div><div class="daily-status-list">${hazardRows}</div>`;
      mapSection.before(dailyStatus);
      mapSection.after(baseline);
      mapSection.after(environmentalSection);
      const dialog=document.createElement("dialog");
      dialog.className="overview-task-dialog";
      document.body.append(dialog);
      const showTask=(task)=>{dialog.innerHTML=`<button type="button" class="overview-dialog-close" aria-label="ปิด">×</button><header><span class="${task.level}">${escapeOverview(task.severity_label)}</span><small>รหัสเหตุการณ์ ${escapeOverview(task.reference_code)}</small><h2>${escapeOverview(task.title)}</h2><p>ที่อยู่โดยประมาณ: ${escapeOverview(task.place)} · ${escapeOverview(task.time)}</p></header><div class="overview-dialog-grid"><section><h3>รายละเอียดเหตุที่ได้รับแจ้ง</h3><dl><div><dt>ผู้แจ้งเหตุ</dt><dd>${escapeOverview(task.reporter)}</dd></div><div><dt>รายละเอียด</dt><dd>${escapeOverview(task.detail)}</dd></div><div><dt>ผลกระทบเบื้องต้น</dt><dd>${escapeOverview(task.impact)}</dd></div></dl></section><section><h3>การดำเนินงาน</h3><dl><div><dt>สถานะ</dt><dd>${escapeOverview(task.status_label)}</dd></div><div><dt>ผู้รับผิดชอบหลัก</dt><dd>${escapeOverview(task.team)}</dd></div></dl><h4>สิ่งที่ต้องทำต่อ</h4><ul>${(task.next || []).map(item=>`<li>${escapeOverview(item)}</li>`).join("")}</ul></section></div>`;dialog.showModal();dialog.querySelector(".overview-dialog-close")?.addEventListener("click",()=>dialog.close())};
      taskPanel.querySelectorAll(".overview-task").forEach(button=>button.addEventListener("click",()=>showTask(taskItems[Number(button.dataset.taskIndex)])));
      taskPanel.querySelectorAll("[data-task-filter]").forEach(button=>button.addEventListener("click",()=>{taskPanel.querySelectorAll("[data-task-filter]").forEach(item=>item.classList.toggle("active",item===button));taskPanel.querySelectorAll(".overview-task").forEach(task=>task.hidden=button.dataset.taskFilter!=="all"&&task.dataset.taskStatus!==button.dataset.taskFilter)}));
      taskItems.forEach(async(task,index)=>{
        if(task.approximate_address || !Number.isFinite(Number(task.latitude)) || !Number.isFinite(Number(task.longitude))) return;
        try{
          const response=await fetch(`/api/reverse_geocode?lat=${encodeURIComponent(task.latitude)}&lon=${encodeURIComponent(task.longitude)}`,{headers:{Accept:"application/json"}});
          const result=await response.json();
          if(!response.ok || !result.address) return;
          task.place=result.address;
          task.approximate_address=true;
          const location=taskPanel.querySelector(`.overview-task[data-task-index="${index}"] [data-task-address]`);
          if(location) location.textContent=result.address;
        }catch(_error){ /* Keep the stored location text when reverse geocoding is unavailable. */ }
      });
    }
  }
  const terrainSourceNotice=document.createElement("a");
  terrainSourceNotice.id="terrain-source-notice";
  terrainSourceNotice.href="https://registry.opendata.aws/terrain-tiles/";
  terrainSourceNotice.target="_blank";
  terrainSourceNotice.rel="noopener";
  terrainSourceNotice.textContent="แผนที่ฐาน: Esri World Imagery · ความสูงภูมิประเทศ: AWS Open Data Terrain Tiles";
  document.querySelector(".map-wrap").appendChild(terrainSourceNotice);
  const terrainElevationLegend=document.createElement("section");
  terrainElevationLegend.id="terrain-elevation-legend";
  terrainElevationLegend.innerHTML='<div class="terrain-legend-heading"><b>สีและเงาตามระดับความสูง</b><button type="button" id="terrain-color-toggle" class="terrain-switch is-on" role="switch" aria-checked="true" aria-label="เปิดหรือปิดสีแสดงระดับความสูง"><span></span></button></div><span class="terrain-gradient"></span><div><small>0 ม.</small><small>100</small><small>250</small><small>500</small><small>1,000+ ม.</small></div>';
  document.querySelector(".map-wrap").appendChild(terrainElevationLegend);
  let cesiumViewer, cesiumBoundaryDataSource, cesiumSiblingBoundaryDataSource, cesiumProvinceBoundaryDataSource, cesiumVillageBoundaryDataSource, cesiumPickHandler, terrainColorLayer, floodDataSource, floodStartEntity, floodStart, floodPicking=false, cesiumMode=false, terrainColorEnabled=true, villageBoundaryVisible=true, villageBoundaryGeoJson=null, selectedFeatureData, lastFloodAnalysis=null, cesiumPlaceVersion=0, cesiumBoundaryVersion=0, active2dBasemap="street";
  const cesiumPlaceEntities=[];
  const cesiumBoundaryPayloadCache=new Map();
  const selectedAreaPayloadCache=new Map();
  const administrativeBoundaryPayloadCache=new Map();
  const terrainTileCache=new Map();
  try {
    Object.keys(sessionStorage)
      .filter(key=>key.startsWith("smart-tambon:selected-area:"))
      .forEach(key=>sessionStorage.removeItem(key));
  } catch (_) { /* Browser storage may be unavailable. */ }
  const terrainTileUrl=(x,y,level)=>`/api/terrain_tiles/${level}/${x}/${y}`;
  async function terrainHeightmapFromSource(x,y,level,sourceLevel) {
    const divisor=2**(level-sourceLevel);
    const sourceX=Math.floor(x/divisor), sourceY=Math.floor(y/divisor);
    const localX=x%divisor, localY=y%divisor;
    const response=await fetch(terrainTileUrl(sourceX,sourceY,sourceLevel));
    if(!response.ok) throw new Error(`Terrain tile ${response.status}`);
    const image=await createImageBitmap(await response.blob());
    const canvas=document.createElement("canvas"); canvas.width=257; canvas.height=257;
    const context=canvas.getContext("2d",{willReadFrequently:true});
    const cropSize=image.width/divisor;
    context.drawImage(image,localX*cropSize,localY*cropSize,cropSize,cropSize,0,0,257,257);
    image.close?.();
    const pixels=context.getImageData(0,0,257,257).data;
    const heights=new Float32Array(257*257);
    for(let index=0;index<heights.length;index+=1){const offset=index*4;heights[index]=pixels[offset]*256+pixels[offset+1]+pixels[offset+2]/256-32768;}
    return heights;
  }
  async function awsTerrainHeightmap(x,y,level) {
    const cacheKey=`${level}/${x}/${y}`;
    if (terrainTileCache.has(cacheKey)) return terrainTileCache.get(cacheKey);
    const request=(async()=>{
      for(let sourceLevel=Math.min(level,15);sourceLevel>=0;sourceLevel-=1){
        try{return await terrainHeightmapFromSource(x,y,level,sourceLevel);}
        catch(error){console.warn(`Terrain tile level ${sourceLevel} unavailable; using the next parent tile`,error);}
      }
      return new Float32Array(257*257);
    })();
    terrainTileCache.set(cacheKey,request);
    if(terrainTileCache.size>160) terrainTileCache.delete(terrainTileCache.keys().next().value);
    return request;
  }
  function initializeCesium() {
    if(cesiumViewer) return cesiumViewer;
    if(!window.Cesium) throw new Error("ไม่สามารถโหลด CesiumJS ได้");
    const Cesium=window.Cesium;
    const terrainProvider=new Cesium.CustomHeightmapTerrainProvider({
      width:257,height:257,tilingScheme:new Cesium.WebMercatorTilingScheme(),
      callback:(x,y,level)=>awsTerrainHeightmap(x,y,level)
    });
    const satelliteImagery=new Cesium.UrlTemplateImageryProvider({
      url:esriSatelliteUrl,
      credit:"Esri, Maxar, Earthstar Geographics",
      maximumLevel:18
    });
    cesiumViewer=new Cesium.Viewer("cesium-map",{
      terrainProvider,
      baseLayer:new Cesium.ImageryLayer(satelliteImagery),
      animation:false,baseLayerPicker:false,fullscreenButton:false,geocoder:false,homeButton:true,infoBox:true,sceneModePicker:false,selectionIndicator:false,timeline:false,navigationHelpButton:false,
      requestRenderMode:true,maximumRenderTimeChange:Number.POSITIVE_INFINITY
    });
    cesiumViewer.scene.globe.depthTestAgainstTerrain=true;
    cesiumViewer.scene.verticalExaggeration=2.8;
    cesiumViewer.scene.verticalExaggerationRelativeHeight=0;
    cesiumViewer.scene.globe.maximumScreenSpaceError=3;
    cesiumViewer.scene.globe.tileCacheSize=240;
    cesiumViewer.scene.globe.preloadAncestors=false;
    cesiumViewer.scene.globe.preloadSiblings=false;
    cesiumViewer.scene.globe.enableLighting=false;
    cesiumViewer.scene.globe.dynamicAtmosphereLighting=false;
    cesiumViewer.scene.screenSpaceCameraController.enableCollisionDetection=true;
    cesiumViewer.scene.screenSpaceCameraController.minimumZoomDistance=1_200;
    cesiumViewer.scene.screenSpaceCameraController.maximumZoomDistance=4_000_000;
    cesiumViewer.scene.globe.baseColor=Cesium.Color.fromCssColorString("#d8cfbd");
    cesiumViewer.scene.backgroundColor=Cesium.Color.fromCssColorString("#d8cfbd");
    const terrainColorProvider=new Cesium.UrlTemplateImageryProvider({url:"/api/terrain_color_tiles/{z}/{x}/{y}?palette=green-v7",tilingScheme:new Cesium.WebMercatorTilingScheme(),maximumLevel:12,credit:new Cesium.Credit("Elevation colors: AWS Open Data Terrain Tiles")});
    terrainColorLayer=new Cesium.ImageryLayer(terrainColorProvider,{alpha:0.58,show:terrainColorEnabled});
    cesiumViewer.imageryLayers.add(terrainColorLayer);
    bindCesiumSubdistrictSelection();
    return cesiumViewer;
  }
  function syncCesiumPlaces() {
    if(!cesiumViewer) return;
    const Cesium=window.Cesium;
    ++cesiumPlaceVersion;
    cesiumPlaceEntities.splice(0).forEach(entity=>cesiumViewer.entities.remove(entity));
    const colors=Object.fromEntries(Object.entries(placeConfig).map(([category,config])=>[category,Cesium.Color.fromCssColorString(config.color)]));
    Object.values(placesByCategory).flat().forEach(place=>{
      if(!Number.isFinite(Number(place.lon)) || !Number.isFinite(Number(place.lat))) return;
      const longitude=Number(place.lon), latitude=Number(place.lat);
      const entity=cesiumViewer.entities.add({
        name:place.name,
        position:Cesium.Cartesian3.fromDegrees(longitude,latitude,3),
        point:{
          pixelSize:10,color:colors[place.category] || Cesium.Color.fromCssColorString("#5f9279"),
          outlineColor:Cesium.Color.WHITE,outlineWidth:2,
          heightReference:Cesium.HeightReference.RELATIVE_TO_GROUND,
          disableDepthTestDistance:Number.POSITIVE_INFINITY
        }
      });
      cesiumPlaceEntities.push(entity);
    });
  }
  async function fetchCesiumBoundary(url) {
    if(cesiumBoundaryPayloadCache.has(url)) return cesiumBoundaryPayloadCache.get(url);
    const request=fetch(url,{headers:{Accept:"application/json"}}).then(response=>{
      if(!response.ok) throw new Error(response.status);
      return response.json();
    });
    cesiumBoundaryPayloadCache.set(url,request);
    try{return await request;}catch(error){cesiumBoundaryPayloadCache.delete(url);throw error;}
  }
  async function fetchSelectedArea(url) {
    if(selectedAreaPayloadCache.has(url)) return selectedAreaPayloadCache.get(url);
    const request=fetch(url,{headers:{Accept:"application/json"}}).then(response=>{
      if(!response.ok) throw new Error(response.status);
      return response.json();
    });
    selectedAreaPayloadCache.set(url,request);
    try{return await request;}catch(error){selectedAreaPayloadCache.delete(url);throw error;}
  }
  async function fetchAdministrativeBoundary(url) {
    if(administrativeBoundaryPayloadCache.has(url)) return administrativeBoundaryPayloadCache.get(url);
    const request=fetch(url,{headers:{Accept:"application/json"}}).then(response=>{
      if(!response.ok) throw new Error(response.status);
      return response.json();
    });
    administrativeBoundaryPayloadCache.set(url,request);
    try{return await request;}catch(error){administrativeBoundaryPayloadCache.delete(url);throw error;}
  }
  async function syncCesiumBoundary() {
    const version=++cesiumBoundaryVersion;
    if(!cesiumViewer || !selectedFeatureData?.geometry) return;
    const Cesium=window.Cesium;
    if(cesiumBoundaryDataSource) cesiumViewer.dataSources.remove(cesiumBoundaryDataSource,true);
    if(cesiumSiblingBoundaryDataSource) cesiumViewer.dataSources.remove(cesiumSiblingBoundaryDataSource,true);
    if(cesiumProvinceBoundaryDataSource) cesiumViewer.dataSources.remove(cesiumProvinceBoundaryDataSource,true);
    const selectedIsProvince=selectedFeatureData.properties?.level==="province";
    const selectedColor=Cesium.Color.fromCssColorString("#5f9279");
    cesiumBoundaryDataSource=await Cesium.GeoJsonDataSource.load(selectedFeatureData,{clampToGround:true,stroke:selectedColor,fill:Cesium.Color.TRANSPARENT,strokeWidth:selectedIsProvince ? 5 : 4});
    drapeBoundaryOnTerrain(cesiumBoundaryDataSource);
    appendTerrainOutlines(cesiumBoundaryDataSource,selectedFeatureData,selectedColor,selectedIsProvince ? 5 : 4);
    if(version!==cesiumBoundaryVersion) return;
    cesiumViewer.dataSources.add(cesiumBoundaryDataSource);
    cesiumViewer.scene.requestRender();
    await new Promise(resolve=>window.setTimeout(resolve,120));
    if(version!==cesiumBoundaryVersion) return;
    if(selectedIsProvince){
      try{
        const [provinces,districts]=await Promise.all([
          fetchCesiumBoundary("/api/provinces?geometry=1&simplified=3d"),
          fetchCesiumBoundary(`/api/provinces/${selectedProvinceId}/districts?geometry=1&simplified=3d`)
        ]);
        if(version!==cesiumBoundaryVersion) return;
        cesiumProvinceBoundaryDataSource=await Cesium.GeoJsonDataSource.load(districts,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),fill:Cesium.Color.TRANSPARENT,strokeWidth:2});
        drapeBoundaryOnTerrain(cesiumProvinceBoundaryDataSource);
        appendTerrainOutlines(cesiumProvinceBoundaryDataSource,districts,Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),2);
        if(version!==cesiumBoundaryVersion) return;
        cesiumViewer.dataSources.add(cesiumProvinceBoundaryDataSource);
        const otherProvinces={...provinces,features:provinces.features.filter(feature=>String(feature.id)!==String(selectedProvinceId))};
        cesiumSiblingBoundaryDataSource=await Cesium.GeoJsonDataSource.load(otherProvinces,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.78),fill:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.26),strokeWidth:1.1});
        drapeBoundaryOnTerrain(cesiumSiblingBoundaryDataSource);
        if(version!==cesiumBoundaryVersion) return;
        cesiumViewer.dataSources.add(cesiumSiblingBoundaryDataSource);
      }catch(error){console.warn("Unable to load other province boundaries in 3D",error);}
      return;
    }
    if(selectedFeatureData.properties?.level==="district"){
      try{
        const [districts,subdistrictFeatures]=await Promise.all([
          fetchCesiumBoundary(`/api/provinces/${selectedProvinceId}/districts?geometry=1&simplified=3d`),
          fetchCesiumBoundary(`/api/provinces/${selectedProvinceId}/subdistricts?geometry=1&district_code=${encodeURIComponent(selectedDistrictCode)}&simplified=3d`)
        ]);
        if(version!==cesiumBoundaryVersion) return;
        const otherDistricts={...districts,features:districts.features.filter(feature=>String(feature.id)!==String(selectedDistrictCode))};
        cesiumSiblingBoundaryDataSource=await Cesium.GeoJsonDataSource.load(otherDistricts,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),fill:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.22),strokeWidth:1.5});
        drapeBoundaryOnTerrain(cesiumSiblingBoundaryDataSource);
        if(version!==cesiumBoundaryVersion) return;
        cesiumViewer.dataSources.add(cesiumSiblingBoundaryDataSource);
        const districtSubdistricts={...subdistrictFeatures,features:subdistrictFeatures.features.map(feature=>({...feature,properties:{...feature.properties,subdistrict_id:feature.id}}))};
        cesiumProvinceBoundaryDataSource=await Cesium.GeoJsonDataSource.load(districtSubdistricts,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),fill:Cesium.Color.TRANSPARENT,strokeWidth:1.5});
        drapeBoundaryOnTerrain(cesiumProvinceBoundaryDataSource);
        appendTerrainOutlines(cesiumProvinceBoundaryDataSource,districtSubdistricts,Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),1.5);
        if(version!==cesiumBoundaryVersion) return;
        cesiumViewer.dataSources.add(cesiumProvinceBoundaryDataSource);
      }catch(error){console.warn("Unable to load district boundaries in 3D",error);}
      return;
    }
    if(!selectedProvinceId || !selectedSubdistrictId) return;
    try{
      const [provinceFeature,subdistrictFeatures]=await Promise.all([
        fetchCesiumBoundary(`/api/provinces/${selectedProvinceId}?simplified=3d`),
        fetchCesiumBoundary(`/api/provinces/${selectedProvinceId}/subdistricts?geometry=1&district_code=${encodeURIComponent(selectedDistrictCode)}&simplified=3d`)
      ]);
      if(version!==cesiumBoundaryVersion) return;
      cesiumProvinceBoundaryDataSource=await Cesium.GeoJsonDataSource.load(provinceFeature,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),fill:Cesium.Color.TRANSPARENT,strokeWidth:2.5});
      drapeBoundaryOnTerrain(cesiumProvinceBoundaryDataSource);
      if(version!==cesiumBoundaryVersion) return;
      cesiumViewer.dataSources.add(cesiumProvinceBoundaryDataSource);
      const siblings={...subdistrictFeatures,features:subdistrictFeatures.features.filter(feature=>String(feature.id)!==String(selectedSubdistrictId)).map(feature=>({...feature,properties:{...feature.properties,subdistrict_id:feature.id}}))};
      cesiumSiblingBoundaryDataSource=await Cesium.GeoJsonDataSource.load(siblings,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),fill:Cesium.Color.fromCssColorString("#2c3930").withAlpha(.24),strokeWidth:1.5});
      drapeBoundaryOnTerrain(cesiumSiblingBoundaryDataSource);
      appendTerrainOutlines(cesiumSiblingBoundaryDataSource,siblings,Cesium.Color.fromCssColorString("#2c3930").withAlpha(.9),1.5);
      if(version!==cesiumBoundaryVersion) return;
      cesiumViewer.dataSources.add(cesiumSiblingBoundaryDataSource);
    }catch(error){console.warn("Unable to load province and sibling boundaries in 3D",error);}
  }
  function cesiumPropertyValue(entity,key) {
    const value=entity?.properties?.[key];
    return value?.getValue ? value.getValue() : value;
  }
  async function selectCesiumSubdistrict(id,name,districtCode,provinceId) {
    if(!id || String(id)===String(selectedSubdistrictId) || !selectedProvinceId) return;
    if(districtCode && provinceId) return selectNextLayerAtLocation({id,name_th:name,province_id:provinceId,district_code:districtCode});
    const directButton=document.querySelector(`.direct-subdistrict[data-id="${id}"]`);
    if(directButton) return selectFeature(`/api/subdistricts/${id}`,name || directButton.dataset.name || directButton.textContent.trim(),directButton,{provinceId:selectedProvinceId,selectedId:id});
    const provinceButton=document.querySelector(`.province-button[data-id="${selectedProvinceId}"]`);
    if(!provinceButton) return;
    const children=await ensureProvinceChildren(provinceButton,true);
    const button=children.querySelector(`[data-subdistrict-id="${id}"]`);
    if(button) selectFeature(`/api/subdistricts/${id}`,name || button.textContent.trim(),button,{provinceId:selectedProvinceId,selectedId:id});
  }
  function bindCesiumSubdistrictSelection() {
    if(cesiumPickHandler) return;
    const Cesium=window.Cesium;
    cesiumPickHandler=new Cesium.ScreenSpaceEventHandler(cesiumViewer.scene.canvas);
    cesiumPickHandler.setInputAction(event=>{
      if(floodPicking){pickFloodStart(event.position);return;}
      const entity=cesiumViewer.scene.pick(event.position)?.id;
      if(cesiumPropertyValue(entity,"level")!=="subdistrict") return;
      selectCesiumSubdistrict(cesiumPropertyValue(entity,"subdistrict_id"),cesiumPropertyValue(entity,"name_th"),cesiumPropertyValue(entity,"district_code"),cesiumPropertyValue(entity,"province_id"));
    },Cesium.ScreenSpaceEventType.LEFT_CLICK);
  }
  function drapeBoundaryOnTerrain(dataSource) {
    const Cesium=window.Cesium;
    dataSource.entities.values.forEach(entity=>{
      if(entity.polygon){
        entity.polygon.heightReference=Cesium.HeightReference.CLAMP_TO_GROUND;
        entity.polygon.perPositionHeight=false;
      }
      if(entity.polyline){
        entity.polyline.clampToGround=true;
        entity.polyline.arcType=Cesium.ArcType.GEODESIC;
      }
    });
  }
  function appendTerrainOutlines(dataSource,geoJson,color,width) {
    const Cesium=window.Cesium;
    const features=geoJson.type==="FeatureCollection" ? geoJson.features : [geoJson];
    features.forEach(feature=>{
      if(!feature?.geometry) return;
      const polygons=feature.geometry.type==="Polygon" ? [feature.geometry.coordinates] : feature.geometry.type==="MultiPolygon" ? feature.geometry.coordinates : [];
      polygons.forEach(polygon=>polygon.forEach(ring=>{
        if(!Array.isArray(ring) || ring.length<2) return;
        const coordinates=ring.flatMap(position=>[position[0],position[1]]);
        dataSource.entities.add({properties:feature.properties,polyline:{positions:Cesium.Cartesian3.fromDegreesArray(coordinates),width,material:color,clampToGround:true,arcType:Cesium.ArcType.GEODESIC}});
      }));
    });
  }
  function focusCesiumArea() {
    if(!cesiumViewer || !selectedAreaCenter) return;
    const Cesium=window.Cesium;
    const bounds=selectedGeometryBounds();
    if(bounds){
      const [west,south,east,north]=bounds;
      const sphere=Cesium.BoundingSphere.fromPoints([
        Cesium.Cartesian3.fromDegrees(west,south),Cesium.Cartesian3.fromDegrees(west,north),
        Cesium.Cartesian3.fromDegrees(east,south),Cesium.Cartesian3.fromDegrees(east,north)
      ]);
      cesiumViewer.camera.flyToBoundingSphere(sphere,{offset:new Cesium.HeadingPitchRange(0,Cesium.Math.toRadians(-54),0),duration:1.2});
      return;
    }
    cesiumViewer.camera.flyTo({destination:Cesium.Cartesian3.fromDegrees(selectedAreaCenter[0],selectedAreaCenter[1],500000),orientation:{heading:0,pitch:Cesium.Math.toRadians(-54),roll:0},duration:1.2});
  }
  function focusCesiumCurrentLocation(location) {
    if(!cesiumViewer || !location || selectedAreaCenter || !cesiumMode) return;
    const Cesium=window.Cesium;
    cesiumViewer.camera.flyTo({
      destination:Cesium.Cartesian3.fromDegrees(location[0],location[1],18_000),
      orientation:{heading:0,pitch:Cesium.Math.toRadians(-54),roll:0},duration:1.1
    });
  }

  async function syncCesiumVillageBoundaries() {
    if(!cesiumViewer || !villageBoundaryGeoJson) return;
    if(cesiumVillageBoundaryDataSource) cesiumViewer.dataSources.remove(cesiumVillageBoundaryDataSource,true);
    const Cesium=window.Cesium;
    cesiumVillageBoundaryDataSource=await Cesium.GeoJsonDataSource.load(villageBoundaryGeoJson,{clampToGround:true,stroke:Cesium.Color.fromCssColorString("#355f7a"),fill:Cesium.Color.TRANSPARENT,strokeWidth:3});
    cesiumVillageBoundaryDataSource.show=villageBoundaryVisible;
    cesiumViewer.dataSources.add(cesiumVillageBoundaryDataSource);
  }

  function selectedGeometryBounds() {
    const coordinates=[];
    const collect=value=>Array.isArray(value) && typeof value[0]==="number" ? coordinates.push(value) : Array.isArray(value) ? value.forEach(collect) : null;
    collect(selectedFeatureData?.geometry?.coordinates);
    if(!coordinates.length) return null;
    return [
      Math.min(...coordinates.map(position=>position[0])),Math.min(...coordinates.map(position=>position[1])),
      Math.max(...coordinates.map(position=>position[0])),Math.max(...coordinates.map(position=>position[1]))
    ];
  }
  async function setMapMode(is3d) {
    if(is3d && typeof setAreaSelectionTool === "function") setAreaSelectionTool(false);
    cesiumMode=is3d;
    const cesiumContainer=document.querySelector("#cesium-map"), mapContainer=document.querySelector("#map");
    cesiumContainer.classList.toggle("active",is3d); mapContainer.classList.toggle("map-hidden",is3d);
    terrainSourceNotice.classList.toggle("active",is3d);
    terrainElevationLegend.classList.toggle("active",is3d);
    document.querySelectorAll("[data-map-mode]").forEach(button=>button.classList.toggle("active",is3d && button.dataset.mapMode==="3d"));
    if(is3d) document.querySelectorAll("[data-basemap]").forEach(button=>button.classList.remove("active"));
    updateFloodControls();
    if(!is3d){
      const satelliteVisible=active2dBasemap==="satellite";
      street.setVisible(!satelliteVisible); satellite.setVisible(satelliteVisible);
      document.querySelectorAll("[data-basemap]").forEach(button=>button.classList.toggle("active",button.dataset.basemap===active2dBasemap));
      requestAnimationFrame(()=>map.updateSize());return;
    }
    try{await window.loadCesium?.();initializeCesium();updateFloodControls();cesiumViewer.resize();syncCesiumPlaces();syncCesiumBoundary();syncCesiumVillageBoundaries();if(selectedAreaCenter){focusCesiumArea();}else{placeSearchLocation().then(focusCesiumCurrentLocation);}}catch(error){setMapMode(false);document.querySelector("#map-message").textContent=error.message;document.querySelector("#map-message").classList.add("error");}
  }
  function setTerrainColorVisible(visible) {
    terrainColorEnabled=visible;
    if(terrainColorLayer) terrainColorLayer.show=visible;
    const toggle=document.querySelector("#terrain-color-toggle");
    if(toggle){toggle.setAttribute("aria-checked",String(visible));toggle.classList.toggle("is-on",visible);}
  }
  document.querySelector("#terrain-color-toggle")?.addEventListener("click",event=>setTerrainColorVisible(event.currentTarget.getAttribute("aria-checked")!=="true"));
  const floodPickButton=document.querySelector("#flood-pick-point"), floodRunButton=document.querySelector("#flood-run"), floodClearButton=document.querySelector("#flood-clear"), floodRiseInput=document.querySelector("#flood-rise"), floodStatus=document.querySelector("#flood-point-status"), floodSummary=document.querySelector("#flood-summary");
  function updateFloodControls() {
    const active=cesiumMode && Boolean(cesiumViewer);
    floodPickButton.disabled=!active;
    floodRiseInput.disabled=!active || !floodStart;
    floodRunButton.disabled=!active || !floodStart;
    floodClearButton.disabled=!active || (!floodStart && !floodDataSource);
    if(!active) floodStatus.textContent="เปิดโหมด 3D เพื่อเริ่มจำลอง";
    else if(!floodStart) floodStatus.textContent="เลือกจุดเริ่มต้นของระดับน้ำบนพื้นผิว";
  }
  function pickFloodStart(position) {
    const Cesium=window.Cesium;
    const ray=cesiumViewer.camera.getPickRay(position);
    const point=ray && cesiumViewer.scene.globe.pick(ray,cesiumViewer.scene);
    if(!point) return;
    floodPicking=false;
    Cesium.sampleTerrain(cesiumViewer.terrainProvider,13,[Cesium.Cartographic.fromCartesian(point)]).then(samples=>{
      const sample=samples[0];
      if(!Number.isFinite(sample.height)) throw new Error("ไม่พบข้อมูลความสูง");
      floodStart={longitude:sample.longitude,latitude:sample.latitude,height:sample.height};
      if(floodStartEntity) cesiumViewer.entities.remove(floodStartEntity);
      // Keep the marker attached just above the rendered terrain.  The terrain is
      // vertically exaggerated for readability, so an absolute, raw elevation
      // would otherwise be hidden inside the visible ground surface.
      floodStartEntity=cesiumViewer.entities.add({name:"จุดเริ่มต้นระดับน้ำ",position:Cesium.Cartesian3.fromRadians(sample.longitude,sample.latitude,14),point:{pixelSize:22,color:Cesium.Color.fromCssColorString("#2e8b57"),outlineColor:Cesium.Color.WHITE,outlineWidth:4,heightReference:Cesium.HeightReference.RELATIVE_TO_GROUND,disableDepthTestDistance:Number.POSITIVE_INFINITY},label:{text:"จุดเริ่มต้นน้ำ",font:"700 13px Noto Sans Thai",fillColor:Cesium.Color.WHITE,outlineColor:Cesium.Color.fromCssColorString("#173d29"),outlineWidth:4,style:Cesium.LabelStyle.FILL_AND_OUTLINE,pixelOffset:new Cesium.Cartesian2(0,-28),heightReference:Cesium.HeightReference.RELATIVE_TO_GROUND,disableDepthTestDistance:Number.POSITIVE_INFINITY}});
      floodStatus.textContent=`จุดเริ่มต้นสูง ${sample.height.toFixed(1)} ม. จากระดับน้ำทะเล`;
      updateFloodControls();
    }).catch(error=>{floodStatus.textContent=error.message;updateFloodControls();});
  }
  function floodExtent() {
    const values=[];
    const collect=value=>Array.isArray(value) ? (typeof value[0]==="number" ? values.push(value) : value.forEach(collect)) : null;
    if(selectedFeatureData?.geometry?.coordinates) collect(selectedFeatureData.geometry.coordinates);
    if(!values.length){const lon=floodStart.longitude*180/Math.PI,lat=floodStart.latitude*180/Math.PI;return [lon-.03,lat-.03,lon+.03,lat+.03];}
    return [Math.min(...values.map(value=>value[0])),Math.min(...values.map(value=>value[1])),Math.max(...values.map(value=>value[0])),Math.max(...values.map(value=>value[1]))];
  }
  function clearFloodSimulation() {
    floodPicking=false;
    if(floodDataSource) cesiumViewer?.dataSources.remove(floodDataSource,true);
    floodDataSource=null;
    if(floodStartEntity) cesiumViewer?.entities.remove(floodStartEntity);
    floodStartEntity=null; floodStart=null; lastFloodAnalysis=null;
    floodSummary.hidden=true; floodSummary.replaceChildren();
    updateFloodControls();
    updateAnalysisSaveAction();
  }
  async function runFloodSimulation() {
    if(!cesiumViewer || !floodStart) return;
    const Cesium=window.Cesium, rise=Math.max(0,Number(floodRiseInput.value)||0), waterLevel=floodStart.height+rise;
    const [west,south,east,north]=floodExtent(), size=26, dx=(east-west)/size, dy=(north-south)/size;
    const cells=[];
    for(let row=0;row<size;row+=1)for(let column=0;column<size;column+=1){
      const lon=west+(column+.5)*dx,lat=south+(row+.5)*dy;
      if(selectedAreaGeometry && !selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([lon,lat]))) continue;
      cells.push({row,column,lon,lat,cartographic:Cesium.Cartographic.fromDegrees(lon,lat)});
    }
    floodRunButton.disabled=true; floodStatus.textContent="กำลังวิเคราะห์ระดับความสูงของพื้นที่…";
    try{
      const samples=await Cesium.sampleTerrain(cesiumViewer.terrainProvider,13,cells.map(cell=>cell.cartographic));
      samples.forEach((sample,index)=>cells[index].height=sample.height);
      const byGrid=new Map(cells.filter(cell=>Number.isFinite(cell.height)).map(cell=>[`${cell.row}/${cell.column}`,cell]));
      const seed=[...byGrid.values()].reduce((nearest,cell)=>!nearest || (cell.lon-floodStart.longitude*180/Math.PI)**2+(cell.lat-floodStart.latitude*180/Math.PI)**2<(nearest.lon-floodStart.longitude*180/Math.PI)**2+(nearest.lat-floodStart.latitude*180/Math.PI)**2 ? cell : nearest,null);
      const flooded=new Set(), queue=seed && seed.height<=waterLevel ? [seed] : [];
      while(queue.length){const cell=queue.shift(),key=`${cell.row}/${cell.column}`;if(flooded.has(key))continue;flooded.add(key);[[1,0],[-1,0],[0,1],[0,-1]].forEach(([row,column])=>{const next=byGrid.get(`${cell.row+row}/${cell.column+column}`);if(next && next.height<=waterLevel && !flooded.has(`${next.row}/${next.column}`))queue.push(next);});}
      if(floodDataSource) cesiumViewer.dataSources.remove(floodDataSource,true);
      floodDataSource=new Cesium.CustomDataSource("flood-simulation"); cesiumViewer.dataSources.add(floodDataSource);
      const cellArea=Math.abs(dx*dy)*111320*111320*Math.cos(((south+north)/2)*Math.PI/180);
      let volume=0;
      // Cesium exaggerates the globe but not absolute polygon heights.  Render
      // water at the same visual height as the exaggerated terrain while all
      // flood decisions above remain based on the real metres above sea level.
      const displayWaterLevel=waterLevel*(cesiumViewer.scene.verticalExaggeration || 1)+1;
      flooded.forEach(key=>{const cell=byGrid.get(key),w=west+cell.column*dx,e=w+dx,s=south+cell.row*dy,n=s+dy;volume+=(waterLevel-cell.height)*cellArea;floodDataSource.entities.add({polygon:{hierarchy:Cesium.Cartesian3.fromDegreesArrayHeights([w,s,displayWaterLevel,e,s,displayWaterLevel,e,n,displayWaterLevel,w,n,displayWaterLevel]),perPositionHeight:true,material:Cesium.Color.fromCssColorString("#438f86").withAlpha(.68),outline:true,outlineColor:Cesium.Color.fromCssColorString("#6f9d89").withAlpha(.9)}});});
      const total=cells.filter(cell=>Number.isFinite(cell.height)).length,wet=flooded.size;
      floodStatus.textContent=`ระดับน้ำ ${waterLevel.toFixed(1)} ม. (เพิ่ม ${rise.toFixed(1)} ม.)`;
      floodSummary.innerHTML=`<span>พื้นที่ท่วมโดยประมาณ<b>${(wet*cellArea/1e6).toFixed(2)} ตร.กม.</b></span><span>ปริมาตรน้ำโดยประมาณ<b>${(volume/1e6).toFixed(2)} ล้าน ลบ.ม.</b></span><span>เซลล์ที่ท่วม<b>${wet.toLocaleString()}</b></span><span>พื้นที่ไม่ท่วม<b>${Math.max(0,total-wet).toLocaleString()} เซลล์</b></span>`;floodSummary.hidden=false;
      lastFloodAnalysis={geometry:{type:"Point",coordinates:[floodStart.longitude*180/Math.PI,floodStart.latitude*180/Math.PI]},summary:{rise_m:rise,water_level_m:waterLevel,flooded_area_sq_km:Number((wet*cellArea/1e6).toFixed(2)),water_volume_million_cubic_m:Number((volume/1e6).toFixed(2)),flooded_cells:wet,total_cells:total}};
      updateAnalysisSaveAction();
    }catch(error){floodStatus.textContent=`จำลองไม่สำเร็จ: ${error.message}`;}finally{updateFloodControls();}
  }
  floodPickButton?.addEventListener("click",()=>{if(!cesiumMode)return;floodPicking=true;floodStatus.textContent="คลิกตำแหน่งเริ่มต้นบนแผนที่ 3D";});
  floodRunButton?.addEventListener("click",runFloodSimulation);
  floodClearButton?.addEventListener("click",clearFloodSimulation);
  const popupElement = document.querySelector("#place-popup");
  const popup = new ol.Overlay({element:popupElement,positioning:"bottom-center",stopEvent:true});
  map.addOverlay(popup);
  // Stop the popup's live stream whenever the popup is hidden or replaced.
  let stopCctvPopupPlayer=null;
  const stopCctvPopup=()=>{stopCctvPopupPlayer?.();stopCctvPopupPlayer=null;};
  new MutationObserver(()=>{if(popupElement.hidden && stopCctvPopupPlayer) stopCctvPopup();}).observe(popupElement,{attributes:true,attributeFilter:["hidden"]});
  requestAnimationFrame(() => map.updateSize());
  window.addEventListener("resize", () => map.updateSize());

  async function loadNationalOverview() {
    if (document.querySelector(".direct-subdistrict")) return;
    try {
      const data=await fetchAdministrativeBoundary("/api/provinces?geometry=1");
      const features=new ol.format.GeoJSON().readFeatures(data,{featureProjection:"EPSG:3857"});
      overviewBoundaries.getSource().addFeatures(features);
      if(document.querySelector(".dashboard-shell")?.dataset.userRole==="system_admin" && features.length){
        const mapDefaults=window.SMART_TAMBON_MAP_DEFAULTS;
        // A centre/zoom set in the system settings replaces the fit-to-Thailand view.
        if(mapDefaults?.custom_view) map.getView().animate({center:ol.proj.fromLonLat(mapDefaults.center),zoom:mapDefaults.zoom,duration:0});
        else map.getView().fit(overviewBoundaries.getSource().getExtent(),{padding:[48,48,48,48],maxZoom:6,duration:0});
        document.querySelector("#map-message").hidden=true;
      }
    } catch (error) {
      console.warn("Unable to load national boundaries",error);
    }
  }
  loadNationalOverview();

  const placeRequests = {};
  const placeContinuationQueue = [];
  const queuedPlaceContinuations = new Set();
  const placeLoadVersions = {};
  let isProcessingPlaceContinuation = false;
  const hasAssignedSubdistrict = Boolean(document.querySelector(".direct-subdistrict, .direct-access-area"));
  const currentUserRole=document.querySelector(".dashboard-shell")?.dataset.userRole;
  const placesByCategory = {};
  const allProvincePlacesByCategory = {};
  const categoryLabels = {government:"สถานที่ราชการ",education:"การศึกษา",health:"สาธารณสุข",culture:"ศาสนา/วัฒนธรรม",tourism:"ท่องเที่ยว",transport:"คมนาคม",service:"ร้านค้า/บริการ",emergency:"ความปลอดภัย/ฉุกเฉิน",imported:"สถานที่เพิ่มเติม"};
  const fallbackPopulation = {government:150,education:500,health:120,culture:200,tourism:300,transport:250,service:100,emergency:80};
  let selectedAreaGeometry=null, selectedAreaCode=null, selectedAreaCenter=null, selectedProvinceId=null, selectedDistrictCode=null, selectedSubdistrictId=null;
  let currentLocation, currentLocationPromise;
  const escapeHtml = value => String(value || "").replace(/[&<>'"]/g, char => ({"&":"&amp;","<":"&lt;",">":"&gt;","'":"&#39;",'"':"&quot;"})[char]);
  const areaSelectToggle=document.querySelector("#area-select-toggle");
  const areaSelectCard=document.querySelector("#area-select-card");
  const areaSelectDistance=document.querySelector("#area-select-distance");
  const areaSelectDistanceLabel=document.querySelector("#area-select-distance-label");
  const areaSelectHint=document.querySelector("#area-select-hint");
  const areaSelectResult=document.querySelector("#area-select-result");
  const areaSelectClear=document.querySelector("#area-select-clear");
  if(areaSelectDistanceLabel?.firstChild) areaSelectDistanceLabel.firstChild.textContent="ระยะขยาย";
  let areaSelectDistanceField;
  const areaSelectionSettings=document.createElement("section");
  areaSelectionSettings.id="area-selection-settings";
  areaSelectionSettings.className="summary-card area-selection-settings";
  areaSelectionSettings.hidden=true;
  areaSelectionSettings.innerHTML='<div class="area-selection-settings-heading"><div><h2>เลือกพื้นที่</h2><p class="card-caption">กำหนดระยะและเลือกขอบเขตบนแผนที่</p></div></div><p id="area-select-status" class="area-select-status">ยังไม่ได้เลือกพื้นที่</p><div id="area-select-place-result" class="area-select-place-result"></div>';
  const analysisSaveButton=document.createElement("button");
  analysisSaveButton.type="button"; analysisSaveButton.className="analysis-save-button"; analysisSaveButton.textContent="บันทึกข้อมูลการวิเคราะห์"; analysisSaveButton.disabled=true;
  const analysisActionBar=document.createElement("div");
  analysisActionBar.className="analysis-action-bar";
  analysisActionBar.append(analysisSaveButton);
  document.querySelector("#overview")?.prepend(areaSelectionSettings);
  const areaSelectStatus=areaSelectionSettings.querySelector("#area-select-status");
  const areaSelectDistanceValue=document.createElement("output");
  areaSelectDistanceValue.id="area-select-distance-value";
  areaSelectResult?.remove();
  if(areaSelectDistance){
    areaSelectDistance.type="range";
    areaSelectDistance.min="0";
    areaSelectDistance.max="10000";
    areaSelectDistance.step="10";
    areaSelectDistance.value="1000";
    areaSelectDistanceValue.textContent=`${Number(areaSelectDistance.value).toLocaleString()} เมตร`;
    const rangeControl=document.createElement("span");
    rangeControl.className="area-select-range-control";
    const rangeMinimum=document.createElement("span");
    rangeMinimum.className="area-select-range-minimum";
    const rangeTrack=document.createElement("span");
    rangeTrack.className="area-select-range-track";
    const rangeFill=document.createElement("i");
    rangeFill.className="area-select-range-fill";
    rangeTrack.append(rangeFill);
    const rangeHandle=document.createElement("i");
    rangeHandle.className="area-select-range-handle";
    rangeControl.append(rangeMinimum,rangeTrack,rangeHandle,areaSelectDistance,areaSelectDistanceValue);
    areaSelectDistanceLabel?.append(rangeControl);
  }
  if(areaSelectDistanceLabel){
    const rangeControl=areaSelectDistance.closest(".area-select-range-control");
    areaSelectDistanceField=document.createElement("div");
    areaSelectDistanceField.className="area-select-distance-field";
    areaSelectDistanceField.innerHTML="<b>ระยะขยาย</b>";
    if(rangeControl) areaSelectDistanceField.append(rangeControl);
    areaSelectDistanceLabel.remove();
    areaSelectionSettings.querySelector(".area-selection-settings-heading")?.after(areaSelectDistanceField);
    areaSelectDistanceField.hidden=true;
  }
  areaSelectHint?.remove();
  if(areaSelectClear) areaSelectionSettings.insertBefore(areaSelectClear,areaSelectionSettings.querySelector("#area-select-place-result"));
  if(areaSelectToggle){
    areaSelectToggle.className="area-select-floating";
    areaSelectToggle.title="เลือกพื้นที่";
    areaSelectToggle.innerHTML='<span class="material-symbols-outlined">near_me</span>';
    document.querySelector(".map-wrap")?.append(areaSelectToggle);
  }
  if(document.querySelector(".page-analysis")){
    const mapWrap=document.querySelector(".map-wrap"), panel=document.querySelector("#overview"), layerHeading=panel?.querySelector(".layer-panel-heading"), layerList=panel?.querySelector(".layer-list"), floodPanel=document.querySelector("#flood-simulator");
    const layerOverlay=document.createElement("section"); layerOverlay.className="map-layer-overlay"; layerOverlay.innerHTML="<button type=\"button\">ชั้นข้อมูลบนแผนที่</button><div></div>";
    layerOverlay.querySelector("div").append(layerHeading,layerList); mapWrap?.append(layerOverlay);
    const tabs=document.createElement("nav"); tabs.className="analysis-workspace-tabs";tabs.innerHTML="<button class=\"active\" data-analysis-tab=\"analysis\">วิเคราะห์พื้นที่</button><button data-analysis-tab=\"flood\">จำลองน้ำท่วม</button>";panel?.prepend(tabs);
    const analysisContent=document.createElement("div");analysisContent.className="analysis-tab-content active";if(areaSelectCard){areaSelectCard.hidden=false;areaSelectCard.classList.add("analysis-draw-tools");areaSelectionSettings.prepend(areaSelectCard);}analysisContent.append(areaSelectionSettings,analysisActionBar); const floodContent=document.createElement("div");floodContent.className="analysis-tab-content";floodContent.append(floodPanel);panel?.append(analysisContent,floodContent);
    tabs.querySelectorAll("button").forEach(button=>button.addEventListener("click",()=>{const flood=button.dataset.analysisTab==="flood";activeAnalysisTab=flood ? "flood" : "analysis";if(flood) floodContent.append(analysisActionBar); else analysisContent.append(analysisActionBar);tabs.querySelectorAll("button").forEach(x=>x.classList.toggle("active",x===button));analysisContent.classList.toggle("active",!flood);floodContent.classList.toggle("active",flood);updateAnalysisSaveAction()}));
  }
  let activeAnalysisTab="analysis";
  let areaSelectionToolActive=false, areaSelectionMode=null, areaSelectionGeometry=null, areaSelectionAnchor=null, areaSelectionLine=null, areaSelectionDraw;
  document.querySelectorAll("[data-area-select-mode]").forEach(button=>button.classList.remove("active"));

  function areaSelectionDistance() {
    const minimum=Math.max(0,Number(areaSelectDistance?.min) || 0);
    const maximum=Math.max(minimum,Number(areaSelectDistance?.max) || 10000);
    return Math.max(minimum,Math.min(maximum,Number(areaSelectDistance?.value) || minimum));
  }
  function updateAreaSelectionRangeVisual() {
    const minimum=Number(areaSelectDistance.min), maximum=Number(areaSelectDistance.max), current=areaSelectionDistance();
    const percentage=maximum===minimum ? 0 : ((current-minimum)/(maximum-minimum))*100;
    const rangeControl=areaSelectDistance.closest(".area-select-range-control");
    const rangeMinimum=rangeControl?.querySelector(".area-select-range-minimum");
    const rangeFill=rangeControl?.querySelector(".area-select-range-fill");
    const rangeHandle=rangeControl?.querySelector(".area-select-range-handle");
    if(rangeMinimum) rangeMinimum.textContent=`${minimum.toLocaleString()} ม.`;
    rangeControl?.style.setProperty("--area-select-progress",`${percentage}%`);
    if(rangeFill) rangeFill.style.width=`${percentage}%`;
    if(rangeHandle) rangeHandle.style.left=`${percentage}%`;
    areaSelectDistanceValue.style.left=`${percentage}%`;
  }
  function bufferedLineGeometry(line,distance) {
    const coordinates=line.getCoordinates();
    if(coordinates.length<2) return null;
    const left=[], right=[];
    coordinates.forEach((coordinate,index)=>{
      const previous=coordinates[Math.max(0,index-1)], next=coordinates[Math.min(coordinates.length-1,index+1)];
      const dx=next[0]-previous[0], dy=next[1]-previous[1], length=Math.hypot(dx,dy) || 1;
      const x=-dy/length*distance, y=dx/length*distance;
      left.push([coordinate[0]+x,coordinate[1]+y]); right.push([coordinate[0]-x,coordinate[1]-y]);
    });
    return new ol.geom.Polygon([[...left,...right.reverse(),left[0]]]);
  }
  function expandedLineSelectionGeometry(line,distance) {
    const coordinates=line.getCoordinates(), parts=[];
    coordinates.forEach(coordinate=>parts.push(new ol.geom.Circle(coordinate,distance)));
    for(let index=1;index<coordinates.length;index+=1) {
      const segment=bufferedLineGeometry(new ol.geom.LineString([coordinates[index-1],coordinates[index]]),distance);
      if(segment) parts.push(segment);
    }
    return new ol.geom.GeometryCollection(parts);
  }
  function selectedPlacesInArea() {
    if(!areaSelectionFilterGeometry) return [];
    const seen=new Set();
    return Object.values(allProvincePlacesByCategory).flat().filter(place=>{
      const key=`${place.category || "place"}:${place.id || `${place.lon}/${place.lat}/${place.name}`}`;
      if(seen.has(key) || !Number.isFinite(Number(place.lon)) || !Number.isFinite(Number(place.lat))) return false;
      seen.add(key);
      return areaSelectionFilterGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(place.lon),Number(place.lat)]));
    });
  }
  function renderAreaSelectionResult() {
    const result=areaSelectionSettings.querySelector("#area-select-place-result");
    if(!areaSelectionGeometry) { areaSelectStatus.textContent="ยังไม่ได้เลือกพื้นที่"; updateAnalysisSaveAction(); if(result) result.replaceChildren(); return; }
    const places=selectedPlacesInArea();
    areaSelectStatus.textContent=`เลือกพื้นที่แล้ว · พบ ${places.length.toLocaleString()} สถานที่จากหมวดที่เปิดแสดง`;
    const byCategory=places.reduce((groups,place)=>{(groups[place.category] ||= []).push(place);return groups;},{});
    if(result) result.innerHTML=places.length ? Object.entries(byCategory).map(([category,items])=>`<details><summary><span><i class="material-symbols-outlined">${escapeHtml(placeConfig[category]?.icon || "location_on")}</i>${escapeHtml(categoryLabels[category] || category)}</span><b>${items.length} แห่ง</b></summary>${items.map(place=>`<p>${escapeHtml(place.name)}</p>`).join("")}</details>`).join("") : '<p>ไม่พบสถานที่จากหมวดที่เปิดแสดงภายในพื้นที่นี้</p>';
    updateAnalysisSaveAction();
  }
  function updateAnalysisSaveAction() {
    const floodTab=activeAnalysisTab==="flood";
    analysisSaveButton.textContent=floodTab ? "บันทึกข้อมูลการจำลองน้ำท่วม" : "บันทึกข้อมูลการวิเคราะห์";
    analysisSaveButton.disabled=floodTab ? !lastFloodAnalysis : !areaSelectionGeometry;
  }
  analysisSaveButton.addEventListener("click",async()=>{
    const floodTab=activeAnalysisTab==="flood";
    if(floodTab && !lastFloodAnalysis) return;
    if(!floodTab && !areaSelectionGeometry) return;
    const places=floodTab ? [] : selectedPlacesInArea();
    const summary=floodTab ? lastFloodAnalysis.summary : {place_count:places.length,by_category:places.reduce((groups,place)=>{groups[place.category]=(groups[place.category]||0)+1;return groups;},{})};
    const geometry=floodTab ? lastFloodAnalysis.geometry : new ol.format.GeoJSON().writeGeometryObject(areaSelectionGeometry,{featureProjection:"EPSG:3857",dataProjection:"EPSG:4326"});
    analysisSaveButton.disabled=true; analysisSaveButton.textContent="กำลังบันทึก…";
    try{
      const response=await fetch("/api/analysis_records",{method:"POST",headers:{"Content-Type":"application/json","X-CSRF-Token":document.querySelector('meta[name="csrf-token"]')?.content,Accept:"application/json"},body:JSON.stringify({analysis_record:{name:`${floodTab ? "จำลองน้ำท่วม" : "วิเคราะห์พื้นที่"} ${new Date().toLocaleString("th-TH",{timeZone:"Asia/Bangkok"})}`,selection_type:floodTab ? "flood" : (areaSelectionMode||"point"),geometry,summary,places:places.map(({id,name,category,lon,lat,address})=>({id,name,category,lon,lat,address}))}})});
      if(!response.ok) throw new Error("ไม่สามารถบันทึกข้อมูลได้");
      analysisSaveButton.textContent="บันทึกแล้ว";
      window.setTimeout(updateAnalysisSaveAction,1500);
    }catch(error){analysisSaveButton.textContent="บันทึกไม่สำเร็จ";window.setTimeout(updateAnalysisSaveAction,1500);}
  });
  function areaSelectionMaskGeometry(geometry) {
    if(!geometry) return null;
    const selection=geometry.getType()==="Circle" ? ol.geom.Polygon.fromCircle(geometry,96) : geometry;
    if(selection.getType()!=="Polygon") return null;
    const inner=selection.getCoordinates()[0];
    if(!inner?.length) return null;
    const edge=20037508.34;
    const outer=[[-edge,-edge],[-edge,edge],[edge,edge],[edge,-edge],[-edge,-edge]];
    return new ol.geom.Polygon([outer,[...inner].reverse()]);
  }
  function setAreaSelection(geometry,anchor=null,endpoints=[],filterGeometry=geometry) {
    areaSelectionGeometry=geometry; areaSelectionFilterGeometry=filterGeometry; areaSelectionAnchor=anchor;
    const source=areaSelectionLayer.getSource(); source.clear();
    const dimSource=areaSelectionDimLayer.getSource(); dimSource.clear();
    const endpointSource=areaSelectionEndpointsLayer.getSource(); endpointSource.clear();
    if(geometry) source.addFeature(new ol.Feature({geometry}));
    endpoints.forEach(coordinate=>endpointSource.addFeature(new ol.Feature({geometry:new ol.geom.Point(coordinate)})));
    Object.values(placeLayers).forEach(layer=>layer.changed());
    importedPlacesLayer.changed();
    areaSelectClear.disabled=!geometry;
    renderImportantPlaces();
  }
  function removeAreaSelectionDraw() {
    if(areaSelectionDraw) { map.removeInteraction(areaSelectionDraw); areaSelectionDraw=null; }
  }
  function beginAreaSelectionDraw() {
    removeAreaSelectionDraw();
    if(!areaSelectionToolActive || areaSelectionMode==="point") return;
    areaSelectionDraw=new ol.interaction.Draw({source:new ol.source.Vector(),type:areaSelectionMode==="line" ? "LineString" : "Polygon"});
    areaSelectionDraw.on("drawstart",()=>{areaSelectionLayer.getSource().clear();});
    areaSelectionDraw.on("drawend",event=>{
      areaSelectionLine=areaSelectionMode==="line" ? event.feature.getGeometry() : null;
      const geometry=areaSelectionMode==="line" ? bufferedLineGeometry(areaSelectionLine,areaSelectionDistance()) : event.feature.getGeometry();
      const filterGeometry=areaSelectionMode==="line" ? expandedLineSelectionGeometry(areaSelectionLine,areaSelectionDistance()) : geometry;
      const lineCoordinates=areaSelectionLine?.getCoordinates();
      if(geometry) setAreaSelection(geometry,null,lineCoordinates ? [lineCoordinates[0],lineCoordinates.at(-1)] : [],filterGeometry);
      beginAreaSelectionDraw();
    });
    map.addInteraction(areaSelectionDraw);
  }
  function updateAreaSelectionMode(mode) {
    areaSelectionMode=mode;
    document.querySelectorAll("[data-area-select-mode]").forEach(button=>button.classList.toggle("active",button.dataset.areaSelectMode===mode));
    const needsDistance=mode!=="polygon";
    if(areaSelectDistanceField) areaSelectDistanceField.hidden=!needsDistance;
    areaSelectionLine=null; setAreaSelection(null); beginAreaSelectionDraw();
  }
  function setAreaSelectionTool(active) {
    areaSelectionToolActive=active;
    areaSelectToggle?.setAttribute("aria-pressed",String(active));
    areaSelectToggle?.classList.toggle("active",active);
    if(areaSelectCard) areaSelectCard.hidden=!active;
    if(!active) { areaSelectionSettings.hidden=true; areaSelectionLine=null; setAreaSelection(null); removeAreaSelectionDraw(); map.getTargetElement().style.cursor=""; }
    else { areaSelectionSettings.hidden=false; updateAreaSelectionRangeVisual(); }
  }
  areaSelectToggle?.addEventListener("click",()=>{
    if(cesiumMode) { document.querySelector("#map-message").textContent="เครื่องมือเลือกพื้นที่ใช้งานบนแผนที่ 2D"; return; }
    if(areaSelectionToolActive) { setAreaSelectionTool(false); return; }
    setAreaSelectionTool(true);
  });
  document.querySelector("#area-select-close")?.remove();
  document.querySelector("#area-select-close")?.addEventListener("click",()=>setAreaSelectionTool(false));
  document.querySelectorAll("[data-area-select-mode]").forEach(button=>button.addEventListener("click",()=>{
    if(cesiumMode) { document.querySelector("#map-message").textContent="เครื่องมือเลือกพื้นที่ใช้งานบนแผนที่ 2D"; return; }
    setAreaSelectionTool(true);
    updateAreaSelectionMode(button.dataset.areaSelectMode);
    areaSelectCard.hidden=false;
    areaSelectionSettings.hidden=false;
  }));
  areaSelectDistance?.addEventListener("input",()=>{
    areaSelectDistanceValue.textContent=`${areaSelectionDistance().toLocaleString()} เมตร`;
    updateAreaSelectionRangeVisual();
    if(areaSelectionMode==="point" && areaSelectionAnchor) setAreaSelection(new ol.geom.Circle(areaSelectionAnchor,areaSelectionDistance()),areaSelectionAnchor);
    if(areaSelectionMode==="line" && areaSelectionLine){const coordinates=areaSelectionLine.getCoordinates();setAreaSelection(bufferedLineGeometry(areaSelectionLine,areaSelectionDistance()),null,[coordinates[0],coordinates.at(-1)],expandedLineSelectionGeometry(areaSelectionLine,areaSelectionDistance()));}
  });
  areaSelectClear?.addEventListener("click",()=>{areaSelectionLine=null;setAreaSelection(null);});
  const placeControls=document.querySelector(".place-controls"), overviewPanel=document.querySelector("#overview");
  placeControls?.querySelector('[data-place-category="utility"]')?.remove();
  const mapToolbar=document.querySelector(".map-toolbar");
  const toolbarActions=mapToolbar?.querySelector(".map-toolbar-actions");
  if(placeControls && mapToolbar) mapToolbar.insertBefore(placeControls,toolbarActions || null);
  let fullPlaceControlsWidth=0;
  const updatePlaceControlDensity=()=>{
    if(!placeControls) return;
    if(!fullPlaceControlsWidth){
      const buttons=[...placeControls.querySelectorAll("button")];
      const gap=Number.parseFloat(getComputedStyle(placeControls).gap) || 0;
      fullPlaceControlsWidth=buttons.reduce((total,button)=>total+button.getBoundingClientRect().width,0)+Math.max(0,buttons.length-1)*gap;
    }
    const availableWidth=placeControls.clientWidth;
    const isIconsOnly=placeControls.classList.contains("icons-only");
    // Keep a small buffer before restoring labels.  Without it, a toolbar
    // sitting exactly on its breakpoint can alternate between two widths.
    if(isIconsOnly){
      if(availableWidth >= fullPlaceControlsWidth + 40) placeControls.classList.remove("icons-only");
    }else if(fullPlaceControlsWidth > availableWidth){
      placeControls.classList.add("icons-only");
    }
    requestAnimationFrame(()=>placeControls.classList.toggle("is-scrollable",placeControls.scrollWidth > placeControls.clientWidth + 1));
  };
  if(placeControls && mapToolbar){
    requestAnimationFrame(updatePlaceControlDensity);
    if(window.ResizeObserver) new ResizeObserver(updatePlaceControlDensity).observe(mapToolbar);
    let dragStartX=0, dragStartScroll=0, pointerIsDown=false, isDraggingControls=false, suppressPlaceControlClick=false;
    placeControls.addEventListener("pointerdown",event=>{
      if(event.pointerType !== "mouse" || !placeControls.classList.contains("is-scrollable")) return;
      pointerIsDown=true;
      isDraggingControls=false;
      dragStartX=event.clientX;
      dragStartScroll=placeControls.scrollLeft;
      placeControls.setPointerCapture?.(event.pointerId);
    });
    placeControls.addEventListener("pointermove",event=>{
      if(!pointerIsDown) return;
      if(!isDraggingControls && Math.abs(event.clientX-dragStartX)<5) return;
      isDraggingControls=true;
      placeControls.classList.add("is-dragging");
      placeControls.scrollLeft=dragStartScroll-(event.clientX-dragStartX);
    });
    const stopPlaceControlDrag=()=>{
      suppressPlaceControlClick=isDraggingControls;
      pointerIsDown=false;
      isDraggingControls=false;
      placeControls.classList.remove("is-dragging");
      if(suppressPlaceControlClick) window.setTimeout(()=>{suppressPlaceControlClick=false;},0);
    };
    placeControls.addEventListener("pointerup",stopPlaceControlDrag);
    placeControls.addEventListener("pointercancel",stopPlaceControlDrag);
    placeControls.addEventListener("click",event=>{
      if(!suppressPlaceControlClick) return;
      event.preventDefault();
      event.stopPropagation();
      suppressPlaceControlClick=false;
    },true);
  }
  overviewPanel?.querySelector(".place-category-summary")?.remove();
  overviewPanel?.querySelectorAll(".legacy-overview-card").forEach(card=>card.remove());
  const analysisTabContent=document.querySelector(".page-analysis .analysis-tab-content");
  if(analysisTabContent) {
    analysisTabContent.append(areaSelectionSettings);
    areaSelectionSettings.after(analysisActionBar);
  }
  else overviewPanel?.prepend(areaSelectionSettings);
  document.querySelectorAll("[data-place-category]").forEach(button=>{const label=categoryLabels?.[button.dataset.placeCategory] || button.textContent.trim();button.setAttribute("aria-label",label);button.setAttribute("title",label);});
  function updatePlaceCategorySummary() {
    const areaSummary=document.querySelector(".area-summary");
    if(areaSummary){
      const scopeName=areaSummary.dataset.scopeName || areaSummary.querySelector(".card-caption")?.textContent?.trim() || "พื้นที่ที่ดูแล";
      areaSummary.dataset.scopeName=scopeName;
      const rows=Object.keys(placeConfig).map(category=>`<div class="summary-row"><span>${escapeHtml(categoryLabels[category] || category)}</span><b id="place-summary-${category}">${(placesByCategory[category] || []).length.toLocaleString()} แห่ง</b></div>`).join("");
      const total=Object.values(placesByCategory).flat().length;
      areaSummary.innerHTML=`<h2>สรุปข้อมูลจาก Longdo Map</h2><p class="card-caption">สถานที่ภายในขอบเขต <b>${escapeHtml(scopeName)}</b></p><div class="summary-row place-total"><span>สถานที่ทั้งหมด</span><b id="place-summary-total">${total.toLocaleString()} แห่ง</b></div>${rows}`;
    }
    Object.keys(placeConfig).forEach(category => {
      const element=document.querySelector(`#place-summary-${category}`);
      if (element) element.textContent=`${(placesByCategory[category] || []).length.toLocaleString()} แห่ง`;
    });
    const totalElement=document.querySelector("#place-summary-total");
    if (totalElement) totalElement.textContent=`${Object.values(placesByCategory).flat().length.toLocaleString()} แห่ง`;
  }
  function renderProvincePlaceTree() {
    const tree=document.querySelector("#place-detail-tree");
    if(!tree) return;
    const activeCategories=Object.keys(placeConfig).filter(category=>document.querySelector(`[data-place-category="${category}"]`)?.getAttribute("aria-pressed")==="true");
    tree.innerHTML=activeCategories.length ? activeCategories.map(category=>{
      const categoryPlaces=allProvincePlacesByCategory[category] || [];
      return `<details class="place-tree-category"><summary><span>${escapeHtml(categoryLabels[category])}</span><b>${categoryPlaces.length} แห่ง</b></summary>${categoryPlaces.length ? categoryPlaces.map(place=>`<article class="place-tree-item"><strong>${escapeHtml(place.name)}</strong><small>${escapeHtml(place.address || "ไม่ระบุที่อยู่")}</small></article>`).join("") : '<p class="place-tree-empty">ไม่พบสถานที่ในหมวดนี้</p>'}</details>`;
    }).join("") : '<p>เลือกไอคอนหมวดหมู่เพื่อดูรายละเอียดสถานที่</p>';
  }
  function renderImportantPlaces() {
    updatePlaceCategorySummary();
    const wrap = document.querySelector(".place-table-wrap");
    const body = document.querySelector("#important-places-body");
    const places = Object.values(placesByCategory).flat().sort((a,b) => String(a.name).localeCompare(String(b.name),"th"));
    if (wrap && body) {
      wrap.hidden = places.length === 0;
      body.innerHTML = places.map(place => {
        const estimate = Number(place.estimated_population || fallbackPopulation[place.category] || 0);
        const people = estimate > 0 ? `ประมาณ ${estimate.toLocaleString()} คน` : "ไม่ระบุ";
        return `<tr><td><b>${escapeHtml(place.name)}</b>${place.address ? `<small>${escapeHtml(place.address)}</small>` : ""}</td><td><span class="place-category-tag ${escapeHtml(place.category)}">${escapeHtml(categoryLabels[place.category] || place.category)}</span></td><td>${people}</td></tr>`;
      }).join("");
    }
    const tree=document.querySelector("#place-detail-tree");
    if(tree){const activeCategories=Object.keys(placeConfig).filter(category=>document.querySelector(`[data-place-category="${category}"]`)?.getAttribute("aria-pressed")==="true");tree.innerHTML=activeCategories.length ? activeCategories.map(category=>{const categoryPlaces=placesByCategory[category]||[];return `<details class="place-tree-category"><summary><span>${escapeHtml(categoryLabels[category])}</span><b>${categoryPlaces.length} แห่ง</b></summary>${categoryPlaces.length ? categoryPlaces.map(place=>`<article class="place-tree-item"><strong>${escapeHtml(place.name)}</strong><small>${escapeHtml(place.address || "ไม่ระบุที่อยู่")}</small><small>ประมาณ ${Number(place.estimated_population||0).toLocaleString()} คน${place.tel ? ` · ${escapeHtml(place.tel)}` : ""}</small></article>`).join("") : '<p class="place-tree-empty">ไม่พบสถานที่ในหมวดนี้</p>'}</details>`}).join("") : '<p>เลือกไอคอนหมวดหมู่เพื่อดูรายละเอียดสถานที่</p>';}
    renderProvincePlaceTree();
    renderAreaSelectionResult();
    syncCesiumPlaces();
  }
  const waterStationsToggle=document.querySelector(".layer-dot.water")?.closest("label")?.querySelector("input");
  const waterStationsRow=waterStationsToggle?.closest("label");
  const waterStationsCount=waterStationsRow?.querySelector("small");
  if(waterStationsToggle){
    waterStationsToggle.disabled=false;
    waterStationsToggle.checked=(window.SMART_TAMBON_MAP_DEFAULTS?.layers || ["water"]).includes("water");
    waterStationsRow.querySelector("b").textContent="สถานีวัดน้ำและฝน";
    waterStationsToggle.addEventListener("change",()=>waterStationLayer.setVisible(waterStationsToggle.checked));
  }
  async function loadWaterStations() {
    if(!waterStationsToggle) return;
    waterStationsCount.textContent="กำลังโหลด…";
    try {
      const response=await fetch("/api/water_stations",{headers:{Accept:"application/json"}});
      if(!response.ok) throw new Error(response.status);
      const stations=await response.json();
      const visibleStations=stations.filter(station=>!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(station.lon),Number(station.lat)])));
      const source=waterStationLayer.getSource();
      source.clear();
      visibleStations.forEach(station=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([station.lon,station.lat])),water_station:station})));
      waterStationLayer.setVisible(waterStationsToggle.checked);
      waterStationsCount.textContent=`${visibleStations.length.toLocaleString()} สถานี`;
    } catch (error) {
      waterStationsCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load DWR water stations",error);
    }
  }
  loadWaterStations();
  const cctvToggle=document.querySelector("[data-cctv-layer-toggle]");
  const cctvCount=document.querySelector("[data-cctv-layer-count]");
  cctvToggle?.addEventListener("change",()=>cctvLayer.setVisible(cctvToggle.checked));
  async function loadCctvCameras() {
    if(!cctvToggle) return;
    cctvCount.textContent="กำลังโหลด…";
    try {
      const response=await fetch("/api/cctv_cameras",{headers:{Accept:"application/json"}});
      if(!response.ok) throw new Error(response.status);
      const cameras=(await response.json()).filter(camera=>Number.isFinite(Number(camera.longitude)) && Number.isFinite(Number(camera.latitude)));
      const visibleCameras=cameras.filter(camera=>!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(camera.longitude),Number(camera.latitude)])));
      const source=cctvLayer.getSource();
      source.clear();
      visibleCameras.forEach(camera=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([Number(camera.longitude),Number(camera.latitude)])),cctv_camera:camera})));
      cctvLayer.setVisible(cctvToggle.checked);
      const online=visibleCameras.filter(camera=>camera.status==="active").length;
      cctvCount.textContent=visibleCameras.length ? `${online}/${visibleCameras.length} ตัว` : "ยังไม่มีกล้อง";
    } catch (error) {
      cctvCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load CCTV cameras",error);
    }
  }
  loadCctvCameras();
  const hotspotToggle=document.querySelector("[data-hotspot-layer-toggle]");
  const hotspotCount=document.querySelector("[data-hotspot-layer-count]");
  const hotspotHours=document.querySelector("[data-hotspot-layer-hours]");
  const hotspotSynced=document.querySelector("[data-hotspot-layer-synced]");
  hotspotToggle?.addEventListener("change",()=>hotspotLayer.setVisible(hotspotToggle.checked));
  hotspotHours?.addEventListener("change",()=>loadHotspots());
  let hotspotRequest=0;
  async function loadHotspots() {
    if(!hotspotToggle || !window.SmartTambonHotspots) return;
    const request=++hotspotRequest;
    hotspotCount.textContent="กำลังโหลด…";
    try {
      const payload=await window.SmartTambonHotspots.load(hotspotHours?.value || 24);
      if(request!==hotspotRequest) return;
      const visibleHotspots=payload.hotspots.filter(hotspot=>!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(hotspot.lon),Number(hotspot.lat)])));
      const source=hotspotLayer.getSource();
      source.clear();
      visibleHotspots.forEach(hotspot=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([Number(hotspot.lon),Number(hotspot.lat)])),fire_hotspot:hotspot})));
      hotspotLayer.setVisible(hotspotToggle.checked);
      hotspotCount.textContent=visibleHotspots.length ? `${visibleHotspots.length.toLocaleString()} จุด` : "ไม่พบจุดความร้อน";
      if(hotspotSynced) hotspotSynced.textContent=payload.synced_at ? `ซิงก์ล่าสุด: ${window.SmartTambonHotspots.formatTime(payload.synced_at)}` : "ยังไม่เคยซิงก์ข้อมูล";
    } catch (error) {
      if(request!==hotspotRequest) return;
      hotspotCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load fire hotspots",error);
    }
  }
  loadHotspots();
  const gistdaToggles={flood:document.querySelector('[data-gistda-toggle="flood"]'),hotspots:document.querySelector('[data-gistda-toggle="hotspots"]'),drought:document.querySelector('[data-gistda-toggle="drought"]')};
  const gistdaVectorLayers={flood:gistdaFloodLayer,hotspots:gistdaHotspotLayer};
  const gistdaRequests={flood:0,hotspots:0};
  const gistdaText=(dataset,selector,text)=>{const element=document.querySelector(`[${selector}="${dataset}"]`); if(element) element.textContent=text;};
  const gistdaPeriod=dataset=>document.querySelector(`[data-gistda-period="${dataset}"]`)?.value || (dataset==="flood" ? 7 : 1);
  // Only the selected area's extent is sent (not the map view) so the weather service can reuse its cached query.
  const gistdaAreaBbox=()=>selectedAreaGeometry ? ol.proj.transformExtent(selectedAreaGeometry.getExtent(),"EPSG:3857","EPSG:4326") : null;
  async function loadGistda(dataset) {
    const toggle=gistdaToggles[dataset];
    if(!toggle || !window.SmartTambonGistda) return;
    const layer=gistdaVectorLayers[dataset];
    const request=++gistdaRequests[dataset];
    layer.setVisible(toggle.checked);
    if(dataset==="flood") gistdaFloodTileLayer.setVisible(false);
    if(!toggle.checked){ gistdaText(dataset,"data-gistda-count","ปิดอยู่"); return; }
    gistdaText(dataset,"data-gistda-count","กำลังโหลด…");
    try {
      const period=gistdaPeriod(dataset);
      const payload=await window.SmartTambonGistda.load(dataset,{period,bbox:gistdaAreaBbox()});
      if(request!==gistdaRequests[dataset]) return;
      const features=new ol.format.GeoJSON().readFeatures(payload,{featureProjection:"EPSG:3857"})
        .filter(feature=>!selectedAreaGeometry || selectedAreaGeometry.intersectsExtent(feature.getGeometry().getExtent()));
      features.forEach(feature=>{const {geometry,...properties}=feature.getProperties(); feature.set("gistda",properties);});
      layer.getSource().clear();
      layer.getSource().addFeatures(features);
      const unit=dataset==="flood" ? "แปลง" : "จุด";
      gistdaText(dataset,"data-gistda-count",features.length ? `${features.length.toLocaleString()} ${unit}` : (dataset==="flood" ? "ไม่พบพื้นที่น้ำท่วม" : "ไม่พบจุดความร้อน"));
      if(dataset==="flood" && payload.truncated){
        // Too many polygons to draw: show GISTDA's own flood tiles for the area as well.
        gistdaFloodTileLayer.setSource(window.SmartTambonGistda.tileSource("flood",period));
        gistdaFloodTileLayer.setVisible(true);
        gistdaText(dataset,"data-gistda-count",`${features.length.toLocaleString()} จาก ${Number(payload.number_matched).toLocaleString()} แปลง`);
      }
      const updated=payload.fetched_at ? `ข้อมูล GISTDA ณ ${window.SmartTambonGistda.formatTime(payload.fetched_at)}` : "ข้อมูล GISTDA";
      gistdaText(dataset,"data-gistda-status",`${updated}${payload.stale ? " (ข้อมูลเก่า เชื่อมต่อ GISTDA ไม่ได้)" : ""}${payload.key_source==="organization" ? " · คีย์ของ อบต." : ""}`);
    } catch(error) {
      if(request!==gistdaRequests[dataset]) return;
      layer.getSource().clear();
      gistdaText(dataset,"data-gistda-count","โหลดไม่สำเร็จ");
      gistdaText(dataset,"data-gistda-status",error.payload?.error || "เชื่อมต่อข้อมูล GISTDA ไม่ได้");
      console.warn(`Unable to load GISTDA ${dataset}`,error);
    }
  }
  function loadGistdaLayers() {
    loadGistda("flood");
    loadGistda("hotspots");
    gistdaDroughtLayer.setVisible(Boolean(gistdaToggles.drought?.checked));
  }
  ["flood","hotspots"].forEach(dataset=>{
    gistdaToggles[dataset]?.addEventListener("change",()=>loadGistda(dataset));
    document.querySelector(`[data-gistda-period="${dataset}"]`)?.addEventListener("change",()=>loadGistda(dataset));
  });
  gistdaToggles.drought?.addEventListener("change",()=>gistdaDroughtLayer.setVisible(gistdaToggles.drought.checked));
  loadGistdaLayers();
  const buildingToggle=document.querySelector("[data-building-layer-toggle]");
  const buildingStatus=document.querySelector("[data-building-layer-status]");
  const buildingLegend=document.querySelector("[data-building-layer-legend]");
  let buildingError=null;
  const updateBuildingStatus=()=>{
    if(!buildingToggle || !buildingStatus || buildingToggle.disabled) return;
    if(buildingLegend) buildingLegend.hidden=!buildingToggle.checked || Boolean(buildingError);
    if(!buildingToggle.checked) buildingStatus.textContent="ปิดอยู่";
    else if(buildingError) buildingStatus.textContent=buildingError;
    else if((map.getView().getZoom() || 0) < buildings.minZoom) buildingStatus.textContent=`ซูมเข้าระดับ ${buildings.minZoom} ขึ้นไปเพื่อแสดง`;
    else buildingStatus.textContent="กำลังแสดง · คลิกอาคารเพื่อดูข้อมูล";
  };
  const setBuildingVisible=()=>{
    buildingLayer.setVisible(Boolean(buildingToggle?.checked) && !buildingError);
    if(!buildingToggle?.checked) buildings.select(null);
    updateBuildingStatus();
  };
  buildings.ready.then(()=>setBuildingVisible()).catch(error=>{ if(buildingTilesConfig){ buildingError=`โหลดไม่สำเร็จ: ${error.message}`; updateBuildingStatus(); } });
  buildingToggle?.addEventListener("change",setBuildingVisible);
  map.getView().on("change:resolution",updateBuildingStatus);
  updateBuildingStatus();
  const disasterEventToggle=document.querySelector("[data-disaster-event-toggle]");
  const disasterEventCount=document.querySelector("[data-disaster-event-count]");
  const disasterEventFilters={hazard:document.querySelector("[data-disaster-event-hazard]"),year:document.querySelector("[data-disaster-event-year]"),season:document.querySelector("[data-disaster-event-season]")};
  let loadedDisasterEvents=[];
  let disasterEventRequest=0;
  let disasterEventLoaded=0;
  function renderDisasterEvents() {
    const source=disasterEventLayer.getSource();
    source.clear();
    const visibleFeatures=loadedDisasterEvents.filter(feature=>window.SmartTambonDisasterEvents.inSeason(feature.get("disaster_event"),disasterEventFilters.season?.value));
    source.addFeatures(visibleFeatures);
    disasterEventLayer.setVisible(disasterEventToggle.checked);
    disasterEventCount.textContent=loadedDisasterEvents.length ? (visibleFeatures.length===loadedDisasterEvents.length ? `${visibleFeatures.length.toLocaleString()} เหตุ` : `${visibleFeatures.length.toLocaleString()}/${loadedDisasterEvents.length.toLocaleString()} เหตุ`) : "ไม่พบเหตุในช่วงนี้";
  }
  // Loaded only while the layer is on: the archive is history, not something to fetch on every page view.
  async function loadDisasterEvents() {
    if(!disasterEventToggle || !window.SmartTambonDisasterEvents) return;
    const request=++disasterEventRequest;
    disasterEventLayer.setVisible(disasterEventToggle.checked);
    if(!disasterEventToggle.checked){ disasterEventCount.textContent="ปิดอยู่"; return; }
    disasterEventCount.textContent="กำลังโหลด…";
    try {
      const payload=await window.SmartTambonDisasterEvents.load({hazard:disasterEventFilters.hazard?.value,year:disasterEventFilters.year?.value});
      if(request!==disasterEventRequest) return;
      loadedDisasterEvents=new ol.format.GeoJSON().readFeatures({...payload,features:payload.features.filter(feature=>feature.geometry)},{featureProjection:"EPSG:3857"})
        .filter(feature=>!selectedAreaGeometry || selectedAreaGeometry.intersectsExtent(feature.getGeometry().getExtent()));
      loadedDisasterEvents.forEach(feature=>{const {geometry,...properties}=feature.getProperties(); feature.set("disaster_event",properties);});
      disasterEventLoaded=request;
      renderDisasterEvents();
    } catch(error) {
      if(request!==disasterEventRequest) return;
      disasterEventCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load disaster events",error);
    }
  }
  disasterEventToggle?.addEventListener("change",loadDisasterEvents);
  [disasterEventFilters.hazard,disasterEventFilters.year].forEach(select=>select?.addEventListener("change",()=>{popupElement.hidden=true;popup.setPosition(undefined);loadDisasterEvents();}));
  disasterEventFilters.season?.addEventListener("change",()=>{popupElement.hidden=true;popup.setPosition(undefined);if(disasterEventToggle.checked && disasterEventLoaded===disasterEventRequest) renderDisasterEvents();});
  loadDisasterEvents();
  const projectToggle=document.querySelector("[data-project-layer-toggle]");
  const projectCount=document.querySelector("[data-project-layer-count]");
  const projectGroupFilter=document.querySelector("[data-project-layer-group]");
  const projectStatusFilter=document.querySelector("[data-project-layer-status]");
  let loadedProjects=[];
  function renderProjects() {
    const source=projectLayer.getSource();
    source.clear();
    const visibleProjects=loadedProjects.filter(project=>(!projectGroupFilter?.value || project.group===projectGroupFilter.value) && (!projectStatusFilter?.value || project.status===projectStatusFilter.value));
    visibleProjects.forEach(project=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([Number(project.longitude),Number(project.latitude)])),project})));
    projectLayer.setVisible(projectToggle.checked);
    projectCount.textContent=loadedProjects.length ? (visibleProjects.length===loadedProjects.length ? `${loadedProjects.length} โครงการ` : `${visibleProjects.length}/${loadedProjects.length} โครงการ`) : "ยังไม่มีโครงการ";
  }
  projectToggle?.addEventListener("change",()=>projectLayer.setVisible(projectToggle.checked));
  [projectGroupFilter,projectStatusFilter].forEach(select=>select?.addEventListener("change",()=>{popupElement.hidden=true;popup.setPosition(undefined);renderProjects();}));
  async function loadProjects() {
    if(!projectToggle) return;
    projectCount.textContent="กำลังโหลด…";
    try {
      const response=await fetch("/api/projects",{headers:{Accept:"application/json"}});
      if(!response.ok) throw new Error(response.status);
      const projects=(await response.json()).filter(project=>project.latitude!==null && project.longitude!==null && Number.isFinite(Number(project.longitude)) && Number.isFinite(Number(project.latitude)));
      loadedProjects=projects.filter(project=>!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(project.longitude),Number(project.latitude)])));
      renderProjects();
    } catch (error) {
      projectCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load projects",error);
    }
  }
  loadProjects();
  const cropPlotToggle=document.querySelector("[data-crop-plot-layer-toggle]");
  const cropPlotCount=document.querySelector("[data-crop-plot-layer-count]");
  let cropPlotsLoaded=false;
  async function loadCropPlots() {
    if(!cropPlotToggle || !cropPlotToggle.checked) return;
    if(cropPlotsLoaded){
      cropPlotLayer.setVisible(true);
      const count=cropPlotLayer.getSource().getFeatures().length;
      cropPlotCount.textContent=count ? `${count} แปลง` : "ยังไม่มีแปลง";
      return;
    }
    cropPlotCount.textContent="กำลังโหลด…";
    try {
      const response=await fetch("/api/crop_plots",{headers:{Accept:"application/json"}});
      if(!response.ok) throw new Error(response.status);
      const payload=await response.json();
      const features=new ol.format.GeoJSON().readFeatures(payload,{featureProjection:"EPSG:3857"})
        .filter(feature=>feature.getGeometry() && (!selectedAreaGeometry || selectedAreaGeometry.intersectsExtent(feature.getGeometry().getExtent())));
      features.forEach(feature=>feature.set("crop_plot",{
        id:feature.get("id"), code:feature.get("code"), area_rai:feature.get("area_rai"),
        village:feature.get("village"), crop:feature.get("crop")
      }));
      cropPlotLayer.getSource().clear();
      cropPlotLayer.getSource().addFeatures(features);
      cropPlotsLoaded=true;
      cropPlotCount.textContent=cropPlotToggle.checked ? (features.length ? `${features.length} แปลง` : "ยังไม่มีแปลง") : "ปิดอยู่";
      cropPlotLayer.setVisible(cropPlotToggle.checked);
    } catch(error) {
      cropPlotCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load crop plots",error);
    }
  }
  cropPlotToggle?.addEventListener("change",()=>{
    cropPlotLayer.setVisible(cropPlotToggle.checked && cropPlotsLoaded);
    cropPlotCount.textContent=cropPlotToggle.checked ? cropPlotCount.textContent : "ปิดอยู่";
    loadCropPlots();
  });
  loadCropPlots();
  const activityToggle=document.querySelector("[data-activity-layer-toggle]");
  const activityCount=document.querySelector("[data-activity-layer-count]");
  activityToggle?.addEventListener("change",()=>activityLayer.setVisible(activityToggle.checked));
  async function loadActivities() {
    if(!activityToggle || !window.SmartTambonActivities) return;
    activityCount.textContent="กำลังโหลด…";
    try {
      const activities=(await window.SmartTambonActivities.load()).filter(activity=>!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(activity.longitude),Number(activity.latitude)])));
      const source=activityLayer.getSource();
      source.clear();
      activities.forEach(activity=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([Number(activity.longitude),Number(activity.latitude)])),activity})));
      activityLayer.setVisible(activityToggle.checked);
      const ongoing=activities.filter(activity=>activity.phase==="ongoing").length;
      activityCount.textContent=activities.length ? `${activities.length} กิจกรรม${ongoing ? ` · กำลังจัด ${ongoing}` : ""}` : "ไม่มีกิจกรรม";
    } catch (error) {
      activityCount.textContent="โหลดไม่สำเร็จ";
      console.warn("Unable to load activities",error);
    }
  }
  loadActivities();
  async function loadImportedPlaces() {
    try {
      const response=await fetch("/api/dynamic_layers?layer_key=important_place",{headers:{Accept:"application/json"}});
      if(!response.ok)throw new Error(response.status);
      const records=await response.json();
      const places=records.filter(record=>Array.isArray(record.location) && record.location.length>=2).map(record=>({
        id:record._id,name:record.name,lon:Number(record.location[0]),lat:Number(record.location[1]),
        category:record.payload?.category || "สถานที่เพิ่มเติม",estimated_population:record.payload?.estimated_population,
        address:record.payload?.category ? `ประเภท: ${record.payload.category}` : ""
      })).filter(place=>Number.isFinite(place.lon) && Number.isFinite(place.lat) && (!selectedAreaGeometry || selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([place.lon,place.lat]))));
      importedPlacesLayer.getSource().clear();
      places.forEach(place=>importedPlacesLayer.getSource().addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([place.lon,place.lat])),place})));
      placesByCategory.imported=places;
      renderImportantPlaces();
    } catch (error) {
      console.warn("Unable to load imported places",error);
    }
  }
  const searchSpan = () => {
    const zoom = map.getView().getZoom() || 6;
    if (zoom < 7) return "300km";
    if (zoom < 9) return "120km";
    if (zoom < 11) return "50km";
    if (zoom < 13) return "20km";
    return "8km";
  };

  async function loadLongdoUsage() {
    const element=document.querySelector("#longdo-usage");
    try {
      const stats=await fetch("/api/places/usage",{headers:{Accept:"application/json"}}).then(response=>{if(!response.ok)throw new Error(response.status);return response.json()});
      element.innerHTML=`<b>Longdo API</b><span>เรียกจริง ${stats.longdo_requests.toLocaleString()} ครั้ง · Cache ${stats.cache_hits.toLocaleString()} ครั้ง</span>`;
    } catch (_) {
      element.innerHTML="<b>Longdo API</b><span>ไม่สามารถโหลดสถิติ</span>";
    }
  }
  loadLongdoUsage();

  async function placeSearchLocation(focusZoom=13) {
    if(selectedAreaCenter)return selectedAreaCenter;
    // Local accounts are always scoped to their assigned subdistrict.  Do not
    // start a competing browser-geolocation request while its boundary loads.
    if(hasAssignedSubdistrict && currentUserRole !== "system_admin") return ol.proj.toLonLat(map.getView().getCenter());
    if(currentLocation)return currentLocation;
    if(!currentLocationPromise){
      currentLocationPromise=new Promise(resolve=>{
        if(!navigator.geolocation){resolve(null);return;}
        navigator.geolocation.getCurrentPosition(
          position=>resolve([position.coords.longitude,position.coords.latitude]),
          ()=>resolve(null),
          {enableHighAccuracy:true,timeout:8000,maximumAge:300000}
        );
      }).then(location=>{
        currentLocation=location;
        if(location)map.getView().animate({center:ol.proj.fromLonLat(location),zoom:Math.max(map.getView().getZoom(),focusZoom),duration:600});
        return location;
      });
    }
    return (await currentLocationPromise) || ol.proj.toLonLat(map.getView().getCenter());
  }

  async function loadPlaces(category) {
    const button = document.querySelector(`[data-place-category="${category}"]`);
    const count = document.querySelector(`[data-place-count="${category}"]`);
    const source = placeLayers[category].getSource();
    const loadVersion=(placeLoadVersions[category] || 0) + 1;
    placeLoadVersions[category]=loadVersion;
    if (button.getAttribute("aria-pressed") !== "true") return;

    placeRequests[category]?.abort();
    placeRequests[category] = new AbortController();
    count.textContent="กำลังโหลด…";
    const [lon,lat] = await placeSearchLocation();
    try {
      const query = new URLSearchParams({category,lon:lon.toFixed(6),lat:lat.toFixed(6),span:searchSpan()});
      if(selectedProvinceId) query.set("province_id",selectedProvinceId);
      if(selectedAreaCode)query.set("area",selectedAreaCode);
      const response = await fetch(`/api/places?${query}`,{headers:{Accept:"application/json"},signal:placeRequests[category].signal});
      const responseText = await response.text();
      let payload;
      try { payload = JSON.parse(responseText); }
      catch (_) { throw new Error(response.ok ? "ข้อมูลสถานที่จากเซิร์ฟเวอร์ไม่ถูกต้อง" : `โหลดสถานที่ไม่สำเร็จ (HTTP ${response.status})`); }
      if (!response.ok) throw new Error(payload.error || `HTTP ${response.status}`);
      if(button.getAttribute("aria-pressed") !== "true" || placeLoadVersions[category] !== loadVersion) return;
      updateCategoryPlaces(category,payload.data);
      count.textContent=placeLoadStatus(payload,(placesByCategory[category] || []).length);
      if(placeLoadIsIncomplete(payload)) queuePlaceContinuation(category,query,loadVersion,placeRetryDelay(payload));
      loadLongdoUsage();
      document.querySelector("#map-message").classList.remove("error");
    } catch (error) {
      if (error.name === "AbortError") return;
      source.clear(); delete placesByCategory[category]; delete allProvincePlacesByCategory[category]; renderImportantPlaces(); count.textContent="โหลดไม่สำเร็จ";
      const message = document.querySelector("#map-message");
      message.textContent=error.message; message.classList.add("error");
    }
  }

  function setPlaceCategoryVisibility(category, visible) {
    const button=document.querySelector(`[data-place-category="${category}"]`);
    const count=document.querySelector(`[data-place-count="${category}"]`);
    const layer=placeLayers[category];
    if(!button || !layer) return;

    button.setAttribute("aria-pressed",String(visible));
    const label=categoryLabels[category] || category;
    button.setAttribute("aria-label",`${label} · ${visible ? "กำลังแสดง" : "ไม่แสดง"}`);
    button.title=`${label} · ${visible ? "กำลังแสดง" : "ไม่แสดง"}`;

    if(visible) {
      layer.setVisible(true);
      loadPlaces(category);
      return;
    }

    placeLoadVersions[category]=(placeLoadVersions[category] || 0)+1;
    placeRequests[category]?.abort();
    queuedPlaceContinuations.delete(category);
    layer.getSource().clear();
    layer.setVisible(false);
    delete placesByCategory[category];
    delete allProvincePlacesByCategory[category];
    if(count) count.textContent="ไม่แสดง";
    renderImportantPlaces();
  }

  function placeLoadIsIncomplete(payload) {
    return payload.meta?.pagination?.complete === false;
  }

  function placeRetryDelay(payload) {
    const retrySeconds=Number(payload.meta?.pagination?.retry_after_seconds || 0);
    return retrySeconds > 0 ? retrySeconds * 1000 : 2000;
  }

  function placeLoadStatus(payload, count) {
    return payload.meta?.pagination?.retry_after_seconds
      ? `${count} แห่ง · กำลังรอเชื่อมต่อ Longdo…`
      : (placeLoadIsIncomplete(payload) ? `${count} แห่ง · กำลังทยอยโหลด…` : `${count} แห่ง`);
  }

  function updateCategoryPlaces(category, places) {
    const source=placeLayers[category].getSource();
    const visiblePlaces=places.filter(place=>{
      if(!selectedAreaGeometry)return true;
      return selectedAreaGeometry.intersectsCoordinate(ol.proj.fromLonLat([Number(place.lon),Number(place.lat)]));
    });
    source.clear();
    visiblePlaces.forEach(place=>source.addFeature(new ol.Feature({geometry:new ol.geom.Point(ol.proj.fromLonLat([Number(place.lon),Number(place.lat)])),place})));
    allProvincePlacesByCategory[category]=places;
    placesByCategory[category]=visiblePlaces;
    renderImportantPlaces();
  }

  function queuePlaceContinuation(category, baseQuery, loadVersion, delay=2000) {
    if(queuedPlaceContinuations.has(category)) return;
    queuedPlaceContinuations.add(category);
    placeContinuationQueue.push({category,query:new URLSearchParams(baseQuery),loadVersion,delay});
    processPlaceContinuationQueue();
  }

  function processPlaceContinuationQueue() {
    if(isProcessingPlaceContinuation || !placeContinuationQueue.length) return;
    isProcessingPlaceContinuation=true;
    const next=placeContinuationQueue.shift();
    queuedPlaceContinuations.delete(next.category);
    window.setTimeout(async()=>{
      const button=document.querySelector(`[data-place-category="${next.category}"]`);
      const count=document.querySelector(`[data-place-count="${next.category}"]`);
      if(!button || button.getAttribute("aria-pressed") !== "true" || placeLoadVersions[next.category] !== next.loadVersion) {
        isProcessingPlaceContinuation=false;
        processPlaceContinuationQueue();
        return;
      }
      const controller=new AbortController();
      placeRequests[next.category]=controller;
      next.query.set("load_more","1");
      try {
        const response=await fetch(`/api/places?${next.query}`,{headers:{Accept:"application/json"},signal:controller.signal});
        const responseText=await response.text();
        let payload;
        try { payload=JSON.parse(responseText); }
        catch (_) { throw new Error(response.ok ? "ข้อมูลสถานที่จากเซิร์ฟเวอร์ไม่ถูกต้อง" : `โหลดสถานที่ไม่สำเร็จ (HTTP ${response.status})`); }
        if(!response.ok) throw new Error(payload.error || `HTTP ${response.status}`);
        if(button.getAttribute("aria-pressed") !== "true" || placeLoadVersions[next.category] !== next.loadVersion) return;
        updateCategoryPlaces(next.category,payload.data);
        count.textContent=placeLoadStatus(payload,(placesByCategory[next.category] || []).length);
        if(placeLoadIsIncomplete(payload)) queuePlaceContinuation(next.category,next.query,next.loadVersion,placeRetryDelay(payload));
        loadLongdoUsage();
      } catch(error) {
        if(error.name !== "AbortError") console.warn("Unable to load more Longdo places",error);
      } finally {
        isProcessingPlaceContinuation=false;
        processPlaceContinuationQueue();
      }
    },next.delay);
  }

  document.querySelectorAll("[data-place-category]").forEach(button => button.addEventListener("click",() => {
    const category=button.dataset.placeCategory;
    setPlaceCategoryVisibility(category,button.getAttribute("aria-pressed") !== "true");
  }));
  document.querySelectorAll("[data-place-category]").forEach(button => {
    button.setAttribute("aria-pressed","true");
    button.setAttribute("aria-label",`${categoryLabels[button.dataset.placeCategory] || button.textContent.trim()} · กำลังแสดง`);
  });
  let initialPlaceLoadStarted=false;
  const loadInitialPlaceCategories=()=>{
    if(!document.querySelector(".page-overview, .page-map, .page-analysis")) return;
    if(initialPlaceLoadStarted) return;
    initialPlaceLoadStarted=true;
    loadImportedPlaces();
    document.querySelectorAll("[data-place-category]").forEach((button,index) => {
      window.setTimeout(()=>loadPlaces(button.dataset.placeCategory),index*250);
    });
  };
  async function selectCurrentProvinceForSystemAdmin() {
    // Focus immediately at the same maximum zoom used for a province boundary.
    // The province lookup and GeoJSON boundary can continue in the background.
    const location=await placeSearchLocation(10);
    if(!location) {
      document.querySelector("#map-message").textContent="อนุญาตการเข้าถึงตำแหน่งเพื่อแสดงข้อมูลสถานที่ภายในจังหวัดปัจจุบัน";
      return;
    }
    try {
      const query=new URLSearchParams({lon:location[0].toFixed(7),lat:location[1].toFixed(7)});
      const response=await fetch(`/api/subdistricts/locate?${query}`,{headers:{Accept:"application/json"}});
      const result=await response.json();
      if(!response.ok) throw new Error(result.error || `HTTP ${response.status}`);
      const provinceButton=document.querySelector(`.province-button[data-id="${result.province_id}"]`);
      if(!provinceButton) throw new Error("ไม่พบจังหวัดในรายการ");
      await selectFeature(`/api/provinces/${result.province_id}`,result.province_name_th,provinceButton,{initialFocus:true,loadPlaces:false});
      loadImportedPlaces();
      loadInitialPlaceCategories();
    } catch(error) {
      console.warn("Unable to select current province",error);
      document.querySelector("#map-message").textContent="ไม่สามารถระบุจังหวัดจากตำแหน่งปัจจุบันได้";
    }
  }
  if(!hasAssignedSubdistrict) {
    if(currentUserRole !== "system_admin") loadInitialPlaceCategories();
  }
  // Tall popups (CCTV video, project photos) would be clipped by the map edges; pan the map to fit them.
  const panPopupIntoView=()=>requestAnimationFrame(()=>{
    const mapRect=map.getTargetElement().getBoundingClientRect(), popupRect=popupElement.getBoundingClientRect(), margin=12;
    const dy=Math.min(0,popupRect.top-(mapRect.top+margin));
    const dx=popupRect.left<mapRect.left+margin ? popupRect.left-(mapRect.left+margin) : Math.max(0,popupRect.right-(mapRect.right-margin));
    if(!dx && !dy) return;
    const centerPixel=map.getPixelFromCoordinate(map.getView().getCenter());
    map.getView().animate({center:map.getCoordinateFromPixel([centerPixel[0]+dx,centerPixel[1]+dy]),duration:250});
  });
  map.on("singleclick", event => {
    if(areaSelectionToolActive && areaSelectionMode==="point") {
      setAreaSelection(new ol.geom.Circle(event.coordinate,areaSelectionDistance()),event.coordinate);
      return;
    }
    if(areaSelectionToolActive) return;
    stopCctvPopup();
    buildings.select(null);
    const feature = map.forEachFeatureAtPixel(event.pixel, item => (item.get("cctv_camera") || item.get("fire_hotspot") || item.get("gistda") || item.get("disaster_event") || item.get("crop_plot") || item.get("activity") || item.get("project") || item.get("place") || item.get("water_station") || ["agencies","location_trackers"].includes(item.get("data_type"))) ? item : null);
    const cctvCamera=feature?.get("cctv_camera");
    if(cctvCamera){
      const place=[cctvCamera.location_name,cctvCamera.subdistrict_name&&`ต.${cctvCamera.subdistrict_name}`].filter(Boolean).join(" ");
      popupElement.innerHTML=`<div class="cctv-popup"><strong>${escapeHtml(cctvCamera.name)}</strong><p><span class="cctv-status ${escapeHtml(cctvCamera.status)}">${escapeHtml(cctvCamera.status_label)}</span>${place ? ` ${escapeHtml(place)}` : ""}</p><div class="cctv-popup-player" data-cctv-popup-player></div><button type="button" class="cctv-popup-expand" data-cctv-expand><span class="material-symbols-outlined">open_in_full</span>ดูจอใหญ่</button></div>`;
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      stopCctvPopupPlayer=window.SmartTambonCctv?.mount(popupElement.querySelector("[data-cctv-popup-player]"),cctvCamera);
      panPopupIntoView();
      popupElement.querySelector("[data-cctv-expand]").addEventListener("click",()=>{stopCctvPopup();popupElement.hidden=true;popup.setPosition(undefined);window.SmartTambonCctv?.openViewer(cctvCamera);});
      return;
    }
    const fireHotspot=feature?.get("fire_hotspot");
    if(fireHotspot){
      popupElement.innerHTML=window.SmartTambonHotspots?.popupHtml(fireHotspot) || "";
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      panPopupIntoView();
      return;
    }
    const gistdaProps=feature?.get("gistda");
    if(gistdaProps){
      popupElement.innerHTML=window.SmartTambonGistda?.popupHtml(gistdaProps) || "";
      const geometry=feature.getGeometry();
      popupElement.hidden=false; popup.setPosition(geometry.getType()==="Point" ? geometry.getCoordinates() : event.coordinate);
      panPopupIntoView();
      return;
    }
    const disasterEvent=feature?.get("disaster_event");
    if(disasterEvent){
      popupElement.innerHTML=window.SmartTambonDisasterEvents?.popupHtml(disasterEvent,disasterEventColors) || "";
      popupElement.hidden=false; popup.setPosition(event.coordinate);
      panPopupIntoView();
      return;
    }
    const cropPlot=feature?.get("crop_plot");
    if(cropPlot){
      const location=cropPlot.village ? `<p>หมู่บ้าน: ${escapeHtml(cropPlot.village)}</p>` : "";
      const crop=cropPlot.crop ? `<p>พืชรอบล่าสุด: ${escapeHtml(cropPlot.crop)}</p>` : "";
      const area=Number.isFinite(Number(cropPlot.area_rai)) && cropPlot.area_rai!=null ? `<p>พื้นที่ ${Number(cropPlot.area_rai).toLocaleString("th-TH",{maximumFractionDigits:2})} ไร่</p>` : "";
      popupElement.innerHTML=`<strong>แปลงเพาะปลูก ${escapeHtml(cropPlot.code)}</strong>${area}${crop}${location}<a href="/crop_plots?plot_id=${encodeURIComponent(cropPlot.id)}">ดูในทะเบียนเพาะปลูก</a>`;
      popupElement.hidden=false; popup.setPosition(event.coordinate);
      panPopupIntoView();
      return;
    }
    const activity=feature?.get("activity");
    if(activity){
      popupElement.innerHTML=window.SmartTambonActivities?.popupHtml(activity) || "";
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      popupElement.querySelectorAll("img").forEach(image=>image.addEventListener("load",panPopupIntoView,{once:true}));
      panPopupIntoView();
      return;
    }
    const project=feature?.get("project");
    if(project){
      popupElement.innerHTML=window.SmartTambonProjects?.popupHtml(project) || "";
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      // Photos load after the popup opens, so re-check the fit once they have their size.
      popupElement.querySelectorAll("img").forEach(image=>image.addEventListener("load",panPopupIntoView,{once:true}));
      panPopupIntoView();
      return;
    }
    const place = feature?.get("place");
    const waterStation=feature?.get("water_station");
    const agency=feature?.get("data_type")==="agencies" ? feature.getProperties() : null;
    const tracker=feature?.get("data_type")==="location_trackers" ? feature.getProperties() : null;
    if(tracker){
      const observed=tracker.observed_at ? new Date(tracker.observed_at) : null;
      const observedText=observed && !Number.isNaN(observed.getTime()) ? observed.toLocaleString("th-TH",{day:"numeric",month:"short",year:"numeric",hour:"2-digit",minute:"2-digit",second:"2-digit"}) : null;
      popupElement.innerHTML=`<strong>${escapeHtml(tracker.name || tracker.sensor_id || "อุปกรณ์ระบุตำแหน่ง")}</strong><p>Device ID: ${escapeHtml(tracker.sensor_id || "-")}</p>${tracker.speed_kmh!=null ? `<p>ความเร็ว: ${Number(tracker.speed_kmh).toFixed(1)} กม./ชม.</p>` : ""}<p>${observedText ? `ตำแหน่งล่าสุด: ${escapeHtml(observedText)} น.` : "ยังไม่มีตำแหน่งจากอุปกรณ์"}</p>`;
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      return;
    }
    if(waterStation){
      const waterLevel=waterStation.water_level_m_msl == null ? "ไม่มีข้อมูล" : `${Number(waterStation.water_level_m_msl).toFixed(2)} ม.รทก.`;
      const rainfall=waterStation.rainfall_value == null ? "ไม่มีข้อมูล" : `${Number(waterStation.rainfall_value).toFixed(1)} มม.`;
      const sourceNames={own:"เซนเซอร์ของระบบ",dwr:"กรมทรัพยากรน้ำ (DWR)",thaiwater:"ThaiWater"};
      const sourceName=waterStation.sources?.map(source=>sourceNames[source] || source).join(" · ") || waterStation.source_label || sourceNames[waterStation.source] || waterStation.source;
      const owner=waterStation.owner && waterStation.owner!==sourceName ? `<p>เจ้าของสถานี: ${escapeHtml(waterStation.owner)}</p>` : "";
      const observedTimes=[waterStation.water_level_observed_at,waterStation.rainfall_observed_at].filter(Boolean).map(value=>new Date(value)).filter(value=>!Number.isNaN(value.getTime()));
      const latestTime=observedTimes.length ? new Date(Math.max(...observedTimes.map(value=>value.getTime()))).toLocaleString("th-TH",{day:"numeric",month:"short",year:"numeric",hour:"2-digit",minute:"2-digit"}) : null;
      popupElement.innerHTML=`<strong>${escapeHtml(waterStation.name)}</strong><p>ระดับน้ำ: ${waterLevel}</p><p>ปริมาณฝนสะสม 24 ชั่วโมง: ${rainfall}</p>${waterStation.code ? `<p>รหัสสถานี: ${escapeHtml(waterStation.code)}</p>` : ""}<p>สถานะข้อมูล: ${escapeHtml(waterStation.data_status || "ไม่ทราบสถานะ")}</p><p>แหล่งข้อมูล: ${escapeHtml(sourceName || "ไม่ระบุ")}</p>${owner}${latestTime ? `<p>อัปเดต: ${escapeHtml(latestTime)} น.</p>` : ""}`;
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      return;
    }
    if(agency){
      const address=agency.address || [agency.road,agency.subdistrict&&`ต.${agency.subdistrict}`,agency.district&&`อ.${agency.district}`,agency.province&&`จ.${agency.province}`,agency.postcode].filter(Boolean).join(" ");
      popupElement.innerHTML=`<strong>${escapeHtml(agency.agency_name || "หน่วยงาน")}</strong>${agency.agency_type ? `<p>${escapeHtml(agency.agency_type)}</p>` : ""}${address ? `<p>${escapeHtml(address)}</p>` : ""}${agency.contact_person ? `<p>ผู้ประสานงาน: ${escapeHtml(agency.contact_person)}</p>` : ""}${agency.phone ? `<p>โทร. ${escapeHtml(agency.phone)}</p>` : ""}${agency.email ? `<p>อีเมล: ${escapeHtml(agency.email)}</p>` : ""}${agency.agency_code ? `<p>รหัสหน่วยงาน: ${escapeHtml(agency.agency_code)}</p>` : ""}`;
      popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
      return;
    }
    if (!place) {
      const building=buildingLayer.getVisible() ? map.forEachFeatureAtPixel(event.pixel,item=>item,{layerFilter:layer=>layer===buildingLayer}) : null;
      if(building && window.SmartTambonBuildings){
        buildings.select(building);
        popupElement.innerHTML=window.SmartTambonBuildings.popupHtml(building);
        popupElement.hidden=false; popup.setPosition(event.coordinate);
        panPopupIntoView();
        return;
      }
      popupElement.hidden=true; popup.setPosition(undefined);
      if (currentUserRole === "subdistrict_admin") return;
      const subdistrict = map.forEachFeatureAtPixel(event.pixel,item => item,{
        layerFilter:layer => layer === siblingBoundaries
      });
      selectSubdistrictAtCoordinate(event.coordinate);
      return;
    }
    const safeUrl = /^https?:\/\//i.test(place.url || "") ? place.url : null;
    popupElement.innerHTML=`<strong>${escapeHtml(place.name)}</strong>${place.address ? `<p>${escapeHtml(place.address)}</p>` : ""}${place.tel ? `<p>โทร. ${escapeHtml(place.tel)}</p>` : ""}${safeUrl ? `<a href="${escapeHtml(safeUrl)}" target="_blank" rel="noopener">ดูข้อมูลเพิ่มเติม</a>` : ""}`;
    popupElement.hidden=false; popup.setPosition(feature.getGeometry().getCoordinates());
  });
  map.on("pointermove", event => { map.getTargetElement().style.cursor=areaSelectionToolActive ? "crosshair" : (map.hasFeatureAtPixel(event.pixel) ? "pointer" : ""); });

  let boundaryLoadVersion=0, districtBoundaryLoadVersion=0;
  let locateRequest;
  async function selectNextLayerAtLocation(result) {
    const province=document.querySelector(`.province-button[data-id="${result.province_id}"]`);
    if(!province) throw new Error("ไม่พบจังหวัดในรายการด้านซ้าย");
    const level=selectedFeatureData?.properties?.level;
    if(!selectedProvinceId || String(selectedProvinceId)!==String(result.province_id)){
      await ensureProvinceChildren(province,true);
      await selectFeature(`/api/provinces/${result.province_id}`,result.province_name_th || province.textContent.trim(),province);
      province.scrollIntoView({behavior:"smooth",block:"center"});
      return;
    }
    const children=await ensureProvinceChildren(province,true);
    const district=children.querySelector(`.district-button[data-code="${result.district_code}"]`);
    if(!district) throw new Error("ไม่พบอำเภอในรายการด้านซ้าย");
    if(level==="province" || !selectedDistrictCode || String(selectedDistrictCode)!==String(result.district_code)){
      const box=district.closest(".district"); box?.classList.add("open"); const rows=box?.querySelector(".district-children"); if(rows) rows.hidden=false;
      await selectFeature(`/api/provinces/${result.province_id}/districts/${encodeURIComponent(result.district_code)}`,result.district_name_th || district.textContent.trim(),district,{provinceId:result.province_id,districtCode:result.district_code});
      district.scrollIntoView({behavior:"smooth",block:"center"});
      return;
    }
    const subdistrict=children.querySelector(`[data-subdistrict-id="${result.id}"]`);
    if(!subdistrict) throw new Error("ไม่พบตำบลในรายการด้านซ้าย");
    await selectFeature(`/api/subdistricts/${result.id}`,result.name_th,subdistrict,{provinceId:result.province_id,districtCode:result.district_code,selectedId:result.id});
    subdistrict.scrollIntoView({behavior:"smooth",block:"center"});
  }
  const pauseForLayer=()=>new Promise(resolve=>window.setTimeout(resolve,380));
  async function selectHierarchyAtLocation(result) {
    const direct=document.querySelector(`.direct-subdistrict[data-id="${result.id}"]`);
    if(direct) return selectFeature(`/api/subdistricts/${result.id}`,result.name_th,direct,{provinceId:result.province_id,districtCode:result.district_code,selectedId:result.id});
    const province=document.querySelector(`.province-button[data-id="${result.province_id}"]`);
    if(!province) throw new Error("ไม่พบจังหวัดในรายการด้านซ้าย");
    const children=await ensureProvinceChildren(province,true);
    await selectFeature(`/api/provinces/${result.province_id}`,result.province_name_th || province.textContent.trim(),province);
    province.scrollIntoView({behavior:"smooth",block:"center"}); await pauseForLayer();
    const district=children.querySelector(`.district-button[data-code="${result.district_code}"]`);
    if(!district) throw new Error("ไม่พบอำเภอในรายการด้านซ้าย");
    const box=district.closest(".district"); box?.classList.add("open"); const rows=box?.querySelector(".district-children"); if(rows) rows.hidden=false;
    await selectFeature(`/api/provinces/${result.province_id}/districts/${encodeURIComponent(result.district_code)}`,result.district_name_th || district.textContent.trim(),district,{provinceId:result.province_id,districtCode:result.district_code});
    district.scrollIntoView({behavior:"smooth",block:"center"}); await pauseForLayer();
    const subdistrict=children.querySelector(`[data-subdistrict-id="${result.id}"]`);
    if(!subdistrict) throw new Error("ไม่พบตำบลในรายการด้านซ้าย");
    await selectFeature(`/api/subdistricts/${result.id}`,result.name_th,subdistrict,{provinceId:result.province_id,districtCode:result.district_code,selectedId:result.id});
    subdistrict.scrollIntoView({behavior:"smooth",block:"center"});
  }
  async function selectSubdistrictAtCoordinate(coordinate) {
    locateRequest?.abort();
    locateRequest = new AbortController();
    const [lon,lat] = ol.proj.toLonLat(coordinate);
    const message = document.querySelector("#map-message");
    message.textContent="กำลังค้นหาตำบลจากตำแหน่งที่คลิก…";
    try {
      const query = new URLSearchParams({lon:lon.toFixed(7),lat:lat.toFixed(7)});
      const response = await fetch(`/api/subdistricts/locate?${query}`,{
        headers:{Accept:"application/json"},signal:locateRequest.signal
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || `HTTP ${response.status}`);
      return selectNextLayerAtLocation(result);
      const directButton = document.querySelector(`.direct-subdistrict[data-id="${result.id}"]`);
      if (directButton) {
        return selectFeature(`/api/subdistricts/${result.id}`,result.name_th,directButton,{
          provinceId:result.province_id,selectedId:result.id
        });
      }
      const provinceButton = document.querySelector(`.province-button[data-id="${result.province_id}"]`);
      if (!provinceButton) throw new Error("ไม่พบจังหวัดในรายการด้านซ้าย");
      const children = await ensureProvinceChildren(provinceButton,true);
      const button = children.querySelector(`[data-subdistrict-id="${result.id}"]`);
      if (!button) throw new Error("ไม่พบตำบลในรายการด้านซ้าย");
      selectFeature(`/api/subdistricts/${result.id}`,result.name_th,button,{
        provinceId:result.province_id,selectedId:result.id
      });
    } catch (error) {
      if (error.name === "AbortError") return;
      message.textContent=error.message;
      message.classList.add("error");
    }
  }

  async function loadSiblingBoundaries(provinceId, selectedId, districtCode) {
    const source = siblingBoundaries.getSource();
    const loadVersion=++boundaryLoadVersion;
    source.clear();
    if (!provinceId || (!selectedId && !districtCode)) return;
    try {
      const query=new URLSearchParams({geometry:"1"});
      if(districtCode) query.set("district_code",districtCode);
      const data = await fetchAdministrativeBoundary(`/api/provinces/${provinceId}/subdistricts?${query}`);
      if(loadVersion!==boundaryLoadVersion) return;
      const features = new ol.format.GeoJSON().readFeatures(data,{featureProjection:"EPSG:3857"})
        .filter(feature => (!districtCode || String(feature.get("district_code"))===String(districtCode)) && String(feature.getId()) !== String(selectedId));
      features.forEach(feature => {feature.set("provinceId",String(provinceId));feature.set("districtOnly",!selectedId);});
      source.addFeatures(features);
    } catch (error) {
      console.warn("Unable to load nearby subdistrict boundaries",error);
    }
  }

  async function loadDistrictBoundaries(provinceId) {
    const source=districtBoundaries.getSource(); source.clear();
    if(!provinceId) return;
    const loadVersion=++districtBoundaryLoadVersion;
    try{
      const data=await fetchAdministrativeBoundary(`/api/provinces/${provinceId}/districts?geometry=1`);
      if(loadVersion!==districtBoundaryLoadVersion) return;
      source.addFeatures(new ol.format.GeoJSON().readFeatures(data,{featureProjection:"EPSG:3857"}));
    }catch(error){console.warn("Unable to load district boundaries",error);}
  }

  async function ensureProvinceChildren(button,open=false) {
    const box=button.closest(".province"), children=box.querySelector(".children");
    if(!children.dataset.loaded){
      const rows=await fetch(`/api/provinces/${button.dataset.id}/subdistricts`,{headers:{Accept:"application/json"}})
        .then(response=>{if(!response.ok)throw new Error(response.status);return response.json()});
      const districts=new Map();
      rows.forEach(row=>{const code=row.district_code || "unknown",name=row.district_name_th || "ไม่ระบุอำเภอ";if(!districts.has(code))districts.set(code,{name,rows:[]});districts.get(code).rows.push(row);});
      districts.forEach((district,code)=>{const box=document.createElement("div");box.className="district";const districtButton=document.createElement("button");districtButton.className="tree-row district-button";districtButton.dataset.code=code;districtButton.innerHTML=`<span class="chevron">›</span><span>▱</span>${district.name}`;const districtChildren=document.createElement("div");districtChildren.className="children district-children";districtChildren.hidden=true;district.rows.forEach(x=>{const b=document.createElement("button");b.className="tree-row";b.dataset.subdistrictId=x.id;b.innerHTML=`<span aria-hidden="true">⌖</span>${x.name_th}`;b.onclick=()=>selectFeature(`/api/subdistricts/${x.id}`,x.name_th,b,{provinceId:button.dataset.id,districtCode:code,selectedId:x.id});districtChildren.appendChild(b)});districtButton.onclick=()=>{box.classList.toggle("open");districtChildren.hidden=!districtChildren.hidden;selectFeature(`/api/provinces/${button.dataset.id}/districts/${encodeURIComponent(code)}`,district.name,districtButton,{provinceId:button.dataset.id,districtCode:code,preserveTreeCollapsed:districtChildren.hidden});};districtButton.querySelector(".chevron")?.addEventListener("click",event=>{if(currentUserRole!=="system_admin")return;event.stopPropagation();box.classList.toggle("open");districtChildren.hidden=!districtChildren.hidden;});box.append(districtButton,districtChildren);children.appendChild(box)});
      children.dataset.loaded="true";
    }
    if(open){box.classList.add("open");children.hidden=false;}
    return children;
  }

  function syncSystemAdminTree({preserveCollapsed=false,previousProvinceId=null,previousDistrictCode=null}={}) {
    if(currentUserRole !== "system_admin" || !selectedProvinceId) return;

    const provinceButton=document.querySelector(`.province-button[data-id="${String(selectedProvinceId)}"]`);
    const province=provinceButton?.closest(".province");
    if(!province) return;

    // When the selection moves to another province, collapse only the branch
    // that was previously selected. Other branches remain under the user's control.
    if(previousProvinceId && String(previousProvinceId)!==String(selectedProvinceId)){
      const previousProvince=document.querySelector(`.province-button[data-id="${String(previousProvinceId)}"]`)?.closest(".province");
      const previousChildren=previousProvince?.querySelector(":scope > .children");
      previousProvince?.classList.remove("open");
      if(previousChildren) previousChildren.hidden=true;
    }

    if(previousDistrictCode && selectedDistrictCode && String(previousProvinceId)===String(selectedProvinceId) && String(previousDistrictCode)!==String(selectedDistrictCode)){
      const previousDistrict=province.querySelector(`.district-button[data-code="${String(previousDistrictCode)}"]`)?.closest(".district");
      const previousDistrictChildren=previousDistrict?.querySelector(".district-children");
      previousDistrict?.classList.remove("open");
      if(previousDistrictChildren) previousDistrictChildren.hidden=true;
    }

    // Keep the complete national tree available.  Only reveal and scroll to the
    // selected branch; never remove other provinces, districts, or subdistricts.
    if(!preserveCollapsed && selectedDistrictCode){
      const provinceChildren=province.querySelector(":scope > .children");
      province.classList.add("open");
      if(provinceChildren) provinceChildren.hidden=false;
    }

    let selectedRow=provinceButton;
    if(selectedDistrictCode){
      const districtButton=province.querySelector(`.district-button[data-code="${String(selectedDistrictCode)}"]`);
      if(districtButton){
        selectedRow=districtButton;
        if(!preserveCollapsed && selectedSubdistrictId){
          const district=districtButton.closest(".district");
          const districtChildren=district?.querySelector(".district-children");
          district?.classList.add("open");
          if(districtChildren) districtChildren.hidden=false;
        }
      }
    }

    if(selectedSubdistrictId){
      const subdistrictRow=province.querySelector(`.tree-row[data-subdistrict-id="${String(selectedSubdistrictId)}"]`);
      if(subdistrictRow) selectedRow=subdistrictRow;
    }

    selectedRow.scrollIntoView({block:"nearest",behavior:"smooth"});
  }

  async function selectFeature(url, name, button, options={}) {
    const previousProvinceId=selectedProvinceId;
    const previousDistrictCode=selectedDistrictCode;
    const wasSameSelection=String(selectedProvinceId || "")===String(options.provinceId || (button.dataset.id || "")) && String(selectedDistrictCode || "")===String(options.districtCode || "") && String(selectedSubdistrictId || "")===String(options.selectedId || "");
    document.querySelectorAll(".tree-row.active").forEach(x=>x.classList.remove("active")); button.classList.add("active");
    const parentDistrict=button.closest(".district");
    if(parentDistrict){parentDistrict.classList.add("open");const districtChildren=parentDistrict.querySelector(".district-children");if(districtChildren)districtChildren.hidden=false;}
    const featureData = await fetchSelectedArea(url);
    selectedFeatureData=featureData;
    selectedProvinceId=options.provinceId || (featureData.properties?.level==="province" ? button.dataset.id : null);
    selectedDistrictCode=options.districtCode || featureData.properties?.district_code || null;
    selectedSubdistrictId=options.selectedId || null;
    syncSystemAdminTree({preserveCollapsed:options.preserveTreeCollapsed || wasSameSelection,previousProvinceId,previousDistrictCode});
    if(!options.accessArea){
      loadSiblingBoundaries(selectedProvinceId,selectedSubdistrictId,selectedDistrictCode);
      overviewBoundaries.changed();
      districtBoundaries.changed();
      loadDistrictBoundaries(selectedProvinceId);
    }
    const source = highlight.getSource(); source.clear();
    if(featureData.geometry){
      const feature = new ol.format.GeoJSON().readFeature(featureData,{featureProjection:"EPSG:3857"}); source.addFeature(feature);
      const isProvince = featureData.properties?.level === "province";
      const isDistrict = featureData.properties?.level === "district";
      selectedAreaGeometry=feature.getGeometry();
      selectedAreaCode=featureData.properties?.code;
      selectedAreaCenter=featureData.properties?.center || ol.proj.toLonLat(ol.extent.getCenter(feature.getGeometry().getExtent()));
      if(isDistrict){
        const view=map.getView(), extent=source.getExtent(), size=map.getSize() || [900,600];
        const paddedSize=[Math.max(1,size[0]-160),Math.max(1,size[1]-160)];
        const fitZoom=view.getZoomForResolution(view.getResolutionForExtent(extent,paddedSize));
        const targetZoom=Math.max(view.getZoom() || 6,Math.min(fitZoom,14));
        view.animate({center:ol.extent.getCenter(extent),zoom:targetZoom,duration:700});
      }else{
        map.getView().fit(source.getExtent(),{
          padding:[80,80,80,80], duration:options.initialFocus ? 0 : 700,
          maxZoom:isProvince ? 10 : 15
        });
        // อบต. setting: fixed zoom level for the first view of the area.
        const areaZoom=window.SMART_TAMBON_MAP_DEFAULTS?.area_zoom;
        if(options.initialFocus && areaZoom && !isProvince) map.getView().setZoom(areaZoom);
      }
      document.querySelector("#map-message").textContent=`แสดงขอบเขต: ${name}`;
    } else if(featureData.properties?.center){
      const isProvince = featureData.properties.level === "province";
      selectedAreaGeometry=null;
      selectedAreaCode=featureData.properties?.code;
      selectedAreaCenter=featureData.properties.center;
      map.getView().animate({
        center:ol.proj.fromLonLat(featureData.properties.center),
        zoom:isProvince ? 9 : 14,
        duration:700
      });
      document.querySelector("#map-message").textContent=`โฟกัสพื้นที่: ${name} (ยังไม่มี polygon)`;
    } else {
      selectedAreaGeometry=null;selectedAreaCode=null;selectedAreaCenter=null;
      document.querySelector("#map-message").textContent=`${name}: ยังไม่มีข้อมูลขอบเขต polygon`;
    }
    document.querySelector("#selection-label").textContent=name;
    const dashboardTitle = document.querySelector("#dashboard-area-title");
    const mapAreaLabel = document.querySelector("#map-area-label");
    if (dashboardTitle) dashboardTitle.textContent=name;
    if (mapAreaLabel) mapAreaLabel.textContent=name;
    syncCesiumBoundary();
    focusCesiumArea();
    Object.values(placeLayers).forEach(layer => layer.getSource().clear());
    importedPlacesLayer.getSource().clear();
    Object.keys(placesByCategory).forEach(category => delete placesByCategory[category]);
    Object.keys(allProvincePlacesByCategory).forEach(category => delete allProvincePlacesByCategory[category]);
    renderImportantPlaces();
    loadWaterStations();
    loadCctvCameras();
    loadHotspots();
    loadGistdaLayers();
    loadDisasterEvents();
    loadProjects();
    loadActivities();
    if(options.loadPlaces!==false){
      loadImportedPlaces();
      document.querySelectorAll('[data-place-category][aria-pressed="true"]').forEach(placeButton=>loadPlaces(placeButton.dataset.placeCategory));
    }
    document.querySelector("#map-message").classList.remove("error");
  }
  document.querySelectorAll(".province-button").forEach(button=>{
    button.querySelector(".chevron")?.addEventListener("click",event=>{
      if(currentUserRole!=="system_admin") return;
      event.stopPropagation();
      const box=button.closest(".province"), children=box.querySelector(".children");
      box.classList.toggle("open");children.hidden=!children.hidden;
    });
    button.addEventListener("click",async()=>{
      const box=button.closest(".province"), children=box.querySelector(".children"), name=box.dataset.name;
      box.classList.toggle("open");children.hidden=!children.hidden;
      await ensureProvinceChildren(button);
      selectFeature(`/api/provinces/${button.dataset.id}`,name,button,{preserveTreeCollapsed:children.hidden});
    });
  });
  document.querySelectorAll(".direct-subdistrict").forEach(button=>{
    let initialSelection=true;
    const selectAssignedSubdistrict=async()=>{
      const isInitialSelection=initialSelection;
      await selectFeature(`/api/subdistricts/${button.dataset.id}`,button.dataset.name || button.textContent.trim(),button,{provinceId:button.dataset.provinceId,selectedId:button.dataset.id,loadPlaces:!isInitialSelection,initialFocus:isInitialSelection});
      initialSelection=false;
      if(isInitialSelection) loadInitialPlaceCategories();
    };
    button.addEventListener("click",selectAssignedSubdistrict);
    selectAssignedSubdistrict();
  });
  document.querySelectorAll(".direct-access-area").forEach(button=>{
    let initialSelection=true;
    const selectAccessArea=async()=>{
      const isInitialSelection=initialSelection;
      await selectFeature("/api/access_area",button.dataset.name || button.textContent.trim(),button,{accessArea:true,loadPlaces:!isInitialSelection,initialFocus:isInitialSelection});
      initialSelection=false;
      if(isInitialSelection) loadInitialPlaceCategories();
    };
    button.addEventListener("click",selectAccessArea);
    selectAccessArea();
  });
  document.querySelectorAll("[data-basemap]").forEach(b=>b.onclick=()=>{active2dBasemap=b.dataset.basemap==="satellite" ? "satellite" : "street";setMapMode(false);});
  if(window.SMART_TAMBON_MAP_DEFAULTS?.basemap==="satellite") document.querySelector('[data-basemap="satellite"]')?.click();
  document.querySelectorAll("[data-map-mode]").forEach(button=>button.addEventListener("click",()=>setMapMode(button.dataset.mapMode==="3d")));
  const areaSearch = document.querySelector("#area-search");
  const searchResults = document.querySelector("#area-search-results");
  if (areaSearch && searchResults) {
  let searchTimer, searchRequest, currentSearchRows=[];
  async function activateSearchResult(row) {
    const provinceButton=document.querySelector(`.province-button[data-id="${row.province_id}"]`);
    if(row.result_type==="province"){
      const provinceResultButton=document.querySelector(`.province-button[data-id="${row.id}"]`);
      if(!provinceResultButton)return;
      await ensureProvinceChildren(provinceResultButton,true);
      areaSearch.value=row.name_th;
      searchResults.hidden=true;
      areaSearch.setAttribute("aria-expanded","false");
      await selectFeature(`/api/provinces/${row.id}`,row.name_th,provinceResultButton);
      return;
    }
    const directButton=document.querySelector(`.direct-subdistrict[data-id="${row.id}"]`);
    if(directButton){
      areaSearch.value=row.name_th;
      searchResults.hidden=true;
      areaSearch.setAttribute("aria-expanded","false");
      return selectFeature(`/api/subdistricts/${row.id}`,row.name_th,directButton,{provinceId:row.province_id,selectedId:row.id});
    }
    if(!provinceButton)return;
    const children=await ensureProvinceChildren(provinceButton,true);
    const subdistrictButton=children.querySelector(`[data-subdistrict-id="${row.id}"]`);
    if(!subdistrictButton)return;
    areaSearch.value=row.name_th;
    searchResults.hidden=true;
    areaSearch.setAttribute("aria-expanded","false");
    await selectFeature(`/api/subdistricts/${row.id}`,row.name_th,subdistrictButton,{provinceId:row.province_id,selectedId:row.id});
  }
  areaSearch.addEventListener("keydown",event=>{
    if(event.key==="Enter" && currentSearchRows.length){
      event.preventDefault();
      activateSearchResult(currentSearchRows[0]);
    }
  });
  areaSearch.addEventListener("input",event => {
    clearTimeout(searchTimer);
    searchRequest?.abort();
    const query=event.target.value.trim();
    document.querySelectorAll(".province").forEach(province => province.hidden=false);
    if(!query){currentSearchRows=[];searchResults.hidden=true;searchResults.replaceChildren();areaSearch.setAttribute("aria-expanded","false");return;}
    searchTimer=setTimeout(async()=>{
      searchRequest=new AbortController();
      searchResults.hidden=false;
      areaSearch.setAttribute("aria-expanded","true");
      searchResults.innerHTML='<div class="search-result-status">กำลังค้นหา…</div>';
      try{
        const response=await fetch(`/api/subdistricts/search?${new URLSearchParams({query})}`,{
          headers:{Accept:"application/json"},signal:searchRequest.signal
        });
        if(!response.ok)throw new Error(response.status);
        const rows=await response.json();
        currentSearchRows=rows;
        searchResults.replaceChildren();
        searchResults.hidden=false;
        if(!rows.length){searchResults.innerHTML='<div class="search-result-status">ไม่พบจังหวัดหรือ ตำบล</div>';return;}
        rows.forEach(row=>{
          const result=document.createElement("button");
          result.type="button";
          const detail=row.result_type==="province" ? "จังหวัด" : ["ตำบล",row.district_name_th,row.province_name_th].filter(Boolean).join(" · ");
          result.innerHTML=`<strong>${escapeHtml(row.name_th)}</strong><small>${escapeHtml(detail)}</small>`;
          result.onclick=()=>activateSearchResult(row);
          searchResults.appendChild(result);
        });
      }catch(error){
        if(error.name!=="AbortError")searchResults.innerHTML='<div class="search-result-status">ค้นหาไม่สำเร็จ</div>';
      }
    },250);
  });
  }

  const importDialog = document.querySelector("#place-import-dialog");
  const importForm = document.querySelector("#place-import-form");
  const importStatus = document.querySelector("#place-import-status");
  document.querySelectorAll("[data-open-place-import]").forEach(button => button.addEventListener("click", () => importDialog?.showModal()));
  document.querySelectorAll("[data-close-place-import]").forEach(button => button.addEventListener("click", () => importDialog?.close()));
  if (importForm) {
    importForm.addEventListener("submit", async event => {
      event.preventDefault();
      const submit = importForm.querySelector("[type=submit]");
      const token = document.querySelector('meta[name="csrf-token"]')?.content;
      submit.disabled = true;
      importStatus.classList.remove("error");
      importStatus.textContent = "กำลังนำเข้าข้อมูล…";
      try {
        const response = await fetch("/place_imports", {
          method: "POST",
          headers: { "X-CSRF-Token": token, Accept: "application/json" },
          body: new FormData(importForm)
        });
        const payload = await response.json();
        if (!response.ok) throw new Error(payload.error || "ไม่สามารถนำเข้าข้อมูลได้");
        importStatus.textContent = `เพิ่มสถานที่สำคัญ ${payload.imported.toLocaleString()} แห่งแล้ว`;
        importForm.reset();
        loadImportedPlaces();
      } catch (error) {
        importStatus.classList.add("error");
        importStatus.textContent = error.message;
      } finally {
        submit.disabled = false;
      }
    });
  }
});
