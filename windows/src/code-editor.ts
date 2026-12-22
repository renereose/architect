/** CodeMirror as the Code tab sets it up: the settings, the colors and what saving does to the text. */
import { autocompletion, closeBrackets, closeBracketsKeymap, completionKeymap, completeAnyWord } from "@codemirror/autocomplete";
import { defaultKeymap, history, historyKeymap, indentWithTab } from "@codemirror/commands";
import {
  HighlightStyle, LanguageDescription, bracketMatching, foldGutter, foldKeymap, indentOnInput, indentUnit, syntaxHighlighting,
} from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { highlightSelectionMatches, search, searchKeymap } from "@codemirror/search";
import { Chunk, unifiedMergeView } from "@codemirror/merge";
import { Compartment, EditorState, type Extension, RangeSet, StateEffect, StateField, Text } from "@codemirror/state";
import {
  EditorView, GutterMarker, crosshairCursor, gutter, drawSelection, dropCursor, highlightActiveLine, highlightActiveLineGutter, highlightSpecialChars,
  highlightTrailingWhitespace, highlightWhitespace, keymap, lineNumbers, rectangularSelection,
} from "@codemirror/view";
import { tags as t } from "@lezer/highlight";
import { pluginSnippets } from "./plugins-editor";
import { setting } from "./settings";

export const settingsPart = new Compartment();
export const indentPart = new Compartment();
export const numbersPart = new Compartment();
export const languagePart = new Compartment();
export const diffPart = new Compartment();
export { languages };

// MARK: changes against HEAD

class Mark extends GutterMarker {
  elementClass: string;
  constructor(kind: "added" | "changed" | "removed") {
    super();
    this.elementClass = `code-git-${kind}`;
  }
}
const marks = { added: new Mark("added"), changed: new Mark("changed"), removed: new Mark("removed") };
const setMarks = StateEffect.define<RangeSet<GutterMarker>>();
const marksField = StateField.define<RangeSet<GutterMarker>>({
  create: () => RangeSet.empty,
  update: (set, tr) => tr.effects.find((e) => e.is(setMarks))?.value ?? set.map(tr.changes),
});
const changeGutter = [marksField, gutter({ class: "code-git", markers: (view) => view.state.field(marksField) })];

const lines = (text: string) => Text.of(text.split("\n").map((l) => l.replace(/\r$/, "")));

/** The gutter's marks for the text against HEAD's, and the line each change starts on. */
export function changeMarks(state: EditorState, head: string | null) {
  const found: { from: number; mark: GutterMarker }[] = [];
  const starts: number[] = [];
  if (head !== null) {
    const now = lines(state.doc.toString());
    for (const c of Chunk.build(lines(head), now)) {
      const first = now.lineAt(Math.min(c.fromB, now.length)).number;
      const last = c.fromB === c.toB ? first : now.lineAt(Math.min(c.toB - 1, now.length)).number;
      const mark = c.fromB === c.toB ? marks.removed : c.fromA === c.toA ? marks.added : marks.changed;
      starts.push(first);
      for (let n = first; n <= last; n++) found.push({ from: state.doc.line(n).from, mark });
    }
  }
  return { effects: setMarks.of(RangeSet.of(found.map((f) => f.mark.range(f.from)))), starts };
}

/** HEAD's lines shown inside the text. */
export const compare = (head: string) => unifiedMergeView({ original: lines(head), mergeControls: false });

const colors = HighlightStyle.define([
  { tag: [t.keyword, t.operatorKeyword, t.modifier], color: "var(--code-keyword)" },
  { tag: [t.string, t.special(t.string), t.regexp], color: "var(--code-string)" },
  { tag: [t.number, t.bool, t.null, t.atom], color: "var(--code-number)" },
  { tag: [t.comment, t.meta], color: "var(--secondary)", fontStyle: "italic" },
  { tag: [t.typeName, t.className, t.namespace, t.tagName], color: "var(--code-type)" },
  { tag: [t.function(t.variableName), t.function(t.propertyName), t.labelName], color: "var(--code-function)" },
  { tag: [t.propertyName, t.attributeName], color: "var(--code-property)" },
  { tag: t.heading, fontWeight: "bold" },
  { tag: t.emphasis, fontStyle: "italic" },
  { tag: t.strong, fontWeight: "bold" },
  { tag: t.link, textDecoration: "underline" },
  { tag: t.invalid, color: "var(--error)" },
]);

export const hiddenFolders = () => setting<string[]>("editor.hiddenFolders", [".git"]);
export const maxBytes = () => setting("editor.maxFileSizeMB", 2) * 1_000_000;

/** What follows the settings and can change while a file is open. */
export function fromSettings(): Extension {
  const family = setting("editor.fontFamily", "").trim();
  const whitespace = setting<string>("editor.renderWhitespace", "selection");
  return [
    EditorView.theme({
      "&": { fontSize: `${setting("editor.fontSize", 12.5)}pt` },
      ".cm-scroller": {
        fontFamily: family || 'ui-monospace, "Cascadia Mono", Consolas, Menlo, monospace',
        lineHeight: String(setting("editor.lineHeight", 1.6)),
        fontVariantLigatures: setting("editor.ligatures", false) ? "normal" : "none",
      },
    }),
    setting("editor.wordWrap", false) ? EditorView.lineWrapping : [],
    whitespace === "all" ? highlightWhitespace() : whitespace === "trailing" ? highlightTrailingWhitespace() : [],
  ];
}

export function numbers(state: EditorState): Extension {
  const kind = setting<string>("editor.lineNumbers", "on");
  if (kind === "off") return [];
  if (kind !== "relative") return lineNumbers();
  const at = state.doc.lineAt(state.selection.main.head).number;
  return lineNumbers({ formatNumber: (n) => String(n === at ? n : Math.abs(n - at)) });
}

/** The tabs or spaces to type: the file's own when detection is on and it has some, else the settings'. */
export function indentation(text: string): { spaces: boolean; size: number } {
  const own = { spaces: setting("editor.insertSpaces", true), size: setting("editor.tabSize", 4) };
  if (!setting("editor.detectIndentation", true)) return own;
  let tabs = 0, spaced = 0, last = 0;
  const steps = new Map<number, number>();
  for (const line of text.split("\n", 2000)) {
    if (!line.trim()) continue;
    if (line[0] === "\t") { tabs++; continue; }
    const n = line.length - line.replace(/^ +/, "").length;
    if (n) spaced++;
    const step = n - last;
    if (step > 1 && step <= 8) steps.set(step, (steps.get(step) ?? 0) + 1);
    last = n;
  }
  if (tabs > spaced) return { spaces: false, size: own.size };
  const size = [...steps].sort((a, b) => b[1] - a[1])[0]?.[0];
  return size ? { spaces: true, size } : own;
}

export const indent = (i: { spaces: boolean; size: number }) => [
  EditorState.tabSize.of(i.size),
  indentUnit.of(i.spaces ? " ".repeat(i.size) : "\t"),
];

/** A state for a file's text. Its line ending is kept: CRLF only when every line ends so, else a CR stays in its line. */
export function newState(text: string, i: { spaces: boolean; size: number }, more: Extension): EditorState {
  const crlf = text.includes("\r\n") && !/(^|[^\r])\n/.test(text);
  const base = EditorState.create({ doc: "", extensions: EditorState.lineSeparator.of(crlf ? "\r\n" : "\n") });
  return EditorState.create({
    doc: text,
    extensions: [
      EditorState.lineSeparator.of(base.lineBreak),
      // Pasted and dropped text takes the file's line ending.
      EditorView.clipboardInputFilter.of((s, state) => s.replace(/\r\n?|\n/g, state.lineBreak)),
      numbersPart.of([]),
      changeGutter, diffPart.of([]), highlightActiveLineGutter(), highlightSpecialChars(), history(), foldGutter(), drawSelection(), dropCursor(),
      EditorState.allowMultipleSelections.of(true), indentOnInput(), syntaxHighlighting(colors), bracketMatching(),
      closeBrackets(), autocompletion(), EditorState.languageData.of(() => [{ autocomplete: completeAnyWord }, { autocomplete: pluginSnippets }]),
      rectangularSelection(), crosshairCursor(), highlightActiveLine(), highlightSelectionMatches(), search({ top: true }),
      EditorView.contentAttributes.of({ "aria-label": "File text" }),
      keymap.of([
        // Ctrl+G is Go to Line here, as in the Mac app.
        ...closeBracketsKeymap, ...defaultKeymap, ...searchKeymap.filter((k) => k.key !== "Mod-g"), ...historyKeymap,
        ...foldKeymap, ...completionKeymap, indentWithTab,
      ]),
      indentPart.of(indent(i)),
      settingsPart.of(fromSettings()),
      languagePart.of([]),
      more,
    ],
  });
}

export const languageOf = (name: string) => LanguageDescription.matchFilename(languages, name);

/** What saving does to the text first, as one step that undo takes back. */
export function tidy(state: EditorState) {
  const trim = setting("editor.trimTrailingWhitespace", false);
  const changes: { from: number; to?: number; insert?: string }[] = [];
  if (trim) {
    for (let n = 1; n <= state.doc.lines; n++) {
      const line = state.doc.line(n);
      const found = /[ \t]+(?=\r?$)/.exec(line.text);
      if (found) changes.push({ from: line.from + found.index, to: line.from + found.index + found[0].length });
    }
  }
  const last = state.doc.line(state.doc.lines);
  if (setting("editor.insertFinalNewline", false) && (trim ? last.text.trim() : last.text)) {
    changes.push({ from: state.doc.length, insert: state.lineBreak });
  }
  return changes;
}
