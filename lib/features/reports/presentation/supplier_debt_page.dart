import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

typedef _Doc = QueryDocumentSnapshot<Map<String, dynamic>>;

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
  const SupplierDebtPage({super.key, this.purchaseId});
  final String? purchaseId;
  @override
  State<SupplierDebtPage> createState() => _SupplierDebtPageState();
}

class _SupplierDebtPageState extends State<SupplierDebtPage> {
  final collection = FirebaseFirestore.instance.collection('transactions');
  String query = '';
  String city = '';
  late bool settled = widget.purchaseId != null;
  bool busy = false;

  Future<void> pay(List<_Doc> docs) async {
    final balance = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
    String input = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add supplier payment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Outstanding: ${_money(balance)}'),
          const Text('Oldest purchase first. Payment date: today.'),
          TextField(keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount (Rs)'), onChanged: (v) => input = v),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Record payment')),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    final value = double.tryParse(input);
    if (value == null || !value.isFinite || value <= 0 || value > balance / 100 || (value * 100).round() == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invalid payment amount.')));
      return;
    }
    setState(() => busy = true);
    try {
      final now = Timestamp.now();
      final paymentId = collection.doc().id;
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = <DocumentSnapshot<Map<String, dynamic>>>[];
        for (final doc in docs.where((doc) => _due(doc.data()) > 0)) {
          current.add(await tx.get(doc.reference));
        }
        var remaining = (value * 100).round();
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
          tx.update(doc.reference, {'supplierPayments': FieldValue.arrayUnion([{'id': paymentId, 'date': now, 'paise': applied}])});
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

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: collection.where('type', isEqualTo: 'Purchase').snapshots(includeMetadataChanges: true),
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
      final total = filtered.expand((entry) => entry.value).fold<int>(0, (runningTotal, doc) => runningTotal + _due(doc.data()));
      final verified = !data.metadata.isFromCache && !data.metadata.hasPendingWrites;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Supplier Debt', style: Theme.of(context).textTheme.headlineSmall),
        Card(child: ListTile(title: const Text('Total outstanding'), subtitle: Text(_money(total), style: Theme.of(context).textTheme.headlineMedium))),
        TextField(decoration: const InputDecoration(labelText: 'Search supplier or city', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => query = v.toLowerCase())),
        DropdownButton<String>(value: cities.contains(city) ? city : '', items: ['', ...cities].map((v) => DropdownMenuItem(value: v, child: Text(v.isEmpty ? 'All cities' : v))).toList(), onChanged: (v) => setState(() => city = v ?? '')),
        SwitchListTile(title: const Text('Include settled suppliers'), value: settled, onChanged: (v) => setState(() => settled = v)),
        if (!verified) const Text('Offline estimate. Connect to record payments.'),
        for (final entry in filtered) supplierCard(entry.value, verified),
      ]);
    },
  );

  Widget supplierCard(List<_Doc> docs, bool verified) {
    docs.sort((a, b) {
      final order = _date(a.data()).compareTo(_date(b.data()));
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    final first = docs.first.data();
    final total = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _purchaseValue(doc.data()));
    final paid = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _paid(doc.data()));
    final due = total - paid;
    if (!settled && due <= 0) {
      return const SizedBox.shrink();
    }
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
            events.add((date: at.toDate(), label: 'Supplier payment', change: -_number(p['paise'])));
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
      history.add(ListTile(title: Text(event.label), subtitle: Text('${_day(event.date)} · Balance ${_money(running)}'), trailing: Text(_money(event.change))));
    }
    return Card(child: ExpansionTile(
      key: PageStorageKey(_key(first)),
      initiallyExpanded: widget.purchaseId != null,
      title: Text('${first['party']}'),
      subtitle: Text('${first['city']} · ${docs.length} purchases'),
      trailing: Text(_money(due)),
      children: [
        ListTile(title: const Text('Total purchases'), trailing: Text(_money(total))),
        ListTile(title: const Text('Total paid'), trailing: Text(_money(paid))),
        FilledButton.icon(onPressed: busy || !verified || due <= 0 ? null : () => pay(docs), icon: const Icon(Icons.add), label: const Text('Add payment')),
        ExpansionTile(initiallyExpanded: widget.purchaseId != null, title: const Text('Purchase history'), children: [
          for (final doc in docs.reversed)
            ExpansionTile(initiallyExpanded: doc.id == widget.purchaseId, title: Text('${_day(_date(doc.data()))} · ${doc.data()['productName']}'), subtitle: Text('Outstanding ${_money(_due(doc.data()))}'), children: [
              ListTile(title: const Text('Purchase'), trailing: Text(_money(_purchaseValue(doc.data())))),
              ListTile(title: const Text('Paid'), trailing: Text(_money(_paid(doc.data())))),
            ]),
        ]),
        ExpansionTile(title: const Text('Payment ledger'), children: history.reversed.toList()),
      ],
    ));
  }
}
