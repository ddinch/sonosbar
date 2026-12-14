import { makeDemo, groupOf, moveRoom } from "./rooms.js";

const $ = selector => document.querySelector(selector);
const demo = $("#demo");
const panel = $("#panel");
const groups = $("#groups");
const status = $("#status");
const chip = $("#chip");
const hint = $("#hint");
const ungroup = $("#ungroup");
const defaultHint = hint.textContent;
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
const tracks = [
  ["So What", "Miles Davis"],
  ["Blue in Green", "Miles Davis"],
  ["Clair de lune", "Claude Debussy"],
  ["Teardrop", "Massive Attack"],
  ["A Walk", "Tycho"]
];
const icons = {
  play: '<path d="M5 3.5q0-2.1 2-1l14 8.4q1.8 1.1 0 2.2L7 21.5q-2 1.1-2-1Z"/>',
  pause: '<rect x="4" y="2" width="6" height="20" rx="1.6"/><rect x="14" y="2" width="6" height="20" rx="1.6"/>',
  skip: '<path d="M1 5q0-2 1.6-1l9.3 6V5q0-2 1.6-1l9.3 6.5q1.8 1.5 0 3L13.5 20q-1.6 1-1.6-1v-5l-9.3 6Q1 21 1 19Z"/>',
  speaker: '<path fill-rule="evenodd" d="M6 1h12q2 0 2 2v18q0 2-2 2H6q-2 0-2-2V3q0-2 2-2Zm6 3a2 2 0 1 0 .01 0Zm0 7a4.6 4.6 0 1 0 .01 0Zm0 1.8a2.8 2.8 0 1 1-.01 0Z"/>',
  tv: '<g fill="none" stroke="currentColor" stroke-width="1.8"><rect x="1.5" y="3.5" width="21" height="14" rx="2"/><path d="M7 21h10"/></g>',
  theater: '<path d="M3 3h15q2 0 2 2v4h-2V5H3v12h10v2H3q-2 0-2-2V5q0-2 2-2Zm2 17h8v1.5H5Z"/><path fill-rule="evenodd" d="M16 10h6q1.5 0 1.5 1.5v10Q23.5 23 22 23h-6q-1.5 0-1.5-1.5v-10Q14.5 10 16 10Zm3 1.6a1.3 1.3 0 1 0 .01 0Zm0 4.2a2.8 2.8 0 1 0 .01 0Z"/>',
  volume: '<path d="M2 8h4l5-5q1-1 1 1v16q0 2-1 1l-5-5H2q-1 0-1-1V9q0-1 1-1Z"/><path d="M15 8q3 4 0 8m4-11q5 7 0 14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
  muted: '<path d="M2 8h4l5-5q1-1 1 1v16q0 2-1 1l-5-5H2q-1 0-1-1V9q0-1 1-1Z"/><path d="M2 2l20 20" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"/>',
  night: '<path d="M21 14A9.5 9.5 0 0 1 10 2.8 9.5 9.5 0 1 0 21 14Z" fill="none" stroke="currentColor" stroke-width="2.3" stroke-linejoin="round"/>',
  speech: '<circle cx="8.5" cy="8" r="4"/><path d="M1 21q0-7 7.5-7T16 21Z"/><path d="M15 5q2.5 3 0 6m4-9q4.5 6 0 12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>'
};
const icon = name => '<svg viewBox="0 0 24 24" aria-hidden="true">' + icons[name] + '</svg>';

let state = makeDemo();
let selected;
let pointer;
let instruction = defaultHint;
let refreshed = Date.now();

function heading(group) {
  const count = group.members.length;
  const countText = count > 1 ? count + " rooms" : "";
  if (group.tv) {
    return `<div class="source tv">
      <div class="device">${icon("tv")}</div>
      <div class="title">TV Audio<small>${countText}</small></div>
      <button data-action="speech" aria-label="Speech Enhancement" aria-pressed="${state.speech}">${icon("speech")} Speech</button>
      <button data-action="night" aria-label="Night Sound" aria-pressed="${state.night}">${icon("night")} Night</button>
    </div>`;
  }
  if (group.track == null) {
    return count > 1 ? `<div class="idle">Not Playing · ${countText}</div>` : "";
  }
  const [title, artist] = tracks[group.track];
  const description = [artist, countText, group.playing ? "" : "Paused"].filter(Boolean).join(" · ");
  const action = group.playing ? "Pause" : "Play";
  return `<div class="source">
    <button data-action="play" aria-label="${action} ${title}">${icon(action.toLowerCase())}</button>
    <div class="title">${title}<small>${description}</small></div>
    ${group.playing ? `<button data-action="skip" aria-label="Next track after ${title}">${icon("skip")}</button>` : ""}
  </div>`;
}

function row(id, group) {
  const { name, volume, muted } = state.rooms[id];
  return `<div class="room ${group.playing && !muted ? "active" : ""}" data-room="${id}">
    <button class="handle" data-action="pick" title="Drag or select ${name} to group" aria-pressed="false">
      <span class="badge">${icon(id === "bedroom" || id === "office" ? "theater" : "speaker")}</span>
      <span>${name}${id === "office" ? "<small>with Sub</small>" : ""}</span>
    </button>
    <button data-action="mute" aria-label="${muted ? "Unmute" : "Mute"} ${name}">${icon(muted ? "muted" : "volume")}</button>
    <input type="range" min="0" max="100" aria-label="${name} volume" value="${volume}"
      aria-valuetext="${volume}%" style="--value:${volume}%" class="${muted ? "muted" : ""}">
  </div>`;
}

function render() {
  const idle = group => !group.tv && group.track == null && group.members.length === 1;
  const ordered = state.groups.filter(group => !idle(group));
  const other = state.groups.filter(idle);
  const section = group => `<div class="group" data-group="${group.members[0]}">
    ${heading(group)}${group.members.map(id => row(id, group)).join("")}</div>`;
  groups.innerHTML = ordered.map(section).join("") +
    (other.length ? '<div class="others"><div class="idle">Other Rooms</div>' + other.map(section).join("") + '</div>' : "");
  showSelection();
}

function announce(message) {
  $("#announce").textContent = message;
}

function showSelection(target) {
  const source = groupOf(state, selected);
  const canSplit = source?.members.length > 1;
  ungroup.hidden = !canSplit;
  $("#menu-actions").hidden = !!canSplit;
  ungroup.classList.toggle("target", target === "ungroup");
  ungroup.textContent = pointer?.dragging ? "Drop Here to Ungroup" : "Ungroup " + (state.rooms[selected]?.name ?? "");
  for (const element of groups.querySelectorAll(".group")) {
    element.classList.toggle("target", element.dataset.group === target);
  }
  for (const handle of groups.querySelectorAll(".handle")) {
    handle.setAttribute("aria-pressed", handle.closest(".room").dataset.room === selected);
  }
  const playing = state.groups.filter(group => group.playing).length;
  let summary = playing ? playing + (playing === 1 ? " group playing" : " groups playing") : "5 rooms";
  if (selected) summary = target === "ungroup" ? "Release to ungroup" :
    target ? "Group with " + state.rooms[target].name : "Choose another room";
  $("#summary").textContent = summary;
  hint.textContent = selected ? (canSplit ? "Choose a room or ungroup below." : "Choose another room to join.") : instruction;
}

function cancel() {
  pointer = selected = null;
  chip.hidden = true;
  showSelection();
}

function move(target) {
  const room = selected;
  if (target && groupOf(state, room) === groupOf(state, target)) {
    instruction = "Already grouped. Drop below to ungroup.";
    announce(instruction);
    cancel();
    return;
  }
  const positions = new Map([...groups.querySelectorAll(".room")].map(el => [el.dataset.room, el.getBoundingClientRect().top]));
  cancel();
  if (!moveRoom(state, room, target)) return;
  const name = state.rooms[room].name;
  instruction = target === "ungroup" ? name + " ungrouped. Drag to regroup." : "Grouped! Drag " + name + " down to ungroup.";
  render();
  if (!reducedMotion.matches) {
    for (const el of groups.querySelectorAll(".room")) {
      const dy = positions.get(el.dataset.room) - el.getBoundingClientRect().top;
      if (dy) el.animate([{ transform: `translateY(${dy}px)` }, { transform: "none" }], { duration: 260, easing: "cubic-bezier(.2,.8,.2,1)" });
    }
  }
  announce(target === "ungroup" ? name + " ungrouped" : name + " joined " + state.rooms[target].name);
  groups.querySelector(`[data-room="${room}"] .handle`).focus({ preventScroll: true });
}

// Start with Dining Room on TV audio. The opening drag brings it into the
// music group, leaving exactly the same rooms as Reset and reduced motion.
function startDemo() {
  if (reducedMotion.matches || !window.IntersectionObserver) return render();
  moveRoom(state, "dining", "bedroom");
  render();

  const source = $('[data-room="dining"]');
  const destination = $('[data-group="living"]');
  const controller = new AbortController();
  const options = { capture: true, signal: controller.signal };

  function positionChip() {
    const bounds = $(".desktop").getBoundingClientRect();
    const handle = source.querySelector(".handle").getBoundingClientRect();
    const landing = destination.lastElementChild.getBoundingClientRect();
    chip.style.left = handle.left + handle.width / 2 - bounds.left + "px";
    chip.style.top = handle.top + handle.height / 2 - bounds.top + "px";
    chip.style.setProperty("--travel", landing.top - handle.top + "px");
  }

  const observer = new IntersectionObserver(([entry]) => {
    if (entry.intersectionRatio < .7 || controller.signal.aborted) return;
    observer.disconnect();
    positionChip();
    window.addEventListener("resize", positionChip, options);
    window.addEventListener("blur", stop, options);
    chip.innerHTML = state.rooms.dining.name + `<svg viewBox="0 0 22 26" aria-hidden="true">
      <path d="M2 2v20l5.5-5 4 8 4-2-4-8H19Z" fill="#111" stroke="white" stroke-width="1.8" stroke-linejoin="round"/>
    </svg>`;
    source.classList.add("lifting");
    destination.classList.add("receiving");
    chip.hidden = false;
    chip.classList.add("opening-drag");
  }, { threshold: .7 });

  // Never replace a control under the visitor's pointer or take focus.
  function stop() {
    controller.abort();
    observer.disconnect();
    source.classList.remove("lifting");
    destination.classList.remove("receiving");
    chip.hidden = true;
    chip.classList.remove("opening-drag");
    chip.removeAttribute("style");
  }
  for (const event of ["pointerdown", "pointermove", "focusin", "click", "input"]) {
    demo.addEventListener(event, stop, options);
  }
  document.addEventListener("keydown", event => { if (event.key === "Escape") stop(); }, options);
  reducedMotion.addEventListener("change", stop, options);
  chip.addEventListener("animationend", () => {
    stop();
    moveRoom(state, "dining", "living");
    render();
    const joined = $('[data-room="dining"]');
    const settle = { duration: 220, easing: "ease-out" };
    // Open a slot for the incoming row while closing the old one in sync.
    const height = joined.offsetHeight + "px";
    joined.animate([{ marginBottom: "-" + height }, { marginBottom: "0px" }], settle);
    $('[data-room="bedroom"]').animate([{ marginBottom: height }, { marginBottom: "0px" }], settle);
    joined.animate([{ opacity: 0 }, { opacity: 1 }], { delay: 90, duration: 150, fill: "backwards" });
  }, options);
  observer.observe(groups);
}

// Use the pointer position for hit testing even while the handle owns capture.
function dropAt(event) {
  const el = document.elementFromPoint(event.clientX, event.clientY);
  if (el?.closest("#ungroup")) return "ungroup";
  const id = el?.closest(".group")?.dataset.group;
  return id && groupOf(state, id) !== groupOf(state, selected) ? id : null;
}

groups.addEventListener("pointerdown", event => {
  const handle = event.target.closest(".handle");
  if (!handle || !event.isPrimary || event.button !== 0) return;
  handle.setPointerCapture(event.pointerId);
  pointer = { id: event.pointerId, room: handle.closest(".room").dataset.room, x: event.clientX, y: event.clientY };
});

groups.addEventListener("pointermove", event => {
  if (event.pointerId !== pointer?.id) return;
  if (!pointer.dragging && Math.hypot(event.clientX - pointer.x, event.clientY - pointer.y) < 5) return;
  if (!pointer.dragging) {
    pointer.dragging = true;
    selected = pointer.room;
    chip.textContent = state.rooms[selected].name;
    chip.hidden = false;
  }
  const bounds = $(".desktop").getBoundingClientRect();
  const x = Math.max(72, Math.min(bounds.width - 72, event.clientX - bounds.left));
  chip.style.transform = `translate(${x}px, ${event.clientY - bounds.top - 14}px) translate(-50%, -100%)`;
  showSelection(dropAt(event));
});

groups.addEventListener("pointerup", event => {
  if (event.pointerId !== pointer?.id) return;
  if (pointer.dragging) {
    // Capture the synthetic click even if dropping removes the original row.
    const suppress = click => { click.stopPropagation(); click.preventDefault(); };
    demo.addEventListener("click", suppress, { capture: true, once: true });
    setTimeout(() => demo.removeEventListener("click", suppress, true), 0);
    const target = document.elementFromPoint(event.clientX, event.clientY)?.closest(".room")?.dataset.room;
    move(target && target !== selected ? target : dropAt(event));
  }
  pointer = null;
});
groups.addEventListener("lostpointercapture", event => {
  if (event.pointerId === pointer?.id) cancel();
});
document.addEventListener("keydown", event => { if (event.key === "Escape") cancel(); });
document.addEventListener("pointerdown", event => {
  if (selected && !event.target.closest(".handle, #ungroup")) cancel();
});
window.addEventListener("blur", cancel);

groups.addEventListener("click", event => {
  const button = event.target.closest("button");
  if (!button) return;
  const action = button.dataset.action;
  const id = button.closest(".room")?.dataset.room;
  const lead = button.closest(".group").dataset.group;
  const group = groupOf(state, lead);
  if (action === "pick") {
    if (selected && selected !== id) return move(id);
    selected = selected === id ? null : id;
    showSelection();
    if (selected) announce(state.rooms[selected].name + " selected. " + hint.textContent);
    return;
  }
  cancel();
  if (action === "mute") state.rooms[id].muted = !state.rooms[id].muted;
  if (action === "play") group.playing = !group.playing;
  if (action === "skip") group.track = (group.track + 1) % tracks.length;
  if (action === "speech" || action === "night") state[action] = !state[action];
  render();
  const scope = id ? `[data-room="${id}"]` : `[data-group="${lead}"]`;
  groups.querySelector(`${scope} [data-action="${action}"]`).focus({ preventScroll: true });
});

groups.addEventListener("input", event => {
  const slider = event.target;
  const row = slider.closest(".room");
  const id = row.dataset.room;
  const room = state.rooms[id];
  room.volume = slider.valueAsNumber;
  if (room.muted && room.volume > 0) {
    room.muted = false;
    slider.classList.remove("muted");
    row.classList.toggle("active", groupOf(state, id).playing);
    const mute = row.querySelector('[data-action="mute"]');
    mute.setAttribute("aria-label", "Mute " + room.name);
    mute.innerHTML = icon("volume");
  }
  slider.style.setProperty("--value", room.volume + "%");
  slider.setAttribute("aria-valuetext", room.volume + "%");
});

function setOpen(open) {
  cancel();
  status.setAttribute("aria-expanded", open);
  panel.hidden = !open;
  $("#reopen").hidden = open;
  hint.textContent = open ? instruction : "Click the speaker in the menu bar to reopen.";
}

function updateClock() {
  $("#clock").textContent = new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  const minutes = Math.floor((Date.now() - refreshed) / 60000);
  $("#refresh span").textContent = minutes ? minutes + "m ago" : "Just now";
}

ungroup.onclick = () => move("ungroup");
status.onclick = () => setOpen(panel.hidden);
$("#quit").onclick = () => { setOpen(false); $("#reopen").focus(); };
$("#reopen").onclick = () => { setOpen(true); status.focus(); };
$("#refresh").onclick = () => {
  refreshed = Date.now();
  $("#refresh span").textContent = "Searching…";
  setTimeout(updateClock, 550);
  announce("All five speakers found");
};
$("#reset").onclick = () => {
  state = makeDemo();
  instruction = defaultHint;
  refreshed = Date.now();
  setOpen(true);
  render();
  updateClock();
  announce("Demo reset");
};
startDemo();
updateClock();
setInterval(updateClock, 10000);
