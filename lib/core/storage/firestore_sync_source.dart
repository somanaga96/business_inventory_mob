import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/test_auth_gate.dart';
import 'firestore_change_event.dart';
import 'incremental_sync.dart';

/// Experimental adapter. Only enable after trusted journal coverage has been
/// independently verified. Never use an empty journal as proof of coverage.
final class FirestoreSyncSource implements IncrementalSyncSource {
  FirestoreSyncSource({required this.verifyJournalCoverage, this.onRead});

  final void Function(int count)? onRead;

  final Future<void> Function() verifyJournalCoverage;
  static const supportedCollections = {'transactions', 'inventory', 'cashBook', 'cashBook/main/entries'};
  static const _limit = 100;
  static const _server = GetOptions(source: Source.server);

  // Tagged encoding avoids collisions with user maps and preserves timestamps.
  static Object? encodeValue(Object? value) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      return ['double', value.toString()];
    }
    if (value is Timestamp) {
      return ['timestamp', value.seconds, value.nanoseconds];
    }
    if (value is GeoPoint) {
      return ['geo', value.latitude, value.longitude];
    }
    if (value is Blob) return ['blob', base64Encode(value.bytes)];
    if (value is DocumentReference) {
      return ['reference', value.path];
    }
    if (value is List) {
      return ['list', value.map(encodeValue).toList()];
    }
    if (value is Map<String, dynamic>) {
      final keys = value.keys.toList()..sort();
      return ['map', {for (final key in keys) key: encodeValue(value[key])}];
    }
    throw FormatException('Unsupported Firestore value: ${value.runtimeType}');
  }

  static String encodeDocument(Map<String, dynamic> data) =>
      jsonEncode({'version': 1, 'data': encodeValue(data)});

  /// Decode shadow payloads without performing network reads.
  static Map<String, dynamic> decodeDocument(String payload, {
    DocumentReference<Map<String, dynamic>> Function(String path)? reference,
  }) {
    final envelope = jsonDecode(payload);
    if (envelope is! Map<String, dynamic> || envelope['version'] != 1) {
      throw const FormatException('Unsupported shadow payload version');
    }
    final data = _decodeValue(envelope['data'], reference);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Expected shadow document map');
    }
    return data;
  }

  static Object? _decodeValue(Object? value,
      DocumentReference<Map<String, dynamic>> Function(String path)? reference) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is! List || value.isEmpty) {
      throw const FormatException('Invalid shadow value');
    }
    switch (value.first) {
      case 'double':
        return double.parse(value[1] as String);
      case 'timestamp':
        return Timestamp(value[1] as int, value[2] as int);
      case 'geo':
        return GeoPoint((value[1] as num).toDouble(), (value[2] as num).toDouble());
      case 'blob':
        return Blob(base64Decode(value[1] as String));
      case 'reference':
        if (reference == null) {
          throw const FormatException('Document reference resolver required');
        }
        return reference(value[1] as String);
      case 'list':
        return (value[1] as List).map((item) => _decodeValue(item, reference)).toList();
      case 'map':
        return (value[1] as Map<String, dynamic>).map(
          (key, item) => MapEntry(key, _decodeValue(item, reference)),
        );
      default:
        throw const FormatException('Unknown shadow value tag');
    }
  }

  @override
  Future<SyncPage> fetchPage(String collection, String? cursor) async {
    verifyTestAccount();
    if (!supportedCollections.contains(collection)) {
      throw ArgumentError('Unsupported sync collection');
    }
    await verifyJournalCoverage();
    verifyTestAccount();
    final db = FirebaseFirestore.instance;
    final state = cursor == null
        ? <String, dynamic>{'phase': 'bootstrap', 'after': ''}
        : jsonDecode(cursor) as Map<String, dynamic>;
    final docs = db.collection(collection);
    if (state['phase'] == 'bootstrap') {
      Query<Map<String, dynamic>> query = docs.orderBy(FieldPath.documentId);
      final after = state['after'] as String;
      if (after.isNotEmpty) query = query.startAfter([after]);
      final result = await query.limit(_limit).get(_server).timeout(const Duration(seconds: 30));
      onRead?.call(result.docs.isEmpty ? 1 : result.docs.length);
      verifyTestAccount();
      final more = result.docs.length == _limit;
      return SyncPage(
        upserts: {for (final doc in result.docs) doc.id: encodeDocument(doc.data())},
        deletions: const {},
        cursor: jsonEncode(more
            ? {'phase': 'bootstrap', 'after': result.docs.last.id}
            : {'phase': 'journal', 'seconds': 0, 'nanos': 0, 'id': ''}),
        hasMore: true,
      );
    }
    if (state['phase'] != 'journal') throw const FormatException('Unknown sync phase');
    final stamp = Timestamp(state['seconds'] as int, state['nanos'] as int);
    final id = state['id'] as String;
    Query<Map<String, dynamic>> query = db.collection('syncChanges')
        .where('collection', isEqualTo: collection)
        .orderBy('committedAt')
        .orderBy(FieldPath.documentId);
    if (id.isNotEmpty) query = query.startAfter([stamp, id]);
    final result = await query.limit(_limit).get(_server).timeout(const Duration(seconds: 30));
      onRead?.call(result.docs.isEmpty ? 1 : result.docs.length);
    final events = result.docs.map(FirestoreChangeEvent.fromDocument).toList();
    final upserts = <String, String>{};
    final deletions = <String>{};
    for (final documentId in events.map((event) => event.documentId).toSet()) {
      verifyTestAccount();
      final current = await docs.doc(documentId).get(_server).timeout(const Duration(seconds: 30));
      onRead?.call(1);
      final data = current.data();
      if (data == null) {
        deletions.add(documentId);
      } else {
        upserts[documentId] = encodeDocument(data);
      }
    }
    verifyTestAccount();
    final last = events.isEmpty ? null : events.last;
    return SyncPage(
      upserts: upserts,
      deletions: deletions,
      cursor: last == null ? cursor! : jsonEncode({
        'phase': 'journal',
        'seconds': last.committedAt.seconds,
        'nanos': last.committedAt.nanoseconds,
        'id': last.id,
      }),
      hasMore: events.length == _limit,
    );
  }
}
