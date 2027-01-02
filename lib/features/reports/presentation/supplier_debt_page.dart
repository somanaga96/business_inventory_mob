import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../inventory/application/controllers/inventory_controller.dart';

typedef _Doc = HistoryRecord;

int _number(Object? value) => value is num ? value.round() : 0;
String _money(int paise) => 'Rs ${(paise / 100).toStringAsFixed(2)}';
String _key(Map<String, dynamic> d) => "${d['party'].toString().trim().toLowerCase()}\u0000${d['city'].toString().trim().toLowerCase()}";
DateTime _date(Map<String, dynamic> d) => (d['transactionDate'] as Timestamp).toDate();
String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';
int _purchaseValue(Map<String, dynamic> d) => d['purchaseAmountPaise'] is num ? _number(d['purchaseAmountPaise']) : (((d['quantity'] as num?) ?? 0) * ((d['unitPrice'] as num?) ?? 0) * 100).round();
int _initialPaid(Map<String, dynamic> d) => d['supplierInitialPaidPaise'] is num ? _number(d['supplierInitialPaidPaise']) : _purchaseValue(d);
int _paid(Map<String, dynamic> d) {
  final payments = d['supplierPayments'];
  return _initialPaid(d) + (payments is List ? payments.whereType<Map>().fold<int>(0, (runningTotal, p) => runningTotal + _number(p['paise'])) : 0);
}
int _due(Map<String, dynamic> d) => _purchaseValue(d) - _paid(d);

class SupplierDebtPage extends StatefulWidget {
  const SupplierDebtPage({super.key, this.purchaseId, this.controller, this.localHistory});
  final TestLiveShadowSync? localHistory;
  final InventoryController? controller;
  final String? purchaseId;
  @override
  State<SupplierDebtPage> createState() => _SupplierDebtPageState();
}

class _SupplierDebtPageState extends State<SupplierDebtPage> {
  final collection = FirebaseFirestore.instance.collection('transactions');
  late final records = widget.localHistory != null && widget.controller != null
      ? widget.localHistory!.debtRecords(widget.controller!.diagnostics, 'Supplier Debt').map((docs) => (
        docs: docs.where((doc) => doc.data()['type'] == 'Purchase').toList(), verified: true))
      : (widget.controller?.supplierPurchases ?? collection.where('type', isEqualTo: 'Purchase').snapshots(includeMetadataChanges: true))
        .map((snapshot) => (docs: snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList(),
          verified: !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites));
  String query = '';
  String city = '';
  late int status = widget.purchaseId != null ? 2 : 0;
  bool busy = false;

  Future<void> pay(List<_Doc> docs) async {
    final balance = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
    if (busy) return;
    final pending = docs.where((doc) => _due(doc.data()) > 0).toList();
    if (pending.isEmpty) return;
    final amountController = TextEditingController();
    String? payer;
    String target = pending.any((doc) => doc.id == widget.purchaseId) ? widget.purchaseId! : 'overall';
    int maximum() => target == 'overall' ? balance : _due(pending.firstWhere((doc) => doc.id == target).data());
    int? entered() {
      final value = double.tryParse(amountController.text);
      if (value == null || !value.isFinite || value <= 0 || value > maximum() / 100) return null;
      final paise = (value * 100).round();
      return paise > 0 ? paise : null;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (context, refresh) => AlertDialog(
        title: const Text('Add supplier payment'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Outstanding: ${_money(balance)}'),
          const SizedBox(height: 12),
          const Text('Paid from'),
          Wrap(spacing: 8, children: [
            for (final name in ['Admin', 'Driver'])
              ChoiceChip(label: Text('$name cash'), selected: payer == name, onSelected: (_) => refresh(() => payer = name)),
          ]),
          const SizedBox(height: 12),
          const Text('Apply payment to'),
          DropdownButton<String>(isExpanded: true, value: target, items: [
            const DropdownMenuItem(value: 'overall', child: Text('Overall debt (oldest first)')),
            for (final doc in pending)
              DropdownMenuItem(value: doc.id, child: Text('${_day(_date(doc.data()))} · ${doc.data()['productName']} · ${_money(_due(doc.data()))}', overflow: TextOverflow.ellipsis)),
          ], onChanged: (v) => refresh(() => target = v ?? 'overall')),
          Row(children: [
            Expanded(child: TextField(controller: amountController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount (Rs)'), onChanged: (_) => refresh(() {}))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: () => refresh(() => amountController.text = (maximum() / 100).toStringAsFixed(2)), child: const Text('Pay full')),
          ]),
          Text('Maximum: ${_money(maximum())}'),
          const Divider(),
          Text('Remaining overall debt: ${_money(balance - (entered() ?? 0))}', style: const TextStyle(fontWeight: FontWeight.bold)),
          if (target != 'overall') Text('Selected debt remaining: ${_money(maximum() - (entered() ?? 0))}'),
          if (payer != null && entered() != null) Text('${_money(entered()!)} will be deducted from $payer cash.'),
          if (amountController.text.isNotEmpty && entered() == null) Text('Enter a valid payment amount.', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const Text('Payment date: today.'),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: payer == null || entered() == null ? null : () => Navigator.pop(ctx, true), child: const Text('Record payment')),
        ],
      )),
    );
    final paymentPaise = entered();
    amountController.dispose();
    if (!mounted || confirmed != true || busy || payer == null || paymentPaise == null) {
      return;
    }
    final selected = target == 'overall' ? pending : pending.where((doc) => doc.id == target).toList();
    final limit = selected.fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
    if (paymentPaise > limit) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invalid payment amount.')));
      return;
    }
    setState(() => busy = true);
    try {
      final now = Timestamp.now();
      final paymentId = collection.doc().id;
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = <DocumentSnapshot<Map<String, dynamic>>>[];
        for (final doc in selected) {
          current.add(await tx.get(doc.reference));
        }
        var remaining = paymentPaise;
        for (final doc in current) {
          final data = doc.data();
          if (data == null || _key(data) != _key(docs.first.data()) || data['supplierInitialPaidPaise'] == null) {
            throw StateError('Supplier records changed. Reload first.');
          }
          final due = _due(data);
          if (due <= 0 || remaining <= 0) {
            continue;
          }
          final applied = remaining < due ? remaining : due;
          tx.update(doc.reference, {'supplierPayments': FieldValue.arrayUnion([{'id': paymentId, 'date': now, 'paise': applied, 'paidFrom': payer}])});
          remaining -= applied;
        }
        if (remaining != 0) {
          throw StateError('Outstanding balance changed. Reload first.');
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment recorded.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Payment failed: $error')));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> correctPurchase(_Doc doc, {required bool remove}) async {
    final d = doc.data();
    final quantity = TextEditingController(text: '${d['quantity']}');
    final amount = TextEditingController(text: (_purchaseValue(d) / 100).toStringAsFixed(2));
    final paid = _paid(d);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(remove ? 'Delete purchase?' : 'Edit purchase'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${d['productName']} · ${_day(_date(d))}'),
          Text('Paid: ${_money(paid)} · Due: ${_money(_due(d))}'),
          if (remove)
            const Text('Stock and recorded payments will be reversed. No actual money is refunded.')
          else ...[
            TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Total purchase amount (Rs)')),
            const Text('Existing supplier payments will be preserved.'),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(remove ? 'Delete' : 'Save')),
        ],
      ),
    );
    final qty = int.tryParse(quantity.text);
    final total = double.tryParse(amount.text);
    quantity.dispose();
    amount.dispose();
    if (!mounted || confirmed != true) return;
    setState(() => busy = true);
    try {
      final controller = InventoryController();
      final change = _number(d['change']);
      if (remove) {
        await controller.deleteStockMovement(transactionId: doc.id, productId: '${d['productId']}', change: change, confirmedSupplierPaidPaise: paid);
      } else {
        if (qty == null || qty <= 0 || total == null || !total.isFinite || total <= 0 || total > 1000000000 || (total * 100).round() < paid) {
          throw StateError('Enter valid quantity and total not below recorded payments.');
        }
        await controller.updateStockMovement(transactionId: doc.id, productId: '${d['productId']}', oldChange: change, quantity: qty, type: 'Purchase', unitPrice: (total * 100).round() / 100 / qty, party: '${d['party']}', city: '${d['city']}', note: '${d['note'] ?? ''}', date: _date(d));
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(remove ? 'Purchase deleted.' : 'Purchase updated.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<({List<HistoryRecord> docs, bool verified})>(
    stream: records,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Unable to load supplier debt.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.data!;
      final groups = <String, List<_Doc>>{};
      final cities = <String>{};
      for (final doc in data.docs) {
        final d = doc.data();
        if ((d['party']?.toString().trim() ?? '').isEmpty || (d['city']?.toString().trim() ?? '').isEmpty || d['transactionDate'] is! Timestamp) {
          continue;
        }
        cities.add(d['city'].toString().trim().toLowerCase());
        groups.putIfAbsent(_key(d), () => []).add(doc);
      }
      final filtered = groups.entries.where((entry) => (widget.purchaseId == null || entry.value.any((doc) => doc.id == widget.purchaseId)) && entry.key.contains(query.trim()) && (city.isEmpty || entry.value.first.data()['city'].toString().trim().toLowerCase() == city)).toList();
      final visible = filtered.where((entry) {
        final due = entry.value.fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
        return status == 2 || (status == 0 ? due > 0 : due <= 0);
      }).toList();
      final purchases = filtered.expand((entry) => entry.value).fold<int>(0, (runningTotal, doc) => runningTotal + _purchaseValue(doc.data()));
      final total = filtered.expand((entry) => entry.value).fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
      final verified = data.verified;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Supplier Debt', style: Theme.of(context).textTheme.headlineSmall),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Total outstanding'),
          Text(_money(total), style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
          const Divider(),
          Row(children: [
            Expanded(child: _metric('Total purchases', purchases)),
            Expanded(child: _metric('Total paid', purchases - total)),
          ]),
        ]))),
        TextField(decoration: const InputDecoration(labelText: 'Search supplier or city', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => query = v.toLowerCase())),
        DropdownButton<String>(value: cities.contains(city) ? city : '', items: ['', ...cities].map((v) => DropdownMenuItem(value: v, child: Text(v.isEmpty ? 'All cities' : v))).toList(), onChanged: (v) => setState(() => city = v ?? '')),
        Wrap(spacing: 8, children: [
          for (var i = 0; i < 3; i++)
            ChoiceChip(label: Text(['Pending', 'Settled', 'All'][i]), selected: status == i, onSelected: (_) => setState(() => status = i)),
        ]),
        if (!verified) const Text('Offline estimate. Connect to record payments.'),
        if (visible.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No matching suppliers.')),
        for (final entry in visible) supplierCard(entry.value, verified),
      ]);
    },
  );

  Widget _metric(String label, int amount) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: Theme.of(context).textTheme.bodySmall),
    Text(_money(amount), style: const TextStyle(fontWeight: FontWeight.bold)),
  ]);

  Widget supplierCard(List<_Doc> docs, bool verified) {
    docs.sort((a, b) {
      final order = _date(a.data()).compareTo(_date(b.data()));
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    final first = docs.first.data();
    final total = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _purchaseValue(doc.data()));
    final paid = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _paid(doc.data()));
    final due = total - paid;
    final progress = total > 0 ? (paid / total).clamp(0.0, 1.0).toDouble() : 0.0;
    final scheme = Theme.of(context).colorScheme;
    final events = <({DateTime date, String label, int change})>[];
    for (final doc in docs) {
      final d = doc.data();
      events.add((date: _date(d), label: '${d['productName']} purchase', change: _purchaseValue(d)));
      final initial = _initialPaid(d);
      if (initial > 0) {
        events.add((date: _date(d), label: 'Initial payment', change: -initial));
      }
      final payments = d['supplierPayments'];
      if (payments is List) {
        for (final p in payments.whereType<Map>()) {
          final at = p['date'];
          if (at is Timestamp) {
            events.add((date: at.toDate(), label: 'Supplier payment · ${p['paidFrom'] ?? 'Source not recorded'}', change: -_number(p['paise'])));
          }
        }
      }
    }
    events.sort((a, b) {
      final order = a.date.compareTo(b.date);
      return order == 0 ? b.change.compareTo(a.change) : order;
    });
    var running = 0;
    final history = <Widget>[];
    for (final event in events) {
      running += event.change;
      history.add(ListTile(dense: true, visualDensity: VisualDensity.compact, title: Text(event.label), subtitle: Text('${_day(event.date)} · Balance ${_money(running)}'), trailing: Text(_money(event.change))));
    }
    return Card(child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(child: Text(first['party'].toString().trim().substring(0, 1).toUpperCase())),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${first['party']}', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('${first['city']} · ${docs.length} purchases', style: Theme.of(context).textTheme.bodySmall),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            const Text('Outstanding', style: TextStyle(fontSize: 11)),
            Text(_money(due), style: TextStyle(fontWeight: FontWeight.bold, color: due > 0 ? scheme.error : Colors.green)),
          ]),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 12, runSpacing: 4, children: [
          Text('Paid ${(progress * 100).toStringAsFixed(1)}%'),
          Text('${_money(paid)} / ${_money(total)}'),
        ]),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: progress, color: Colors.green, backgroundColor: scheme.errorContainer, borderRadius: BorderRadius.circular(6)),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: busy || !verified || due <= 0 ? null : () => pay(docs), icon: const Icon(Icons.add), label: const Text('Add payment'))),
        ExpansionTile(
          key: PageStorageKey(_key(first)),
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: widget.purchaseId != null,
          title: const Text('Details'),
          children: [
            const Align(alignment: Alignment.centerLeft, child: Text('Purchase history', style: TextStyle(fontWeight: FontWeight.bold))),
            for (final doc in docs.reversed)
              Card(child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${doc.data()['productName']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('${_day(_date(doc.data()))} · ${doc.data()['quantity']} × ${doc.data()['unitPrice']}', style: Theme.of(context).textTheme.bodySmall),
                  ])),
                  Text(_money(_purchaseValue(doc.data()))),
                ]),
                const SizedBox(height: 6),
                Wrap(spacing: 12, children: [
                  Text('Paid ${_money(_paid(doc.data()))}', style: const TextStyle(color: Colors.green)),
                  Text('Due ${_money(_due(doc.data()))}', style: TextStyle(color: scheme.error)),
                ]),
                const Divider(),
                Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                  TextButton.icon(onPressed: busy || !verified ? null : () => correctPurchase(doc, remove: false), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
                  TextButton.icon(onPressed: busy || !verified ? null : () => correctPurchase(doc, remove: true), style: TextButton.styleFrom(foregroundColor: scheme.error), icon: const Icon(Icons.delete_outline), label: const Text('Delete')),
                ]),
              ]))),
            ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Payment ledger'), children: history.reversed.toList()),
          ],
        ),
      ]),
    ));
  }
}
