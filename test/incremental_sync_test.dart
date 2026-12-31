import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:business_inventory_mob/core/storage/incremental_sync.dart';
import 'package:business_inventory_mob/core/storage/local_business_database.dart';

final class FakeSource implements IncrementalSyncSource {
  final List<String?> cursors = [];
  bool fail = false;

  @override
  Future<SyncPage> fetchPage(String collection, String? cursor) async {
    cursors.add(cursor);
    if (cursor == null) {
      return const SyncPage(
        upserts: {'a': '{"value":1}'},
        deletions: {},
        cursor: '1',
        hasMore: true,
      );
    }
    if (fail) throw StateError('Offline');
    return const SyncPage(
      upserts: {'b': '{"value":2}'},
      deletions: {'a'},
      cursor: '2',
      hasMore: false,
    );
  }
}

void main() {
  test('resumes checkpoint and shares concurrent synchronization', () async {
    final directory = await Directory.systemTemp.createTemp();
    final database = await LocalBusinessDatabase.open(
      LocalAccountScope(projectId: 'test', accountId: 'a', role: 'admin'),
      directory: directory,
    );
    addTearDown(() async {
      database.close();
      await directory.delete(recursive: true);
    });
    final source = FakeSource()..fail = true;
    final sync = IncrementalSync(database, source);
    await expectLater(sync.synchronize('transactions'), throwsStateError);
    expect(database.cursor('transactions'), '1');
    expect(database.readCollection('transactions').keys, ['a']);
    source.fail = false;
    final first = sync.synchronize('transactions');
    final second = sync.synchronize('transactions');
    expect(identical(first, second), isTrue);
    await first;
    expect(source.cursors, [null, '1', '1']);
    expect(database.cursor('transactions'), '2');
    expect(database.readCollection('transactions'), {'b': '{"value":2}'});
    await sync.stop();
    await expectLater(sync.synchronize('transactions'), throwsStateError);
  });
}
