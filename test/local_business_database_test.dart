import 'dart:io';

import 'package:business_inventory_mob/core/storage/local_business_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  final databases = <LocalBusinessDatabase>[];

  Future<LocalBusinessDatabase> open({
    String project = 'test-project',
    String account = 'alice',
    String role = 'admin',
  }) async {
    final db = await LocalBusinessDatabase.open(
      LocalAccountScope(projectId: project, accountId: account, role: role),
      directory: directory,
    );
    databases.add(db);
    return db;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inventory_db_test');
  });

  tearDown(() async {
    for (final db in databases) {
      db.close();
    }
    databases.clear();
    await directory.delete(recursive: true);
  });

  test('persists exact payload and checkpoint across reopen', () async {
    final db = await open();
    const payload = '{"amountPaise":123456,"payments":[{"paise":200}]}';
    db.applyPage(collection: 'transactions', upserts: {'a': payload}, deletions: {}, cursor: 'one');
    db.close();
    final reopened = await open();
    expect(reopened.readCollection('transactions'), {'a': payload});
    expect(reopened.cursor('transactions'), 'one');
  });

  test('isolates accounts, roles and projects', () async {
    final admin = await open();
    admin.applyPage(collection: 'transactions', upserts: {'a': '{}'}, deletions: {}, cursor: 'one');
    for (final db in [
      await open(account: 'bob'),
      await open(role: 'sales2'),
      await open(project: 'another-project'),
    ]) {
      expect(db.readCollection('transactions'), isEmpty);
      expect(db.cursor('transactions'), isNull);
    }
  });

  test('upserts and deletions are idempotent and collection scoped', () async {
    final db = await open();
    db.applyPage(collection: 'inventory', upserts: {'a': '{}'}, deletions: {}, cursor: 'i');
    db.applyPage(collection: 'transactions', upserts: {'a': '{}', 'b': '{}'}, deletions: {}, cursor: 'one');
    for (var i = 0; i < 2; i++) {
      db.applyPage(collection: 'transactions', upserts: {'b': '{"edited":true}'}, deletions: {'a'}, cursor: 'two');
    }
    expect(db.readCollection('transactions'), {'b': '{"edited":true}'});
    expect(db.readCollection('inventory'), {'a': '{}'});
    expect(db.cursor('transactions'), 'two');
  });

  test('invalid payload rolls back documents and checkpoint', () async {
    final db = await open();
    db.applyPage(collection: 'transactions', upserts: {'a': '{}'}, deletions: {}, cursor: 'one');
    expect(() => db.applyPage(collection: 'transactions', upserts: {'b': '{}', 'c': '[]'}, deletions: {'a'}, cursor: 'two'), throwsFormatException);
    expect(db.readCollection('transactions'), {'a': '{}'});
    expect(db.cursor('transactions'), 'one');
  });

  test('rejects empty scope and closed database access', () async {
    expect(() => LocalAccountScope(projectId: '', accountId: 'a', role: 'admin'), throwsArgumentError);
    final db = await open();
    db.close();
    expect(() => db.readCollection('transactions'), throwsStateError);
  });
}
