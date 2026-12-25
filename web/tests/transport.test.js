// Runs the page's transport against the real processor and WASM engine, with a stand-in
// for the browser's audio graph. Build the package first: ./scripts/build_wasm_web.sh
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { beforeEach, test } from "node:test";

import { pannedMod } from "./song.js";

const SAMPLE_RATE = 48000;
const QUANTUM = 128;
const wasmBytes = await readFile(new URL("../pkg/rustytracker_wasm_bg.wasm", import.meta.url));

// AudioWorkletGlobalScope may lack these. The processor has to load without them.
const { TextDecoder, TextEncoder } = globalThis;
let Processor;
globalThis.sampleRate = SAMPLE_RATE;
globalThis.AudioWorkletProcessor = class {
  constructor() {
    this.port = nextPort;
  }
};
globalThis.registerProcessor = (_name, processor) => (Processor = processor);
delete globalThis.TextDecoder;
delete globalThis.TextEncoder;
await import("../playback-worklet.js");
const { initSync, RustyTrackerWasmEngine } = await import("../pkg/rustytracker_wasm.js");
const shims = { TextDecoder: globalThis.TextDecoder, TextEncoder: globalThis.TextEncoder };
Object.assign(globalThis, { TextDecoder, TextEncoder });
initSync({ module: wasmBytes });
const { PlaybackTransport } = await import("../transport.js");

let nextPort;
let contexts;
let addModule;

beforeEach(() => {
  contexts = [];
  addModule = async () => {};
});

function linkedPorts() {
  const page = { inbox: [], onmessage: null };
  const audio = { inbox: [], onmessage: null };
  page.postMessage = (data) => audio.inbox.push(structuredClone(data));
  audio.postMessage = (data) => page.inbox.push(structuredClone(data));
  return [page, audio];
}

function deliver(port) {
  for (const data of port.inbox.splice(0)) {
    port.onmessage?.({ data });
  }
}

class FakeContext {
  sampleRate = SAMPLE_RATE;
  destination = {};
  closed = false;
  audioWorklet = { addModule: (url) => addModule(url) };
  constructor() {
    contexts.push(this);
  }
  async resume() {}
  async close() {
    this.closed = true;
  }
}

globalThis.AudioWorkletNode = class {
  constructor(context, _name, options) {
    const [page, audio] = linkedPorts();
    nextPort = audio;
    this.port = page;
    this.processor = new Processor({ processorOptions: structuredClone(options.processorOptions) });
    this.audioPort = audio;
    context.node = this;
  }
  connect() {}
  disconnect() {}
};

function start() {
  const events = [];
  const transport = new PlaybackTransport({
    wasmBytes,
    createContext: () => new FakeContext(),
    onPosition: ({ order, row, tick }) => events.push(["position", order, row, tick]),
    onEnded: () => events.push(["ended"]),
    onError: (error) => events.push(["error", error.message]),
  });
  return { transport, events };
}

/** Runs the audio thread and returns what it played. */
function render(quanta, { pageIsBusy = false } = {}) {
  const { node } = contexts.at(-1);
  const left = new Float32Array(quanta * QUANTUM);
  const right = new Float32Array(quanta * QUANTUM);
  for (let i = 0; i < quanta; i += 1) {
    deliver(node.audioPort);
    const output = [new Float32Array(QUANTUM), new Float32Array(QUANTUM)];
    assert.equal(node.processor.process([], [output]), true);
    left.set(output[0], i * QUANTUM);
    right.set(output[1], i * QUANTUM);
    if (!pageIsBusy) {
      deliver(node.port);
    }
  }
  return [left, right];
}

function direct(bytes, quanta) {
  const engine = new RustyTrackerWasmEngine(bytes);
  const left = new Float32Array(quanta * QUANTUM);
  const right = new Float32Array(quanta * QUANTUM);
  engine.render_stereo(SAMPLE_RATE, left, right);
  engine.free();
  return [left, right];
}

const isSilent = (channels) => channels.every((channel) => channel.every((value) => value === 0));

test("plays exactly the frames of the shared engine, with sides kept apart", async () => {
  const song = pannedMod();
  const { transport, events } = start();
  transport.load(song);
  await transport.play();
  const played = render(400);
  const expected = direct(song, 400);
  assert.deepEqual(played, expected);
  assert.notDeepEqual(played[0], played[1]);
  assert.ok(!isSilent(played));
  assert.ok(events.some(([type, , row]) => type === "position" && row > 0));
});

test("stop is silent and holds the position, and play goes on from there", async () => {
  const song = pannedMod();
  const { transport, events } = start();
  transport.load(song);
  await transport.play();
  const before = render(100);
  transport.stop();
  assert.ok(isSilent(render(50)));
  const count = events.length;
  assert.ok(isSilent(render(50)));
  assert.equal(events.length, count);
  await transport.play();
  const after = render(100);
  const [left] = direct(song, 200);
  assert.deepEqual([...before[0], ...after[0]], [...left]);
});

test("a new song stops the old one and starts from its beginning", async () => {
  const { transport, events } = start();
  transport.load(pannedMod());
  await transport.play();
  render(300);
  for (let i = 0; i < 20; i += 1) {
    transport.load(pannedMod());
  }
  // Reports about the old song may still arrive, and must not move the cursor.
  const { node } = contexts[0];
  node.audioPort.postMessage({ type: "position", song: 1, order: 9, row: 9, tick: 9 });
  node.audioPort.postMessage({ type: "ended", song: 1 });
  events.length = 0;
  assert.ok(isSilent(render(50)));
  assert.deepEqual(events, [["position", 0, 0, 0]]);
  await transport.play();
  assert.deepEqual(render(100), direct(pannedMod(), 100));
  assert.equal(contexts.length, 1);
});

test("removing the song ends its sound", async () => {
  const { transport } = start();
  transport.load(pannedMod());
  await transport.play();
  render(10);
  transport.load(null);
  assert.ok(isSilent(render(10)));
});

test("the end of the song is reported once and followed by silence", async () => {
  const { transport, events } = start();
  transport.load(pannedMod());
  await transport.play();
  render(3000); // 64 rows of 6 ticks take 2880 quanta.
  assert.equal(events.filter(([type]) => type === "ended").length, 1);
  assert.ok(isSilent(render(10)));
});

test("a busy page gets one position report at a time", async () => {
  const { transport } = start();
  transport.load(pannedMod());
  await transport.play();
  render(2000, { pageIsBusy: true });
  assert.equal(contexts[0].node.port.inbox.length, 1);
});

test("stop or a new song while the audio thread starts wins over play", async () => {
  for (const interrupt of [(t) => t.stop(), (t) => t.load(pannedMod())]) {
    let ready;
    addModule = () => new Promise((resolve) => (ready = resolve));
    const { transport } = start();
    transport.load(pannedMod());
    const playing = transport.play();
    interrupt(transport);
    ready();
    await playing;
    assert.ok(isSilent(render(20)));
  }
});

test("a failed start is reported and can be tried again", async () => {
  addModule = async () => {
    throw new Error("no module");
  };
  const { transport } = start();
  transport.load(pannedMod());
  await assert.rejects(transport.play(), /no module/);
  assert.ok(contexts[0].closed);
  addModule = async () => {};
  await transport.play();
  assert.ok(!isSilent(render(20)));
});

test("a crashed audio engine is reported and can be started again", async () => {
  const { transport, events } = start();
  transport.load(pannedMod());
  await transport.play();
  render(10);
  contexts[0].node.onprocessorerror();
  assert.equal(events.at(-1)[0], "error");
  assert.ok(contexts[0].closed);
  await transport.play();
  assert.deepEqual(render(20), direct(pannedMod(), 20));
});

test("a page without AudioWorklet says what to do", async () => {
  const { transport } = start();
  transport.createContext = () => Object.assign(new FakeContext(), { audioWorklet: undefined });
  transport.load(pannedMod());
  await assert.rejects(transport.play(), /HTTPS or from localhost/);
});

test("the text shims agree with the real classes", () => {
  assert.notEqual(shims.TextDecoder, TextDecoder);
  for (const text of ["", "XM parse err: 100%", "трекер ♪ 🎵"]) {
    const bytes = new TextEncoder().encode(text);
    assert.deepEqual(new shims.TextEncoder().encode(text), bytes);
    assert.equal(new shims.TextDecoder().decode(bytes), text);
  }
});
