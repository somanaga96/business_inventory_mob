import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'test_auth_gate.dart';
import 'test_firebase_connection.dart';

class TestDataGeneratorPage extends StatefulWidget {
  const TestDataGeneratorPage({super.key});
  @override
  State<TestDataGeneratorPage> createState() => _TestDataGeneratorPageState();
}

class _TestDataGeneratorPageState extends State<TestDataGeneratorPage> {
  bool busy = false;
  String status = 'Ready. Use an empty test database only.';

  Future<void> generate() async {
    setState(() { busy = true; status = 'Checking test database...'; });
    try {
      verifyTestAccount();
      final db = FirebaseFirestore.instance;
      const server = GetOptions(source: Source.server);
      final marker = db.collection('testFixtures').doc('baseline_v1');
      if ((await marker.get(server)).exists ||
          (await db.collection('inventory').limit(1).get(server)).docs.isNotEmpty ||
          (await db.collection('transactions').limit(1).get(server)).docs.isNotEmpty) {
        throw StateError('Database already contains data or a previous fixture attempt. Generation blocked.');
      }
      await db.runTransaction((tx) async {
        if ((await tx.get(marker)).exists) throw StateError('Generation already started.');
        tx.set(marker, {'status': 'running', 'createdAt': FieldValue.serverTimestamp()});
      });
      final now = DateTime.now();
      final quantities = List<int>.filled(20, 500);
      final names = ['Egg', 'Sting', 'Sprite', 'Mirinda', 'ThumsUp', 'Jeera', 'Mango', 'Slice', ...List.generate(12, (i) => 'Test snack ${i + 1}')];
      double cost(int i) => 5.0 + i;
      String id(int i) => 'fixture_product_$i';
      final rows = <MapEntry<String, Map<String, dynamic>>>[];
      for (var i = 0; i < 20; i++) {
        rows.add(MapEntry('fixture_open_$i', {
          'productId': id(i), 'productName': names[i], 'quantity': 500,
          'purchaseQuantity': 500, 'change': 500, 'type': 'Purchase',
          'recordType': 'purchase', 'unitPrice': cost(i), 'buyPrice': cost(i),
          'mrp': cost(i), 'purchaseAmountPaise': (500 * cost(i) * 100).round(),
          'party': 'Test supplier ${i % 5 + 1}', 'city': 'Test city',
          'note': 'Fixture opening stock', 'inventoryAfter': 500,
          'transactionDate': Timestamp.fromDate(now.subtract(const Duration(days: 30))),
          'createdAt': Timestamp.fromDate(now.subtract(const Duration(days: 30))),
        }));
      }
      for (var order = 0; order < 200; order++) {
        final date = now.subtract(Duration(days: 29 - order * 29 ~/ 199));
        for (var line = 0; line < 6; line++) {
          final i = (order * 6 + line) % 20;
          final qty = line + 1;
          quantities[i] -= qty;
          final price = cost(i) + 2;
          final credit = order % 8 == 0;
          final paid = credit ? 0.0 : qty * price;
          rows.add(MapEntry('fixture_sale_${order}_$line', {
            'productId': id(i), 'productName': names[i], 'quantity': qty,
            'change': -qty, 'type': 'Sale', 'recordType': 'inventory_transaction',
            'unitPrice': price, 'mrp': cost(i), 'party': 'Test customer ${order % 30 + 1}',
            'city': 'Test city', 'note': 'TEST-${order + 1}', 'isCredit': credit,
            'debtStatus': credit ? 'open' : 'paid', 'creditPaidAmount': paid,
            'initialPaidAmount': paid, 'driverCollected': false,
            'inventoryAfter': quantities[i], 'transactionDate': Timestamp.fromDate(date),
            'createdAt': Timestamp.fromDate(date),
          }));
        }
      }
      final inventoryBatch = db.batch();
      for (var i = 0; i < 20; i++) {
        inventoryBatch.set(db.collection('inventory').doc(id(i)), {
          'name': names[i], 'category': i == 0 ? 'Egg' : i < 8 ? 'Cool Drinks' : 'Snacks',
          'quantity': quantities[i], 'price': cost(i), 'minStock': 10,
          'aliases': <String>[], 'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      verifyTestAccount();
      await inventoryBatch.commit();
      for (var start = 0; start < rows.length; start += 200) {
        verifyTestAccount();
        final batch = db.batch();
        for (final row in rows.skip(start).take(200)) {
          batch.set(db.collection('transactions').doc(row.key), row.value);
        }
        await batch.commit();
        if (mounted) setState(() => status = 'Saved ${(start + 200).clamp(0, rows.length)} / ${rows.length} transactions');
      }
      await marker.update({'status': 'complete', 'transactions': rows.length});
      if (mounted) setState(() => status = 'Complete: 20 products, 200 orders, 1200 sale lines, 20 opening purchases, 25 credit orders.');
    } catch (error) {
      if (mounted) setState(() => status = testError(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Test Data Generator')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('inventorypro-test only. Generates synthetic inventory and 30 days of sales. Do not use while other devices are editing.'),
      const SizedBox(height: 16),
      FilledButton(onPressed: busy ? null : generate, child: const Text('Generate test data')),
      if (busy) const LinearProgressIndicator(),
      SelectableText(status),
    ]),
  );
}
