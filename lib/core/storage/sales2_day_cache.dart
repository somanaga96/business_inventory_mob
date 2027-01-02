import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:sqlite3/sqlite3.dart';
import '../services/test_auth_gate.dart';
import '../services/firestore_diagnostics.dart';
import 'firestore_sync_source.dart';
import 'history_record.dart';

/// Session-only projection. Never opens the Admin database or journal.
Stream<List<HistoryRecord>> sales2DayCache(
  Stream<QuerySnapshot<Map<String, dynamic>>> source,
  DateTime day,
  FirestoreDiagnostics diagnostics,
) async* {
  verifyTestAccount();
  final db = sqlite3.openInMemory();
  try {
    db.execute('CREATE TABLE sales (id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
    await for (final snapshot in source) {
      verifyTestAccount();
      final now = DateTime.now();
      if (day.year != now.year || day.month != now.month || day.day != now.day) {
        yield [];
        return;
      }
      if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
        db.execute('DELETE FROM sales');
        yield [];
        continue;
      }
      db.execute('BEGIN');
      try {
        db.execute('DELETE FROM sales');
        for (final doc in snapshot.docs) {
          final data = doc.data();
          final raw = data['transactionDate'] ?? data['createdAt'];
          if (data['type'] != 'Sale' || raw is! Timestamp) continue;
          final date = raw.toDate();
          if (date.year != day.year || date.month != day.month || date.day != day.day) continue;
          final projected = Map<String, dynamic>.of(data)..remove('mrp');
          db.execute('INSERT INTO sales VALUES (?, ?)', [doc.id, FirestoreSyncSource.encodeDocument(projected)]);
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      final rows = db.select('SELECT id, payload FROM sales ORDER BY id');
      final records = rows.map((row) => HistoryRecord(row['id'] as String,
        FirestoreSyncSource.decodeDocument(row['payload'] as String,
          reference: FirebaseFirestore.instance.doc))).toList();
      diagnostics.record('sqlite:sales2:today', 'sqliteCache', documents: records.length, owner: 'Sales2 History');
      yield records;
    }
  } finally {
    db.dispose();
  }
}
