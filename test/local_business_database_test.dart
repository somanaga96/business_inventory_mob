import 'dart:io';

import 'package:business_inventory_mob/core/services/local_business_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  test('persistent records, atomic cursor, deletion and scope isolation', () async {
    final directory = await Directory.systemTemp.createTemp('inventory_db_test');
    Future<LocalBusinessDatabase> open(String account, LocalRole role) =>
        LocalBusinessDatabase.open(
          projectId: 'test',
          accountId: account,
          role: role,
          factory: databaseFactoryFfi,
          directory: directory.path,
        );
    const collection = LocalCollection.transactions;
    var db = await open('a', LocalRole.admin);
    try {
      await db.apply(collection: collection, upserts: {'one': '{"paise":12345}'},
          deletedIds: {}, nextCursor: '1');
      await db.close();
      db = await open('a', LocalRole.admin);
      expect((await db.read(collection)).single['payload'], '{"paise":12345}');
      expect(await db.cursor(collection), '1');
      await expectLater(db.apply(collection: collection, upserts: {'one': '{}'},
          deletedIds: {'one'}, nextCursor: '2'), throwsArgumentError);
      expect(await db.cursor(collection), '1');
      for (final scope in [('b', LocalRole.admin), ('a', LocalRole.sales2)]) {
        final other = await open(scope.$1, scope.$2);
        try {
          expect(await other.read(collection), isEmpty);
          expect(await other.cursor(collection), isNull);
        } finally {
          await other.close();
        }
      }
      await db.apply(collection: collection, upserts: {}, deletedIds: {'one'},
          nextCursor: '2');
      expect(await db.read(collection), isEmpty);
      expect(await db.cursor(collection), '2');
      await db.clear();
      expect(await db.cursor(collection), isNull);
    } finally {
      await db.close();
      await directory.delete(recursive: true);
    }
  });
}
