// Keeps the camera alert badge in the sidebar and, on the inbox page, the list itself up to date.
document.addEventListener("DOMContentLoaded", () => {
  const navLink = document.querySelector("[data-camera-alert-nav]");
  if (!navLink) return;

  const currentList = () => document.querySelector("[data-camera-alert-list]");

  const updateBadge = (count) => {
    let badge = navLink.querySelector("[data-camera-alert-count]");
    if (count > 0) {
      if (!badge) {
        badge = document.createElement("em");
        badge.className = "nav-alert-count";
        badge.dataset.cameraAlertCount = "";
        navLink.appendChild(badge);
      }
      badge.textContent = count;
    } else {
      badge?.remove();
    }
    const tabCount = document.querySelector("[data-camera-alert-tab-count]");
    if (tabCount) tabCount.textContent = count;
  };

  // Long titles are cut off by the stylesheet. Only those get the button that shows the rest.
  const offerFullTitles = () => {
    document.querySelectorAll("[data-camera-alert-title]").forEach((title) => {
      const button = title.parentElement.querySelector("[data-camera-alert-more]");
      if (button.getAttribute("aria-expanded") !== "true") button.hidden = title.scrollHeight <= title.clientHeight + 1;
    });
  };

  // Replacing the list would throw away what someone is choosing, typing or reading in it.
  const listInUse = () => {
    if (document.querySelector("dialog[open], [data-camera-alert-more][aria-expanded=true]")) return true;
    const focused = document.activeElement;
    return Boolean(currentList()?.contains(focused) && focused.matches("input, select, textarea, button"));
  };

  // A redirect means the session ended, and the response is then the sign-in page.
  const load = async (url, accept) => {
    const response = await fetch(url, { headers: { Accept: accept }, credentials: "same-origin" });
    return response.ok && !response.redirected ? response : null;
  };

  const refreshBadge = async () => {
    const response = await load(navLink.dataset.summaryUrl, "application/json");
    if (response) updateBadge(Number((await response.json()).pending_count) || 0);
  };

  const refreshList = async () => {
    const list = currentList();
    if (!list || listInUse()) return;
    const response = await load(list.dataset.url, "text/html");
    if (!response) return;
    // The server escapes every value in this markup.
    const html = await response.text();
    if (listInUse()) return;
    currentList().outerHTML = html;
    offerFullTitles();
  };

  // On the document, because the list and its dialogs are replaced by every refresh.
  document.addEventListener("click", (event) => {
    event.target.closest("[data-camera-alert-confirm]")?.closest(".camera-alert").querySelector("dialog").showModal();
    event.target.closest("[data-camera-alert-close]")?.closest("dialog").close();
    const more = event.target.closest("[data-camera-alert-more]");
    if (more) {
      const expand = more.getAttribute("aria-expanded") !== "true";
      more.setAttribute("aria-expanded", String(expand));
      more.textContent = expand ? "ย่อข้อความ" : "ดูข้อความทั้งหมด";
      offerFullTitles();
    }
  });
  offerFullTitles();
  document.fonts.ready.then(offerFullTitles);
  window.addEventListener("resize", offerFullTitles);
  document.querySelector("[data-camera-alert-reopen]")?.showModal();

  // A failed refresh is ignored: the page stays usable and the next one tries again.
  window.setInterval(() => [refreshBadge, refreshList].forEach((refresh) => refresh().catch(() => {})), 15000);
});
