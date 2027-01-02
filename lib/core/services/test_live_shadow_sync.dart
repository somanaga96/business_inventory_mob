import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart';

import '../storage/firestore_sync_source.dart';
import '../storage/incremental_sync.dart';
import '../storage/history_record.dart';
import '../storage/local_business_database.dart';
import 'test_auth_gate.dart';
import 'firestore_diagnostics.dart';
import 'test_firebase_connection.dart';

/// Test-only shadow service. A latest-event listener is a wake-up signal,
/// not the source of truth; the durable cursor drains all journal pages.
final class TestLiveShadowSync extends ChangeNotifier with WidgetsBindingObserver {
  TestLiveShadowSync(this.account);
  final String account;
  static const collection = 'transactions';
  LocalBusinessDatabase? _database;
  IncrementalSync? _sync;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _listener;
  Timer? _retry;
  Future<void>? _work;
  bool _closed = false;
  bool _observing = false;
  bool _serverSeen = false;
  String? _latestEvent;
  Timer? _catchup;
  bool _pending = false;
  bool busy = false;
  int reads = 0;
  int listenerReads = 0;
  int serverSnapshots = 0;
  String listenerStatus = 'Connecting';
  int records = 0;
  String status = 'Starting';
  DateTime? lastSuccess;

  static const additionalPaths = ['inventory', 'cashBook', 'cashBook/main/entries'];
  final _additionalListeners = <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};
  final additionalStatus = <String, String>{};
  final additionalCounts = <String, int>{};
  final additionalLastSuccess = <String, DateTime>{};
  final _additionalLatest = <String, String?>{};
  final _additionalConnected = <String>{};
  final _additionalPending = <String>{};
  Future<void>? _additionalWork;

  void _startAdditional() {
    if (_closed) return;
    verifyTestAccount();
    for (final path in additionalPaths) {
      if (_additionalListeners.containsKey(path)) continue;
      additionalStatus[path] = 'Connecting';
      _additionalListeners[path] = FirebaseFirestore.instance.collection('syncChanges')
          .where('collection', isEqualTo: path)
          .orderBy('committedAt', descending: true)
          .orderBy(FieldPath.documentId, descending: true)
          .limit(1).snapshots(includeMetadataChanges: true).listen((snapshot) {
        if (_closed) return;
        if (snapshot.metadata.isFromCache) {
          _additionalConnected.remove(path);
          additionalStatus[path] = 'Waiting for server';
          notifyListeners();
          return;
        }
        final latest = snapshot.docs.isEmpty ? null : snapshot.docs.first.id;
        final changed = !_additionalConnected.contains(path) || _additionalLatest[path] != latest;
        _additionalConnected.add(path);
        _additionalLatest[path] = latest;
        listenerReads += snapshot.docChanges.length;
        if (changed) {
          _queueAdditional([path]);
        }
      }, onError: (Object error) {
        if (_closed) return;
        _additionalConnected.remove(path);
        unawaited(_additionalListeners.remove(path)?.cancel());
        additionalStatus[path] = testError(error);
        notifyListeners();
      });
    }
  }

  void _queueAdditional(Iterable<String> paths) {
    if (_closed) return;
    _additionalPending.addAll(paths);
    _additionalWork ??= Future<void>.microtask(_drainAdditional).whenComplete(() {
      _additionalWork = null;
      if (!_closed && _additionalPending.isNotEmpty) {
        _queueAdditional(const []);
      }
    });
  }

  Future<void> _drainAdditional() async {
    while (!_closed && _additionalPending.isNotEmpty) {
      final path = _additionalPending.first;
      _additionalPending.remove(path);
      additionalStatus[path] = 'Synchronizing';
      notifyListeners();
      try {
        await refresh();
        if (_closed) return;
        verifyTestAccount();
        if (_sync == null || _database == null) throw StateError('Local session unavailable');
        await _sync!.synchronize(path);
        if (_closed) return;
        verifyTestAccount();
        additionalCounts[path] = _database!.readCollection(path).length;
        additionalLastSuccess[path] = DateTime.now();
        additionalStatus[path] = _additionalConnected.contains(path)
            ? 'Synchronized (experimental)' : 'Synced; listener disconnected';
      } catch (error) {
        additionalStatus[path] = testError(error);
      }
      if (!_closed) notifyListeners();
    }
  }

  void start() {
    if (_closed || _listener != null) return;
    try {
      verifyTestAccount();
      if (!_observing) {
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
        _catchup = Timer.periodic(const Duration(minutes: 5), (_) {
          if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
            unawaited(refresh());
            _startAdditional();
            _queueAdditional(additionalPaths);
          }
        });
      }
      _startAdditional();
      _serverSeen = false;
      listenerStatus = 'Connecting';
      _listener = FirebaseFirestore.instance.collection('syncChanges')
          .where('collection', isEqualTo: collection)
          .orderBy('committedAt', descending: true)
          .orderBy(FieldPath.documentId, descending: true)
          .limit(1).snapshots(includeMetadataChanges: true).listen((snapshot) {
        if (_closed) return;
        if (snapshot.metadata.isFromCache) {
          _serverSeen = false;
          listenerStatus = 'Waiting for server / cached data';
          notifyListeners();
          return;
        }
        serverSnapshots++;
        listenerStatus = 'Connected';
        final latest = snapshot.docs.isEmpty ? null : snapshot.docs.first.id;
        final shouldRefresh = !_serverSeen || latest != _latestEvent;
        _serverSeen = true;
        _latestEvent = latest;
        listenerReads += snapshot.docChanges.length;
        notifyListeners();
        if (shouldRefresh) unawaited(refresh());
      }, onError: (Object error) {
        if (_closed) return;
        listenerStatus = testError(error);
        final previous = _listener;
        _listener = null;
        unawaited(previous?.cancel());
        _serverSeen = false;
        notifyListeners();
        _scheduleRetry();
      });
      unawaited(refresh());
    } catch (error) {
      status = testError(error);
      notifyListeners();
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    if (_closed) return;
    if (_retry?.isActive ?? false) return;
    _retry = Timer(const Duration(seconds: 15), () {
      if (_closed) return;
      if (_listener == null) {
        start();
      } else {
        unawaited(refresh());
      }
    });
  }

  Future<void> refresh() {
    if (_closed) return Future<void>.value();
    _pending = true;
    return _work ??= Future<void>.microtask(_drain).whenComplete(() {
      _work = null;
      if (_pending && !_closed) unawaited(refresh());
    });
  }

  Future<void> _drain() async {
    busy = true;
    notifyListeners();
    try {
      while (_pending && !_closed) {
        _pending = false;
        verifyTestAccount();
        final local = _database ??= await LocalBusinessDatabase.open(
          LocalAccountScope(projectId: testProjectId,
            accountId: '$authorizedTestUid:$account', role: 'admin-shadow-v1'),
        );
        if (_closed) return;
        verifyTestAccount();
        final sync = _sync ??= IncrementalSync(local, FirestoreSyncSource(
          verifyJournalCoverage: () async {
            verifyTestAccount();
            if (_closed) throw StateError('Shadow session ended');
            // Test deployment only; coverage is not yet certified.
          },
          onRead: (documentReadCount) => reads += documentReadCount,
        ));
        await sync.synchronize(collection);
        if (_closed) return;
        verifyTestAccount();
        records = local.readCollection(collection).length;
        // A successful pull must not cancel a disconnected listener retry.
        if (_listener != null && _serverSeen) {
          _retry?.cancel();
        } else if (_listener == null) {
          _scheduleRetry();
        }
        lastSuccess = DateTime.now();
        status = 'Synchronized (experimental)';
      }
    } catch (error) {
      _pending = false;
      status = testError(error);
      _scheduleRetry();
    } finally {
      busy = false;
      if (!_closed) notifyListeners();
    }
  }

  Stream<List<HistoryRecord>> additionalRecords(String path, FirestoreDiagnostics diagnostics,
      String owner) => Stream<List<HistoryRecord>>.multi((target) {
    DateTime? emitted;
    void publish() {
      if (_closed) { target.closeSync(); return; }
      if (additionalStatus[path] == 'Synchronizing' || _additionalPending.contains(path)) return;
      if (!_additionalConnected.contains(path) ||
          additionalStatus[path] != 'Synchronized (experimental)' ||
          additionalLastSuccess[path] == null) {
        emitted = null;
        target.addErrorSync(StateError('Local $path not ready'));
        return;
      }
      if (emitted == additionalLastSuccess[path]) return;
      try {
        verifyTestAccount();
        final result = _database!.readCollection(path).entries.map((entry) =>
          HistoryRecord(entry.key, FirestoreSyncSource.decodeDocument(entry.value,
            reference: FirebaseFirestore.instance.doc))).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
        diagnostics.record('sqlite:$path', 'sqliteCache', documents: result.length, owner: owner);
        emitted = additionalLastSuccess[path];
        target.addSync(result);
      } catch (error, stack) {
        target.addErrorSync(error, stack);
      }
    }
    addListener(publish);
    target.onCancel = () => removeListener(publish);
    publish();
  });

  Stream<List<HistoryRecord>> historyRecords(DateTime from, DateTime to,
      {bool descending = false}) => _watchHistory(from, to, descending: descending);

  Stream<List<HistoryRecord>> dashboardRecords(FirestoreDiagnostics diagnostics,
      {DateTime? day}) => _watchHistory(day, day, descending: true,
        diagnostics: diagnostics);

  Stream<List<HistoryRecord>> debtRecords(FirestoreDiagnostics diagnostics, String owner) =>
      _watchHistory(null, null, descending: true, diagnostics: diagnostics, owner: owner, includeUndated: true);

  Stream<List<HistoryRecord>> reportRecords(FirestoreDiagnostics diagnostics,
      String owner) => _watchHistory(null, null, descending: true,
        diagnostics: diagnostics, owner: owner);

  Stream<List<HistoryRecord>> cumulativeRecords(DateTime from, DateTime to,
      FirestoreDiagnostics diagnostics) => _watchHistory(from, to,
        descending: false, diagnostics: diagnostics, owner: 'Sales Cumulative');

  Stream<List<HistoryRecord>> _watchHistory(DateTime? from, DateTime? to,
      {required bool descending, FirestoreDiagnostics? diagnostics, String owner = 'Overview', bool includeUndated = false}) =>
      Stream<List<HistoryRecord>>.multi((target) {
    DateTime? emitted;
    void publish() {
      if (_closed) {
        target.closeSync();
        return;
      }
      if (busy || _pending) return;
      if (lastSuccess == null || !status.startsWith('Synchronized') ||
          listenerStatus != 'Connected') {
        target.addErrorSync(StateError('Local history not ready or live listener disconnected'));
        emitted = null;
        return;
      }
      if (emitted == lastSuccess) return;
      try {
        verifyTestAccount();
        final records = _database!.readCollection(collection).entries.map(
          (entry) => HistoryRecord(entry.key, FirestoreSyncSource.decodeDocument(
            entry.value, reference: FirebaseFirestore.instance.doc)),
        );
        final List<HistoryRecord> result;
        if (from != null && to != null) {
          result = historyRange(records, from, to, descending: descending);
        } else {
          result = records.where((record) => includeUndated || record.data().containsKey('createdAt')).toList();
          result.sort((a, b) {
            final x = a.data()['createdAt'];
            final y = b.data()['createdAt'];
            if (x is Timestamp && y is Timestamp) {
              final order = y.compareTo(x);
              if (order != 0) return order;
            }
            return b.id.compareTo(a.id);
          });
        }
        diagnostics?.record(owner == 'Sales Cumulative' ? 'sqlite:cumulative:range' : owner == 'Overview' ? (from == null ? 'sqlite:dashboard:all' : 'sqlite:dashboard:day') : 'sqlite:report:$owner',
          'sqliteCache', documents: result.length, owner: owner);
        target.addSync(result);
        emitted = lastSuccess;
      } catch (error, stack) {
        target.addErrorSync(error, stack);
      }
    }
    addListener(publish);
    target.onCancel = () => removeListener(publish);
    publish();
  });

  /// Local-only preview for migration validation, never a financial authority.
  Map<String, int> previewTransactionTypes() {
    verifyTestAccount();
    if (_closed || _database == null) {
      throw StateError('Local cache unavailable');
    }
    final counts = <String, int>{};
    for (final payload in _database!.readCollection(collection).values) {
      final data = FirestoreSyncSource.decodeDocument(payload,
        reference: FirebaseFirestore.instance.doc);
      final type = data['type']?.toString() ?? 'Unknown';
      counts.update(type, (previousCount) => previousCount + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  /// Explicit operator test only. Never enables these collections as UI sources.
  Future<String> compareAdditionalCollection(String path) async {
    verifyTestAccount();
    if (!FirestoreSyncSource.supportedCollections.contains(path) || path == collection) {
      throw ArgumentError('Unsupported additional collection');
    }
    await refresh();
    if (_closed || _sync == null || _database == null) {
      throw StateError('Local session unavailable');
    }
    await _sync!.synchronize(path);
    verifyTestAccount();
    if (_closed) throw StateError('Shadow session ended');
    final cached = _database!.readCollection(path);
    final serverSnapshot = await FirebaseFirestore.instance.collection(path)
        .get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 60));
    verifyTestAccount();
    if (_closed) throw StateError('Shadow session ended');
    final server = {for (final doc in serverSnapshot.docs)
      doc.id: FirestoreSyncSource.encodeDocument(doc.data())};
    final missing = server.keys.where((id) => !cached.containsKey(id)).length;
    final extra = cached.keys.where((id) => !server.containsKey(id)).length;
    final different = server.keys.where((id) => cached.containsKey(id) && cached[id] != server[id]).length;
    return '$path: Local ${cached.length}, Server ${server.length}, Missing $missing, Extra $extra, Different $different';
  }

  Future<String> compare() async {
    await refresh();
    verifyTestAccount();
    if (_closed || !status.startsWith('Synchronized')) {
      throw StateError('Successful synchronization required');
    }
    final cached = _database!.readCollection(collection);
    final snapshot = await FirebaseFirestore.instance.collection(collection)
        .get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 60));
    verifyTestAccount();
    if (_closed) throw StateError('Shadow session ended');
    final server = {for (final doc in snapshot.docs) doc.id: FirestoreSyncSource.encodeDocument(doc.data())};
    final missing = server.keys.where((id) => !cached.containsKey(id)).length;
    final extra = cached.keys.where((id) => !server.containsKey(id)).length;
    final different = server.keys.where((id) => cached.containsKey(id) && cached[id] != server[id]).length;
    return 'Local: ${cached.length}\nServer: ${server.length}\nMissing: $missing\nExtra: $extra\nDifferent: $different\nComparison: ${missing + extra + different == 0 ? "MATCH" : "MISMATCH"}\nEstimated comparison reads: ${server.isEmpty ? 1 : server.length}';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_closed && state == AppLifecycleState.resumed) {
      _startAdditional();
      _queueAdditional(additionalPaths);
      if (_listener == null) {
        start();
      } else {
        unawaited(refresh());
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    _catchup?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    unawaited(_shutdown());
    super.dispose();
  }

  Future<void> _shutdown() async {
    try {
      await _listener?.cancel();
      for (final listener in _additionalListeners.values) {
        await listener.cancel();
      }
      await _additionalWork;
      await _work;
      await _sync?.stop();
    } catch (error) {
      debugPrint('Shadow shutdown: ${testError(error)}');
    } finally {
      _database?.close();
    }
  }
}
