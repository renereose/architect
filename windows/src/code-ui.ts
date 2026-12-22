/** The Code tab's small dialogs and its context menu. */
import { button, element } from "./ui";

function dialog(title: string, ...content: (Node | string)[]) {
  const d = element("dialog", "", "code-dialog");
  d.setAttribute("aria-label", title);
  d.append(element("h3", title), ...content);
  d.addEventListener("close", () => d.remove());
  document.body.append(d);
  d.showModal();
  return d;
}

/** A question with more than two answers. Gives the label chosen, or null for Escape. The first is the default. */
export function choose(title: string, text: string, labels: string[]): Promise<string | null> {
  return new Promise((done) => {
    const row = element("div", "", "code-actions");
    const d = dialog(title, element("p", text), row);
    let answer: string | null = null;
    row.append(...labels.map((l, i) => button(l, () => ((answer = l), d.close()), i ? "" : "primary")));
    d.addEventListener("close", () => done(answer));
    row.querySelector("button")!.focus();
  });
}

/** Asks for a text until `attempt` has nothing to say against it (it throws what is wrong). */
export function askText(title: string, info: string, ok: string, value: string, select: number, attempt: (value: string) => unknown) {
  const input = element("input");
  input.value = value;
  input.setAttribute("aria-label", title);
  input.spellcheck = false;
  const form = element("form");
  const wrong = element("p", info, "code-note");
  const row = element("div", "", "code-actions");
  const go = element("button", ok, "primary");
  row.append(button("Cancel", () => d.close()), go);
  form.append(input, wrong, row);
  const d = dialog(title, form);
  form.onsubmit = async (e) => {
    e.preventDefault();
    try {
      await attempt(input.value.trim());
      d.close();
    } catch (error) {
      wrong.textContent = String(error instanceof Error ? error.message : error);
      wrong.classList.add("code-error");
    }
  };
  input.focus();
  if (select) input.setSelectionRange(0, select);
  else input.setSelectionRange(value.length, value.length);
}

/** A menu at a point, or under `at` when opened from the keyboard. Arrows move, Escape closes. */
export function popup(event: MouseEvent, items: ([string, () => unknown] | null)[]) {
  event.preventDefault();
  event.stopPropagation();
  document.querySelector(".code-popup")?.remove();
  const from = document.activeElement as HTMLElement | null;
  const menu = element("div", "", "code-popup");
  menu.setAttribute("role", "menu");
  const close = (back = true) => {
    removeEventListener("pointerdown", outside, true);
    menu.remove();
    if (back) from?.focus();
  };
  const outside = (e: Event) => menu.contains(e.target as Node) || close(false);
  for (const item of items) {
    if (!item) { menu.append(element("hr")); continue; }
    const b = button(item[0], () => (close(), item[1]()));
    b.setAttribute("role", "menuitem");
    menu.append(b);
  }
  menu.onkeydown = (e) => {
    const all = [...menu.querySelectorAll("button")];
    const i = all.indexOf(document.activeElement as HTMLButtonElement);
    if (e.key === "Escape" || e.key === "Tab") close();
    else if (e.key === "ArrowDown") all[(i + 1) % all.length].focus();
    else if (e.key === "ArrowUp") all[(i - 1 + all.length) % all.length].focus();
    else return;
    e.preventDefault();
    e.stopPropagation();
  };
  document.body.append(menu);
  const box = (event.target as Element).getBoundingClientRect();
  const x = event.clientX || box.left, y = event.clientY || box.bottom;
  menu.style.left = `${Math.min(x, innerWidth - menu.offsetWidth - 4)}px`;
  menu.style.top = `${Math.min(y, innerHeight - menu.offsetHeight - 4)}px`;
  addEventListener("pointerdown", outside, true);
  menu.querySelector("button")!.focus();
}
