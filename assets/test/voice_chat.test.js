// Tests for the VoiceChat hook, run with `npm test --prefix assets`.
//
// Node has no WebRTC or DOM, so these stand in fakes for the few parts of
// them the hook uses.

import { test, beforeEach, afterEach, mock } from "node:test";
import assert from "node:assert/strict";
import { createVoiceChatHook } from "../js/voice_chat.js";

class FakeEventTarget {
  constructor() {
    this.listeners = {};
  }

  addEventListener(type, listener) {
    (this.listeners[type] ??= []).push(listener);
  }

  removeEventListener(type, listener) {
    this.listeners[type] = (this.listeners[type] ?? []).filter((l) => l !== listener);
  }

  dispatch(type, event = {}) {
    (this.listeners[type] ?? []).forEach((listener) => listener(event));
  }
}

class FakeTrack extends FakeEventTarget {
  enabled = true;
  stopped = false;

  stop() {
    this.stopped = true;
  }
}

class FakeMediaStream extends FakeEventTarget {
  constructor(tracks = []) {
    super();
    this.tracks = tracks;
  }

  getTracks() {
    return this.tracks;
  }

  getAudioTracks() {
    return this.tracks;
  }

  removeTrack(track) {
    this.tracks = this.tracks.filter((t) => t !== track);
    this.dispatch("removetrack", { track });
  }
}

class FakeElement extends FakeEventTarget {
  constructor(tagName) {
    super();
    this.tagName = tagName;
    this.children = [];
    this.attributes = {};
    this.parent = null;
  }

  setAttribute(name, value) {
    this.attributes[name] = value;
  }

  appendChild(child) {
    child.parent = this;
    this.children.push(child);
  }

  replaceChildren() {
    this.children = [];
  }

  remove() {
    if (this.parent) this.parent.children = this.parent.children.filter((c) => c !== this);
  }

  play() {
    return Promise.resolve();
  }
}

// An offer's SDP here is just the comma-separated mids of its transceivers.
class FakePeerConnection {
  static instances = [];

  constructor(config) {
    this.config = config;
    this.transceivers = [];
    this.remoteDescription = null;
    this.localDescription = null;
    this.candidates = [];
    this.connectionState = "new";
    this.closed = false;
    FakePeerConnection.instances.push(this);
  }

  async setRemoteDescription(description) {
    // Give an ICE candidate the chance to arrive while this is in progress.
    await new Promise((resolve) => setImmediate(resolve));
    if (description.sdp === "unusable") throw new Error("unusable offer");

    for (const mid of description.sdp.split(",")) {
      if (!this.transceivers.some((t) => t.mid === mid)) {
        const sender = {
          track: null,
          replaceTrack: async (track) => {
            sender.track = track;
          },
        };
        this.transceivers.push({ mid, direction: "recvonly", sender });
      }
    }

    this.remoteDescription = description;
  }

  getTransceivers() {
    return this.transceivers;
  }

  async createAnswer() {
    const sdp = this.transceivers.map((t) => `${t.mid}:${t.direction}`).join(",");
    return { type: "answer", sdp };
  }

  async setLocalDescription({ type, sdp }) {
    this.localDescription = { type, sdp, toJSON: () => ({ type, sdp }) };
  }

  async addIceCandidate(candidate) {
    if (this.remoteDescription === null) throw new Error("no remote description");
    if (candidate.candidate === "unusable") throw new Error("unusable candidate");
    this.candidates.push(candidate);
  }

  close() {
    this.closed = true;
  }

  // Helpers for the tests to play the browser's part.

  emitCandidate(candidate) {
    this.onicecandidate({ candidate });
  }

  emitTrack(track, stream) {
    this.ontrack({ track, streams: [stream] });
  }

  changeState(state) {
    this.connectionState = state;
    this.onconnectionstatechange();
  }
}

const iceServers = [{ urls: "stun:stun.example.com" }];
let microphone, getUserMedia, hook, pushed, handlers, rejectPushes;

function lastPc() {
  return FakePeerConnection.instances.at(-1);
}

function pushedEvents(name) {
  return pushed.filter(([event]) => event === name).map(([, payload]) => payload);
}

function session() {
  return pushedEvents("join").at(-1).session;
}

function button(action) {
  const element = new FakeElement("button");
  element.dataset = { voiceChatAction: action };
  element.closest = () => element;
  return element;
}

// Lets queued signaling steps and promise callbacks run.
async function settle() {
  await hook.signaling;
  await new Promise((resolve) => setImmediate(resolve));
  await hook.signaling;
}

async function offer(sdp, { micMid = "0", forSession = session() } = {}) {
  handlers["voice-chat:offer"]({
    session: forSession,
    offer: { type: "offer", sdp, mic_mid: micMid },
  });
  await settle();
}

beforeEach(() => {
  // The hook logs what goes wrong, which several tests make happen.
  mock.method(console, "warn", () => {});
  mock.method(console, "error", () => {});

  FakePeerConnection.instances = [];
  microphone = new FakeTrack();
  getUserMedia = async () => new FakeMediaStream([microphone]);

  globalThis.window = globalThis;
  globalThis.RTCPeerConnection = FakePeerConnection;
  globalThis.MediaStream = FakeMediaStream;
  globalThis.document = { createElement: (tagName) => new FakeElement(tagName) };
  Object.defineProperty(globalThis, "navigator", {
    configurable: true,
    value: { mediaDevices: { getUserMedia: (constraints) => getUserMedia(constraints) } },
  });

  const audio = new FakeElement("div");
  const el = new FakeElement("div");
  el.querySelector = (selector) => (selector === "#voice-chat-audio" ? audio : null);

  pushed = [];
  handlers = {};
  rejectPushes = false;
  hook = {
    ...createVoiceChatHook({ iceServers }),
    el,
    pushEventTo: (target, event, payload) => {
      assert.equal(target, el, `pushed ${event} to something other than the hook's element`);
      pushed.push([event, payload]);
      // LiveView's pushEventTo returns a promise that rejects while the socket
      // is disconnected.
      return rejectPushes ? Promise.reject(new Error("not connected")) : Promise.resolve();
    },
    handleEvent: (event, handler) => (handlers[event] = handler),
  };
  hook.mounted();
});

afterEach(() => mock.restoreAll());

test("joining asks for the microphone, then joins with a new session", async () => {
  let constraints;
  getUserMedia = async (c) => {
    constraints = c;
    return new FakeMediaStream([microphone]);
  };

  hook.el.dispatch("click", { target: button("join") });
  await settle();

  assert.deepEqual(constraints, { audio: true });
  assert.equal(FakePeerConnection.instances.length, 1);
  assert.deepEqual(lastPc().config, { iceServers });
  assert.equal(typeof session(), "string");
});

test("answers an offer, sending the microphone on the transceiver it names", async () => {
  await hook.join();
  await offer("0,1");

  const [mic, other] = lastPc().transceivers;
  assert.equal(mic.direction, "sendonly");
  assert.equal(mic.sender.track, microphone);
  assert.equal(other.direction, "recvonly");
  assert.equal(other.sender.track, null);
  assert.deepEqual(lastPc().remoteDescription, { type: "offer", sdp: "0,1" });
  assert.deepEqual(pushedEvents("answer"), [
    { session: session(), answer: { type: "answer", sdp: "0:sendonly,1:recvonly" } },
  ]);
});

test("applies an ICE candidate only after the offer that came before it", async () => {
  await hook.join();

  handlers["voice-chat:offer"]({ session: session(), offer: { type: "offer", sdp: "0", mic_mid: "0" } });
  handlers["voice-chat:ice"]({ session: session(), candidate: { candidate: "candidate:1" } });
  await settle();

  assert.deepEqual(lastPc().candidates, [{ candidate: "candidate:1" }]);
});

test("carries on past an ICE candidate it can't use", async () => {
  await hook.join();
  await offer("0");

  handlers["voice-chat:ice"]({ session: session(), candidate: { candidate: "unusable" } });
  handlers["voice-chat:ice"]({ session: session(), candidate: { candidate: "candidate:2" } });
  await settle();

  assert.deepEqual(lastPc().candidates, [{ candidate: "candidate:2" }]);
  assert.equal(FakePeerConnection.instances.length, 1);
});

test("drops messages for any other session", async () => {
  await hook.join();
  const pc = lastPc();

  await offer("0", { forSession: "old" });
  handlers["voice-chat:ice"]({ session: "old", candidate: { candidate: "candidate:1" } });
  handlers["voice-chat:ended"]({ session: "old", reason: "error" });
  await settle();

  assert.equal(pc.remoteDescription, null);
  assert.equal(pc.closed, false);
  assert.deepEqual(pushedEvents("answer"), []);
});

test("sends the server its ICE candidates, but not the end of gathering", async () => {
  await hook.join();
  const candidate = { candidate: "candidate:1", toJSON: () => ({ candidate: "candidate:1" }) };

  lastPc().emitCandidate(candidate);
  lastPc().emitCandidate({ candidate: "" });
  lastPc().emitCandidate(null);

  assert.deepEqual(pushedEvents("ice"), [
    { session: session(), candidate: { candidate: "candidate:1" } },
  ]);
});

test("plays each other player's audio until their track goes", async () => {
  await hook.join();
  const audio = hook.el.querySelector("#voice-chat-audio");
  const [aliceTrack, bobTrack] = [new FakeTrack(), new FakeTrack()];
  const [aliceStream, bobStream] = [new FakeMediaStream([aliceTrack]), new FakeMediaStream([bobTrack])];

  lastPc().emitTrack(aliceTrack, aliceStream);
  lastPc().emitTrack(bobTrack, bobStream);

  assert.equal(audio.children.length, 2);
  const [aliceAudio] = audio.children;
  assert.equal(aliceAudio.srcObject, aliceStream);
  assert.equal(aliceAudio.autoplay, true);
  assert.equal(aliceAudio.attributes.playsinline, "");

  aliceStream.removeTrack(aliceTrack);
  bobTrack.dispatch("ended");

  assert.equal(audio.children.length, 0);
});

test("reconnects with a new session when the connection fails, and gives up in the end", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await hook.join();
  const sessions = [session()];

  for (const delay of [500, 1000, 2000, 4000, 8000]) {
    const pc = lastPc();
    pc.changeState("failed");
    assert.equal(pc.closed, true);

    t.mock.timers.tick(delay - 1);
    assert.equal(lastPc(), pc, `reconnected before ${delay}ms`);
    t.mock.timers.tick(1);
    assert.notEqual(lastPc(), pc, `didn't reconnect after ${delay}ms`);

    assert.ok(!sessions.includes(session()));
    sessions.push(session());
  }

  lastPc().changeState("failed");
  t.mock.timers.tick(60_000);

  assert.equal(FakePeerConnection.instances.length, 6);
  assert.equal(microphone.stopped, true);
  assert.deepEqual(pushedEvents("leave"), [{}]);
  assert.deepEqual(pushedEvents("error"), [{ reason: "connection_failed" }]);
});

test("starts the delays again once a reconnection works", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await hook.join();

  lastPc().changeState("failed");
  t.mock.timers.tick(500);
  lastPc().changeState("connected");
  const pc = lastPc();
  pc.changeState("failed");
  t.mock.timers.tick(500);

  assert.notEqual(lastPc(), pc);
});

test("starts the delays again after the LiveView reconnects", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await hook.join();
  for (const delay of [500, 1000, 2000, 4000]) {
    lastPc().changeState("failed");
    t.mock.timers.tick(delay);
  }

  hook.disconnected();
  hook.reconnected();
  const pc = lastPc();
  pc.changeState("failed");
  t.mock.timers.tick(500);

  assert.notEqual(lastPc(), pc);
});

test("reconnects when the server ends the session or an offer can't be applied", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await hook.join();

  handlers["voice-chat:ended"]({ session: session(), reason: "error" });
  t.mock.timers.tick(500);
  assert.equal(FakePeerConnection.instances.length, 2);

  await offer("unusable");
  t.mock.timers.tick(1000);
  assert.equal(FakePeerConnection.instances.length, 3);
});

test("leaving stops the microphone, the connection and the audio", async () => {
  await hook.join();
  const pc = lastPc();
  pc.emitTrack(new FakeTrack(), new FakeMediaStream());

  hook.el.dispatch("click", { target: button("leave") });

  assert.equal(microphone.stopped, true);
  assert.equal(pc.closed, true);
  assert.equal(hook.el.querySelector("#voice-chat-audio").children.length, 0);
  assert.deepEqual(pushedEvents("leave"), [{}]);
});

test("mute turns the microphone off and on", async () => {
  await hook.join();

  hook.el.dispatch("click", { target: button("mute") });
  assert.equal(microphone.enabled, false);
  hook.el.dispatch("click", { target: button("mute") });
  assert.equal(microphone.enabled, true);

  assert.deepEqual(pushedEvents("mute"), [{ muted: true }, { muted: false }]);
});

test("says so when the microphone isn't available, and can try again", async () => {
  getUserMedia = async () => {
    throw new Error("NotAllowedError");
  };
  await hook.join();

  assert.deepEqual(pushedEvents("error"), [{ reason: "microphone" }]);
  assert.equal(FakePeerConnection.instances.length, 0);

  getUserMedia = async () => new FakeMediaStream([microphone]);
  await hook.join();
  assert.equal(FakePeerConnection.instances.length, 1);
});

test("leaves, and says so, when the microphone stops working", async () => {
  await hook.join();
  const pc = lastPc();

  microphone.dispatch("ended");

  assert.equal(pc.closed, true);
  assert.deepEqual(pushedEvents("leave"), [{}]);
  assert.deepEqual(pushedEvents("error"), [{ reason: "microphone" }]);
});

test("says so when the browser can't do WebRTC", async () => {
  delete globalThis.RTCPeerConnection;
  await hook.join();

  assert.deepEqual(pushedEvents("error"), [{ reason: "unsupported" }]);
});

test("joins again after the LiveView reconnects, still muted", async () => {
  await hook.join();
  hook.toggleMute();
  const pc = lastPc();
  const firstSession = session();

  hook.disconnected();
  assert.equal(pc.closed, true);

  hook.reconnected();
  assert.notEqual(lastPc(), pc);
  assert.notEqual(session(), firstSession);
  assert.deepEqual(pushedEvents("join").map(({ muted }) => muted), [false, true]);
});

test("lets go of the microphone when the page goes, without telling the server", async () => {
  await hook.join();

  hook.destroyed();

  assert.equal(microphone.stopped, true);
  assert.equal(lastPc().closed, true);
  assert.deepEqual(pushedEvents("leave"), []);
});

test("waits for the LiveView to reconnect before reconnecting itself", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  await hook.join();
  lastPc().changeState("failed");

  hook.disconnected();
  t.mock.timers.tick(60_000);
  assert.equal(FakePeerConnection.instances.length, 1);

  hook.reconnected();
  assert.equal(FakePeerConnection.instances.length, 2);
});

test("handles pushes that LiveView rejects", async () => {
  rejectPushes = true;

  await hook.join();
  await settle();

  assert.deepEqual(
    console.warn.mock.calls.map(({ arguments: [message] }) => message),
    ["Voice chat: couldn't send join"],
  );
});

test("stops answering clicks once destroyed", async () => {
  hook.destroyed();

  hook.el.dispatch("click", { target: button("join") });
  await settle();

  assert.equal(FakePeerConnection.instances.length, 0);
});
