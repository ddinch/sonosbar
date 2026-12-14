const install = document.querySelector("#install");
install.addEventListener("click", event => {
  if (event.target !== install) return;
  const rect = install.getBoundingClientRect();
  if (event.clientX < rect.left || event.clientX > rect.right ||
      event.clientY < rect.top || event.clientY > rect.bottom) install.close();
});

document.querySelector(".download").addEventListener("click", event => {
  if (!event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey) {
    install.showModal();
  }
});
