import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../storage/firestore_sync_source.dart';
import '../storage/incremental_sync.dart';
import '../storage/local_business_database.dart';
import 'test_auth_gate.dart';
import 'test_firebase_connection.dart';

class TestShadowSyncPage extends StatefulWidget {
  const TestShadowSyncPage({super.key, required this.account});
  final String account;

  @override
  State<TestShadowSyncPage> createState() => _TestShadowSyncPageState();
}

class _TestShadowSyncPageState extends State<TestShadowSyncPage> {
  bool busy = false;
  bool confirmed = false;
  String report = 'Confirm journal deployment before starting.';
  static const collection = 'transactions';

  Future<void> run({required bool compare}) async {
    setState(() { busy = true; report = 'Working...'; });
    LocalBusinessDatabase? database;
    var reads = 0;
    var comparisonReads = 0;
    final watch = Stopwatch()..start();
    var result = '';
    try {
      verifyTestAccount();
      if (!confirmed) throw StateError('Journal confirmation required');
      final local = await LocalBusinessDatabase.open(LocalAccountScope(
        projectId: testProjectId,
        accountId: '$authorizedTestUid:${widget.account}',
        role: 'admin-shadow-v1',
      ));
      database = local;
      verifyTestAccount();
      final source = FirestoreSyncSource(
        verifyJournalCoverage: () async {
          verifyTestAccount();
          if (!mounted || !confirmed) throw StateError('Shadow session ended');
          // Operator confirmation is experimental, not proof of full coverage.
        },
        onRead: (documentReadCount) => reads += documentReadCount,
      );
      final sync = IncrementalSync(local, source);
      final before = local.cursor(collection);
      try {
        await sync.synchronize(collection);
      } finally {
        await sync.stop();
      }
      verifyTestAccount();
      final cached = local.readCollection(collection);
      final cursor = local.cursor(collection);
      final phase = cursor == null ? 'none' : (jsonDecode(cursor) as Map<String, dynamic>)['phase'];
      result = 'Mode: ${before == null ? "Initial bootstrap" : "Resume / incremental"}\n'
          'Local transactions: ${cached.length}\nCheckpoint phase: $phase\n'
          'Checkpoint changed: ${before != cursor}\n';
      if (compare) {
        final snapshot = await FirebaseFirestore.instance.collection(collection)
            .get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 60));
        comparisonReads = snapshot.docs.isEmpty ? 1 : snapshot.docs.length;
        verifyTestAccount();
        final server = {for (final doc in snapshot.docs) doc.id: FirestoreSyncSource.encodeDocument(doc.data())};
        final missing = server.keys.where((id) => !cached.containsKey(id)).length;
        final extra = cached.keys.where((id) => !server.containsKey(id)).length;
        final different = server.keys.where((id) => cached.containsKey(id) && cached[id] != server[id]).length;
        result += 'Server transactions: ${server.length}\nMissing: $missing\nExtra: $extra\nDifferent payloads: $different\n'
            'Comparison: ${missing + extra + different == 0 ? "MATCH" : "MISMATCH"}\n';
      }
    } catch (error) {
      result += 'Failed: ${testError(error)}\n';
    } finally {
      database?.close();
      watch.stop();
      result += 'Estimated sync document reads: $reads\n'
          'Estimated comparison reads: $comparisonReads\nElapsed: ${watch.elapsedMilliseconds} ms';
      if (mounted) setState(() { busy = false; report = result; });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('SQLite shadow sync — TEST')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Read-only experiment. Existing reports remain unchanged.'),
        CheckboxListTile(
          value: confirmed,
          onChanged: busy ? null : (value) => setState(() => confirmed = value ?? false),
          title: const Text('Test journal deployed and CRUD tested'),
        ),
        FilledButton(onPressed: busy || !confirmed ? null : () => run(compare: false),
          child: const Text('Synchronize transactions')),
        OutlinedButton(onPressed: busy || !confirmed ? null : () => run(compare: true),
          child: const Text('Sync and compare with server')),
        const Text('Comparison reads the full transaction collection. Run while no orders are being changed. Counts are estimates, not billed reads.'),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 16),
        SelectableText(report),
      ]),
    ),
  );
}
