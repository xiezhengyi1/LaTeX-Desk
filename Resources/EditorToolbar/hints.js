globalThis.installDeskToolbarHints = function (bar) {
  const tip = document.createElement("div");
  const label = document.createElement("span");
  const keys = document.createElement("kbd");
  tip.className = "desk-toolbar-tip";
  tip.setAttribute("role", "tooltip");
  tip.hidden = true;
  tip.append(label, keys);
  document.body.append(tip);
  let button, timer;

  function hide() {
    clearTimeout(timer);
    button = undefined;
    tip.hidden = true;
  }

  function enter(event) {
    const target = event.target.closest?.("[data-hint]");
    if (button === target) return;
    hide();
    if (!target) return;
    button = target;
    timer = setTimeout(() => {
      if (!target.isConnected || !target.getClientRects().length) return;
      const bounds = target.getBoundingClientRect();
      label.textContent = target.dataset.hint;
      keys.textContent = target.dataset.chord || "";
      keys.hidden = !keys.textContent;
      tip.hidden = false;
      const left = bounds.left + (bounds.width - tip.offsetWidth) / 2;
      tip.style.left = `${Math.max(4, Math.min(left, innerWidth - tip.offsetWidth - 4))}px`;
      tip.style.top = `${bounds.bottom + 5}px`;
    }, event.type === "focusin" ? 0 : 350);
  }

  bar.addEventListener("pointerover", enter);
  bar.addEventListener("pointerleave", hide);
  bar.addEventListener("focusin", enter);
  bar.addEventListener("focusout", hide);
  bar.addEventListener("pointerdown", hide, true);
  window.addEventListener("scroll", hide, true);
  window.addEventListener("resize", hide);
  window.addEventListener("blur", hide);
};
