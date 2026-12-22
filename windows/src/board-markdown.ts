/** A description drawn as DOM nodes (Tasks/TaskMarkdown.swift): nothing in the text is ever read as HTML. */
import { element, fail } from "./ui";
import { invoke } from "@tauri-apps/api/core";

// Code, links, bare addresses, bold, strikethrough, italic: in that order.
const inline = /(`[^`]+`)|\[([^\]]+)\]\(([^)\s]+)\)|(https?:\/\/[^\s<>)\]]+)|\*\*(.+?)\*\*|~~(.+?)~~|(?<![\w*])\*([^*\s][^*]*)\*|(?<!\w)_([^_]+)_(?!\w)/;

function link(text: string, url: string): Node {
  if (!/^https?:\/\//i.test(url)) return document.createTextNode(text);
  const a = element("a", text);
  a.href = url;
  a.title = url;
  a.onclick = (e) => {
    e.preventDefault();
    invoke("open_url", { url }).catch(fail);
  };
  a.onauxclick = (e) => e.preventDefault();
  return a;
}

function spans(into: HTMLElement, text: string) {
  for (let m; (m = inline.exec(text)); text = text.slice(m.index + m[0].length)) {
    into.append(text.slice(0, m.index));
    const [, code, label, url, bare, bold, strike, star, under] = m;
    if (code) into.append(element("code", code.slice(1, -1)));
    else if (label) into.append(link(label, url));
    else if (bare) into.append(link(bare, bare));
    else {
      const e = element(bold ? "strong" : strike ? "s" : "em");
      spans(e, bold ?? strike ?? star ?? under);
      into.append(e);
    }
  }
  into.append(text);
  return into;
}

/** Blocks by line: fences, headings, list items (indented ones nested), quotes, paragraphs. */
export function markdown(text: string): HTMLElement {
  const out = element("div", "", "tsk-md");
  let block: HTMLElement | null = null;
  let code: string[] | null = null;
  const add = (tag: "p" | "ul" | "ol" | "blockquote", line: string) => {
    if (block?.tagName.toLowerCase() !== tag) out.append((block = element(tag)));
    else block.append("\n");
    spans(block, line);
  };
  for (const line of text.replace(/\r\n/g, "\n").split("\n")) {
    const bare = line.trimStart();
    if (code) {
      if (bare.startsWith("```")) {
        out.append(element("pre", code.join("\n")));
        code = null;
      } else code.push(line);
      continue;
    }
    const heading = /^(#{1,6}) +(.*)/.exec(line);
    const item = /^(\s*)(?:[-*]|(\d{1,3})\.) +(.*)/.exec(line);
    if (bare.startsWith("```") && !bare.slice(3).includes("`")) {
      code = [];
      block = null;
    } else if (!bare) block = null;
    else if (heading) {
      out.append(spans(element(heading[1].length === 1 ? "h3" : "h4"), heading[2]));
      block = null;
    } else if (line === ">" || line.startsWith("> ")) add("blockquote", line.slice(2));
    else if (item) {
      const tag = item[2] ? "ol" : "ul";
      let list = block as HTMLElement | null;
      if (!list || !["UL", "OL"].includes(list.tagName) || (!item[1] && list.tagName.toLowerCase() !== tag)) {
        out.append((list = block = element(tag)));
        if (item[2]) (list as HTMLOListElement).start = Number(item[2]);
      }
      const li = spans(element("li"), item[3]);
      if (item[1]) li.style.marginLeft = `${Math.min(Math.ceil(item[1].replace(/\t/g, "    ").length / 2), 6) * 8}px`;
      list.append(li);
    } else if (bare !== line && block?.lastElementChild?.tagName === "LI") spans(block.lastElementChild as HTMLElement, ` ${bare}`);
    else add("p", line);
  }
  if (code) out.append(element("pre", code.join("\n")));
  return out;
}
