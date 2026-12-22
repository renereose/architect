import type { View } from "./app";
import { element } from "./ui";

export const storage: View = {
  show(_p, host) {
    if (!host.firstChild) host.append(element("p", "Not built yet."));
  },
};
