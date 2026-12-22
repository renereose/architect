/** The board's small menus, its questions and its toast. They hang off the body, so a redraw leaves them alone. */
import { button, element } from "./ui";

export interface Item {
  title: string;
  detail?: string;
  checked?: boolean;
  /** Stays open after it runs: a label toggled, a filter value, or an entry that opens another menu. */
  keepsOpen?: boolean;
  /** Made from what is typed, so it shows whatever the title. */
  always?: boolean;
  run(): unknown;
}

let open: HTMLDialogElement | null = null;

export const closeMenu = () => open?.close();

/** Type to filter, arrows to move, Enter to pick, Escape to close. `items` is asked again after each pick. */
export function quickMenu(title: string, items: (typed: string) => Item[], at?: { x: number; y: number }) {
  closeMenu();
  const back = document.activeElement as HTMLElement | null;
  const dialog = element("dialog", "", "tsk-menu");
  const input = element("input");
  input.placeholder = "Type to filter…";
  input.setAttribute("aria-label", title);
  const list = element("div", "", "tsk-menu-list");
  list.setAttribute("role", "listbox");
  let picked = 0;
  let shown: Item[] = [];
  const choose = async (item: Item) => {
    if (!item.keepsOpen) dialog.close();
    await item.run();
    if (dialog.open) draw();
  };
  const draw = () => {
    const q = input.value.trim().toLowerCase();
    shown = items(input.value.trim()).filter((i) => i.always || !q || i.title.toLowerCase().includes(q));
    picked = Math.max(0, Math.min(picked, shown.length - 1));
    list.replaceChildren(...shown.map((item, i) => {
      const b = button("", () => choose(item));
      b.tabIndex = -1;
      b.setAttribute("role", "option");
      b.setAttribute("aria-selected", String(i === picked));
      if (item.checked) b.setAttribute("aria-checked", "true");
      b.append(element("span", item.checked ? "✓" : "", "check"), element("span", item.title, "what"), element("small", item.detail ?? ""));
      return b;
    }));
    if (!shown.length) list.append(element("p", "Nothing matches.", "fact"));
    list.children[picked]?.scrollIntoView({ block: "nearest" });
  };
  input.oninput = () => ((picked = 0), draw());
  input.onkeydown = (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      picked += e.key === "ArrowDown" ? 1 : -1;
      draw();
    } else if (e.key === "Enter" && !e.isComposing) {
      e.preventDefault();
      if (shown[picked]) choose(shown[picked]);
    }
  };
  dialog.onclick = (e) => e.target === dialog && dialog.close();
  dialog.onclose = () => {
    dialog.remove();
    if (open === dialog) open = null;
    // The board may have been drawn again since: then the same card by its key.
    if (document.activeElement === document.body) {
      (back?.isConnected ? back : document.querySelector<HTMLElement>(`[data-key="${back?.dataset.key}"]`))?.focus();
    }
  };
  dialog.append(element("small", title), input, list);
  document.body.append((open = dialog));
  dialog.showModal();
  if (at) Object.assign(dialog.style, { margin: "0", left: `${Math.min(at.x, innerWidth - 370)}px`, top: `${Math.min(at.y, innerHeight - 380)}px` });
  draw();
  input.focus();
}

/** A question with more than yes and no, or with a line of text. Gives the button's label and the text; null if closed. */
export function question(title: string, text: string, buttons: string[], typed?: string): Promise<{ button: string; text: string } | null> {
  const dialog = element("dialog", "", "tsk-ask");
  const form = element("form");
  form.method = "dialog";
  const input = element("input");
  input.value = typed ?? "";
  input.setAttribute("aria-label", title);
  const menu = element("menu");
  // The first button is the one Enter presses, so it is drawn last.
  menu.append(...buttons.map((label, i) => {
    const b = element("button", label, i ? "" : "primary");
    b.value = label;
    return b;
  }).reverse());
  const cancel = button("Cancel", () => dialog.close());
  menu.prepend(cancel);
  form.append(element("h2", title), element("p", text), ...(typed === undefined ? [] : [input]), menu);
  input.onkeydown = (e) => {
    if (e.key === "Enter" && !e.isComposing) {
      e.preventDefault();
      dialog.close(buttons[0]);
    }
  };
  dialog.append(form);
  document.body.append(dialog);
  dialog.showModal();
  return new Promise((done) => {
    dialog.onclose = () => {
      dialog.remove();
      done(dialog.returnValue ? { button: dialog.returnValue, text: input.value } : null);
    };
  });
}

let timer = 0;
export function toast(text: string, undo?: () => unknown) {
  document.querySelector(".tsk-toast")?.remove();
  const box = element("div", "", "tsk-toast");
  box.setAttribute("role", "status");
  box.append(element("span", text));
  if (undo) box.append(button("Undo", () => (box.remove(), undo())));
  document.body.append(box);
  clearTimeout(timer);
  timer = window.setTimeout(() => box.remove(), 10_000);
}
