/** Settings › Remote access: pairs Macs with this PC, and what keeps it reachable. */
import { invoke } from "@tauri-apps/api/core";
import { type Access, accessText, chooseAccess } from "./remote-access";
import { setSetting, setting } from "./settings";
import { button, confirm, element, run } from "./ui";

interface State {
  paired: { id: string; name: string; connected: boolean; folders: Access }[];
  offer: { state: "open"; number: string; code: string; seconds: number; tries: number } | { state: "paired"; name: string } | { state: "tries" } | { state: "late" } | null;
  error: string | null;
}

export const remoteState = () => invoke<State>("remote_state");

/** What the next Mac that pairs may use. */
let next: Access = null;

const said: Record<string, string> = {
  tries: "That was three wrong numbers, so pairing was stopped. Start it again for a new one.",
  late: "The two minutes are over. Start it again for a new number.",
};

function toggle(key: string, title: string, help: string) {
  const label = element("label", "", "setting"), text = element("div"), box = element("input");
  box.type = "checkbox";
  box.checked = setting(key, true);
  box.onchange = async () => {
    await setSetting(key, box.checked ? null : false);
    await run("remote_apply");
  };
  text.append(element("strong", title), element("small", help));
  label.append(text, box);
  return label;
}

export function remoteSection(host: HTMLElement) {
  const intro = element("p", "Use this PC from Architect on your Mac: its projects, terminals and web servers. The connection goes from one to the other, encrypted, without an account.", "fact");
  const offer = element("div", "", "remote-offer"), list = element("div", "", "remote-macs");
  host.append(intro, offer, element("h3", "Paired Macs"), list,
    element("p", "A Mac that may use everything can do all that your Windows account can. For someone else's Mac, choose Only some folders.", "fact"),
    toggle("remote.startAtSignIn", "Start when I sign in", "Only the icon next to the clock shows. After a restart the PC can be reached once you have signed in."),
    toggle("remote.keepAwake", "Keep this PC awake", "The screen may turn off, but the PC does not go to sleep, so your Mac can reach it. Only while a Mac is paired."));
  const start = async () => ((await run("remote_pair", { folders: next })), draw());
  const stop = async () => ((await run("remote_stop_pairing")), draw());
  let drawn = "";

  async function draw() {
    const s = await remoteState().catch(() => null);
    if (!s || !host.isConnected) return;
    const o = s.offer;
    const now = JSON.stringify(s);
    if (now === drawn) return;
    drawn = now;
    if (o?.state === "open") {
      const number = element("output", `${o.number.slice(0, 3)} ${o.number.slice(3)}`);
      number.setAttribute("aria-label", `The number is ${[...o.number].join(" ")}`);
      const time = `${Math.floor(o.seconds / 60)}:${String(o.seconds % 60).padStart(2, "0")}`;
      const left = o.tries < 3 ? ` A wrong number was typed; this is a new one, ${o.tries} left.` : "";
      const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
      const copy = button("Copy a long code instead", () => navigator.clipboard.writeText(o.code)), cancel = button("Cancel", stop);
      [copy.dataset.key, cancel.dataset.key] = ["remote-copy", "remote-cancel"];
      const row = element("div", "", "row");
      row.append(cancel, copy);
      const may = element("p", `It may use: ${accessText(next)}.`);
      offer.replaceChildren(element("p", `On your Mac, choose Pair Another Computer and type this number. ${time} left.${left}`), number, may, row,
        element("small", "The long code is for a Mac on another network. Send it only to the person who pairs: whoever has it within these two minutes gets in."));
      if (focused) offer.querySelector<HTMLElement>(`[data-key="${focused}"]`)?.focus();
    } else {
      const text = o?.state === "paired" ? `Paired with ${o.name}. It connects by itself from now on.` : o ? said[o.state] : s.error;
      const go = button("Start pairing", start, "primary");
      go.dataset.key = "remote-start";
      const access = button("Change…", () => chooseAccess("the next Mac", next, "Save", async (a) => {
        await invoke("remote_check_access", { folders: a });
        next = a;
        drawn = "";
        await draw();
      }));
      access.dataset.key = "remote-next";
      access.setAttribute("aria-label", "Change what the next Mac may use");
      const row = element("div", "", "row");
      row.append(go, element("span", `The next Mac may use: ${accessText(next)}`, "fact"), access);
      offer.replaceChildren(...(text ? [element("p", text)] : []), row);
      if (o?.state === "paired") await invoke("remote_apply");
    }
    list.replaceChildren(
      ...s.paired.map((p) => {
        const row = element("div", "", "row");
        const remove = button("Remove…", async () => {
          if (!(await confirm(`Remove ${p.name}?`, "It can't connect any more, and is cut off now if it is connected.", "Remove"))) return;
          await run("remote_remove", { id: p.id });
          draw();
        });
        remove.setAttribute("aria-label", `Remove ${p.name}`);
        const access = button("Access…", () => chooseAccess(p.name, p.folders, "Save", async (folders) => (await invoke("remote_access", { id: p.id, folders }), draw())));
        access.setAttribute("aria-label", `Change what ${p.name} may use`);
        row.append(element("strong", p.name), element("small", `${accessText(p.folders)} · ${p.connected ? "Connected" : "Not connected"}`), element("span", "", "space"), access, remove);
        return row;
      }),
    );
    if (!s.paired.length) list.append(element("p", "None yet.", "fact"));
  }
  void draw();
  let seen = true;
  const timer = setInterval(() => {
    const visible = host.isConnected && !!host.offsetParent; // the closed dialog keeps its page
    if (visible) void draw();
    else if (seen) void leave();
    seen = visible;
    if (!host.isConnected) clearInterval(timer);
  }, 1000);
  // A number nobody looks at is not left open.
  const leave = async () => {
    if ((await remoteState().catch(() => null))?.offer) await invoke("remote_stop_pairing").catch(() => {});
  };
}
