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
            if (at.isBefore(start) || !at.isBefore(end)) continue;
            final paid = d['type'] == 'Expense' && d['expensePaidByDriver'] == true
                ? (((d['quantity'] as num?) ?? 1) * ((d['unitPrice'] as num?) ?? 0) * 100).round()
                : (d['driverPaidPaise'] as num?)?.round() ?? 0;
            if (paid <= 0 || !['Purchase', 'Expense'].contains(d['type'])) continue;
            rows.add((at: at, label: '${d['productName'] ?? d['type']} · ${d['type']}', amount: -paid));
          }
          rows.sort((a, b) => b.at.compareTo(a.at));
          final spent = rows.fold<int>(0, (total, row) => total - row.amount);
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
            if (rows.isEmpty) const ListTile(title: Text('No driver-paid entries today')),
            for (final row in rows) Card(child: ListTile(
              title: Text(row.label),
              subtitle: Text('Recorded by Admin · ${TimeOfDay.fromDateTime(row.at).format(context)}'),
              trailing: Text(money(row.amount)),
            )),
          ]);
        },
      ),
    );
  }
}
