/** A four-channel MOD whose notes sit on the left and right channels in turn. */
export function pannedMod() {
  const header = new Uint8Array(1084);
  const sampleLength = 64;
  const view = new DataView(header.buffer);
  view.setUint16(20 + 22, sampleLength / 2); // Length in words.
  header[20 + 25] = 64; // Volume.
  view.setUint16(20 + 28, sampleLength / 2); // Loop length in words.
  header[950] = 1; // One order.
  header.set(new TextEncoder().encode("M.K."), 1080);

  const pattern = new Uint8Array(1024);
  const note = (row, channel, period) =>
    pattern.set([period >> 8, period & 255, 0x10, 0], (row * 4 + channel) * 4);
  note(0, 0, 428); // Left only at first, then both sides at different pitches.
  note(1, 1, 339);
  note(2, 0, 285);

  const sample = Uint8Array.from({ length: sampleLength }, (_, i) => (i < 32 ? 100 : 156));
  return Uint8Array.from([...header, ...pattern, ...sample]);
}
