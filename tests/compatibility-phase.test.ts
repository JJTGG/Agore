import assert from "node:assert/strict";
import test from "node:test";
import { parseContractPhase } from "../lib/compatibility/contract-phase";

test("select only explicitly recognized stable phases", () => {
  assert.equal(parseContractPhase("legacy"), "legacy");
  assert.equal(parseContractPhase("v1"), "v1");
});

test("unknown, transitional or malformed phases never dispatch legacy", () => {
  for (const value of [undefined, null, true, 0, "transition", "LEGACY", "", ["legacy"], { phase: "legacy" }]) {
    assert.equal(parseContractPhase(value), "transition");
  }
});
