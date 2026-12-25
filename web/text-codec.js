// The generated WASM bindings create a TextDecoder and a TextEncoder on import, and
// AudioWorkletGlobalScope does not have to provide them. Import this module first.
globalThis.TextDecoder ??= class {
  decode(bytes = new Uint8Array()) {
    let escaped = "";
    for (const byte of bytes) {
      escaped += `%${byte.toString(16).padStart(2, "0")}`;
    }
    return decodeURIComponent(escaped);
  }
};

globalThis.TextEncoder ??= class {
  encode(text = "") {
    const bytes = [];
    for (const [part] of encodeURIComponent(text).matchAll(/%..|[^%]/g)) {
      bytes.push(part.length === 3 ? Number.parseInt(part.slice(1), 16) : part.charCodeAt(0));
    }
    return Uint8Array.from(bytes);
  }
};
