import '../../../app_exports.dart';
import '../../reports/presentation/cash_flow_page.dart';

double saleValue(Map<String, dynamic> d) =>
    ((d['quantity'] as num?)?.toDouble() ?? 0) * ((d['unitPrice'] as num?)?.toDouble() ?? 0);

double saleDue(Map<String, dynamic> d) {
  if (d['isCredit'] != true || d['debtStatus'] == 'paid') return 0;
  return (saleValue(d) - ((d['creditPaidAmount'] as num?)?.toDouble() ?? 0)).clamp(0.0, double.infinity).toDouble();
}

class DailyCollectionSummary extends StatefulWidget {
  const DailyCollectionSummary({super.key, required this.controller, this.date, this.compact = false, this.showOverall = false, this.includeDeductions = false});
  final InventoryController controller;
  final DateTime? date;
  final bool compact, showOverall, includeDeductions;
  @override
  State<DailyCollectionSummary> createState() => _DailyCollectionSummaryState();
}

class _DailyCollectionSummaryState extends State<DailyCollectionSummary> {
  Timer? timer;
  late final records = widget.controller.transactions;
  late final cashEntries = FirebaseFirestore.instance.collection('cashBook').doc('main').collection('entries').snapshots(includeMetadataChanges: true);
  late final driverTransfers = FirebaseFirestore.instance.collection('cashBook').doc('driver').collection('transfers').snapshots(includeMetadataChanges: true);
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) { if (mounted) setState(() {}); });
  }
  @override
  void dispose() { timer?.cancel(); super.dispose(); }
  bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  String money(double n) => 'Rs ${n.toStringAsFixed(2)}';
  Widget metric(String label, String value, [Color? color]) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(children: [Expanded(child: Text(label)), Text(value, style: TextStyle(fontWeight: FontWeight.w700, color: color))]),
  );
  @override
  Widget build(BuildContext context) {
    final date = widget.date ?? DateTime.now();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: records,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Card(child: ListTile(title: Text('Unable to load collections')));
        if (!snapshot.hasData) return const LinearProgressIndicator();
        final bills = <String>{};
        double sales = 0, due = 0, initial = 0, sameDayPayments = 0, old = 0, overall = 0;
        bool incomplete = false;
        for (final doc in snapshot.data!.docs) {
          final d = doc.data();
          if ('${d['type']}'.toLowerCase() != 'sale') continue;
          final stamp = d['transactionDate'] ?? d['createdAt'];
          if (stamp is! Timestamp) continue;
          final orderDate = stamp.toDate();
          final selected = sameDay(orderDate, date);
          overall += saleDue(d);
          final payments = d['creditPayments'];
          double recorded = 0;
          if (payments is List) {
            for (final p in payments) {
              if (p is! Map) continue;
              final amount = (p['amount'] as num?)?.toDouble() ?? 0;
              recorded += amount;
              final at = p['date'];
              if (at is Timestamp && sameDay(at.toDate(), date)) {
                if (selected) { sameDayPayments += amount; }
                else if (orderDate.isBefore(date)) { old += amount; }
              }
            }
          }
          if (selected) {
            bills.add('${d['note'] ?? doc.id}');
            sales += saleValue(d);
            due += saleDue(d);
            final original = d['initialPaidAmount'];
            if (original is num) { initial += original.toDouble(); }
            else if (d['isCredit'] != true) { initial += saleValue(d); }
            else { initial += (saleValue(d) - saleDue(d) - recorded).clamp(0.0, double.infinity).toDouble(); incomplete = true; }
          }
        }
        final details = <Widget>[
          const Divider(),
          metric('Order payments on date', money(initial+sameDayPayments)),
          metric('Old credit collected', money(old)),
          metric('Total collected on date', money(initial+sameDayPayments+old), Colors.green),
          if (widget.showOverall) ...[const Divider(), metric('Overall outstanding credit', money(overall), Colors.deepOrange)],
          const Text('Older repayments without recorded dates are not included in collections.', style: TextStyle(fontSize: 12)),
          if (incomplete) const Text('Some older order payments are estimated from the saved balance.', style: TextStyle(fontSize: 12)),
        ];
        Widget headline(String label, String value, [Color? color]) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: Theme.of(context).textTheme.bodySmall), Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color))]);
        Widget summary({int? deductions, int? net, List<Widget> extra = const [], String? warning}) => Card(child: ExpansionTile(
          initiallyExpanded: !widget.compact && !widget.includeDeductions,
          title: Text(widget.includeDeductions ? (sameDay(date, DateTime.now()) ? "Today's summary" : 'Daily summary') : widget.compact ? "Today's summary" : 'Sales & collections'),
          subtitle: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: headline('Total sales', money(sales))),
                Expanded(child: headline('Orders', '${bills.length}')),
              ]),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: headline('Paid sales', money(sales-due), Colors.green)),
                Expanded(child: headline('Pending credit', money(due), Colors.deepOrange)),
              ]),
              if (deductions != null) ...[
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerLeft, child: headline('Total deductions', money(-deductions / 100), Theme.of(context).colorScheme.error)),
              ],
              if (net != null) ...[
                const SizedBox(height: 12),
                Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)), child: headline('Net collection on date', money(net / 100), Theme.of(context).colorScheme.onPrimaryContainer)),
              ],
              if (warning != null) Text(warning, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          childrenPadding: const EdgeInsets.all(14),
          children: [...details, ...extra],
        ));
        if (!widget.includeDeductions) return summary();
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: cashEntries,
          builder: (context, manual) {
            if (manual.hasError) return summary(warning: 'Unable to load deductions');
            if (!manual.hasData) return summary(warning: 'Loading deductions…');
            final start = DateTime(date.year, date.month, date.day);
            final end = DateTime(date.year, date.month, date.day + 1);
            final now = DateTime.now();
            final result = calculateCashBalance(start: start, now: now.isBefore(end) ? now : end.subtract(const Duration(microseconds: 1)), opening: 0, transactionDocs: snapshot.data!.docs, manualDocs: manual.data!.docs);
            final entries = result.entries;
            int sum(String kind) => entries.where((e) => e.kind == kind).fold<int>(0, (total, e) => total + e.amount);
            final collected = sum('Sales receipts') + sum('Credit collections');
            final purchases = sum('Purchases') + sum('Supplier repayments');
            final expenses = sum('Expenses');
            final withdrawals = sum('Withdraw cash');
            final deductions = purchases + expenses + withdrawals;
            final error = Theme.of(context).colorScheme.error;
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: driverTransfers,
              builder: (context, transfers) {
                final handovers = (transfers.data?.docs ?? []).where((doc) {
                  final data = doc.data();
                  final at = data['at'];
                  final amount = data['amount'];
                  return at is Timestamp && sameDay(at.toDate(), date) && amount is num && amount < 0;
                }).toList();
                final returned = handovers.fold<int>(0, (total, doc) => total - (doc.data()['amount'] as num).round());
                return summary(deductions: deductions, net: collected + deductions,
              warning: result.incomplete || snapshot.data!.metadata.isFromCache || manual.data!.metadata.isFromCache ? 'Estimate: offline or incomplete payment data.' : null,
              extra: [
                const Divider(),
                metric('Purchase payments (including supplier repayments)', money(purchases / 100), error),
                metric('Business expenses', money(expenses / 100), error),
                metric('Own withdrawals', money(withdrawals / 100), error),
                if (transfers.hasData) metric('Cash returned by driver (internal transfer)', money(returned / 100)),
                if (!transfers.hasData || transfers.hasError) const Text('Driver handover data unavailable.'),
                if (returned > 0) const Text('Cash returned by driver does not reduce overall business cash.', style: TextStyle(fontSize: 12)),
                metric('Total deductions', money(deductions / 100), error),
                metric('Net collection on date', money((collected + deductions) / 100)),
                ExpansionTile(title: const Text('Deduction details'), children: [
                  for (final e in entries.reversed.where((e) => e.amount < 0))
                    ListTile(dense: true, title: Text(e.label), subtitle: Text(e.kind), trailing: Text(money(e.amount / 100), style: TextStyle(color: error))),
                ]),
              ],
                );
              },
            );
          },
        );
      },
    );
  }
}
