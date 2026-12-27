import '../../bills/presentation/daily_collection_summary.dart';
import '../../../app_exports.dart';

class DriverLedgerPage extends StatefulWidget {
  const DriverLedgerPage({super.key, this.admin = false, this.overall, this.embedded = false, this.category, this.summaryOnly = false, this.summaryDate, this.controller});
  final InventoryController? controller;
  final bool admin;
  final int? overall;
  final bool embedded;
  final String? category;
  final bool summaryOnly;
  final DateTime? summaryDate;
  @override
  State<DriverLedgerPage> createState() => _DriverLedgerPageState();
}

class _DriverLedgerPageState extends State<DriverLedgerPage> {
  final account = FirebaseFirestore.instance.collection('cashBook').doc('driver');
  Stream<QuerySnapshot<Map<String, dynamic>>> _watch(CollectionReference<Map<String, dynamic>> ref) =>
      widget.controller?.financialCollection(ref) ?? ref.snapshots(includeMetadataChanges: true);
  late final configStream = widget.controller?.financialDocument(account) ?? account.snapshots(includeMetadataChanges: true);
  late final transferStream = _watch(account.collection('transfers'));
  late final settlementStream = _watch(FirebaseFirestore.instance.collection('cashSettlements'));
  late final withdrawalStream = _watch(FirebaseFirestore.instance.collection('cashBook').doc('main').collection('entries'));
  late final transactionStream = _watch(FirebaseFirestore.instance.collection('transactions'));
  String filter = 'All';
  bool get admin => widget.admin;
  String money(int value) => 'Rs ${(value / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final content = StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: configStream,
      builder: (context, config) {
        if (config.hasError) return const Text('Driver account unavailable');
        if (!config.hasData) return const CircularProgressIndicator();
        final data = config.data!.data();
        final cutoff = data?['start'];
        final initial = data?['opening'];
        if (cutoff is! Timestamp || initial is! num) {
          return Column(children: [
            const ListTile(title: Text('Driver opening allocation required')),
            if (admin) OutlinedButton(onPressed: config.data!.metadata.isFromCache ? null : () => allocate(context, account), child: const Text('Set current driver cash')),
          ]);
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: transferStream,
          builder: (context, transfers) {
            if (transfers.hasError) return const Text('Transfers unavailable');
            if (!transfers.hasData) return const CircularProgressIndicator();
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: settlementStream,
              builder: (context, settlements) {
                if (settlements.hasError) return const Text('Settlements unavailable');
                if (!settlements.hasData) return const CircularProgressIndicator();
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: withdrawalStream,
                  builder: (context, withdrawals) {
                    if (withdrawals.hasError) return const Text('Withdrawals unavailable');
                    if (!withdrawals.hasData) return const CircularProgressIndicator();
                    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: transactionStream,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Center(child: Text('Unable to load ledger'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final now = DateTime.now();
          final day = widget.summaryDate ?? now;
          final start = DateTime(day.year, day.month, day.day);
          final end = DateTime(day.year, day.month, day.day + 1);
          final rows = <({DateTime at, String label, int amount})>[];
          final beforeSetup = <({DateTime at, String label, int amount})>[];
          for (final doc in snapshot.data!.docs) {
            final d = doc.data();
            final stamp = d['transactionDate'] ?? d['createdAt'];
            if (stamp is! Timestamp) continue;
            final at = stamp.toDate();
            if (d['type'] == 'Sale') {
              final customer = '${d['party'] ?? 'Customer'}';
              // Admin confirmed all legacy sales on 24 Dec 2026 were driver sales.
              final confirmedLegacy = d['driverCollected'] == null &&
                  at.year == 2026 && at.month == 12 && at.day == 24;
              if ((d['driverCollected'] == true || confirmedLegacy) && !at.isAfter(now)) {
                final initial = d['initialPaidAmount'];
                final amount = initial is num ? initial : d['isCredit'] != true
                    ? ((d['quantity'] as num? ?? 0) * (d['unitPrice'] as num? ?? 0))
                    : 0;
                if (amount > 0) {
                  final receipt = (at: at, label: '$customer · Sales receipt', amount: (amount * 100).round());
                  if (!at.isBefore(cutoff.toDate())) {
                    rows.add(receipt);
                  } else if (!at.isBefore(start) && at.isBefore(end)) {
                    beforeSetup.add(receipt);
                  }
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
                  if (!paidAt.isBefore(cutoff.toDate()) && !paidAt.isAfter(now)) {
                    rows.add((at: paidAt, label: '$customer · Credit collection', amount: (amount * 100).round()));
                  }
                }
              }
              continue;
            }
            if (d['type'] == 'Purchase') {
              final payments = d['supplierPayments'];
              if (payments is List) {
                for (final payment in payments.whereType<Map>()) {
                  final date = payment['date'];
                  final amount = payment['paise'];
                  if (payment['paidFrom'] != 'Driver' || date is! Timestamp || amount is! num || amount <= 0) continue;
                  final paidAt = date.toDate();
                  if (paidAt.isAfter(now)) continue;
                  final row = (at: paidAt, label: '${d['party'] ?? 'Supplier'} · Supplier repayment', amount: -amount.round());
                  if (!paidAt.isBefore(cutoff.toDate())) {
                    rows.add(row);
                  } else if (!paidAt.isBefore(start) && paidAt.isBefore(end)) {
                    beforeSetup.add(row);
                  }
                }
              }
            }
            if (at.isAfter(now)) continue;
            final paid = d['type'] == 'Expense' && d['expensePaidByDriver'] == true
                ? (((d['quantity'] as num?) ?? 1) * ((d['unitPrice'] as num?) ?? 0) * 100).round()
                : (d['driverPaidPaise'] as num?)?.round() ?? 0;
            if (paid <= 0 || !['Purchase', 'Expense'].contains(d['type'])) continue;
            // Older purchase forms stored the time the form opened, or midnight.
            // Use creation time for same-day entries saved after account setup.
            final created = d['createdAt'];
            final createdTime = created is Timestamp ? created.toDate() : null;
            final sameDay = createdTime != null &&
                createdTime.year == at.year && createdTime.month == at.month &&
                createdTime.day == at.day;
            final effective = at.isBefore(cutoff.toDate()) && sameDay &&
                !createdTime.isBefore(cutoff.toDate())
                ? createdTime : at;
            final entry = (at: effective, label: '${d['productName'] ?? d['type']} · ${d['type']}', amount: -paid);
            if (!effective.isBefore(cutoff.toDate()) && !effective.isAfter(now)) {
              rows.add(entry);
            } else if (!at.isBefore(start) && at.isBefore(end)) {
              beforeSetup.add(entry);
            }
          }
          for (final doc in transfers.data!.docs) {
            final d = doc.data();
            final at = d['at'];
            final amount = d['amount'];
            if (at is Timestamp && amount is num && !at.toDate().isBefore(cutoff.toDate()) && !at.toDate().isAfter(now)) {
              rows.add((at: at.toDate(), label: amount < 0 ? 'Cash returned to Admin' : 'Cash received from Admin', amount: amount.round()));
            }
          }
          for (final doc in settlements.data!.docs) {
            final d = doc.data();
            final at = d['reviewedAt'];
            final amount = d['returned'];
            if (d['status'] == 'Approved' && at is Timestamp && amount is num && !at.toDate().isBefore(cutoff.toDate()) && !at.toDate().isAfter(now)) {
              rows.add((at: at.toDate(), label: 'Cash returned to Admin', amount: -amount.round()));
            }
          }
          for (final doc in withdrawals.data!.docs) {
            final d = doc.data();
            final at = d['at'];
            final amount = d['amount'];
            if (d['kind'] != 'Withdraw cash' || d['driverSource'] != true || at is! Timestamp || amount is! num || amount <= 0 || at.toDate().isAfter(now)) continue;
            final row = (at: at.toDate(), label: '${d['reason'] ?? 'Own use'} · Withdrawal', amount: -amount.round());
            if (!row.at.isBefore(cutoff.toDate())) {
              rows.add(row);
            } else if (!row.at.isBefore(start) && row.at.isBefore(end)) {
              beforeSetup.add(row);
            }
          }
          rows.sort((a, b) => b.at.compareTo(a.at));
          final opening = rows.where((row) => row.at.isBefore(start)).fold<int>(initial.round(), (total, row) => total + row.amount);
          final balance = rows.where((row) => !widget.summaryOnly || row.at.isBefore(end)).fold<int>(initial.round(), (total, row) => total + row.amount);
          final todayRows = [...rows.where((row) => !row.at.isBefore(start) && row.at.isBefore(end)), ...beforeSetup]..sort((a, b) => b.at.compareTo(a.at));
          final spent = todayRows.where((row) => row.amount < 0 && row.label != 'Cash returned to Admin').fold<int>(0, (total, row) => total - row.amount);
          final received = todayRows.where((row) => row.amount > 0 && row.label != 'Cash received from Admin').fold<int>(0, (total, row) => total + row.amount);
          final offline = config.data!.metadata.isFromCache || transfers.data!.metadata.isFromCache || settlements.data!.metadata.isFromCache || snapshot.data!.metadata.isFromCache || withdrawals.data!.metadata.isFromCache;
          final active = widget.category ?? filter;
          final visible = todayRows.where((row) => active == 'All' || (active == 'Purchases' && row.label.endsWith(' · Purchase')) || (active == 'Expenses' && row.label.endsWith(' · Expense')) || (active == 'Withdrawals' && row.label.endsWith(' · Withdrawal')) || (active == 'Sales' && row.amount > 0 && row.label != 'Cash received from Admin') || (active == 'Transfers' && (row.label == 'Cash received from Admin' || row.label == 'Cash returned to Admin'))).toList();
          final purchase = todayRows.where((row) => row.label.endsWith(' · Purchase')).fold<int>(0, (total, row) => total - row.amount);
          final expense = todayRows.where((row) => row.label.endsWith(' · Expense')).fold<int>(0, (total, row) => total - row.amount);
          final withdrawn = todayRows.where((row) => row.label.endsWith(' · Withdrawal')).fold<int>(0, (total, row) => total - row.amount);
          if (admin && widget.category == null) {
            Widget metric(String label, int value) => ListTile(dense: true, visualDensity: VisualDensity.compact, title: Text(label), trailing: Text(money(value)));
            return Column(children: [
              Card(child: ExpansionTile(
                title: const Text('Driver cash in hand (estimated)'),
                subtitle: Text(money(balance), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
                children: [
                  metric('Opening cash today', opening),
                  metric('Sales and credit collected', received),
                  metric('Purchases', -purchase),
                  metric('Expenses', -expense),
                  metric('Withdrawals', -withdrawn),
                  metric('Cash received from Admin', todayRows.where((row) => row.label == 'Cash received from Admin').fold<int>(0, (total, row) => total + row.amount)),
                  metric('Cash returned to Admin', todayRows.where((row) => row.label == 'Cash returned to Admin').fold<int>(0, (total, row) => total + row.amount)),
                  const Divider(),
                  ListTile(dense: true, title: const Text('Initial allocation'), subtitle: Text('${MaterialLocalizations.of(context).formatCompactDate(cutoff.toDate())} · ${TimeOfDay.fromDateTime(cutoff.toDate()).format(context)}'), trailing: Text(money(initial.round()))),
                  OutlinedButton(onPressed: offline ? null : () => correctSetup(context, account, cutoff, initial.round(), rows, beforeSetup), child: const Text('Edit initial setup')),
                  if (beforeSetup.isNotEmpty) const Text('Earlier entries are history only.'),
                  if (offline) const Text('Driver balance may be incomplete (offline).'),
                ],
              )),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: offline ? null : () => transfer(context, account), icon: const Icon(Icons.swap_horiz), label: const Text('Give cash to driver'))),
              SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: offline || balance <= 0 ? null : () => receive(context, account, balance), icon: const Icon(Icons.call_received), label: const Text('Receive cash from driver'))),
              Card(child: ExpansionTile(title: const Text('Cash transfer history'), children: [
                for (final doc in transfers.data!.docs)
                  if (doc.data()['at'] is Timestamp && doc.data()['amount'] is num)
                    ListTile(
                      title: Text((doc.data()['amount'] as num) < 0 ? 'Cash returned to Admin' : 'Cash given to driver'),
                      subtitle: Text(MaterialLocalizations.of(context).formatCompactDate((doc.data()['at'] as Timestamp).toDate())),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(money((doc.data()['amount'] as num).round())),
                        IconButton(icon: const Icon(Icons.edit_outlined), onPressed: offline ? null : () => correctTransfer(context, doc, balance, false)),
                        IconButton(icon: const Icon(Icons.delete_outline), onPressed: offline ? null : () => correctTransfer(context, doc, balance, true)),
                      ]),
                    ),
              ])),
              if (offline) const Text('Driver cash actions require a connection.'),
            ]);
          }
          if (widget.summaryOnly) {
            if (!cutoff.toDate().isBefore(end)) {
              return const Card(child: ListTile(title: Text('Driver cash history unavailable before initial setup')));
            }
            final currentRows = rows.where((row) => !row.at.isBefore(start) && row.at.isBefore(end)).toList();
            int sum(String suffix) => currentRows.where((row) => row.label.endsWith(suffix)).fold<int>(0, (total, row) => total + row.amount);
            Widget line(String label, int value) => ListTile(dense: true, title: Text(label), trailing: Text(money(value), style: TextStyle(color: value < 0 ? Theme.of(context).colorScheme.error : null, fontWeight: FontWeight.bold)));
            final sales = snapshot.data!.docs.where((doc) {
              final d = doc.data();
              final stamp = d['transactionDate'] ?? d['createdAt'];
              return d['type'] == 'Sale' && stamp is Timestamp && !stamp.toDate().isBefore(start) && stamp.toDate().isBefore(end);
            }).toList();
            final totalSales = sales.fold<int>(0, (total, doc) => total + (saleValue(doc.data()) * 100).round());
            final due = sales.fold<int>(0, (total, doc) => total + (saleDue(doc.data()) * 100).round());
            final orders = sales.map((doc) => doc.data()['note'] ?? doc.id).toSet().length;
            Widget headline(String label, String value, [Color? color]) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: color)),
            ]);
            return Card(child: ExpansionTile(
              title: Text(start.year == now.year && start.month == now.month && start.day == now.day ? "Today's summary" : 'Daily summary'),
              subtitle: Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [Expanded(child: headline('Total sales', money(totalSales))), Expanded(child: headline('Orders', '$orders'))]),
                const SizedBox(height: 12),
                Row(children: [Expanded(child: headline('Paid sales', money(totalSales - due), Colors.green)), Expanded(child: headline('Pending credit', money(due), Colors.deepOrange))]),
                const SizedBox(height: 12),
                headline('Total deductions', money(-currentRows.where((row) => row.amount < 0 && row.label != 'Cash returned to Admin').fold<int>(0, (total, row) => total + row.amount)), Theme.of(context).colorScheme.error),
                const SizedBox(height: 12),
                DecoratedBox(decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)), child: Padding(padding: const EdgeInsets.all(12), child: headline('Driver cash in hand (estimated)', money(balance), Theme.of(context).colorScheme.onPrimaryContainer))),
                if (offline) const Text('Offline estimate; may be incomplete'),
              ])),
              children: [
              line(cutoff.toDate().isAfter(start) ? 'Balance at setup' : 'Opening cash', opening),
              line('Sales collected', sum(' · Sales receipt')),
              line('Credit collected', sum(' · Credit collection')),
              line('Cash received from Admin', sum('Cash received from Admin')),
              line('Driver-paid purchases', sum(' · Purchase')),
              line('Driver-paid expenses', sum(' · Expense')),
              line('Withdrawals by Admin', sum(' · Withdrawal')),
              line('Cash returned to Admin', sum('Cash returned to Admin')),
              line('Total deductions', currentRows.where((row) => row.amount < 0 && row.label != 'Cash returned to Admin').fold<int>(0, (total, row) => total + row.amount)),
              const Divider(),
              line('Estimated cash at end of selected day', balance),
              if (beforeSetup.isNotEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Entries before initial setup are history only; calculation excludes them.')),
              ExpansionTile(title: const Text('Deduction details'), children: [
                for (final row in todayRows.where((row) => row.amount < 0 && row.label != 'Cash returned to Admin'))
                  ListTile(dense: true, title: Text(row.label), subtitle: Text(TimeOfDay.fromDateTime(row.at).format(context)), trailing: Text(money(row.amount), style: TextStyle(color: Theme.of(context).colorScheme.error))),
              ]),
            ]));
          }
          final children = <Widget>[
            Card(child: Column(children: [
              Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Driver cash in hand (estimated)'), const SizedBox(height: 8), Text(money(balance), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold, color: balance < 0 ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary))])),
              ListTile(
                title: const Text('Initial cash allocation'),
                subtitle: Text('${MaterialLocalizations.of(context).formatCompactDate(cutoff.toDate())} · ${TimeOfDay.fromDateTime(cutoff.toDate()).format(context)}'),
                trailing: Text(money(initial.round())),
              ),
              ListTile(
                title: Text(cutoff.toDate().isAfter(start) ? 'Balance at setup' : 'Opening cash today'),
                trailing: Text(money(opening)),
              ),
              ExpansionTile(
                title: const Text('Cash balance calculation'),
                subtitle: Text(money(balance)),
                children: [
                  ListTile(title: const Text('Initial allocation'), trailing: Text(money(initial.round()))),
                  ListTile(title: const Text('Receipts since setup'), trailing: Text(money(rows.where((row) => row.amount > 0).fold<int>(0, (total, row) => total + row.amount)))),
                  ListTile(title: const Text('Payments since setup'), trailing: Text(money(rows.where((row) => row.amount < 0).fold<int>(0, (total, row) => total + row.amount)))),
                  const Divider(),
                  ListTile(title: const Text('Current estimated cash'), trailing: Text(money(balance))),
                ],
              ),
              if (admin) const Text('Included in overall business cash'),
              if (admin) OutlinedButton(
                onPressed: offline ? null : () => correctSetup(context, account, cutoff, initial.round(), rows, beforeSetup),
                child: const Text('Edit initial setup'),
              ),
              if (admin) OutlinedButton(onPressed: offline ? null : () => transfer(context, account), child: const Text('Give cash to driver')),
            ])),
            if (beforeSetup.isNotEmpty) Card(child: ExpansionTile(
              title: const Text('Before initial setup (history only)'),
              subtitle: Text('${beforeSetup.length} entries · not added to balance'),
              children: [
                for (final row in beforeSetup)
                  ListTile(title: Text(row.label), trailing: Text(money(row.amount))),
              ],
            )),
            if (offline) const Text('Offline estimate; may be incomplete'),
            if (snapshot.data!.metadata.isFromCache) const Text('Offline data'),
            if (widget.category == null) Card(child: Column(children: [ListTile(title: const Text('Purchases'), trailing: Text(money(purchase))), ListTile(title: const Text('Expenses'), trailing: Text(money(expense))), ListTile(title: const Text('Withdrawals by Admin'), trailing: Text(money(withdrawn))), ListTile(title: const Text('Total cash spent'), trailing: Text(money(spent))), ListTile(title: const Text('Cash received from Admin'), trailing: Text(money(todayRows.where((row) => row.label == 'Cash received from Admin').fold<int>(0, (total, row) => total + row.amount)))), ListTile(title: const Text('Cash returned to Admin'), trailing: Text(money(-todayRows.where((row) => row.label == 'Cash returned to Admin').fold<int>(0, (total, row) => total + row.amount))))])),
            if (widget.category == null) Card(child: ListTile(title: const Text('Sales and credit collected'), trailing: Text(money(received)))),
            if (widget.category == 'Expenses') Card(child: ListTile(title: const Text('Today’s driver-paid expenses'), trailing: Text(money(expense)))),
            if (widget.category == 'Withdrawals') Card(child: ListTile(title: const Text('Today’s driver withdrawals'), trailing: Text(money(withdrawn)))),
            if (widget.category == 'Purchases') Card(child: ListTile(title: const Text('Today’s driver-paid purchases'), trailing: Text(money(purchase)))),
            if (widget.category == null) Wrap(spacing: 8, children: [for (final name in ['All', 'Sales', 'Purchases', 'Expenses', 'Withdrawals', 'Transfers']) ChoiceChip(label: Text(name), selected: filter == name, onSelected: (_) => setState(() => filter = name))]),
            if (visible.isEmpty) ListTile(title: Text(widget.category == 'Expenses' ? 'No driver-paid expenses found today' : 'No matching entries today')),
            for (final row in visible) Card(child: ListTile(
              title: Text(row.label),
              subtitle: Text('${row.amount < 0 ? 'Recorded by Admin' : 'Collected by Driver'} · ${TimeOfDay.fromDateTime(row.at).format(context)}${beforeSetup.contains(row) ? ' · Before setup' : ''}'),
              trailing: Text(money(row.amount)),
            )),
          ];
          return admin ? Column(children: children) : ListView(padding: const EdgeInsets.all(12), children: children);
        },
      );
                  },
                );
              },
            );
          },
        );
      },
    );
    return admin || widget.embedded ? content : Scaffold(appBar: AppBar(title: const Text('Daily business ledger')), body: content);
  }

  Future<int?> askAmount(BuildContext context, String title) async {
    String value = '';
    return showDialog<int>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      final n = double.tryParse(value);
      return AlertDialog(title: Text(title), content: TextField(keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount (Rs)'), onChanged: (v) => refresh(() => value = v)), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: n != null && n.isFinite && n >= 0 && n <= 1000000000 ? () => Navigator.pop(ctx, (n * 100).round()) : null, child: const Text('Confirm'))]);
    }));
  }

  Future<void> allocate(BuildContext context, DocumentReference<Map<String, dynamic>> account) async {
    final amount = await askAmount(context, 'Current physical driver cash (one-time setup)');
    if (amount == null) return;
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        if ((await tx.get(account)).exists) throw StateError('Already configured');
        tx.set(account, {'opening': amount, 'start': FieldValue.serverTimestamp()});
      });
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to initialize driver cash')));
    }
  }

  Future<void> correctSetup(
    BuildContext context,
    DocumentReference<Map<String, dynamic>> account,
    Timestamp oldStart,
    int oldOpening,
    List<({DateTime at, String label, int amount})> rows,
    List<({DateTime at, String label, int amount})> beforeSetup,
  ) async {
    final oldDate = oldStart.toDate();
    final midnight = DateTime(oldDate.year, oldDate.month, oldDate.day);
    var effective = oldDate;
    var amountText = (oldOpening / 100).toStringAsFixed(2);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final amount = double.tryParse(amountText);
          final valid = amount != null && amount.isFinite && amount >= 0 && amount <= 1000000000;
          final preview = valid
              ? [...rows, ...beforeSetup]
                  .where((row) => !row.at.isBefore(effective))
                  .fold<int>((amount * 100).round(), (total, row) => total + row.amount)
              : null;
          return AlertDialog(
            title: const Text('Edit initial cash setup'),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Enter physical cash held at the selected starting time. Earlier receipts must not be counted twice.'),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: amountText,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Opening cash (Rs)', border: OutlineInputBorder()),
                  onChanged: (value) => refresh(() => amountText = value),
                ),
                const SizedBox(height: 12),
                Text(MaterialLocalizations.of(ctx).formatCompactDate(effective)),
                RadioGroup<DateTime>(
                  groupValue: effective,
                  onChanged: (value) { if (value != null) refresh(() => effective = value); },
                  child: Column(children: [
                    RadioListTile(value: oldDate, title: Text('Original time: ${TimeOfDay.fromDateTime(oldDate).format(ctx)}')),
                    if (midnight != oldDate) RadioListTile(value: midnight, title: const Text('Start of setup day (12:00 AM)')),
                  ]),
                ),
                if (preview != null) Text('Estimated balance preview: ${money(preview)}'),
                const Text('Preview uses currently loaded entries. Verify against physical cash before saving.'),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: valid ? () => Navigator.pop(ctx, true) : null, child: const Text('Save correction')),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;
    final opening = (double.parse(amountText) * 100).round();
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = (await tx.get(account)).data();
        if (current == null || current['start'] != oldStart || current['opening'] != oldOpening) {
          throw StateError('Setup changed; reopen and retry');
        }
        tx.update(account, {
          'start': Timestamp.fromDate(effective),
          'opening': opening,
          'originalStart': current['originalStart'] ?? oldStart,
          'originalOpening': current['originalOpening'] ?? oldOpening,
          'correctedAt': FieldValue.serverTimestamp(),
          'setupCorrections': FieldValue.arrayUnion([
            {'previousStart': oldStart, 'previousOpening': oldOpening, 'newStart': Timestamp.fromDate(effective), 'newOpening': opening, 'at': Timestamp.now()},
          ]),
        });
      });
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Initial cash setup corrected')));
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to correct setup; refresh and retry')));
    }
  }

  Future<void> transfer(BuildContext context, DocumentReference<Map<String, dynamic>> account) async {
    final amount = await askAmount(context, 'Cash physically given to driver');
    if (amount == null || amount <= 0) return;
    try {
      await account.collection('transfers').add({'amount': amount, 'at': FieldValue.serverTimestamp()});
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to record transfer')));
    }
  }
  bool savingHandover = false;

  Future<void> receive(BuildContext context, DocumentReference<Map<String, dynamic>> account, int balance) async {
    if (savingHandover) return;
    setState(() => savingHandover = true);
    try {
      var value = (balance / 100).toStringAsFixed(2);
      final amount = await showDialog<int>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final n = double.tryParse(value);
        final paid = n != null && n.isFinite && n > 0 && n <= balance / 100 ? (n * 100).round() : 0;
        return AlertDialog(title: const Text('Receive cash from driver'), content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Expected cash: ${money(balance)}'),
          TextFormField(initialValue: value, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Actual cash received (Rs)'), onChanged: (v) => refresh(() => value = v)),
          Text('Remaining driver cash: ${money(balance - paid)}'),
          const Text('Overall business cash is unchanged.'),
        ]), actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: paid > 0 ? () => Navigator.pop(ctx, paid) : null, child: const Text('Confirm received')),
        ]);
      }));
      if (amount == null) return;
      await account.collection('transfers').add({'amount': -amount, 'at': FieldValue.serverTimestamp(), 'kind': 'handover'});
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cash handover recorded')));
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to record handover')));
    } finally {
      if (mounted) setState(() => savingHandover = false);
    }
  }

  Future<void> correctTransfer(BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> doc, int balance, bool remove) async {
    final old = (doc.data()['amount'] as num).round();
    final int next;
    if (remove) {
      final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Delete cash transfer?'), content: const Text('Driver cash will be recalculated. Overall business cash is unchanged.'), actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
      ]));
      if (confirmed != true) return;
      next = 0;
    } else {
      final amount = await askAmount(context, 'Correct transfer amount');
      if (amount == null || amount <= 0) return;
      next = old < 0 ? -amount : amount;
    }
    if (balance - old + next < 0) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Correction would make driver cash negative')));
      return;
    }
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = (await tx.get(doc.reference)).data();
        if (current == null || current['amount'] != old) throw StateError('Transfer changed');
        if (remove) {
          tx.delete(doc.reference);
        } else {
          tx.update(doc.reference, {'amount': next, 'updatedAt': FieldValue.serverTimestamp()});
        }
      });
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to correct transfer')));
    }
  }

}
