for (const button of document.querySelectorAll("[data-dialog]")) {
  button.setAttribute("aria-haspopup", "dialog");
  button.addEventListener("click", () => document.getElementById(button.dataset.dialog).showModal());
}
for (const dialog of document.querySelectorAll("dialog")) {
  dialog.addEventListener("click", event => {
    if (event.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom) dialog.close();
  });
}
document.querySelector(".try").addEventListener("click", () => {
  document.querySelector("#how").close();
  const demo = document.querySelector("#demo");
  demo.scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth" });
  demo.querySelector("button").focus({ preventScroll: true });
});
document.querySelector(".download").addEventListener("click", event => {
  if (!event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey) {
    document.querySelector("#install").showModal();
  }
});
