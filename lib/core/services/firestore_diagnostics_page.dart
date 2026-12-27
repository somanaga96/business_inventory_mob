import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'firestore_diagnostics.dart';

Future<void> shareFirestoreDiagnostics(FirestoreDiagnostics diagnostics) async {
  // Query keys can contain document identifiers; omit them from shared reports.
  final rows = diagnostics.events.map((e) => Map<String, dynamic>.of(e)..remove('query')).toList();
  await SharePlus.instance.share(ShareParams(files: [
    XFile.fromData(Uint8List.fromList(utf8.encode(jsonEncode(rows))), mimeType: 'application/json'),
  ], fileNameOverrides: ['firestore_diagnostics_${diagnostics.role}.json']));
}

class FirestoreDiagnosticsPage extends StatelessWidget {
  const FirestoreDiagnosticsPage({super.key, required this.diagnostics});
  final FirestoreDiagnostics diagnostics;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Firestore Diagnostics'), actions: [
      IconButton(icon: const Icon(Icons.share), tooltip: 'Export diagnostics', onPressed: () async {
        try {
          await shareFirestoreDiagnostics(diagnostics);
        } catch (_) {
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to export diagnostics')));
        }
      }),
    ]),
    body: ListenableBuilder(listenable: diagnostics, builder: (context, _) {
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      final rows = diagnostics.events.where((e) => DateTime.parse(e['at'] as String).isAfter(cutoff)).toList();
      int count(String event) => rows.where((e) => e['event'] == event).length;
      int reads(Map<String, dynamic> e) => e['estimatedReads'] as int;
      final totals = <String, int>{};
      for (final e in rows) {
        final module = e['module'] as String;
        totals[module] = (totals[module] ?? 0) + reads(e);
      }
      final ranked = totals.entries.toList()..sort((a,b) => b.value.compareTo(a.value));
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Local device · ${diagnostics.role} · Last 24 hours', style: Theme.of(context).textTheme.titleMedium),
        const Text('Estimates from instrumented queries only. Not billing totals. Transaction validation reads and uninstrumented queries may be missing.'),
        Card(child: Column(children: [
          ListTile(title: const Text('Estimated document reads'), trailing: Text('${rows.fold<int>(0, (sum,e) => sum + reads(e))}')),
          ListTile(title: const Text('Listener starts / one-time queries'), trailing: Text('${count('start')} / ${count('get')}')),
          ListTile(title: const Text('Active tracked listeners'), trailing: Text('${diagnostics.active}')),
          ListTile(title: const Text('Session cache reuses'), trailing: Text('${count('replay')}')),
          ListTile(title: const Text('SDK / disk cache events'), trailing: Text('${count('sdkCache') + count('diskCache')}')),
          ListTile(title: const Text('Listener stops / errors'), trailing: Text('${count('stop')} / ${count('error')}')),
        ])),
        const ListTile(title: Text('Estimated reads by module')),
        for (final entry in ranked) ListTile(title: Text(entry.key), trailing: Text('${entry.value}')),
        const ListTile(title: Text('Recent events'), subtitle: Text('Latest 100 · local log retains up to 5,000 events for seven days')),
        for (final e in rows.reversed.take(100)) ListTile(
          dense: true,
          title: Text('${e['module']} · ${e['event']}'),
          subtitle: Text('${e['at']} · ${e['query']}'),
          trailing: Text('${reads(e)}'),
        ),
      ]);
    }),
  );
}
