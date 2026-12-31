import 'dart:async';

import 'local_business_database.dart';

/// A source must provide a complete bootstrap and a durable ordered cursor.
/// Pages contain current document images, not historical journal payloads.
final class SyncPage {
  const SyncPage({
    required this.upserts,
    required this.deletions,
    required this.cursor,
    required this.hasMore,
  });

  final Map<String, String> upserts;
  final Set<String> deletions;
  final String cursor;
  final bool hasMore;
}

abstract interface class IncrementalSyncSource {
  Future<SyncPage> fetchPage(String collection, String? cursor);
}

/// One instance per authenticated account. The owner must stop and await
/// synchronization before closing the database or switching accounts.
/// No UI or Firestore dependency: source authorization is mandatory.
final class IncrementalSync {
  IncrementalSync(this.database, this.source);

  final LocalBusinessDatabase database;
  final IncrementalSyncSource source;
  final Map<String, Future<void>> _running = {};
  bool _stopped = false;

  Future<void> synchronize(String collection) {
    if (_stopped) {
      return Future<void>.error(StateError('Synchronization stopped'));
    }
    if (collection.trim().isEmpty) {
      return Future<void>.error(ArgumentError('Missing collection'));
    }
    return _running.putIfAbsent(collection, () {
      return Future<void>.microtask(() => _drain(collection))
          .whenComplete(() {
            _running.remove(collection);
          });
    });
  }

  Future<void> _drain(String collection) async {
    while (!_stopped) {
      final previous = database.cursor(collection);
      final page = await source.fetchPage(collection, previous);
      if (_stopped) return;
      if (page.cursor.isEmpty ||
          (page.cursor == previous &&
              (page.hasMore ||
                  page.upserts.isNotEmpty ||
                  page.deletions.isNotEmpty))) {
        throw StateError('Synchronization cursor did not advance');
      }
      database.applyPage(
        collection: collection,
        upserts: page.upserts,
        deletions: page.deletions,
        cursor: page.cursor,
      );
      if (!page.hasMore) return;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await Future.wait(_running.values.toList());
  }
}
