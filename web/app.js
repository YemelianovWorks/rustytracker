import { initSync, RustyTrackerWasmEngine } from "./pkg/rustytracker_wasm.js";
import { PlaybackTransport } from "./transport.js";

const TRACKER_FILE_EXTENSIONS = [".xm", ".mod", ".s3m", ".it"];

const elements = {
  fileInput: document.querySelector("#moduleFile"),
  playButton: document.querySelector("#playButton"),
  stopButton: document.querySelector("#stopButton"),
  resetButton: document.querySelector("#resetButton"),
  wasmStatus: document.querySelector("#wasmStatus"),
  fileName: document.querySelector("#fileName"),
  sampleRate: document.querySelector("#sampleRate"),
  playState: document.querySelector("#playState"),
  orderValue: document.querySelector("#orderValue"),
  rowValue: document.querySelector("#rowValue"),
  tickValue: document.querySelector("#tickValue"),
  logOutput: document.querySelector("#logOutput"),
};

const appState = {
  wasmReady: false,
  fileName: "",
  playing: false,
  loaded: false,
  lastError: "",
};

window.__rustytrackerWeb = appState;

let transport = null;
let loadedBytes = null;
let loadRequest = 0;

boot();

async function boot() {
  setTransportEnabled(false);
  setStatus("WASM loading");

  try {
    const response = await fetch(new URL("./pkg/rustytracker_wasm_bg.wasm", import.meta.url));
    if (!response.ok) {
      throw new Error(`HTTP ${response.status} for ${response.url}`);
    }
    const wasmBytes = await response.arrayBuffer();
    initSync({ module: await WebAssembly.compile(wasmBytes) });
    transport = new PlaybackTransport({
      wasmBytes,
      onPosition: showPosition,
      onEnded: () => showStopped("Ended"),
      onError: showPlaybackError,
    });
    appState.wasmReady = true;
    setStatus("WASM ready");
    log("No module loaded.");
  } catch (error) {
    appState.lastError = errorMessage(error);
    setStatus("WASM failed");
    log(`Failed to load WASM: ${appState.lastError}`);
  }
}

elements.fileInput.addEventListener("change", async (event) => {
  const [file] = event.target.files;
  if (!file) {
    return;
  }

  await loadModuleFile(file);
});

elements.playButton.addEventListener("click", async () => {
  if (!loadedBytes) {
    return;
  }

  appState.playing = true;
  elements.playState.textContent = "Playing";
  elements.stopButton.disabled = false;
  elements.playButton.disabled = true;
  log(`Playing ${appState.fileName}`);
  try {
    await transport.play();
    if (transport.sampleRate) {
      elements.sampleRate.textContent = `${Math.round(transport.sampleRate)} Hz`;
    }
  } catch (error) {
    showPlaybackError(error);
  }
});

elements.stopButton.addEventListener("click", () => {
  stopPlayback("Stopped");
});

elements.resetButton.addEventListener("click", () => {
  if (!loadedBytes || !appState.fileName) {
    return;
  }

  loadRequest += 1;
  loadSong(loadedBytes, appState.fileName);
});

async function loadModuleFile(file) {
  if (!appState.wasmReady) {
    log("WASM is not ready yet.");
    return;
  }

  if (!isTrackerFile(file.name)) {
    log(`Unsupported file extension for ${file.name}`);
    return;
  }

  stopPlayback("Loading");
  loadRequest += 1;
  const request = loadRequest;
  let bytes;
  try {
    bytes = new Uint8Array(await file.arrayBuffer());
  } catch (error) {
    if (request === loadRequest) {
      showLoadError(error, file.name);
    }
    return;
  }
  // A file chosen later may have been read first.
  if (request === loadRequest) {
    loadSong(bytes, file.name);
  }
}

function loadSong(bytes, fileName) {
  try {
    // The audio thread parses the song again when playback starts. Checking it here
    // reports a broken file at once, and before any audio exists.
    new RustyTrackerWasmEngine(bytes).free();
  } catch (error) {
    showLoadError(error, fileName);
    return;
  }

  transport.load(bytes);
  loadedBytes = bytes;
  appState.fileName = fileName;
  appState.loaded = true;
  appState.playing = false;
  appState.lastError = "";
  elements.fileName.textContent = fileName;
  elements.playState.textContent = "Loaded";
  setTransportEnabled(true);
  showPosition({ order: 0, row: 0, tick: 0 });
  log(`Loaded ${fileName} (${bytes.byteLength.toLocaleString()} bytes).`);
}

function showLoadError(error, fileName) {
  transport.load(null);
  loadedBytes = null;
  appState.fileName = "";
  appState.loaded = false;
  appState.playing = false;
  appState.lastError = errorMessage(error);
  setTransportEnabled(false);
  elements.fileName.textContent = "None loaded";
  elements.playState.textContent = "Load failed";
  showPosition({ order: 0, row: 0, tick: 0 });
  log(`Could not load ${fileName}: ${appState.lastError}`);
}

function showPlaybackError(error) {
  appState.lastError = errorMessage(error);
  showStopped("Playback failed");
  log(`Could not play ${appState.fileName}: ${appState.lastError}`);
}

function stopPlayback(label) {
  transport.stop();
  showStopped(label);
}

function showStopped(label) {
  appState.playing = false;
  elements.playState.textContent = label;
  elements.playButton.disabled = !loadedBytes;
  elements.stopButton.disabled = true;
}

function setTransportEnabled(enabled) {
  elements.playButton.disabled = !enabled;
  elements.stopButton.disabled = true;
  elements.resetButton.disabled = !enabled;
}

function showPosition({ order, row, tick }) {
  elements.orderValue.textContent = toHex2(order);
  elements.rowValue.textContent = toHex2(row);
  elements.tickValue.textContent = toHex2(tick);
}

function isTrackerFile(fileName) {
  const lowerName = fileName.toLowerCase();
  return TRACKER_FILE_EXTENSIONS.some((extension) => lowerName.endsWith(extension));
}

function setStatus(text) {
  elements.wasmStatus.textContent = text;
}

function log(message) {
  elements.logOutput.textContent = message;
}

function toHex2(value) {
  return Number(value).toString(16).toUpperCase().padStart(2, "0");
}

function errorMessage(error) {
  if (error instanceof Error) {
    return error.message;
  }
  return String(error);
}
