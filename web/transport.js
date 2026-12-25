// The page's side of playback. The protocol is described in
// docs/specs/016-browser-audio-transport.md.

/** Plays modules on an AudioWorklet. Reports through `onPosition`, `onEnded` and `onError`. */
export class PlaybackTransport {
  constructor({ wasmBytes, onPosition, onEnded, onError, createContext = () => new AudioContext() }) {
    this.wasmBytes = wasmBytes;
    this.onPosition = onPosition;
    this.onEnded = onEnded;
    this.onError = onError;
    this.createContext = createContext;
    this.context = null;
    this.node = null;
    this.starting = null;
    this.song = 0;
    this.moduleBytes = null;
    this.wanted = false;
  }

  get sampleRate() {
    return this.context?.sampleRate ?? null;
  }

  /** Replaces the song and stops. `null` removes it. */
  load(moduleBytes) {
    this.song += 1;
    this.moduleBytes = moduleBytes;
    this.wanted = false;
    this.sendSong();
  }

  /** Call from a user gesture: browsers do not let a page start audio by itself. */
  async play() {
    this.wanted = true;
    await this.start();
    // Stop, or another song, may have come while the audio thread was starting.
    const { context } = this;
    if (this.wanted && context) {
      context.resume().catch((error) => {
        // Closing a context rejects this too, and that is not a new failure.
        if (this.context === context) {
          this.fail(error);
        }
      });
      this.node.port.postMessage({ type: "play", song: this.song });
    }
  }

  stop() {
    this.wanted = false;
    this.node?.port.postMessage({ type: "stop", song: this.song });
  }

  async start() {
    this.starting ??= this.createNode();
    try {
      await this.starting;
    } catch (error) {
      this.close();
      throw error;
    }
  }

  async createNode() {
    const context = this.createContext();
    this.context = context;
    if (!context.audioWorklet) {
      throw new Error("AudioWorklet is not available. Open this page over HTTPS or from localhost.");
    }
    await context.audioWorklet.addModule(new URL("./playback-worklet.js", import.meta.url));
    const node = new AudioWorkletNode(context, "rustytracker", {
      numberOfInputs: 0,
      outputChannelCount: [2],
      processorOptions: { wasmBytes: this.wasmBytes },
    });
    node.port.onmessage = ({ data }) => this.receive(data);
    // The browser gives no reason here; it prints one to the console.
    node.onprocessorerror = () => this.fail(new Error("The audio engine stopped unexpectedly."));
    node.connect(context.destination);
    this.node = node;
    this.sendSong();
  }

  sendSong() {
    this.node?.port.postMessage({ type: "load", song: this.song, moduleBytes: this.moduleBytes });
  }

  receive(message) {
    if (message.type === "position") {
      this.node?.port.postMessage({ type: "position-seen" });
    }
    if (message.song !== this.song) {
      return; // Sent before the audio thread got the current song.
    }
    if (message.type === "position") {
      this.onPosition(message);
    } else if (message.type === "ended") {
      this.wanted = false;
      this.onEnded();
    } else if (message.type === "error") {
      this.fail(new Error(message.message));
    }
  }

  fail(error) {
    this.close();
    this.onError(error);
  }

  /** The next `play` starts a new audio thread, so a failure does not need a page reload. */
  close() {
    const { context, node } = this;
    this.context = null;
    this.node = null;
    this.starting = null;
    this.wanted = false;
    if (node) {
      node.port.onmessage = null;
      node.onprocessorerror = null;
      node.disconnect();
    }
    context?.close().catch(() => {});
  }
}
