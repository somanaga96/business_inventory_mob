import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// Local read model only. Firestore remains the authoritative write store.
enum LocalCollection {
  inventory,
  transactions,
  cashEntries,
  driverTransfers,
  cashSettlements,
  reconciliation,
  settings,
}

enum LocalRole { admin, sales1, sales2, driver }

class LocalBusinessDatabase {
  LocalBusinessDatabase._(this._db);

  final Database _db;

  /// The caller must supply a verified account identity, not a display name.
  /// No production screen uses this database until authorization is integrated.
  static Future<LocalBusinessDatabase> open({
    required String projectId,
    required String accountId,
    required LocalRole role,
    DatabaseFactory? factory,
    String? directory,
  }) async {
    if (projectId.trim().isEmpty || accountId.trim().isEmpty) {
      throw ArgumentError('Project and account identity are required.');
    }
    final dbFactory = factory ?? databaseFactory;
    final root = directory ?? await dbFactory.getDatabasesPath();
    final scope = base64Url.encode(utf8.encode(jsonEncode([
      projectId, accountId, role.name,
    ]))).replaceAll('=', '');
    final db = await dbFactory.openDatabase(
      '$root/inventorypro_$scope.sqlite',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE records (collection TEXT NOT NULL, '
            'id TEXT NOT NULL, payload TEXT NOT NULL, '
            'PRIMARY KEY (collection, id))',
          );
          await db.execute(
            'CREATE TABLE sync_state (collection TEXT PRIMARY KEY, '
            'cursor TEXT NOT NULL)',
          );
        },
      ),
    );
    return LocalBusinessDatabase._(db);
  }

  Future<List<Map<String, Object?>>> read(LocalCollection collection) =>
      _db.query('records', where: 'collection = ?', whereArgs: [collection.name]);

  Future<String?> cursor(LocalCollection collection) async {
    final rows = await _db.query('sync_state',
        where: 'collection = ?', whereArgs: [collection.name]);
    return rows.isEmpty ? null : rows.single['cursor'] as String;
  }

  /// Payloads are opaque, losslessly encoded by a future Firestore adapter.
  /// Apply only authorized, server-confirmed records and deletion IDs.
  /// Cursor and records commit together, so a failed write cannot skip changes.
  Future<void> apply({
    required LocalCollection collection,
    required Map<String, String> upserts,
    required Set<String> deletedIds,
    required String nextCursor,
    bool replace = false,
  }) async {
    if (nextCursor.isEmpty ||
        upserts.keys.any((id) => id.isEmpty || deletedIds.contains(id)) ||
        deletedIds.contains('')) {
      throw ArgumentError('Invalid synchronization batch.');
    }
    await _db.transaction((tx) async {
      if (replace) {
        await tx.delete('records', where: 'collection = ?',
            whereArgs: [collection.name]);
      }
      for (final id in deletedIds) {
        await tx.delete('records', where: 'collection = ? AND id = ?',
            whereArgs: [collection.name, id]);
      }
      for (final entry in upserts.entries) {
        await tx.insert('records', {
          'collection': collection.name,
          'id': entry.key,
          'payload': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await tx.insert('sync_state', {
        'collection': collection.name,
        'cursor': nextCursor,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Purge cached records and cursors together on account revocation.
  Future<void> clear() async {
    await _db.transaction((tx) async {
      await tx.delete('records');
      await tx.delete('sync_state');
    });
  }

  Future<void> close() => _db.close();
}
