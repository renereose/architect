import type { View } from "./app";
import { element } from "./ui";

export const code: View = {
  show(_p, host) {
    if (!host.firstChild) host.append(element("p", "Not built yet."));
  },
};

/** Opens a file, given by its path in the project's folder. */
export function openFile(_project: string, _path: string, _line?: number) {}
