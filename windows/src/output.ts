import { Channel, invoke } from "@tauri-apps/api/core";
import type { Terminal } from "@xterm/xterm";

/** The channel for what a terminal prints; `taken` is called when another window shows the terminal instead. It tells how much is drawn, so a program that prints faster is slowed down instead of filling the memory. */
export function drawOn(term: Terminal, taken: () => void) {
  const output = new Channel<ArrayBuffer>();
  let drawn = 0;
  output.onmessage = (data) => {
    if (!data.byteLength) return taken();
    term.write(new Uint8Array(data), () => {
      drawn += data.byteLength;
      if (drawn < 65536) return;
      invoke("drew_terminal", { output: output.id, bytes: drawn });
      drawn = 0;
    });
  };
  return output;
}
