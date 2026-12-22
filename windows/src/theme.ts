import { type Palette, ansi, builtIn, color, isPalette, luminance, slots } from "./palettes.ts";
import { onSettings, setSetting, setting, stored } from "./settings";

const system = matchMedia("(prefers-color-scheme: dark)");
const listeners: (() => void)[] = [];

export const custom = (): Palette[] => {
  const own = stored("customThemes");
  return Array.isArray(own) ? own.filter(isPalette) : [];
};
let plugged: Palette[] = [];
export const themes = () => [...builtIn, ...plugged, ...custom()];
/** The themes of the plugins that are on. */
export function plugThemes(list: Palette[]) {
  const now = JSON.stringify(list) !== JSON.stringify(plugged);
  plugged = list.filter(isPalette);
  if (now) apply();
}
/** The chosen theme's id, or "system": Architect Dark or Light, as Windows is set. */
export const chosen = () => (themes().some((p) => p.id === setting("theme", "")) ? setting("theme", "") : "system");
export const current = (): Palette => themes().find((p) => p.id === chosen()) ?? builtIn[system.matches ? 0 : 1];
export const select = (id: string) => setSetting("theme", id === "system" ? null : id);

/** The current theme for xterm. */
export function terminalColors() {
  const p = current();
  const [black, red, green, yellow, blue, magenta, cyan, white, brightBlack, brightRed, brightGreen, brightYellow, brightBlue, brightMagenta, brightCyan, brightWhite] = ansi(p);
  return {
    background: color(p, "bg"), foreground: color(p, "text"), cursor: color(p, "accent"), cursorAccent: color(p, "bg"), selectionBackground: color(p, "selection"),
    black, red, green, yellow, blue, magenta, cyan, white, brightBlack, brightRed, brightGreen, brightYellow, brightBlue, brightMagenta, brightCyan, brightWhite,
  };
}

/** Runs `f` after the colors changed, also when Windows switched between light and dark. */
export const onTheme = (f: () => void) => void listeners.push(f);

/** Puts the theme, density, text size and motion on <html>, where styles.css and the editor read them. */
export function apply() {
  const root = document.documentElement, p = current();
  for (const slot of slots) root.style.setProperty(`--${slot}`, color(p, slot));
  root.style.setProperty("--on-accent", luminance(color(p, "accent")) > 0.3 ? "#1a1305" : "#ffffff");
  root.style.colorScheme = p.dark ? "dark" : "light";
  root.dataset.theme = p.dark ? "dark" : "light";
  root.dataset.density = setting("appearance.density", "regular");
  root.dataset.motion = setting("appearance.reduceMotion", false) ? "reduce" : "";
  root.style.setProperty("--text-add", `${setting("appearance.fontSizeOffset", 0)}px`);
  for (const f of listeners) f();
}

apply();
onSettings(apply);
system.addEventListener("change", apply);
