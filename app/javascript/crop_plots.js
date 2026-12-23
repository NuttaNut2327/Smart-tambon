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
  const yieldUnits = { 'บาท/กก.': 'กก./ไร่', 'บาท/ตัน': 'ตัน/ไร่', 'บาท/ตัว': 'ตัว/แปลง', 'บาท/ร้อยผล': 'ร้อยผล/ไร่', 'บาท/ร้อยฟอง': 'ร้อยฟอง/ไร่' };
  const animalCategories = ['เลี้ยงสัตว์', 'เพาะเลี้ยงสัตว์น้ำ'];
  const animalModes = ['batch', 'ongoing', 'inventory'];
  const today = () => {
    const now = new Date();
    return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
  };
  const dateIssue = (input, message) => {
    input.setCustomValidity(message);
    return input;
  };
  const validateCycleDateFields = scope => {
    const started = scope.querySelector('[name$="[planted_on]"]');
    const finished = scope.querySelector('[name$="[expected_harvest_on]"]');
    if (!started || !finished) return null;
    started.setCustomValidity('');
    finished.setCustomValidity('');
    const ended = scope.querySelector('[data-crop-activity-select]')?.selectedOptions[0]?.dataset.endedOn;
    if (started.value && finished.value && finished.value < started.value) return dateIssue(finished, 'วันที่คาดว่าจะสิ้นสุดต้องไม่ก่อนวันที่เริ่ม');
    if (ended && started.value && ended < started.value) return dateIssue(started, 'วันที่เริ่มต้องไม่หลังวันที่เลิกทำกิจกรรม');
    if (ended && finished.value && ended < finished.value) return dateIssue(finished, 'วันที่คาดว่าจะสิ้นสุดต้องไม่หลังวันที่เลิกทำกิจกรรม');
    return null;
  };
  const reportDateIssue = input => {
    if (!input) return false;
    input.reportValidity();
    return true;
  };
  const cycleMode = scope => scope.querySelector('[data-crop-activity-select]')?.selectedOptions[0]?.dataset.mode || 'seasonal';
  const updateCycleActivity = scope => {
    const selection = scope.querySelector('[data-crop-selection]');
    if (!selection) return;
    syncCycleUnitFields(scope, true);
  };
  const syncCycleUnitFields = (scope, clearChangedValues = false) => {
    const selection = scope.querySelector('[data-crop-selection]');
    if (!selection) return;
    const unit = selection.selectedOptions[0]?.dataset.priceUnit || 'บาท/กก.';
    if (clearChangedValues && scope.dataset.currentPriceUnit && scope.dataset.currentPriceUnit !== unit) {
      scope.querySelector('[name$="[expected_yield]"]').value = '';
      scope.querySelector('[name$="[reference_price]"]').value = '';
    }
    scope.dataset.currentPriceUnit = unit;
    const animal = animalCategories.includes(scope.querySelector('[data-crop-activity-select]')?.selectedOptions[0]?.dataset.category);
    const seasonField = scope.querySelector('[data-crop-season-field]');
    seasonField.hidden = animal;
    seasonField.querySelector('select').disabled = animal;
    const status = scope.querySelector('[data-crop-cycle-status]');
    const statusLabels = animal ? ['เตรียมเลี้ยง', 'กำลังเลี้ยง', 'สิ้นสุดแล้ว'] : ['เตรียมปลูก', 'กำลังเพาะปลูก', 'เก็บเกี่ยวแล้ว'];
    [...status.options].forEach((option, index) => { option.textContent = statusLabels[index]; });
    const yieldUnit = animal ? yieldUnits[unit]?.replace('/ไร่', '/กิจกรรม').replace('/แปลง', '/กิจกรรม') : yieldUnits[unit];
    const mode = cycleMode(scope);
    if (clearChangedValues && scope.dataset.currentYieldUnit && scope.dataset.currentYieldUnit !== yieldUnit) {
      scope.querySelector('[name$="[expected_yield]"]').value = '';
    }
    scope.dataset.currentYieldUnit = yieldUnit;
    const period = ['continuous', 'ongoing'].includes(mode) ? 'ต่อปี' : mode === 'batch' ? 'ต่อรุ่น' : '';
    scope.querySelector('[data-crop-yield-label]').textContent = unit === 'บาท/ตัว' ? `จำนวนสัตว์${mode === 'inventory' ? ' ณ วันที่สำรวจ' : ''} (${yieldUnit}) *` : `ผลผลิตคาดการณ์${period} (${yieldUnit}) *`;
    scope.querySelector('[data-crop-price-label]').textContent = `ราคาอ้างอิง (${unit}) *`;
    const end = scope.querySelector('[name$="[expected_harvest_on]"]');
    end.required = ['seasonal', 'recurring', 'batch'].includes(mode);
    scope.querySelector('[data-crop-start-label]').textContent = mode === 'inventory' ? 'วันที่สำรวจจำนวนสัตว์ *' : animal ? 'วันที่เริ่มเลี้ยง *' : 'วันที่เริ่มปลูก *';
    scope.querySelector('[data-crop-end-label]').textContent = end.required ? (mode === 'batch' ? 'วันที่คาดว่าจะจับขาย *' : 'วันที่คาดว่าจะเก็บเกี่ยว *') : 'วันที่สิ้นสุด (ถ้ามี)';
  };
  const populateActivityChoices = (scope, activities, selectedId = '') => {
    const select = scope.querySelector('[data-crop-activity-select]');
    if (!select) return;
    const previous = selectedId || select.value;
    select.replaceChildren(new Option(activities.length ? 'เลือกกิจกรรม' : 'เพิ่มกิจกรรมในหน้า 2 ก่อน', ''));
    activities.forEach((activity, index) => {
      const option = new Option(`${activity.kind || 'ไม่ระบุชนิด'} · ${activity.category || 'กิจกรรมเกษตร'}`, activity.id || `legacy-${index}`);
      option.dataset.kind = activity.kind || '';
      option.dataset.category = activity.category || '';
      option.dataset.mode = activity.production_mode || (animalCategories.includes(activity.category) ? 'batch' : 'seasonal');
      option.dataset.endedOn = activity.ended_on || '';
      select.add(option);
    });
    select.value = [...select.options].some(option => option.value && option.value === previous) ? previous : (activities.length === 1 ? select.options[1].value : '');
    updateCycleActivity(scope);
  };
  const fillCycleForm = (form, cycle) => {
    form.querySelector('[data-crop-activity-select]').value = cycle.activity_id || '';
    updateCycleActivity(form);
    const selection = form.querySelector('[data-crop-selection]');
    if (cycle.crop && ![...selection.options].some(option => option.value === cycle.crop)) {
      const option = new Option(`${cycle.crop} (ข้อมูลเดิม)`, cycle.crop);
      option.dataset.priceUnit = cycle.price_unit || 'บาท/กก.';
      selection.add(option);
    }
    selection.value = cycle.crop || '';
    ['season', 'planted_on', 'expected_harvest_on', 'status'].forEach(key => {
      form.querySelector(`[name="crop_cycle[${key}]"]`).value = cycle[key] || '';
    });
    form.querySelector('[name="crop_cycle[expected_yield]"]').value = cycle.expected_yield || cycle.expected_yield_kg_per_rai || '';
    form.querySelector('[name="crop_cycle[reference_price]"]').value = cycle.reference_price || cycle.reference_price_baht_per_kg || '';
    syncCycleUnitFields(form);
  };
  document.addEventListener('change', event => {
    if (event.target.matches('[data-crop-activity-select]')) {
      updateCycleActivity(event.target.closest('[data-crop-cycle-row], [data-crop-cycle-form], [data-crop-existing-editor]'));
      return;
    }
    if (!event.target.matches('[data-crop-selection]')) return;
    const scope = event.target.closest('[data-crop-cycle-row], [data-crop-cycle-form], [data-crop-existing-editor]');
    if (scope) syncCycleUnitFields(scope, true);
  });
  document.addEventListener('input', event => {
    if (event.target.matches('input[type="date"], input[name$="[built_year]"]')) event.target.setCustomValidity('');
  });
  const toast = document.querySelector('[data-crop-success-toast]');
  if (toast) {
    const close = () => { toast.hidden = true; };
    toast.querySelector('[data-crop-toast-close]')?.addEventListener('click', close);
    window.setTimeout(close, 4500);
  }

  if (formPage) {
    const form = formPage.querySelector('[data-crop-plot-form]');
    const readActivities = () => [...form.querySelectorAll('[data-crop-activity-row]')].filter(row => {
      return row.querySelector('[data-crop-activity-category]')?.value && row.querySelector('[data-crop-activity-kind]')?.value.trim();
    }).map(row => ({
      id: row.querySelector('[data-crop-activity-id]').value,
      category: row.querySelector('[data-crop-activity-category]').value,
      kind: row.querySelector('[data-crop-activity-kind]').value.trim(),
      production_mode: row.querySelector('[data-crop-activity-mode]').value,
      ended_on: row.querySelector('[name$="[ended_on]"]').value
    })).filter(activity => activity.kind);
    const refreshCycleRequired = row => {
      const hasDetails = !!(['crop_selection', 'season', 'planted_on', 'expected_harvest_on', 'expected_yield', 'reference_price']
        .some(key => row.querySelector(`[name$="[${key}]"]`)?.value) || row.querySelector('[data-crop-cycle-status]')?.value !== 'planting');
      ['crop_selection', 'planted_on', 'expected_yield', 'reference_price'].forEach(key => {
        row.querySelector(`[name$="[${key}]"]`).required = hasDetails;
      });
      if (!hasDetails) row.querySelector('[name$="[expected_harvest_on]"]').required = false;
      row.dataset.hasCycleDetails = String(hasDetails);
    };
    const syncFormActivityChoices = () => {
      const activities = readActivities();
      const list = form.querySelector('[data-crop-cycle-list]');
      const rows = [...list.querySelectorAll('[data-crop-cycle-row]')];
      const used = new Set();
      rows.forEach(row => {
        const select = row.querySelector('[data-crop-activity-select]');
        const id = select.dataset.initialActivityId || select.value;
        delete select.dataset.initialActivityId;
        const activity = activities.find(item => item.id === id);
        if (!activity || used.has(id)) return row.remove();
        used.add(id);
        populateActivityChoices(row, [activity], id);
        row.querySelector('[data-crop-cycle-activity-name]').textContent = `${activity.kind} · ${activity.category}`;
        refreshCycleRequired(row);
        refreshRowSummary(row);
      });
      activities.filter(activity => !used.has(activity.id)).forEach(activity => {
        const index = `${Date.now()}${Math.floor(Math.random() * 1000)}`;
        const template = document.getElementById('crop-cycle-template');
        list.insertAdjacentHTML('beforeend', template.innerHTML.replaceAll('__INDEX__', index));
        const row = list.lastElementChild;
        populateActivityChoices(row, [activity], activity.id);
        row.querySelector('[data-crop-cycle-activity-name]').textContent = `${activity.kind} · ${activity.category}`;
        refreshCycleRequired(row);
        refreshRowSummary(row);
      });
      numberRows(list);
    };
    formPage.querySelectorAll('[data-crop-existing-cycle]').forEach(card => {
      const button = card.querySelector('[data-crop-cycle-edit]');
      const editor = card.querySelector('[data-crop-existing-editor]');
      const cycle = JSON.parse(card.dataset.cycle);
      const close = () => {
        editor.hidden = true;
        button.setAttribute('aria-expanded', 'false');
      };
      button.addEventListener('click', () => {
        if (!editor.hidden) return close();
        populateActivityChoices(editor, readActivities(), cycle.activity_id);
        fillCycleForm(editor, cycle);
        editor.hidden = false;
        button.setAttribute('aria-expanded', 'true');
        editor.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      });
      editor.querySelector('[data-crop-existing-cancel]').addEventListener('click', close);
      document.getElementById(`crop-cycle-edit-${cycle.id}`)?.addEventListener('submit', event => {
        if (reportDateIssue(validateCycleDateFields(editor))) event.preventDefault();
      });
    });
    const cycleDeleteDialog = document.querySelector('[data-crop-cycle-delete-dialog]');
    if (cycleDeleteDialog) {
      const deleteForm = cycleDeleteDialog.querySelector('[data-crop-cycle-delete-form]');
      const deleteError = cycleDeleteDialog.querySelector('[data-crop-cycle-delete-error]');
      let selectedCycleCard;
      formPage.querySelectorAll('[data-crop-cycle-delete-open]').forEach(button => button.addEventListener('click', () => {
        selectedCycleCard = button.closest('[data-crop-existing-cycle]');
        deleteForm.action = button.dataset.cycleUrl;
        cycleDeleteDialog.querySelector('[data-crop-cycle-delete-name]').textContent = button.dataset.cycleName || 'รายการนี้';
        deleteError.hidden = true;
        cycleDeleteDialog.showModal();
      }));
      deleteForm.addEventListener('submit', async event => {
        event.preventDefault();
        const submit = deleteForm.querySelector('[type="submit"]');
        submit.disabled = true;
        deleteError.hidden = true;
        try {
          const response = await fetch(deleteForm.action, {
            method: 'POST', credentials: 'same-origin',
            headers: { Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
            body: new URLSearchParams(new FormData(deleteForm))
          });
          const result = await response.json();
          if (!response.ok) throw new Error(result.error || 'ลบข้อมูลไม่สำเร็จ');
          const cycleId = JSON.parse(selectedCycleCard.dataset.cycle).id;
          document.getElementById(`crop-cycle-edit-${cycleId}`)?.remove();
          selectedCycleCard.remove();
          formPage.querySelector('[data-crop-existing-count]').textContent = `${result.remaining_count} รายการ`;
          cycleDeleteDialog.close();
        } catch (error) {
          deleteError.textContent = error.message || 'ลบข้อมูลไม่สำเร็จ กรุณาลองอีกครั้ง';
          deleteError.hidden = false;
        } finally {
          submit.disabled = false;
        }
      });
      cycleDeleteDialog.querySelectorAll('[data-crop-cycle-delete-close]').forEach(button => button.addEventListener('click', () => cycleDeleteDialog.close()));
      cycleDeleteDialog.addEventListener('click', event => { if (event.target === cycleDeleteDialog) cycleDeleteDialog.close(); });
    }
    const validatePlotDates = () => {
      const surveyed = form.querySelector('[name="crop_plot[surveyed_on]"]');
      surveyed.setCustomValidity('');
      if (surveyed.value && surveyed.value > today()) return dateIssue(surveyed, 'วันที่ลงพื้นที่ต้องไม่เป็นวันที่ในอนาคต');
      for (const building of form.querySelectorAll('[data-crop-building-row]')) {
        const year = building.querySelector('[name$="[built_year]"]');
        year.setCustomValidity('');
        if (year.value && Number(year.value) > new Date().getFullYear() + 543) return dateIssue(year, 'ปีที่สร้างต้องไม่เกินปีปัจจุบัน');
      }
      for (const activity of form.querySelectorAll('[data-crop-activity-row]')) {
        const ended = activity.querySelector('[name$="[ended_on]"]');
        ended.setCustomValidity('');
        if (!ended.value) continue;
        const activityId = activity.querySelector('[data-crop-activity-id]').value;
        for (const card of form.querySelectorAll('[data-crop-existing-cycle]')) {
          const cycle = JSON.parse(card.dataset.cycle);
          if (cycle.activity_id !== activityId) continue;
          if (cycle.planted_on && ended.value < cycle.planted_on) return dateIssue(ended, 'วันที่เลิกทำกิจกรรมต้องไม่ก่อนวันที่เริ่มของข้อมูลผลผลิตที่บันทึกแล้ว');
          if (cycle.expected_harvest_on && ended.value < cycle.expected_harvest_on) return dateIssue(ended, 'วันที่เลิกทำกิจกรรมต้องไม่ก่อนวันที่คาดว่าจะสิ้นสุดของข้อมูลผลผลิตที่บันทึกแล้ว');
        }
      }
      for (const cycle of form.querySelectorAll('[data-crop-cycle-row]')) {
        const issue = validateCycleDateFields(cycle);
        if (issue) return issue;
      }
      return null;
    };
    const panels = Array.from(form.querySelectorAll('[data-crop-step-panel]'));
    const steps = Array.from(form.querySelectorAll('[data-crop-step]'));
    const nextButton = form.querySelector('[data-crop-next]');
    const prevButton = form.querySelector('[data-crop-prev]');
    const saveButton = form.querySelector('[data-crop-save]');
    let currentStep = 0;
    const fieldValue = name => form.elements[name]?.value?.trim() || '';
    const updateReview = () => {
      const review = form.querySelector('[data-crop-review]');
      const activities = readActivities();
      const pending = [...form.querySelectorAll('[data-crop-cycle-row]')].filter(row => row.dataset.hasCycleDetails === 'true');
      const activitySummary = activities.length ? activities.map(activity => {
        const count = pending.filter(row => row.querySelector('[data-crop-activity-select]').value === activity.id).length;
        return `${activity.kind} (${count ? `${count} ข้อมูลผลผลิตใหม่` : 'ยังไม่เพิ่มข้อมูลผลผลิตใหม่'})`;
      }).join(' · ') : 'ยังไม่มีกิจกรรม';
      const details = [
        ['รหัสแผนที่ภาษี', fieldValue('crop_plot[parcel_id]') || '—'],
        ['ที่ตั้ง', [fieldValue('crop_plot[village]') && `หมู่ ${fieldValue('crop_plot[village]')}`, fieldValue('crop_plot[subdistrict_name]') && `ต.${fieldValue('crop_plot[subdistrict_name]')}`, fieldValue('crop_plot[district_name]') && `อ.${fieldValue('crop_plot[district_name]')}`].filter(Boolean).join(' ') || '—'],
        ['พื้นที่วัดจากแผนที่', form.querySelector('[data-crop-measured-area]')?.textContent || '—'],
        ['เอกสารสิทธิ์', [fieldValue('crop_plot[right_document_type]'), fieldValue('crop_plot[right_document_number]')].filter(Boolean).join(' เลขที่ ') || '—'],
        ['เจ้าของกรรมสิทธิ์', fieldValue('crop_plot[owner_name]') || '—'],
        ['กิจกรรมเกษตร', activitySummary],
        ['สิ่งปลูกสร้าง', `${form.querySelectorAll('[data-crop-building-row]').length} รายการ`],
        ['ข้อมูลผลผลิตใหม่', `${pending.length} รายการ`]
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
        'กรอกสินค้า วันที่ และผลผลิตของแต่ละกิจกรรมจากหน้า 2 หรือเว้นไว้เพื่อบันทึกภายหลัง',
        'แนบหลักฐานและตรวจสอบข้อมูลก่อนบันทึก'
      ][currentStep];
      if (currentStep === 3) updateReview();
      if (currentStep === 0) form.dispatchEvent(new Event('crop:map-visible'));
      form.querySelector('[data-crop-stepper]').scrollIntoView({ behavior: 'smooth', block: 'start' });
    };
    const checkCurrentStep = () => {
      form.querySelectorAll('[data-crop-cycle-row]').forEach(refreshCycleRequired);
      const dateError = validatePlotDates();
      if (dateError) {
        const panel = dateError.closest('[data-crop-step-panel]');
        if (panel && Number(panel.dataset.cropStepPanel) !== currentStep) setStep(Number(panel.dataset.cropStepPanel));
        const row = dateError.closest('.crop-repeat-item');
        if (row) setRowOpen(row, true);
        return !reportDateIssue(dateError);
      }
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
    form.addEventListener('submit', event => {
      form.querySelectorAll('[data-crop-cycle-row]').forEach(refreshCycleRequired);
      const issue = validatePlotDates();
      if (!issue) return;
      event.preventDefault();
      const panel = issue.closest('[data-crop-step-panel]');
      if (panel) setStep(Number(panel.dataset.cropStepPanel));
      reportDateIssue(issue);
    });
    const refreshActivity = row => {
      const category = row.querySelector('[data-crop-activity-category]')?.value;
      const kind = row.querySelector('[data-crop-activity-kind]');
      const mode = row.querySelector('[data-crop-activity-mode]');
      const hasActivity = !!(category || kind.value.trim());
      row.querySelector('[data-crop-activity-category]').required = hasActivity;
      kind.required = hasActivity;
      mode.required = hasActivity;
      [...mode.options].forEach(option => {
        if (!option.value) return;
        const valid = !category || animalModes.includes(option.value) === animalCategories.includes(category);
        option.disabled = !valid;
        option.hidden = !valid;
      });
      if (mode.selectedOptions[0]?.disabled) mode.value = '';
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
        row.querySelector('[data-crop-row-summary]').textContent = [row.querySelector('[data-crop-activity-select]').selectedOptions[0]?.dataset.kind, rowValue(row, 'crop_selection'), rowValue(row, 'planted_on'), rowValue(row, 'expected_harvest_on')].filter(Boolean).join(' · ') || 'ข้อมูลผลผลิตใหม่';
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
        if (row.hasAttribute('data-crop-cycle-row')) syncCycleUnitFields(row);
        refreshRowSummary(row);
        const hasValues = Array.from(row.querySelectorAll('input:not([type=hidden]), select')).some(input => input.value.trim());
        setRowOpen(row, row.hasAttribute('data-crop-cycle-row') || !hasValues);
      });
    });
    const addRow = (listName, templateId) => {
      const list = form.querySelector(listName);
      const template = document.getElementById(templateId);
      const index = `${Date.now()}${Math.floor(Math.random() * 1000)}`;
      list.querySelectorAll('.crop-repeat-item').forEach(row => setRowOpen(row, false));
      list.insertAdjacentHTML('beforeend', template.innerHTML.replaceAll('__INDEX__', index).replaceAll('__ACTIVITY_ID__', crypto.randomUUID()));
      const row = list.lastElementChild;
      if (listName === '[data-crop-activity-list]') refreshActivity(row);
      if (listName === '[data-crop-cycle-list]') populateActivityChoices(row, readActivities());
      numberRows(list);
      refreshRowSummary(row);
      setRowOpen(row, true);
      row.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      row.querySelector('select, input')?.focus({ preventScroll: true });
    };
    form.querySelector('[data-crop-add-activity]').addEventListener('click', () => addRow('[data-crop-activity-list]', 'crop-activity-template'));
    form.querySelector('[data-crop-add-building]').addEventListener('click', () => addRow('[data-crop-building-list]', 'crop-building-template'));
    const activityDeleteDialog = document.querySelector('[data-crop-activity-delete-dialog]');
    const originalActivityCount = form.querySelectorAll('[data-crop-activity-row]').length;
    let activityToDelete;
    let linkedCardsToDelete = [];
    const linkedCardsFor = activityId => [...form.querySelectorAll('[data-crop-existing-cycle]')].filter(card => {
      const cycle = JSON.parse(card.dataset.cycle);
      return cycle.activity_id === activityId || (!cycle.activity_id && originalActivityCount === 1);
    });
    const removeActivityRow = (row, linkedCards = []) => {
      const id = row.querySelector('[data-crop-activity-id]').value;
      if (linkedCards.length) {
        const marker = document.createElement('input');
        marker.type = 'hidden';
        marker.name = 'crop_plot[deleted_activity_ids][]';
        marker.value = id;
        form.querySelector('[data-crop-deleted-activity-ids]').append(marker);
        linkedCards.forEach(card => {
          document.getElementById(`crop-cycle-edit-${JSON.parse(card.dataset.cycle).id}`)?.remove();
          card.remove();
        });
        const count = form.querySelector('[data-crop-existing-count]');
        if (count) count.textContent = `${form.querySelectorAll('[data-crop-existing-cycle]').length} รายการ`;
      }
      const list = row.parentElement;
      row.remove();
      numberRows(list);
      syncFormActivityChoices();
    };
    activityDeleteDialog.querySelector('[data-crop-activity-delete-confirm]').addEventListener('click', () => {
      removeActivityRow(activityToDelete, linkedCardsToDelete);
      activityDeleteDialog.close();
    });
    activityDeleteDialog.querySelectorAll('[data-crop-activity-delete-close]').forEach(button => button.addEventListener('click', () => activityDeleteDialog.close()));
    activityDeleteDialog.addEventListener('click', event => { if (event.target === activityDeleteDialog) activityDeleteDialog.close(); });
    form.addEventListener('click', event => {
      const remove = event.target.closest('[data-crop-remove-row]');
      if (remove) {
        const row = remove.closest('.crop-repeat-item');
        if (row.hasAttribute('data-crop-activity-row')) {
          const activityId = row.querySelector('[data-crop-activity-id]').value;
          const linkedCards = linkedCardsFor(activityId);
          if (linkedCards.length) {
            activityToDelete = row;
            linkedCardsToDelete = linkedCards;
            activityDeleteDialog.querySelector('[data-crop-activity-delete-name]').textContent = row.querySelector('[data-crop-activity-kind]').value || 'รายการนี้';
            activityDeleteDialog.querySelector('[data-crop-activity-delete-count]').textContent = linkedCards.length;
            activityDeleteDialog.showModal();
            return;
          }
          removeActivityRow(row);
          return;
        }
        const list = row.parentElement;
        row.remove();
        numberRows(list);
        return;
      }
      const toggle = event.target.closest('[data-crop-toggle-row]');
      if (toggle) {
        const row = toggle.closest('.crop-repeat-item');
        setRowOpen(row, toggle.getAttribute('aria-expanded') !== 'true');
      }
    });
    form.addEventListener('change', event => {
      if (event.target.matches('[data-crop-activity-category], [data-crop-activity-kind]')) refreshActivity(event.target.closest('[data-crop-activity-row]'));
      if (event.target.closest('[data-crop-activity-row]')) syncFormActivityChoices();
    });
    form.addEventListener('input', event => {
      const row = event.target.closest('.crop-repeat-item');
      if (row) {
        if (row.hasAttribute('data-crop-cycle-row')) refreshCycleRequired(row);
        refreshRowSummary(row);
      }
    });
    form.addEventListener('change', event => {
      const row = event.target.closest('.crop-repeat-item');
      if (row) {
        if (row.hasAttribute('data-crop-cycle-row')) refreshCycleRequired(row);
        refreshRowSummary(row);
      }
    });
    form.querySelectorAll('[data-crop-activity-row]').forEach(refreshActivity);
    syncFormActivityChoices();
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
    if (new URLSearchParams(window.location.search).get('step') === '2') setStep(2);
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
  indexPage.querySelector('[data-crop-filter-kind]')?.addEventListener('change', event => event.target.form.requestSubmit());
  const selectedId = read('crop-selected-data');
  const features = plots.map(plot => { const item = feature(plot.geometry); item.set('plotId', plot.id); return item; });
  const plotLayer = new ol.layer.Vector({ source: new ol.source.Vector({ features }), style: new ol.style.Style({
    stroke: new ol.style.Stroke({ color: '#d14a3f', width: 2.5 }), fill: new ol.style.Fill({ color: 'rgba(0,0,0,0)' }) }) });
  const map = createMap(indexPage.querySelector('[data-crop-map]'), [plotLayer], true);
  const detail = indexPage.querySelector('[data-crop-detail]');
  const detailCard = indexPage.querySelector('[data-crop-detail-card]');
  const actions = indexPage.querySelector('[data-crop-plot-actions]');
  const deleteDialog = document.querySelector('[data-crop-delete-dialog]');
  const deleteForm = deleteDialog.querySelector('[data-crop-settings-delete-form]');
  actions.querySelector('[data-crop-delete-open]').addEventListener('click', () => {
    if (!selectedPlot) return;
    deleteDialog.querySelector('[data-crop-delete-name]').textContent = selectedPlot.display_code;
    deleteDialog.showModal();
  });
  deleteDialog.querySelectorAll('[data-crop-delete-close]').forEach(button => button.addEventListener('click', () => deleteDialog.close()));
  deleteDialog.addEventListener('click', event => { if (event.target === deleteDialog) deleteDialog.close(); });
  deleteForm.addEventListener('submit', event => { if (!selectedPlot) event.preventDefault(); });
  const dialog = document.querySelector('[data-crop-cycle-dialog]');
  const cycleForm = dialog.querySelector('[data-crop-cycle-form]');
  cycleForm.addEventListener('submit', event => {
    if (reportDateIssue(validateCycleDateFields(cycleForm))) event.preventDefault();
  });
  let selectedPlot;
  const select = id => {
    const plot = plots.find(item => item.id === id);
    if (!plot) return;
    selectedPlot = plot;
    detailCard.hidden = false;
    actions.hidden = false;
    actions.querySelector('[data-crop-edit-link]').href = `/crop_plots/${encodeURIComponent(plot.id)}/edit`;
    deleteForm.action = `/crop_plots/${encodeURIComponent(plot.id)}`;
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content;
    if (csrfToken) deleteForm.querySelector('[name="authenticity_token"]').value = csrfToken;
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
      const activity = (plot.farm_activities || []).find(item => item.id === cycle.activity_id);
      const animal = animalCategories.includes(activity?.category);
      const season = cycle.season?.trim() || '';
      const seasonIcon = /ฝน/.test(season) ? 'rainy' : /ร้อน|แล้ง/.test(season) ? 'sunny' : /หนาว/.test(season) ? 'ac_unit' : '';
      const seasonClass = seasonIcon === 'ac_unit' ? 'winter' : seasonIcon;
      const icon = seasonIcon ? `<span class="material-symbols-outlined crop-season-icon ${seasonClass}" title="${escapeHtml(season)}" aria-label="${escapeHtml(season)}">${seasonIcon}</span>` : '';
      const statusLabels = animal ? { planting: 'เตรียมเลี้ยง', growing: 'กำลังเลี้ยง', harvested: 'สิ้นสุดแล้ว' } : { planting: 'เตรียมปลูก', growing: 'กำลังเพาะปลูก', harvested: 'เก็บเกี่ยวแล้ว' };
      return `<div class="crop-cycle"><div class="crop-cycle-top"><strong>${escapeHtml(activity?.kind || cycle.crop || 'ไม่ระบุชนิดพืชหรือสัตว์')}</strong><div class="crop-cycle-meta">${icon}<span class="crop-cycle-status">${escapeHtml(statusLabels[cycle.status] || 'ไม่ระบุสถานะ')}</span></div></div>${activity?.kind && cycle.crop !== activity.kind ? `<small>สินค้า: ${escapeHtml(cycle.crop)}</small>` : ''}<div class="crop-cycle-dates"><span class="material-symbols-outlined" aria-hidden="true">date_range</span><span>${escapeHtml(thaiDate(cycle.planted_on))}${cycle.expected_harvest_on ? ` – ${escapeHtml(thaiDate(cycle.expected_harvest_on))}` : ' – ยังดำเนินอยู่'}</span></div></div>`;
    }).join('');
    detail.innerHTML = `<div class="crop-detail-header"><small>ข้อมูลแปลงเพาะปลูก</small><h2>${escapeHtml(plot.display_code)}</h2></div><div class="crop-detail-area"><small>พื้นที่จากแผนที่</small><strong>${Number(plot.area_rai).toFixed(2)} <span>ไร่</span></strong></div>${metadata.length ? `<dl>${metadata.map(([label, value]) => `<div><dt>${escapeHtml(label)}</dt><dd>${escapeHtml(value)}</dd></div>`).join('')}</dl>` : ''}<div class="crop-cycle-section"><h3>ข้อมูลผลผลิตที่ผ่านมา <span>${cycles.length}</span></h3><div class="crop-cycle-list">${cycleCards || '<p class="crop-empty-cycles">ยังไม่มีข้อมูลผลผลิต</p>'}</div></div>`;
  };
  detailCard.querySelector('[data-crop-detail-close]').addEventListener('click', () => {
    detailCard.hidden = true;
    selectedPlot = undefined;
    plotLayer.setStyle(new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#d14a3f', width: 2.5 }), fill: new ol.style.Fill({ color: 'rgba(0,0,0,0)' }) }));
  });
  map.on('singleclick', event => { const item = map.forEachFeatureAtPixel(event.pixel, found => found); if (item?.get('plotId')) select(item.get('plotId')); });
  actions.querySelector('[data-crop-cycle-open]').addEventListener('click', () => {
    if (!selectedPlot) return;
    cycleForm.reset();
    populateActivityChoices(cycleForm, selectedPlot.farm_activities || []);
    cycleForm.querySelector('[data-crop-cycle-method]').disabled = true;
    cycleForm.action = `/crop_plots/${encodeURIComponent(selectedPlot.id)}/crop_cycles`;
    dialog.querySelector('[data-crop-cycle-title]').textContent = 'เพิ่มข้อมูลผลผลิต';
    dialog.querySelector('[data-crop-cycle-plot-name]').textContent = `แปลง: ${selectedPlot.display_code}`;
    dialog.showModal();
  });
  dialog.querySelectorAll('[data-crop-cycle-close]').forEach(button => button.addEventListener('click', () => dialog.close()));
  dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
  if (selectedId) select(selectedId);
});
