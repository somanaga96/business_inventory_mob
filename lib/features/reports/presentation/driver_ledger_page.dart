import '../../../app_exports.dart';

class DriverLedgerPage extends StatelessWidget {
  const DriverLedgerPage({super.key});
  String money(int value) => 'Rs ${(value / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day + 1);
    return Scaffold(
      appBar: AppBar(title: const Text('Daily business ledger')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('transactions').snapshots(includeMetadataChanges: true),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Center(child: Text('Unable to load ledger'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final rows = <({DateTime at, String label, int amount})>[];
          for (final doc in snapshot.data!.docs) {
            final d = doc.data();
            final stamp = d['transactionDate'] ?? d['createdAt'];
            if (stamp is! Timestamp) continue;
            final at = stamp.toDate();
            if (d['type'] == 'Sale') {
              final customer = '${d['party'] ?? 'Customer'}';
              if (d['driverCollected'] == true && !at.isBefore(start) && at.isBefore(end)) {
                final initial = d['initialPaidAmount'];
                if (initial is num && initial > 0) {
                  rows.add((at: at, label: '$customer · Sales receipt', amount: (initial * 100).round()));
                }
              }
              final payments = d['creditPayments'];
              if (payments is List) {
                for (final payment in payments) {
                  if (payment is! Map || payment['driverCollected'] != true) continue;
                  final date = payment['date'];
                  final amount = payment['amount'];
                  if (date is! Timestamp || amount is! num || amount <= 0) continue;
                  final paidAt = date.toDate();
                  if (!paidAt.isBefore(start) && paidAt.isBefore(end)) {
                    rows.add((at: paidAt, label: '$customer · Credit collection', amount: (amount * 100).round()));
                  }
                }
              }
              continue;
            }
            if (at.isBefore(start) || !at.isBefore(end)) continue;
            final paid = d['type'] == 'Expense' && d['expensePaidByDriver'] == true
                ? (((d['quantity'] as num?) ?? 1) * ((d['unitPrice'] as num?) ?? 0) * 100).round()
                : (d['driverPaidPaise'] as num?)?.round() ?? 0;
            if (paid <= 0 || !['Purchase', 'Expense'].contains(d['type'])) continue;
            rows.add((at: at, label: '${d['productName'] ?? d['type']} · ${d['type']}', amount: -paid));
          }
          rows.sort((a, b) => b.at.compareTo(a.at));
          final spent = rows.where((row) => row.amount < 0).fold<int>(0, (total, row) => total - row.amount);
          final received = rows.where((row) => row.amount > 0).fold<int>(0, (total, row) => total + row.amount);
          return ListView(padding: const EdgeInsets.all(12), children: [
            Text('${now.day}/${now.month}/${now.year}', style: Theme.of(context).textTheme.titleMedium),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('cashSettlements')
                  .where('date', isEqualTo: '${DateTime(now.year, now.month, now.day - 1).year}-${DateTime(now.year, now.month, now.day - 1).month.toString().padLeft(2, '0')}-${DateTime(now.year, now.month, now.day - 1).day.toString().padLeft(2, '0')}')
                  .snapshots(includeMetadataChanges: true),
              builder: (context, openingSnapshot) {
                if (openingSnapshot.hasError) {
                  return const Card(child: ListTile(title: Text('Opening cash unavailable')));
                }
                if (!openingSnapshot.hasData) {
                  return const Card(child: ListTile(title: Text('Loading opening cash...')));
                }
                final docs = openingSnapshot.data!.docs;
                final previous = docs.length == 1 ? docs.single.data() : null;
                final counted = previous?['counted'];
                final returned = previous?['returned'];
                final expected = previous?['expected'];
                final approved = previous?['status'] == 'Approved';
                final valid = approved && counted is num && returned is num &&
                    expected is num && counted == expected && returned >= 0 && counted >= returned;
                return Card(child: ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: const Text('Opening cash'),
                  trailing: Text(valid ? money((counted - returned).round()) : 'Pending'),
                  subtitle: Text(valid
                      ? (openingSnapshot.data!.metadata.isFromCache ? 'Previous approved settlement · Offline' : 'Previous day approved settlement')
                      : previous == null ? 'No previous-day settlement. Admin allocation required.'
                      : approved ? 'Cash difference requires reconciliation.'
                      : 'Waiting for previous-day settlement approval.'),
                ));
              },
            ),
            const Card(child: ListTile(title: Text('Running cash balance not configured'), subtitle: Text('Sales attribution and transfers must be configured before a reliable balance can be shown.'))),
            if (snapshot.data!.metadata.isFromCache) const Text('Offline data'),
            Card(child: ListTile(title: const Text('Recorded driver-paid purchases and expenses'), trailing: Text(money(spent)))),
            Card(child: ListTile(title: const Text('Sales and credit collected'), trailing: Text(money(received)))),
            if (rows.isEmpty) const ListTile(title: Text('No driver-paid entries today')),
            for (final row in rows) Card(child: ListTile(
              title: Text(row.label),
              subtitle: Text(' ${row.amount < 0 ? 'Recorded by Admin' : 'Collected by Driver'} · ${TimeOfDay.fromDateTime(row.at).format(context)}'),
              trailing: Text(money(row.amount)),
            )),
          ]);
        },
      ),
    );
  }
}
