import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class FirestoreDiagnostics extends ChangeNotifier {
  FirestoreDiagnostics(this.role) {
    unawaited(_load());
  }
  final String role;
  String module = 'Startup';
  final _events = <Map<String, dynamic>>[];
  final _active = <String>{};
  Future<void> _io = Future<void>.value();
  Timer? _flush;
  bool _closed = false;
  int get active => _active.length;
  List<Map<String, dynamic>> get events => List.unmodifiable(_events);
  Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}/firestore_diagnostics_$role.json');
  void _prune() {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    _events.removeWhere((e) => DateTime.parse(e['at'] as String).isBefore(cutoff));
    if (_events.length > 5000) _events.removeRange(0, _events.length - 5000);
  }
  Future<void> _load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString()) as List;
        _events.insertAll(0, data.map((e) => Map<String, dynamic>.from(e as Map)));
        _prune();
        if (!_closed) notifyListeners();
      }
    } catch (_) {
      // Diagnostics must never interrupt business operations.
    }
  }
  void record(String query, String event, {int reads = 0, int documents = 0, String? owner, String? errorCode}) {
    if (_closed) return;
    if (event == 'start') _active.add(query);
    if (event == 'stop') _active.remove(query);
    _events.add({'at': DateTime.now().toIso8601String(), 'role': role,
      'module': owner ?? module, 'query': query, 'event': event,
      'estimatedReads': reads, 'documents': documents, if (errorCode != null) 'errorCode': errorCode});
    _prune();
    notifyListeners();
    _flush ??= Timer(const Duration(seconds: 3), () {
      _flush = null;
      _save();
    });
  }
  void _save() {
    final data = jsonEncode(_events);
    _io = _io.then((_) async {
      try {
        final file = await _file();
        await file.writeAsString(data, flush: true);
      } catch (_) {}
    });
  }
  Stream<T> watch<T>(String query, Stream<T> source) async* {
    final owner = module;
    var firstServer = true;
    record(query, 'start', owner: owner);
    try {
      await for (final value in source) {
        if (value is QuerySnapshot<Map<String, dynamic>>) {
          final cached = value.metadata.isFromCache;
          final count = firstServer ? value.docs.length : value.docChanges.where((c) => c.type != DocumentChangeType.removed).length;
          record(query, cached ? 'sdkCache' : 'serverSnapshot',
            reads: cached || value.metadata.hasPendingWrites ? 0 : (firstServer && count == 0 ? 1 : count),
            documents: value.docs.length, owner: owner);
          if (!cached && !value.metadata.hasPendingWrites) firstServer = false;
        } else if (value is DocumentSnapshot<Map<String, dynamic>>) {
          record(query, value.metadata.isFromCache ? 'sdkCache' : 'serverSnapshot',
            reads: value.metadata.isFromCache || value.metadata.hasPendingWrites ? 0 : 1,
            documents: value.exists ? 1 : 0, owner: owner);
        }
        yield value;
      }
    } catch (error) {
      record(query, 'error', owner: owner, errorCode: error is FirebaseException ? error.code : error.runtimeType.toString());
      rethrow;
    } finally {
      record(query, 'stop', owner: owner);
    }
  }
  @override
  void dispose() {
    _flush?.cancel();
    _save();
    _closed = true;
    super.dispose();
  }
}
