import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

const testProjectId = 'inventorypro-test';

void verifyTestProject() {
  final actual = Firebase.app().options.projectId;
  if (actual != testProjectId) {
    throw StateError('Expected $testProjectId, connected to $actual. Access blocked.');
  }
}

String testError(Object error) => error is FirebaseException
    ? '[${error.plugin}/${error.code}] ${error.message ?? ''}'
    : error.toString();

class TestFirebaseConnectionPage extends StatefulWidget {
  const TestFirebaseConnectionPage({super.key, this.startupError});
  final String? startupError;

  @override
  State<TestFirebaseConnectionPage> createState() => _TestFirebaseConnectionPageState();
}

class _TestFirebaseConnectionPageState extends State<TestFirebaseConnectionPage> {
  String result = 'Not tested';
  bool busy = false;

  Future<void> probe() async {
    setState(() { busy = true; result = 'Checking server...'; });
    var report = '';
    try {
      verifyTestProject();
      final db = FirebaseFirestore.instance;
      final ref = db.collection('testConnectionProbes').doc();
      final snapshot = await db.collection('inventory').limit(1)
          .get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 15));
      report = 'Server read OK; inventory sample: ${snapshot.docs.length}\n';
      await ref.set({'checkedAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      report += 'Server write acknowledged\n';
      await ref.delete().timeout(const Duration(seconds: 15));
      report += 'Probe cleanup acknowledged';
    } catch (error) {
      report += testError(error);
      report += '\nA timed-out write may still be pending.';
    }
    if (mounted) setState(() { result = report; busy = false; });
  }

  @override
  Widget build(BuildContext context) {
    String actual;
    try { actual = Firebase.app().options.projectId; } catch (_) { actual = 'Not initialized'; }
    return Scaffold(
      appBar: AppBar(title: const Text('Firebase connection — TEST')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Expected project: inventorypro-test'),
        SelectableText('Actual project: $actual'),
        if (widget.startupError != null) SelectableText(widget.startupError!),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy || actual != testProjectId || widget.startupError != null ? null : probe,
          child: const Text('Test server read and write')),
        const Text('Creates and deletes one dummy probe document in the test project only.'),
        const SizedBox(height: 16),
        SelectableText(result),
      ]),
    );
  }
}
