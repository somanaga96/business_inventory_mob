const { createHash } = require("node:crypto");
function journalId(eventId) {
  if (typeof eventId !== "string" || !eventId) throw new Error("Missing event ID");
  return createHash("sha256").update(eventId).digest("hex");
}
function journalEntry(collection, documentId, exists) {
  if (!collection || !documentId || typeof exists !== "boolean") throw new Error("Invalid change");
  return { collection, documentId, deleted: !exists };
}
module.exports = { journalId, journalEntry };
