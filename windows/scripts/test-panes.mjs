// node --experimental-strip-types scripts/test-panes.mjs
import assert from "node:assert/strict";
import * as p from "../src/panes-layout.ts";

let t = p.split(null, undefined, "a", "right");
t = p.split(t, "a", "b", "right");
t = p.split(t, "b", "c", "bottom");
assert.deepEqual(p.ids(t), ["a", "b", "c"]);
assert.equal(t.children.length, 2);
assert.equal(p.neighbour(t, "a", "right"), "b");
assert.equal(p.neighbour(t, "c", "left"), "a");
assert.equal(p.neighbour(t, "c", "top"), "b");
assert.equal(p.neighbour(t, "a", "left"), undefined);
assert.equal(p.next(t, "c", 1), "a");
assert.equal(p.next(t, "a", -1), "c");

// a split the same way joins the row
assert.equal(p.split(t, "a", "d", "left").children.length, 3);
// tabs, and the pane that goes with its last one
const tabbed = p.addTab(t, "b", "d");
assert.deepEqual(p.leafOf(tabbed, "d").tabs, ["b", "d"]);
assert.equal(p.leafOf(p.without(tabbed, "d"), "b").active, "b");
assert.deepEqual(p.without(p.without(t, "b"), "c"), { tabs: ["a"], active: "a", share: 1 });
assert.equal(p.without(p.leaf("a"), "a"), null);
// moving: among tabs, onto an edge, and onto itself
assert.deepEqual(p.leafOf(p.move(t, "c", "a"), "a").tabs, ["a", "c"]);
assert.equal(p.neighbour(p.move(t, "c", "a", "left"), "c", "right"), "a");
assert.equal(p.move(t, "a", "a", "left"), t);
assert.deepEqual(p.ids(p.move(tabbed, "d", "d", "right")), ["a", "b", "d", "c"]);
// closing a pane keeps its terminals
assert.deepEqual(p.leafOf(p.closePane(t, "c"), "c").tabs, ["b", "c"]);
assert.deepEqual(p.ids(p.closePane(t, "a")), ["b", "a", "c"]);
// sizes
const { panes, gaps } = p.layout(p.resize(t, [], 0, 0.25));
assert.equal(panes[0].rect.w, 0.25);
assert.equal(gaps.length, 2);
assert.deepEqual(gaps[1].path, [1]);
assert.equal(p.layout(p.equalize(p.resize(t, [1], 0, 0.9))).panes[1].rect.h, 0.5);
// restoring
assert.deepEqual(p.ids(p.prune(tabbed, new Set(["a", "d"]))), ["a", "d"]);
assert.deepEqual(p.parse(JSON.parse(JSON.stringify(tabbed))), tabbed);
for (const bad of [null, {}, { share: 1 }, { share: 1, tabs: [], active: "a" }, { share: 1, row: true, children: [p.leaf("a")] }]) {
  assert.equal(p.parse(bad), null);
}
console.log("panes ok");
