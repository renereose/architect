import { Channel, invoke } from "@tauri-apps/api/core";
import type { Terminal } from "@xterm/xterm";

/** The channel for what a terminal prints; `taken` is called when another window shows the terminal instead. It tells how much is drawn, so a program that prints faster is slowed down instead of filling the memory. */
export function drawOn(term: Terminal, taken: () => void) {
  // Bytes are a plain list of numbers once a call failed and Tauri went over to postMessage, which it does for good.
  const output = new Channel<ArrayBuffer | number[]>();
  let drawn = 0;
  output.onmessage = (data) => {
    const bytes = new Uint8Array(data);
    if (!bytes.length) return taken();
    term.write(bytes, () => {
      drawn += bytes.length;
      if (drawn < 65536) return;
      invoke("drew_terminal", { output: output.id, bytes: drawn });
      drawn = 0;
    });
  };
  return output;
}
