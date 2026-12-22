import { defineConfig } from "vite";

// The port is the devUrl of src-tauri/tauri.conf.json.
export default defineConfig({
  clearScreen: false,
  server: { port: 1420, strictPort: true, watch: { ignored: ["**/src-tauri/**"] } },
});
