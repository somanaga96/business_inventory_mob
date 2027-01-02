import 'package:flutter/material.dart';

import 'test_firebase_connection.dart';
import 'test_live_shadow_sync.dart';

class TestShadowSyncPage extends StatefulWidget {
  const TestShadowSyncPage({super.key, required this.service});
  final TestLiveShadowSync service;

  @override
  State<TestShadowSyncPage> createState() => _TestShadowSyncPageState();
}

class _TestShadowSyncPageState extends State<TestShadowSyncPage> {
  bool comparing = false;
  String report = '';

  Future<void> compare() async {
    setState(() => comparing = true);
    try {
      final result = await widget.service.compare();
      if (mounted) setState(() => report = result);
    } catch (error) {
      if (mounted) setState(() => report = testError(error));
    } finally {
      if (mounted) setState(() => comparing = false);
    }
  }

  Future<void> compareAdditional(String path) async {
    setState(() => comparing = true);
    try {
      final result = await widget.service.compareAdditionalCollection(path);
      if (mounted) setState(() => report = result);
    } catch (error) {
      if (mounted) setState(() => report = testError(error));
    } finally {
      if (mounted) setState(() => comparing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, child) {
      final service = widget.service;
      return Scaffold(
        appBar: AppBar(title: const Text('Automatic SQLite sync — TEST')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Experimental shadow cache. Existing reports remain unchanged.'),
          if (service.busy) const LinearProgressIndicator(),
          Text('Status: ${service.status}'),
          Text('Live listener: ${service.listenerStatus}'),
          Text('Server listener snapshots: ${service.serverSnapshots}'),
          Text('Local transactions: ${service.records}'),
          Text('Last successful sync: ${service.lastSuccess ?? "Not yet"}'),
          Text('Session estimated sync reads: ${service.reads}'),
          Text('Session listener document changes: ${service.listenerReads}'),
          FilledButton(onPressed: service.busy || comparing ? null : service.refresh,
            child: const Text('Synchronize now')),
          OutlinedButton(onPressed: service.busy || comparing ? null : compare,
            child: const Text('Sync and compare with server')),
          const Text('Full comparison consumes historical reads. Avoid concurrent changes. Estimates exclude index reads and failed requests.'),
          OutlinedButton(
            onPressed: service.busy || comparing ? null : () {
              try {
                final types = service.previewTransactionTypes();
                setState(() => report = 'Local-only transaction counts\n${types.entries.map((entry) => '${entry.key}: ${entry.value}').join('\n')}\nNo Firestore reads requested.');
              } catch (error) {
                setState(() => report = testError(error));
              }
            },
            child: const Text('Preview local transactions'),
          ),
          for (final path in TestLiveShadowSync.additionalPaths)
            Card(child: ListTile(
              title: Text(path),
              subtitle: Text('${service.additionalStatus[path] ?? "Starting"}\nLocal records: ${service.additionalCounts[path] ?? "Pending"}\nLast sync: ${service.additionalLastSuccess[path] ?? "Not yet"}'),
            )),
          const Text('Additional collection tests: deploy the test journal backend first. Full comparison uses server reads.'),
          for (final path in ['inventory', 'cashBook', 'cashBook/main/entries'])
            OutlinedButton(onPressed: service.busy || comparing ? null : () => compareAdditional(path),
              child: Text('Sync and compare $path')),
          SelectableText(report),
        ]),
      );
    },
  );
}
