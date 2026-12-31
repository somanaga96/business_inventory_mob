const { test } = require("node:test");
const assert = require("node:assert/strict");
const { journalId, journalEntry } = require("./journal");
test("retry identity is stable and distinct", () => {
  assert.equal(journalId("event/a"), journalId("event/a"));
  assert.notEqual(journalId("event/a"), journalId("event/b"));
});
test("create and edit invalidate; deletion records tombstone", () => {
  assert.deepEqual(journalEntry("transactions", "a", true), {collection:"transactions",documentId:"a",deleted:false});
  assert.deepEqual(journalEntry("transactions", "a", false), {collection:"transactions",documentId:"a",deleted:true});
});
test("reject invalid events", () => {
  assert.throws(() => journalId(""));
  assert.throws(() => journalEntry("transactions", "", true));
});
