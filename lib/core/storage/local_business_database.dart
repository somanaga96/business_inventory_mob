import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// A storage namespace, not an authorization credential. Callers must obtain
/// these values from an authenticated session, never from editable UI fields.
final class LocalAccountScope {
  LocalAccountScope({
    required this.projectId,
    required this.accountId,
    required this.role,
  }) {
    if ([projectId, accountId, role].any((value) => value.trim().isEmpty)) {
      throw ArgumentError('A complete account scope is required.');
    }
  }

  final String projectId;
  final String accountId;
  final String role;

  String get identity => jsonEncode([projectId, accountId, role]);
}

/// Stores opaque, versioned document payloads without recalculating money.
/// No Firestore calls or live screen integration in Phase 5A.
final class LocalBusinessDatabase {
  LocalBusinessDatabase._(this._db);

  final Database _db;
  bool _closed = false;

  static Future<LocalBusinessDatabase> open(
    LocalAccountScope scope, {
    Directory? directory,
  }) async {
    final root = directory ?? await getApplicationSupportDirectory();
    final folder = Directory('${root.path}/business_cache_v1');
    await folder.create(recursive: true);
    final digest = await Sha256().hash(utf8.encode(scope.identity));
    final name = digest.bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final db = sqlite3.open('${folder.path}/$name.sqlite');
    try {
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('BEGIN IMMEDIATE');
      final version = db.select('PRAGMA user_version').single['user_version'];
      if (version != 0 && version != 1) {
        throw StateError('Unsupported local database version: $version');
      }
      db.execute('CREATE TABLE IF NOT EXISTS account_scope (identity TEXT PRIMARY KEY)');
      db.execute('INSERT OR IGNORE INTO account_scope VALUES (?)', [scope.identity]);
      final identities = db.select('SELECT identity FROM account_scope');
      if (identities.length != 1 || identities.single['identity'] != scope.identity) {
        throw StateError('Local database scope mismatch');
      }
      db.execute('''
        CREATE TABLE IF NOT EXISTS documents (
          collection TEXT NOT NULL,
          document_id TEXT NOT NULL,
          payload TEXT NOT NULL,
          PRIMARY KEY (collection, document_id)
        )
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS sync_metadata (
          collection TEXT PRIMARY KEY,
          cursor TEXT NOT NULL
        )
      ''');
      db.execute('PRAGMA user_version = 1');
      db.execute('COMMIT');
      return LocalBusinessDatabase._(db);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Local database is closed');
  }

  /// Applies a page and its checkpoint atomically. Cursor interpretation and
  /// server ordering are deliberately left to the future sync manager.
  void applyPage({
    required String collection,
    required Map<String, String> upserts,
    required Set<String> deletions,
    required String cursor,
  }) {
    _ensureOpen();
    if (collection.trim().isEmpty ||
        [...upserts.keys, ...deletions].any((id) => id.trim().isEmpty) ||
        upserts.keys.any(deletions.contains)) {
      throw ArgumentError('Invalid or ambiguous document page');
    }
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final entry in upserts.entries) {
        if (jsonDecode(entry.value) is! Map<String, dynamic>) {
          throw const FormatException('Expected a JSON document object');
        }
        _db.execute(
          'INSERT OR REPLACE INTO documents VALUES (?, ?, ?)',
          [collection, entry.key, entry.value],
        );
      }
      for (final id in deletions) {
        _db.execute(
          'DELETE FROM documents WHERE collection = ? AND document_id = ?',
          [collection, id],
        );
      }
      _db.execute('INSERT OR REPLACE INTO sync_metadata VALUES (?, ?)', [collection, cursor]);
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  Map<String, String> readCollection(String collection) {
    _ensureOpen();
    return {
      for (final row in _db.select(
        'SELECT document_id, payload FROM documents WHERE collection = ? ORDER BY document_id',
        [collection],
      ))
        row['document_id'] as String: row['payload'] as String,
    };
  }

  String? cursor(String collection) {
    _ensureOpen();
    final rows = _db.select('SELECT cursor FROM sync_metadata WHERE collection = ?', [collection]);
    return rows.isEmpty ? null : rows.single['cursor'] as String;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db.dispose();
  }
}
