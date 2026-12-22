/** The languages and snippets of plugins, for the editor. No page in here: scripts/test.mjs runs `tokenizer` in Node. */
import { type CompletionContext, type CompletionResult, snippetCompletion } from "@codemirror/autocomplete";
import { LanguageDescription, LanguageSupport, StreamLanguage, type StringStream, language } from "@codemirror/language";
import { languages } from "@codemirror/language-data";

export interface PluginLanguage {
  id: string;
  extensions?: string[];
  filenames?: string[];
  aliases?: string[];
  configuration?: { comments?: { lineComment?: string; blockComment?: [string, string] }; autoClosingPairs?: { open?: string }[] };
  monarch?: Record<string, unknown> & { tokenizer: Record<string, unknown[]> };
}
export type Snippets = Record<string, { name: string; prefix: string; body: string; description: string }[]>;

/** Monaco's token classes by their first word, as CodeMirror's. */
const names: Record<string, string> = {
  comment: "comment", keyword: "keyword", string: "string", number: "number", regexp: "regexp", type: "typeName", tag: "tagName", attribute: "attributeName",
  variable: "variableName", identifier: "variableName", constant: "atom", operator: "operator", operators: "operator", annotation: "meta", metatag: "meta",
  namespace: "namespace", key: "propertyName", invalid: "invalid", predefined: "keyword",
};
interface State {
  stack: string[];
  /** The rest of a match whose groups have classes of their own. */
  queue: { length: number; name: string | null }[];
}
type Rule = { match: RegExp; action: unknown };

/**
 * A Monarch tokenizer as CodeMirror runs one: rules with a class, classes by group, `next`, `cases`, `include` and
 * `@name` in patterns. ponytail: embedded languages and brackets are not read; their text stays plain.
 */
export function tokenizer(m: NonNullable<PluginLanguage["monarch"]>) {
  const flags = m.ignoreCase ? "yi" : "y";
  const source = (re: unknown): string => String(re).replace(/@(\w+)/g, (whole, name) => (typeof m[name] === "string" ? `(?:${source(m[name])})` : whole));
  const states = new Map<string, Rule[]>();
  const rules = (name: string, seen: string[] = []): Rule[] => {
    const list = Object.hasOwn(m.tokenizer, name) && Array.isArray(m.tokenizer[name]) ? m.tokenizer[name] : [];
    return list.flatMap((r: any): Rule[] => {
      if (r?.include) {
        const from = String(r.include).replace("@", "");
        return seen.includes(from) ? [] : rules(from, [...seen, from]);
      }
      const [regex, action, next] = Array.isArray(r) ? r : [r?.regex, r?.action];
      return [{ match: new RegExp(source(regex), flags), action: next ? { token: action, next } : action }];
    });
  };
  for (const name of Object.keys(m.tokenizer)) states.set(name, rules(name));
  const first = typeof m.start === "string" ? m.start : Object.keys(m.tokenizer)[0];

  const className = (token: unknown) => names[String(token ?? "").split(".")[0]] ?? null;
  /** The action that counts for a text, out of its `cases`. */
  const pick = (action: any, text: string): any => {
    if (!action?.cases) return action;
    for (const [key, then] of Object.entries(action.cases)) {
      const list = key.startsWith("@") ? m[key.slice(1)] : null;
      if (key === "@default" || (Array.isArray(list) ? list.includes(text) : key === text)) return pick(then, text);
    }
  };
  const go = (state: State, next: unknown) => {
    if (typeof next !== "string") return;
    const to = next.replace("@", "");
    if (to === "pop") state.stack.length > 1 && state.stack.pop();
    else if (to === "popall") state.stack.length = 1;
    else if (to === "push") state.stack.push(state.stack.at(-1)!);
    else if (states.has(to)) state.stack.push(to);
    if (state.stack.length > 100) state.stack.splice(1, 1);
  };

  return {
    startState: (): State => ({ stack: [first], queue: [] }),
    copyState: (s: State): State => ({ stack: [...s.stack], queue: [...s.queue] }),
    token(stream: Pick<StringStream, "string" | "pos" | "next">, state: State): string | null {
      const waiting = state.queue.shift();
      if (waiting) {
        stream.pos += waiting.length;
        return waiting.name;
      }
      for (let turns = 0; turns < 10; turns++) {
        const before = state.stack.join();
        let hit = false;
        for (const { match, action } of states.get(state.stack.at(-1)!) ?? []) {
          match.lastIndex = stream.pos;
          const found = match.exec(stream.string);
          if (!found) continue;
          const [text, ...groups] = found;
          const parts = Array.isArray(action) && groups.join("") === text ? action : null;
          const chosen = pick(parts ? null : Array.isArray(action) ? action[0] : action, text);
          go(state, chosen?.next);
          if (parts) {
            state.queue = groups.map((g, i) => {
              const a = pick(parts[i], g ?? "");
              go(state, a?.next);
              return { length: (g ?? "").length, name: className(a?.token ?? a) };
            }).filter((q) => q.length);
          } else if (text) state.queue = [{ length: text.length, name: className(chosen?.token ?? chosen) }];
          hit = !!text || state.stack.join() !== before;
          if (hit) break;
        }
        if (!hit) break;
        const now = state.queue.shift();
        if (!now) continue; // it matched nothing, but went to another state
        stream.pos += now.length;
        return now.name;
      }
      stream.next();
      return null;
    },
  };
}

let mine: LanguageDescription[] = [];
let snippets: Snippets[] = [];

/** Puts the languages of the plugins that are on first in the list, and gives what was wrong by plugin. */
export function plugEditor(plugins: { id: string; languages: PluginLanguage[]; snippets: Snippets }[]): Record<string, string[]> {
  const wrong: Record<string, string[]> = {};
  for (const old of mine) languages.splice(languages.indexOf(old), 1);
  mine = plugins.flatMap((p) => p.languages.flatMap((l) => {
    try {
      const comments = l.configuration?.comments;
      const block = comments?.blockComment;
      const made = StreamLanguage.define({
        name: l.id,
        ...(l.monarch ? tokenizer(l.monarch) : { token: (s: StringStream) => (s.skipToEnd(), null) }),
        languageData: {
          commentTokens: { line: comments?.lineComment, block: Array.isArray(block) ? { open: block[0], close: block[1] } : undefined },
          closeBrackets: { brackets: (l.configuration?.autoClosingPairs ?? []).map((x) => x?.open).filter((x) => typeof x === "string") },
        },
      });
      const names = (l.filenames ?? []).map((f) => f.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      return [LanguageDescription.of({
        name: l.aliases?.[0] ?? l.id, alias: [l.id, ...(l.aliases ?? [])], extensions: (l.extensions ?? []).map((e) => e.replace(/^\./, "")),
        filename: names.length ? new RegExp(`^(?:${names.join("|")})$`, "i") : undefined, support: new LanguageSupport(made),
      })];
    } catch (e) {
      (wrong[p.id] ??= []).push(`The language ${l.id} cannot be used: ${(e as Error).message}`);
      return [];
    }
  }));
  languages.unshift(...mine);
  snippets = plugins.map((p) => p.snippets);
  return wrong;
}

/** Offers the snippets of the file's language. */
export function pluginSnippets(context: CompletionContext): CompletionResult | null {
  const name = context.state.facet(language)?.name;
  const found = snippets.flatMap((s) => (name && Object.hasOwn(s, name) ? s[name] : []));
  const word = context.matchBefore(/[\w-]+/);
  if (!found.length || (!word && !context.explicit)) return null;
  return {
    from: word?.from ?? context.pos,
    // "$1" and the last stop "$0" are written "${1}" and "${}" here.
    options: found.map((s) => snippetCompletion(s.body.replace(/\$(\d+)/g, "${$1}").replace(/\$\{0\}/g, "${}"), { label: s.prefix, detail: s.name, info: s.description || undefined, type: "text" })),
  };
}
