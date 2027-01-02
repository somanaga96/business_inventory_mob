const { onDocumentWritten } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { journalId, journalEntry } = require("./journal");
initializeApp();

function track(collection) {
  return onDocumentWritten(
  { document: `${collection}/{documentId}`, retry: true },
  async (event) => {
    if (!event.data) throw new Error("Missing change data");
    const ref = getFirestore().collection("syncChanges").doc(journalId(event.id));
    try {
      await ref.create({
        ...journalEntry(collection, event.params.documentId, event.data.after.exists),
        committedAt: FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (error.code !== 6 && error.code !== "already-exists") throw error;
    }
  },
  );
}
exports.trackTransactions = track("transactions");
exports.trackInventory = track("inventory");
exports.trackCashBook = track("cashBook");
exports.trackCashBookEntries = track("cashBook/main/entries");
