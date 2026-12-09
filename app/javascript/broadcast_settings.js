document.addEventListener("DOMContentLoaded", () => {
  const schedule = document.querySelector("[data-broadcast-schedule]");
  if (schedule) {
    const list = schedule.querySelector("[data-time-list]");
    const template = schedule.querySelector("[data-time-template]");
    const addButton = schedule.querySelector("[data-add-time]");
    const maxTimes = Number(schedule.dataset.maxTimes);

    const updateButtons = () => {
      const buttons = list.querySelectorAll("[data-remove-time]");
      buttons.forEach(button => { button.hidden = buttons.length === 1; });
      addButton.disabled = buttons.length >= maxTimes;
      addButton.hidden = false;
    };

    addButton.addEventListener("click", () => {
      if (list.children.length >= maxTimes) return;
      const slot = template.content.firstElementChild.cloneNode(true);
      list.append(slot);
      updateButtons();
      slot.querySelector("select").focus();
    });

    list.addEventListener("click", event => {
      const button = event.target.closest("[data-remove-time]");
      if (!button || list.children.length <= 1) return;
      const slot = button.closest("[data-time-slot]");
      const next = slot.nextElementSibling || slot.previousElementSibling;
      slot.remove();
      updateButtons();
      next.querySelector("select").focus();
    });

    updateButtons();
  }

  const staffToggle = document.querySelector("[data-notify-staff]");
  const staffOptions = document.querySelector("[data-staff-options]");
  if (staffToggle && staffOptions) {
    const syncStaffOptions = () => { staffOptions.disabled = !staffToggle.checked; };
    staffToggle.addEventListener("change", syncStaffOptions);
    syncStaffOptions();
  }

  const destinations = document.querySelector("[data-program-destinations]");
  if (destinations) {
    const normalizeName = value => value.normalize("NFKC").toLowerCase();
    destinations.querySelectorAll("[data-destination-filter]").forEach(group => {
      const search = group.querySelector("[data-destination-search]");
      const list = group.querySelector("[data-destination-list]");
      const noResults = group.querySelector("[data-destination-no-results]");
      const options = Array.from(list.children, row => ({
        row,
        checkbox: row.querySelector('input[type="checkbox"]'),
        name: normalizeName(row.dataset.destinationName)
      }));

      const updateOptions = () => {
        const query = normalizeName(search.value.trim());
        const focused = document.activeElement;
        const scrollTop = list.scrollTop;
        const selected = [];
        const unselected = [];
        let hasMatch = false;

        options.forEach(({ row, checkbox, name }) => {
          const matches = name.includes(query);
          row.hidden = !checkbox.checked && !matches;
          if (matches) hasMatch = true;

          const rows = checkbox.checked ? selected : unselected;
          rows.push(row);
        });

        [...selected, ...unselected].forEach((row, index) => {
          const next = list.children[index];
          if (row !== next) list.insertBefore(row, next);
        });

        noResults.hidden = hasMatch;
        if (list.contains(focused)) {
          const target = focused.closest("[hidden]") ? search : focused;
          if (document.activeElement !== target) target.focus({ preventScroll: true });
        }
        list.scrollTop = scrollTop;
      };

      search.addEventListener("input", () => {
        updateOptions();
        list.scrollTop = 0;
      });
      search.addEventListener("keydown", event => {
        if (event.key === "Enter" && !event.isComposing) event.preventDefault();
      });
      list.addEventListener("change", updateOptions);
      window.addEventListener("pageshow", updateOptions);
      search.hidden = false;
      updateOptions();
    });

    const summary = destinations.querySelector("[data-destination-count]");
    const choices = 'input[type="checkbox"][data-delivery-choice="true"]';
    const updateCount = () => {
      const count = destinations.querySelectorAll(`${choices}:checked`).length;
      summary.textContent = count ? `เลือกแล้ว ${count} ปลายทาง` : "ยังไม่ได้เลือกปลายทาง";
      summary.dataset.hasSelection = count > 0;
    };
    destinations.addEventListener("change", event => {
      if (event.target.matches(choices)) updateCount();
    });
    window.addEventListener("pageshow", updateCount);
    updateCount();
  }

  const audioDialog = document.querySelector("[data-pa-audio-dialog]");
  if (audioDialog?.showModal) {
    const openButton = document.querySelector("[data-pa-audio-open]");
    const slots = Array.from(audioDialog.querySelectorAll("[data-pa-audio-slot]"), panel => {
      const field = panel.dataset.paAudioSlot;
      return {
        field,
        savedChoice: document.querySelector(`[data-pa-audio-value="${field}"]`),
        currentName: document.querySelector(`[data-pa-audio-current="${field}"]`),
        select: panel.querySelector("[data-pa-audio-choice]"),
        audio: panel.querySelector("[data-pa-audio-preview]"),
        preview: panel.querySelector("[data-pa-audio-preview-panel]"),
        playerError: panel.querySelector("[data-pa-audio-player-error]")
      };
    });
    const speech = Array.from(audioDialog.querySelectorAll("[data-pa-speech-input]"), input => {
      const field = input.dataset.paSpeechInput;
      return {
        input,
        savedValue: document.querySelector(`[data-pa-speech-value="${field}"]`),
        summary: document.querySelector(`[data-pa-speech-current="${field}"]`)
      };
    });
    const emptyLibrary = audioDialog.querySelector("[data-pa-clips-empty]");
    const libraryError = audioDialog.querySelector("[data-pa-clips-error]");

    const updatePreview = ({ select, audio, preview, playerError }) => {
      const url = select.selectedOptions[0]?.dataset.audioUrl;
      audio.pause();
      if (url) audio.setAttribute("src", url);
      else audio.removeAttribute("src");
      preview.hidden = !url;
      playerError.hidden = true;
      audio.load();
    };
    slots.forEach(slot => {
      slot.select.addEventListener("change", () => updatePreview(slot));
      slot.audio.addEventListener("error", () => { slot.playerError.hidden = slot.preview.hidden; });
      slot.audio.addEventListener("play", () => {
        slots.forEach(other => { if (other !== slot) other.audio.pause(); });
      });
    });

    const refreshLibrary = async () => {
      try {
        const response = await fetch(audioDialog.dataset.paClipsUrl, { headers: { Accept: "application/json" } });
        if (!response.ok || response.redirected) throw new Error();
        const clips = await response.json();
        const available = new Set(clips.map(clip => clip.id));
        slots.forEach(slot => {
          const { select } = slot;
          const selected = select.value;
          Array.from(select.options).forEach(option => {
            if (option.value && !available.has(option.value)) option.remove();
          });
          const existing = new Set(Array.from(select.options, option => option.value));
          clips.forEach(clip => {
            if (existing.has(clip.id)) return;
            const option = new Option(clip.name, clip.id);
            option.dataset.audioUrl = clip.audio_url;
            select.add(option);
          });
          if (selected && !available.has(selected)) {
            select.value = "";
            updatePreview(slot);
          }
        });
        emptyLibrary.hidden = slots.some(({ select }) => select.options.length > 1);
        libraryError.hidden = true;
      } catch {
        libraryError.hidden = false;
      }
    };

    openButton.hidden = false;
    openButton.addEventListener("click", () => {
      slots.forEach(slot => {
        slot.select.value = slot.savedChoice.value;
        updatePreview(slot);
      });
      speech.forEach(({ input, savedValue }) => {
        const defaultOption = Array.from(input.options).find(option => option.defaultSelected);
        input.value = savedValue.value;
        if (!input.value) input.value = defaultOption.value;
      });
      audioDialog.showModal();
      refreshLibrary();
    });
    window.addEventListener("focus", () => { if (audioDialog.open) refreshLibrary(); });
    audioDialog.querySelector("[data-pa-audio-close]").addEventListener("click", () => audioDialog.close());
    audioDialog.querySelector("[data-pa-audio-apply]").addEventListener("click", () => {
      slots.forEach(({ savedChoice, currentName, select }) => {
        savedChoice.value = select.value;
        currentName.textContent = (select.selectedOptions[0] || select.options[0]).textContent;
      });
      speech.forEach(({ input, savedValue, summary }) => {
        savedValue.value = input.value;
        summary.textContent = input.selectedOptions[0].textContent;
      });
      audioDialog.close();
    });
    audioDialog.addEventListener("close", () => {
      slots.forEach(slot => slot.audio.pause());
      openButton.focus();
    });
  }
});
