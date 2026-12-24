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
            const Card(child: ListTile(title: Text('Cash balance not configured'), subtitle: Text('Opening allocation, sales attribution and transfers must be configured before a reliable balance can be shown.'))),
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
