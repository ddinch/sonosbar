// The demo only holds sample data in memory. Each group shares a source,
// while volume and mute always belong to the individual speaker.
export function makeDemo() {
  return {
    rooms: {
      living:  { name: "Living Room", volume: 62 },
      kitchen: { name: "Kitchen", volume: 44 },
      dining:  { name: "Dining Room", volume: 31 },
      bedroom: { name: "Bedroom", volume: 25 },
      office:  { name: "Office", volume: 38, muted: true }
    },
    groups: [
      { members: ["living", "kitchen", "dining"], track: 0, playing: true },
      { members: ["bedroom"], tv: true, playing: true },
      { members: ["office"], track: 2, playing: false }
    ],
    speech: true,
    night: false
  };
}

export function groupOf(state, room) {
  return state.groups.find(group => group.members.includes(room));
}

export function moveRoom(state, room, target) {
  const source = groupOf(state, room);
  const destination = groupOf(state, target);
  const split = target === "ungroup";
  if (!source || (split ? source.members.length === 1 : !destination || source === destination)) {
    return false;
  }
  source.members.splice(source.members.indexOf(room), 1);
  if (!source.members.length) {
    state.groups.splice(state.groups.indexOf(source), 1);
  } else if (source.tv && room === "bedroom") {
    // The other speakers can't play a TV input without the soundbar.
    source.tv = source.playing = false;
  }
  if (split) {
    const soundbar = room === "bedroom";
    state.groups.push({ members: [room], tv: soundbar, playing: soundbar });
  } else {
    destination.members.push(room);
  }
  return true;
}
