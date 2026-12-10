import '../../../app_exports.dart';

double saleValue(Map<String, dynamic> d) =>
    ((d['quantity'] as num?)?.toDouble() ?? 0) * ((d['unitPrice'] as num?)?.toDouble() ?? 0);

double saleDue(Map<String, dynamic> d) {
  if (d['isCredit'] != true || d['debtStatus'] == 'paid') return 0;
  return (saleValue(d) - ((d['creditPaidAmount'] as num?)?.toDouble() ?? 0)).clamp(0.0, double.infinity).toDouble();
}

class DailyCollectionSummary extends StatefulWidget {
  const DailyCollectionSummary({super.key, required this.controller, this.date, this.compact = false, this.showOverall = false});
  final InventoryController controller;
  final DateTime? date;
  final bool compact, showOverall;
  @override
  State<DailyCollectionSummary> createState() => _DailyCollectionSummaryState();
}

class _DailyCollectionSummaryState extends State<DailyCollectionSummary> {
  Timer? timer;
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
      stream: widget.controller.transactions,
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
        return Card(child: ExpansionTile(
          initiallyExpanded: !widget.compact,
          title: Text(widget.compact ? "Today's summary" : 'Sales & collections'),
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
            ]),
          ),
          childrenPadding: const EdgeInsets.all(14),
          children: details,
        ));
      },
    );
  }
}
