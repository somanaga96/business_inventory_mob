const { onDocumentWritten } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { journalId, journalEntry } = require("./journal");
initializeApp();

// Only top-level collections explicitly listed here are captured.
// No deployment or production backfill is part of Phase 5B.
exports.trackTransactions = onDocumentWritten(
  { document: "transactions/{documentId}", retry: true },
  async (event) => {
    if (!event.data) throw new Error("Missing change data");
    const ref = getFirestore().collection("syncChanges").doc(journalId(event.id));
    try {
      await ref.create({
        ...journalEntry("transactions", event.params.documentId, event.data.after.exists),
        committedAt: FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (error.code !== 6 && error.code !== "already-exists") throw error;
    }
  },
);
