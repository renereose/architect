/** One terminal's view: xterm.js with the owner's settings, find, and links to web pages and the project's files. */
import { FitAddon } from "@xterm/addon-fit";
import { SearchAddon } from "@xterm/addon-search";
import { WebLinksAddon } from "@xterm/addon-web-links";
import { Terminal } from "@xterm/xterm";
import "@xterm/xterm/css/xterm.css";
import { app } from "./app";
import { setting } from "./settings";
import { button, element, run } from "./ui";

/** Architect Dark in both themes: programs pick colors for a dark terminal. */
export const theme = {
  background: "#0d1117", foreground: "#c9ced8", cursor: "#f0a53a", selectionBackground: "#264f78",
  red: "#ff9a8a", green: "#5fd08a", yellow: "#e5c76b", blue: "#6aa9ff", magenta: "#c792ea", cyan: "#56b6c2",
  brightBlack: "#7d8590",
};
const monospace = '"Cascadia Mono", Consolas, Menlo, monospace';

export interface Screen {
  term: Terminal;
  view: HTMLElement;
  /** Fits the terminal to its view, when it has been opened and is on screen. */
  fit(): void;
  /** Puts it on the page the first time it is shown. What is written before is kept. */
  mount(): void;
  /** Takes over changed settings. */
  look(): void;
  find(): void;
}

function options() {
  const family = setting("terminal.fontFamily", "").replace(/["']/g, "");
  return {
    fontFamily: family ? `"${family}", ${monospace}` : monospace,
    fontSize: Math.min(72, Math.max(6, setting("terminal.fontSize", 12))),
    lineHeight: Math.min(3, Math.max(1, setting("terminal.lineHeight", 1))), // xterm takes no less than 1
    cursorStyle: ({ bar: "bar", underline: "underline" } as const)[setting("terminal.cursorShape", "block") as "bar"] ?? ("block" as const),
    cursorBlink: setting("terminal.cursorBlink", true),
    scrollback: Math.min(100000, Math.max(0, setting("terminal.scrollback", 500))),
  };
}

let audio: AudioContext | undefined;
function beep() {
  audio ??= new AudioContext();
  const tone = audio.createOscillator();
  const gain = audio.createGain();
  gain.gain.value = 0.08;
  tone.connect(gain).connect(audio.destination);
  tone.start();
  tone.stop(audio.currentTime + 0.12);
}

const openUrl = (e: MouseEvent, url: string) => {
  if (e.ctrlKey || e.metaKey) run("open_url", { url });
};

/** A path such as src/a.ts:12:3 or C:\x\a.cs(12,3): one with a folder, or with a line. */
const paths = /(?:[A-Za-z]:)?[\w.@~\\/-]*\.[A-Za-z0-9]+(?::(\d+)(?::\d+)?|\((\d+),\d+\))?/g;

/** `found` relative to the project's folder, or null when it is not in it. */
function inProject(project: string, found: string): string | null {
  const p = app.projects().find((p) => p.id === project);
  if (!p) return null;
  let path = found.replace(/\\/g, "/").replace(/^(\.\/)+/, "");
  if (/^([A-Za-z]:|\/|~)/.test(path)) {
    const root = (p.worktree ?? p.path).replace(/\\/g, "/").replace(/\/$/, "") + "/";
    const same = /^[A-Za-z]:/.test(root) ? path.toLowerCase().startsWith(root.toLowerCase()) : path.startsWith(root);
    if (!same) return null;
    path = path.slice(root.length);
  }
  return path.split("/").includes("..") ? null : path;
}

export function screen(project: string): Screen {
  const term = new Terminal({
    ...options(),
    theme,
    allowProposedApi: true, // the search addon's match counts
    linkHandler: { activate: openUrl },
  });
  const fit = new FitAddon();
  const search = new SearchAddon();
  term.loadAddon(fit);
  term.loadAddon(search);
  term.loadAddon(new WebLinksAddon(openUrl));
  // The browser copies and pastes; the terminal would send ^C and ^V to the program instead.
  term.attachCustomKeyEventHandler((e) => {
    if (e.defaultPrevented) return false; // a command of the app took it
    if (!e.ctrlKey || e.altKey) return true;
    return !(e.key.toLowerCase() === "v" || (e.key.toLowerCase() === "c" && term.hasSelection()));
  });
  term.onSelectionChange(() => {
    if (setting("terminal.copyOnSelect", false) && term.hasSelection()) navigator.clipboard.writeText(term.getSelection()).catch(() => {});
  });
  const view = element("div", "", "t-view");
  view.style.background = theme.background;
  term.onBell(() => {
    const bell = setting<string>("terminal.bell", "sound");
    if (bell === "sound") beep();
    if (bell === "visual") {
      view.classList.add("bell");
      setTimeout(() => view.classList.remove("bell"), 150);
    }
  });
  term.registerLinkProvider({
    provideLinks(y, done) {
      const line = term.buffer.active.getLine(y - 1)?.translateToString(true) ?? "";
      // ponytail: columns are counted in characters, so a link after wide ones is underlined a little to the left
      done(
        [...line.matchAll(paths)].flatMap((m) => {
          const number = m[1] ?? m[2];
          const path = m[0].replace(/(:\d+)+$|\(\d+,\d+\)$/, "");
          const inUrl = /[a-z]+:\/\/\S*$/i.test(line.slice(0, m.index)) || path.startsWith("//");
          if (inUrl || (!number && !/[\\/]/.test(path))) return [];
          const relative = inProject(project, path);
          if (!relative) return [];
          return {
            text: m[0],
            range: { start: { x: m.index + 1, y }, end: { x: m.index + m[0].length, y } },
            activate: (e: MouseEvent) => {
              const p = app.projects().find((p) => p.id === project);
              if (p && (e.ctrlKey || e.metaKey)) app.openFile(p, relative, number ? Number(number) : undefined);
            },
          };
        }),
      );
    },
  });

  let mounted = false;
  let bar: { box: HTMLElement; input: HTMLInputElement } | undefined;
  const screen: Screen = {
    term,
    view,
    fit() {
      if (mounted && view.clientWidth && view.clientHeight) fit.fit();
    },
    mount() {
      if (mounted) return;
      mounted = true;
      term.open(view);
      screen.look();
    },
    look() {
      Object.assign(term.options, options());
      if (term.element) term.element.style.padding = `${Math.min(40, Math.max(0, setting("terminal.padding", 10)))}px`;
      screen.fit();
    },
    find() {
      bar ??= findBar();
      bar.box.hidden = false;
      bar.input.select();
      bar.input.focus();
    },
  };

  function findBar() {
    const box = element("div", "", "t-find");
    const input = element("input");
    input.placeholder = "Find";
    input.setAttribute("aria-label", "Find in terminal");
    const found = element("small");
    found.setAttribute("aria-live", "polite");
    let matchCase = false;
    const go = (back = false, incremental = false) => {
      const how = {
        caseSensitive: matchCase,
        incremental,
        decorations: { matchBackground: "#4d3b16", activeMatchBackground: "#8a5a10", matchOverviewRuler: "#f0a53a", activeMatchColorOverviewRuler: "#f0a53a" },
      };
      if (!input.value) return search.clearDecorations(), void (found.textContent = "");
      if (back) search.findPrevious(input.value, how);
      else search.findNext(input.value, how);
    };
    search.onDidChangeResults(({ resultIndex, resultCount }) => {
      found.textContent = !resultCount ? "No results" : resultIndex < 0 ? `${resultCount} found` : `${resultIndex + 1} of ${resultCount}`;
    });
    const close = () => {
      box.hidden = true;
      search.clearDecorations();
      term.focus();
    };
    const tool = (text: string, label: string, action: () => unknown) => {
      const b = button(text, action);
      b.title = label;
      b.setAttribute("aria-label", label);
      return b;
    };
    const cased = tool("Aa", "Match case", () => {
      matchCase = !matchCase;
      cased.setAttribute("aria-pressed", String(matchCase));
      go(false, true);
    });
    cased.setAttribute("aria-pressed", "false");
    input.oninput = () => go(false, true);
    box.onkeydown = (e) => {
      if (e.key === "Escape") close();
      else if (e.key === "Enter" && e.target === input) go(e.shiftKey);
      else return;
      e.preventDefault();
    };
    box.append(input, found, cased, tool("↑", "Previous match (Shift+Enter)", () => go(true)), tool("↓", "Next match (Enter)", () => go()), tool("×", "Close (Esc)", close));
    view.append(box);
    return { box, input };
  }
  return screen;
}
