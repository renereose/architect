/**
 * The Mac app's themes (Theme/Palette.swift) and theme files (Settings/ThemeFiles.swift). No DOM in here:
 * scripts/test.mjs runs it in Node.
 */
export const slots = ["window", "bg", "card", "inset", "line", "selected", "focus", "primary", "text", "secondary", "accent", "green", "blue",
  "error", "purple", "yellow", "teal", "orange", "selection", "comment", "keyword", "string", "number", "type", "tag", "attribute"] as const;
export type Slot = (typeof slots)[number];

export interface Palette {
  id: string;
  name: string;
  dark: boolean;
  /** "#RRGGBB" by slot, as settings.json and exported files hold them. */
  colors: Partial<Record<Slot, string>>;
}

const make = (id: string, name: string, dark: boolean, hex: string): Palette =>
  ({ id, name, dark, colors: Object.fromEntries(hex.split(" ").map((c, i) => [slots[i], `#${c}`])) });

export const builtIn: Palette[] = [
  make("architect-dark", "Architect Dark", true, "090C11 0D1117 161B22 0A0D12 21262D 262C36 4A5360 E6E8EC C9CED8 8B949E F0A53A 5FD08A 6AA9FF FF9A8A C792EA E5C76B 56B6C2 F27A4B 264F78 7D8590 FF7B72 A5D6FF 79C0FF FFA657 7EE787 79C0FF"),
  make("architect-light", "Architect Light", false, "EBEEF2 FFFFFF F6F8FA FFFFFF D0D7DE DAE0E7 8C959F 1F2328 32383F 59636E B35900 1A7F37 0969DA CF222E 8250DF 8A6100 1B7C83 BC4C00 B6D7FF 59636E CF222E 0A3069 0550AE 953800 116329 0550AE"),
  make("monokai-pro", "Monokai Pro", true, "221F22 2D2A2E 363337 221F22 403E41 4A474B 727072 FCFCFA FCFCFA A9A8A9 FFD866 A9DC76 78DCE8 FF6188 AB9DF2 FFD866 78DCE8 FC9867 5B595C 727072 FF6188 FFD866 AB9DF2 78DCE8 FF6188 78DCE8"),
  make("dracula", "Dracula", true, "1E1F29 282A36 313442 21222C 44475A 44475A 6272A4 F8F8F2 F8F8F2 A6ADC8 BD93F9 50FA7B 8BE9FD FF6E6E FF79C6 F1FA8C 8BE9FD FFB86C 44475A 6272A4 FF79C6 F1FA8C BD93F9 8BE9FD FF79C6 50FA7B"),
  make("nord", "Nord", true, "272C36 2E3440 3B4252 292E39 434C5E 4C566A 6A7894 ECEFF4 D8DEE9 B0BACB EBCB8B A3BE8C 88C0D0 E08F97 C6A0BF EBCB8B 8FBCBB DB9A85 4C566A 7C89A3 81A1C1 A3BE8C C6A0BF 8FBCBB 81A1C1 8FBCBB"),
  make("solarized-light", "Solarized Light", false, "EEE8D5 FDF6E3 F7F0DC FFFBF0 DDD6C1 E2DBC6 93A1A1 073642 3B525A 52676E B5400F 5F6E00 1F6FA8 C62A27 5F64B8 8A6800 1E7F78 BF4613 D3DFDD 7A8A8B 5F6E00 1E7F78 C72C77 8A6800 1F6FA8 8A6800"),
];

/** A color of a theme; one missing from a file is Architect's own for that place. */
export const color = (p: Palette, slot: Slot): string => p.colors[slot] ?? builtIn[p.dark ? 0 : 1].colors[slot]!;

/** The terminal's 16 colors in ANSI order. "White" and "black" stay readable on a light background: they swap ends. */
export function ansi(p: Palette): string[] {
  const hues: Slot[] = ["error", "green", "yellow", "blue", "purple", "teal"];
  return ([p.dark ? "window" : "primary", ...hues, p.dark ? "text" : "secondary", "secondary", ...hues, p.dark ? "primary" : "secondary"] as Slot[])
    .map((s) => color(p, s));
}

/** Relative luminance as WCAG defines it, 0 to 1. */
export function luminance(hex: string): number {
  const linear = (at: number) => {
    const c = parseInt(hex.slice(at, at + 2), 16) / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * linear(1) + 0.7152 * linear(3) + 0.0722 * linear(5);
}

export const isPalette = (p: any): p is Palette =>
  !!p && typeof p.id === "string" && typeof p.name === "string" && typeof p.dark === "boolean" && !!p.colors &&
  Object.values(p.colors).every((c) => typeof c === "string" && /^#[0-9a-f]{6}$/i.test(c));

// MARK: files

const notATheme = "This is not a theme file Architect can read. It takes a theme exported from Architect (JSON), an iTerm2 .itermcolors file or a Ghostty theme.";

/** A theme read from a file's text; `name` is used when the file names none. Throws with the reason. */
export function readTheme(text: string, name: string): Omit<Palette, "id"> {
  const start = text.trimStart();
  if (start.startsWith("{")) {
    let p: any;
    try {
      p = JSON.parse(text);
    } catch {
      p = null;
    }
    if (!isPalette(p)) throw new Error("This JSON file is not an Architect theme: it needs an id, a name, dark (true or false) and colors.");
    return { name: p.name, dark: p.dark, colors: p.colors };
  }
  return start.startsWith("bplist") || start.includes("<plist") ? iTerm(text, name) : ghostty(text, name);
}

const hexOf = (n: number) => Math.round(Math.min(Math.max(n || 0, 0), 1) * 255).toString(16).padStart(2, "0");

function iTerm(text: string, name: string) {
  if (text.startsWith("bplist")) throw new Error("This iTerm2 file is a binary property list. Export it as XML.");
  const found: Record<string, string> = {};
  for (const [, key, body] of text.matchAll(/<key>([^<]+ Color)<\/key>\s*<dict>([\s\S]*?)<\/dict>/g)) {
    const part = (p: string) => hexOf(Number(new RegExp(`<key>${p} Component</key>\\s*<(?:real|integer)>([^<]+)<`).exec(body)?.[1]));
    found[key] = `#${part("Red")}${part("Green")}${part("Blue")}`;
  }
  const bg = found["Background Color"], fg = found["Foreground Color"];
  if (!bg) throw new Error("The iTerm2 file has no Background Color.");
  if (!fg) throw new Error("The iTerm2 file has no Foreground Color.");
  return terminal(name, bg, fg, found["Cursor Color"], found["Selection Color"], Array.from({ length: 16 }, (_, i) => found[`Ansi ${i} Color`]));
}

function hex(text: string): string | undefined {
  let s = text.replace(/^#/, "");
  if (s.length === 3) s = [...s].map((c) => c + c).join("");
  return /^[0-9a-f]{6}$/i.test(s) ? `#${s}` : undefined;
}

function ghostty(text: string, name: string) {
  const values: Record<string, string> = {};
  const colors: (string | undefined)[] = Array(16).fill(undefined);
  text.split("\n").forEach((raw, n) => {
    const line = raw.trim(), eq = line.indexOf("=");
    if (!line || line.startsWith("#") || eq < 0) return;
    const key = line.slice(0, eq).trim(), value = line.slice(eq + 1).trim();
    const read = (v: string) => {
      const c = hex(v);
      if (!c) throw new Error(`Line ${n + 1}: “${v}” is not a color.`);
      return c;
    };
    if (key === "palette") {
      const entry = /^(\d+)\s*=\s*(.*)$/.exec(value);
      if (!entry || +entry[1] > 255) throw new Error(`Line ${n + 1}: “${value}” is not a palette entry like 0=#1d1f21.`);
      const c = read(entry[2]);
      if (+entry[1] < 16) colors[+entry[1]] = c;
    } else if (["background", "foreground", "cursor-color", "selection-background"].includes(key)) values[key] = read(value);
  });
  if (!Object.keys(values).length && !colors.some(Boolean)) throw new Error(notATheme);
  if (!values.background) throw new Error("The Ghostty theme sets no background.");
  if (!values.foreground) throw new Error("The Ghostty theme sets no foreground.");
  return terminal(name, values.background, values.foreground, values["cursor-color"], values["selection-background"], colors);
}

/** The slots from a terminal theme's colors, as ThemeFiles.terminal in the Mac app. */
function terminal(name: string, bg: string, fg: string, cursor: string | undefined, selection: string | undefined, given: (string | undefined)[]) {
  const dark = luminance(bg) < luminance(fg);
  const own = ansi(builtIn[dark ? 0 : 1]);
  const a = own.map((c, i) => given[i] ?? c);
  const mix = (x: string, y: string, t: number) =>
    `#${[1, 3, 5].map((i) => { const from = parseInt(x.slice(i, i + 2), 16); return Math.round(from + (parseInt(y.slice(i, i + 2), 16) - from) * t).toString(16).padStart(2, "0"); }).join("")}`;
  const colors: Record<Slot, string> = {
    window: mix(bg, "#000000", dark ? 0.3 : 0.07), bg, card: mix(bg, fg, 0.06),
    inset: dark ? mix(bg, "#000000", 0.2) : mix(bg, "#ffffff", 0.6), line: mix(bg, fg, 0.15), selected: mix(bg, fg, 0.2), focus: mix(bg, fg, 0.4),
    primary: a[dark ? 15 : 0], text: fg, secondary: a[dark ? 7 : 8], accent: cursor ?? a[3], error: a[1], green: a[2], yellow: a[3], blue: a[4],
    purple: a[5], teal: a[6], orange: mix(a[1], a[3], 0.5), selection: selection ?? mix(bg, a[4], 0.3), comment: a[8],
    tag: a[9], string: a[10], number: a[11], attribute: a[12], keyword: a[13], type: a[14],
  };
  return { name, dark, colors };
}
