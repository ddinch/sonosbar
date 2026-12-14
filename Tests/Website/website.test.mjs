import test from "node:test";
import assert from "node:assert/strict";
import { makeDemo, groupOf, moveRoom } from "../../site/rooms.js";
import worker from "../../website-worker.mjs";

test("the opening drag restores the same playable groups as Reset", () => {
  const state = makeDemo();
  moveRoom(state, "dining", "bedroom");
  assert.deepEqual(groupOf(state, "bedroom").members, ["bedroom", "dining"]);
  assert.ok(moveRoom(state, "dining", "living"));
  assert.deepEqual(state, makeDemo());
});

test("a room takes on its new group's source but keeps its own volume", () => {
  const state = makeDemo();
  state.rooms.kitchen.volume = 73;
  assert.ok(moveRoom(state, "kitchen", "bedroom"));
  assert.equal(groupOf(state, "kitchen").tv, true);
  assert.equal(groupOf(state, "kitchen").playing, true);
  assert.deepEqual(groupOf(state, "living").members, ["living", "dining"]);
  assert.equal(state.rooms.kitchen.volume, 73);
  assert.ok(moveRoom(state, "kitchen", "ungroup"));
  assert.deepEqual(groupOf(state, "kitchen").members, ["kitchen"]);
  assert.equal(groupOf(state, "kitchen").playing, false);
  assert.equal(state.rooms.kitchen.volume, 73);
});

test("the TV source moves with the soundbar", () => {
  const state = makeDemo();
  moveRoom(state, "office", "bedroom");
  moveRoom(state, "bedroom", "living");
  assert.equal(groupOf(state, "office").playing, false);
  assert.equal(groupOf(state, "bedroom").track, 0);
  moveRoom(state, "bedroom", "ungroup");
  assert.ok(groupOf(state, "bedroom").tv);
  assert.ok(groupOf(state, "bedroom").playing);
});

test("invalid drops are inert, and every room survives repeated joins and splits", () => {
  const state = makeDemo();
  const rooms = Object.keys(state.rooms);
  assert.equal(moveRoom(state, "office", "ungroup"), false);
  assert.equal(moveRoom(state, "living", "kitchen"), false);
  assert.equal(moveRoom(state, "living", null), false);
  assert.deepEqual(state, makeDemo());
  for (const target of [...rooms, "ungroup"]) {
    for (const id of rooms) {
      moveRoom(state, id, target);
      assert.ok(state.groups.every(group => group.members.length));
      assert.deepEqual(state.groups.flatMap(group => group.members).sort(), [...rooms].sort());
    }
  }
  assert.equal(state.groups.length, rooms.length);
});

test("the homepage advertises a UTF-8 agent guide even when the asset lacks a charset", async () => {
  const home = "https://sonosbar.com/";
  const env = {
    ASSETS: {
      fetch(request) {
        const guide = request.url === home + "llms.txt";
        return new Response(guide ? "# SonosBar\n\nSpeaker’s volume" : "<main>SonosBar</main>", {
          headers: { "Content-Type": guide ? "text/plain" : "text/html" }
        });
      }
    }
  };
  const page = await worker.fetch(new Request(home), env);
  assert.equal(page.headers.get("content-type"), "text/html");
  assert.match(page.headers.get("link"), /<\/llms\.txt>; rel="describedby"/);
  const guide = await worker.fetch(new Request(home + "llms.txt"), env);
  assert.equal(guide.headers.get("content-type"), "text/plain; charset=utf-8");
  assert.equal(await guide.text(), "# SonosBar\n\nSpeaker’s volume");
});

test("the canonical host keeps the download path and query string", async () => {
  for (const origin of ["https://www.sonosbar.com", "http://sonosbar.com"]) {
    const response = await worker.fetch(new Request(origin + "/download?via=link"));
    assert.equal(response.status, 308);
    assert.equal(response.headers.get("location"), "https://sonosbar.com/download?via=link");
  }
});

test("the download endpoint streams the DMG and preserves range responses", async () => {
  const response = await worker.fetch(new Request("https://sonosbar.com/download", {
    headers: { Range: "bytes=0-2" }
  }), {
    ASSETS: {
      fetch(request) {
        assert.equal(request.url, "https://sonosbar.com/downloads/SonosBar.dmg");
        assert.equal(request.headers.get("range"), "bytes=0-2");
        return new Response("DMG", { status: 206, headers: { "Content-Range": "bytes 0-2/5" } });
      }
    }
  });
  assert.equal(response.status, 206);
  assert.equal(response.headers.get("content-disposition"), 'attachment; filename="SonosBar.dmg"');
  assert.equal(response.headers.get("content-range"), "bytes 0-2/5");
  assert.equal(await response.text(), "DMG");
});

test("a checkout without a staged disk image links to GitHub", async () => {
  const response = await worker.fetch(new Request("https://sonosbar.com/download"), {
    ASSETS: { fetch: () => new Response(null, { status: 404 }) }
  });
  assert.equal(response.status, 302);
  assert.equal(response.headers.get("location"), "https://github.com/ddinch/sonosbar/releases/latest/download/SonosBar.dmg");
});
