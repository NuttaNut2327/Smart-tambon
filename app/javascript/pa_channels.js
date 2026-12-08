(() => {
  const init = () => {
    const card = document.getElementById("settings-pa-channels");
    if (!card) return;

    const dialog = document.getElementById("pa-create-dialog");
    card.querySelector("[data-open-pa-create]").addEventListener("click", () => dialog.showModal());
    dialog.querySelector("[data-close-pa-create]").addEventListener("click", () => dialog.close());
    if (dialog.hasAttribute("data-reopen-pa-create")) dialog.showModal();

    const audioDialog = document.getElementById("pa-audio-upload-dialog");
    if (audioDialog) {
      const openAudio = document.querySelector("[data-open-pa-audio]");
      openAudio.addEventListener("click", () => audioDialog.showModal());
      audioDialog.querySelector("[data-close-pa-audio]").addEventListener("click", () => audioDialog.close());
      audioDialog.addEventListener("close", () => openAudio.focus());
      if (audioDialog.hasAttribute("data-reopen-pa-audio")) audioDialog.showModal();
    }

    const deleteDialog = document.getElementById("pa-audio-delete-dialog");
    if (deleteDialog?.showModal) {
      const clipName = deleteDialog.querySelector("[data-pa-clip-delete-name]");
      const confirmDelete = deleteDialog.querySelector("[data-confirm-pa-clip-delete]");
      let trigger;

      document.querySelectorAll("[data-pa-clip-delete]").forEach(button => {
        button.addEventListener("click", () => {
          trigger = button;
          clipName.textContent = button.dataset.paClipDelete;
          confirmDelete.disabled = false;
          deleteDialog.showModal();
        });
      });
      deleteDialog.querySelector("[data-cancel-pa-clip-delete]").addEventListener("click", () => deleteDialog.close());
      deleteDialog.addEventListener("close", () => {
        trigger?.focus();
        trigger = null;
      });
      confirmDelete.addEventListener("click", () => {
        if (!trigger || confirmDelete.disabled) return;
        confirmDelete.disabled = true;
        trigger.form.requestSubmit();
      });
    }

    card.querySelectorAll("[data-pa-edit]").forEach((button) => {
      const panel = document.getElementById(button.getAttribute("aria-controls"));
      button.addEventListener("click", () => {
        panel.hidden = !panel.hidden;
        button.setAttribute("aria-expanded", String(!panel.hidden));
      });
    });

    const csrf = document.querySelector('meta[name="csrf-token"]')?.content;
    card.querySelectorAll("[data-pa-toggle-url]").forEach((input) => {
      const row = input.closest("[data-pa-channel]");
      const status = row.querySelector("[data-pa-status]");
      const error = row.querySelector("[data-pa-toggle-error]");
      input.addEventListener("change", async () => {
        const previous = !input.checked;
        input.disabled = true;
        error.hidden = true;
        error.textContent = "";

        try {
          const response = await fetch(input.dataset.paToggleUrl, {
            method: "PATCH",
            headers: { Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": csrf },
            body: JSON.stringify({ notification_channel: { enabled: input.checked } })
          });
          const result = await response.json().catch(() => ({}));
          if (!response.ok || typeof result.enabled !== "boolean") {
            throw new Error(result.message || "เปลี่ยนสถานะไม่สำเร็จ กรุณาลองใหม่");
          }
          input.checked = result.enabled;
          status.textContent = result.enabled ? "เปิดใช้งาน" : "ปิดใช้งาน";
        } catch (failure) {
          input.checked = previous;
          error.textContent = failure instanceof TypeError ? "ติดต่อระบบไม่ได้ กรุณาลองใหม่" : failure.message;
          error.hidden = false;
        } finally {
          input.disabled = false;
        }
      });
    });
  };

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
  else init();
})();
