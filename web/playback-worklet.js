// Runs the shared Rust engine on the audio thread.
// The protocol is described in docs/specs/016-browser-audio-transport.md.
import "./text-codec.js";
import { initSync, RustyTrackerWasmEngine } from "./pkg/rustytracker_wasm.js";

class RustyTrackerProcessor extends AudioWorkletProcessor {
  constructor({ processorOptions }) {
    super();
    this.engine = null;
    this.song = 0;
    this.playing = false;
    this.reported = "";
    this.reportInFlight = false;
    this.port.onmessage = ({ data }) => this.receive(data);
    initSync({ module: processorOptions.wasmBytes });
  }

  receive(message) {
    if (message.type === "load") {
      this.load(message);
    } else if (message.type === "position-seen") {
      this.reportInFlight = false;
    } else if (message.song === this.song && this.engine) {
      this.playing = message.type === "play";
    }
  }

  load({ song, moduleBytes }) {
    this.playing = false;
    this.engine?.free();
    this.engine = null;
    this.song = song;
    this.reported = "";
    if (!moduleBytes) {
      return;
    }
    try {
      this.engine = new RustyTrackerWasmEngine(moduleBytes);
    } catch (error) {
      this.port.postMessage({ type: "error", song, message: String(error?.message ?? error) });
    }
  }

  process(_inputs, [output]) {
    // The browser hands over silent buffers, so doing nothing means silence.
    if (this.playing) {
      this.engine.render_stereo(Math.round(sampleRate), output[0], output[1]);
      if (this.engine.song_ended()) {
        this.playing = false;
        this.port.postMessage({ type: "ended", song: this.song });
      }
    }
    this.reportPosition();
    return true;
  }

  // At most one report is under way, so a busy page cannot pile them up.
  reportPosition() {
    if (!this.engine || this.reportInFlight) {
      return;
    }
    const order = this.engine.current_order();
    const row = this.engine.current_row();
    const tick = this.engine.current_tick();
    const position = `${order}:${row}:${tick}`;
    if (position === this.reported) {
      return;
    }
    this.reported = position;
    this.reportInFlight = true;
    this.port.postMessage({ type: "position", song: this.song, order, row, tick });
  }
}

registerProcessor("rustytracker", RustyTrackerProcessor);
