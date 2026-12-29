import assert from "node:assert/strict";
import { test } from "node:test";

import {
  escapeLikePattern,
  postgrestLikePattern,
} from "../lib/search/postgrest-like";

test("quotes PostgREST filter values containing grammar delimiters", () => {
  assert.equal(
    postgrestLikePattern("jay,role.eq.admin"),
    "\"%jay,role.eq.admin%\"",
  );
  assert.equal(
    postgrestLikePattern("name),username.eq.anything"),
    "\"%name),username.eq.anything%\"",
  );
});

test("escapes quotes and backslashes inside PostgREST values", () => {
  assert.equal(
    postgrestLikePattern('jay"\\test'),
    "\"%jay\\\"\\\\test%\"",
  );
});

test("treats user-supplied LIKE wildcards as literal characters", () => {
  assert.equal(
    postgrestLikePattern("100%_real", "prefix"),
    "\"100\\%\\_real%\"",
  );
  assert.equal(
    escapeLikePattern("100%_real\\path"),
    "100\\%\\_real\\\\path",
  );
});
