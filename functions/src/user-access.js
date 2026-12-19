// Staged backend module. Export from the deployed Functions entry point after
// configuring Firebase Authentication and migrating the initial administrator.
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");

async function requireAdmin(request) {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in first.");
  const db = getFirestore();
  const profile = await db.collection("users").doc(request.auth.uid).get();
  if (profile.data()?.role !== "admin" || profile.data()?.enabled !== true) {
    throw new HttpsError("permission-denied", "Administrator required.");
  }
  return db;
}

exports.createStaff = onCall(async (request) => {
  const db = await requireAdmin(request);
  const { email, name, password, role } = request.data || {};
  if (!["sales1", "sales2"].includes(role) ||
      typeof email !== "string" || typeof name !== "string" ||
      !name.trim() || typeof password !== "string" || password.length < 12) {
    throw new HttpsError("invalid-argument", "Invalid staff account details.");
  }
  const auth = getAuth();
  const user = await auth.createUser({ email, password, displayName: name.trim(), disabled: true });
  try {
    const batch = db.batch();
    batch.create(db.collection("users").doc(user.uid), {
      email: user.email, name: name.trim(), role, enabled: true,
      createdAt: FieldValue.serverTimestamp(), createdBy: request.auth.uid
    });
    batch.create(db.collection("auditLogs").doc(), {
      action: "createStaff", uid: user.uid, role, actor: request.auth.uid,
      at: FieldValue.serverTimestamp()
    });
    await batch.commit();
    await auth.updateUser(user.uid, { disabled: false });
    return { uid: user.uid };
  } catch (error) {
    await db.collection("users").doc(user.uid).set({ enabled: false }, { merge: true });
    throw new HttpsError("internal", "Account provisioning incomplete; contact administrator.");
  }
});

exports.setStaffAccess = onCall(async (request) => {
  const db = await requireAdmin(request);
  const { uid, enabled } = request.data || {};
  if (typeof uid !== "string" || !uid || uid.includes("/") || typeof enabled !== "boolean") {
    throw new HttpsError("invalid-argument", "Invalid access change.");
  }
  const ref = db.collection("users").doc(uid);
  const auth = getAuth();
  await db.runTransaction(async (tx) => {
    const profile = await tx.get(ref);
    if (!["sales1", "sales2"].includes(profile.data()?.role)) {
      throw new HttpsError("permission-denied", "Only staff accounts can be changed.");
    }
    tx.update(ref, { enabled, updatedAt: FieldValue.serverTimestamp(), updatedBy: request.auth.uid });
    tx.create(db.collection("auditLogs").doc(), {
      action: "setStaffAccess", uid, enabled, actor: request.auth.uid,
      at: FieldValue.serverTimestamp()
    });
  });
  await auth.updateUser(uid, { disabled: !enabled });
  if (!enabled) await auth.revokeRefreshTokens(uid);
  return { uid, enabled };
});
