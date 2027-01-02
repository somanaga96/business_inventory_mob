import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import '../../../app_exports.dart';

class DebtPage extends StatefulWidget {
  const DebtPage({
    super.key,
    required this.controller,
    this.readOnly = false,
    this.showHistory = false,
    this.driverCollected = false,
    this.localHistory,
  });

  final InventoryController controller;
  final TestLiveShadowSync? localHistory;
  final bool readOnly;
  final bool showHistory;
  final bool driverCollected;

  @override
  State<DebtPage> createState() => _DebtPageState();
}

class _DebtPageState extends State<DebtPage> {
  late final records = widget.localHistory?.debtRecords(widget.controller.diagnostics, 'Credit')
      .map((docs) => docs.where((doc) => doc.data()['isCredit'] == true).toList()) ??
      widget.controller.creditSales.map((snapshot) => snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList());
  DateTime? from;
  DateTime? to;
  String customerQuery = '';
  String cityQuery = '';

  DateTime? _date(Map<String, dynamic> data) {
    final value = data['transactionDate'] ?? data['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  double _outstanding(Map<String, dynamic> data) {
    if ('${data['debtStatus'] ?? ''}'.toLowerCase() == 'paid') return 0;
    final total = ((data['quantity'] as num?)?.toDouble() ?? 0) *
        ((data['unitPrice'] as num?)?.toDouble() ?? 0);
    return total - ((data['creditPaidAmount'] as num?)?.toDouble() ?? 0);
  }

  bool _matches(Map<String, dynamic> data) {
    if ('${data['type'] ?? ''}'.toLowerCase() != 'sale' ||
        data['isCredit'] != true) {
      return false;
    }
    final date = _date(data);
    if (date == null) return false;
    final day = DateTime(date.year, date.month, date.day);
    if (from != null && day.isBefore(DateTime(from!.year, from!.month, from!.day))) return false;
    if (to != null && day.isAfter(DateTime(to!.year, to!.month, to!.day))) return false;
    final customer = '${data['party'] ?? ''}'.toLowerCase();
    final city = '${data['city'] ?? ''}'.toLowerCase();
    return customer.contains(customerQuery.trim().toLowerCase()) &&
        city.contains(cityQuery.trim().toLowerCase());
  }

  Future<void> _pickDate(bool isFrom) async {
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: (isFrom ? from : to) ?? DateTime.now(),
    );
    if (value != null && mounted) setState(() { if (isFrom) { from = value; } else { to = value; } });
  }

  Future<void> _recordPayment(String bill, List<HistoryRecord> docs, double remaining) async {
    final amount = TextEditingController(text: remaining.toStringAsFixed(2));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Record credit payment'),
        content: TextField(
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Amount received (max Rs ${remaining.toStringAsFixed(2)})'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save payment')),
        ],
      ),
    );
    final paid = double.tryParse(amount.text) ?? 0;
    amount.dispose();
    if (confirmed != true || paid <= 0 || paid > remaining + .005) return;
    await widget.controller.recordDebtPayment(
      driverCollected: widget.driverCollected,
      amount: paid,
      items: docs.map((doc) {
        final data = doc.data();
        final total = ((data['quantity'] as num?)?.toDouble() ?? 0) * ((data['unitPrice'] as num?)?.toDouble() ?? 0);
        return (id: doc.id, total: total, paid: (data['creditPaidAmount'] as num?)?.toDouble() ?? 0);
      }).toList(),
    );
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment recorded.')));
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<HistoryRecord>>(
    stream: records,
    builder: (context, snapshot) {
      final grouped = <String, List<HistoryRecord>>{};
      for (final doc in snapshot.data ?? []) {
        if (!_matches(doc.data())) continue;
        final bill = '${doc.data()['note'] ?? ''}'.trim();
        final data = doc.data();
        final date = _date(data)!;
        final key = '${date.year}-${date.month}-${date.day}|${data['party']}|${data['city']}|$bill';
        grouped.putIfAbsent(bill.isEmpty ? doc.id : key, () => []).add(doc);
      }
      final entries = grouped.entries.where((entry) => widget.showHistory || entry.value.any((doc) => _outstanding(doc.data()) > .005)).toList()
        ..sort((a, b) => (_date(b.value.first.data()) ?? DateTime(0)).compareTo(_date(a.value.first.data()) ?? DateTime(0)));
      final total = entries.fold<double>(0, (runningTotal, entry) => runningTotal + entry.value.fold<double>(0, (lineTotal, doc) {
        final data = doc.data();
        return lineTotal + _outstanding(data);
      }));
      return ResponsivePage(children: [
        Text(widget.showHistory ? 'Credit history' : 'Credit & debt', style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(widget.showHistory ? 'All credit orders, including settled payments.' : 'Open credit orders. Orders without credit data are treated as already paid.'),
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, children: [
          OutlinedButton.icon(onPressed: () => _pickDate(true), icon: const Icon(Icons.date_range), label: Text(from == null ? 'From date' : 'From ${_dateLabel(from!)}')),
          OutlinedButton.icon(onPressed: () => _pickDate(false), icon: const Icon(Icons.date_range), label: Text(to == null ? 'To date' : 'To ${_dateLabel(to!)}')),
          if (from != null || to != null) TextButton(onPressed: () => setState(() { from = null; to = null; }), child: const Text('Clear dates')),
        ]),
        const SizedBox(height: 10),
        TextField(onChanged: (value) => setState(() => customerQuery = value), decoration: const InputDecoration(labelText: 'Filter customer / shop', prefixIcon: Icon(Icons.person_search), border: OutlineInputBorder())),
        const SizedBox(height: 10),
        TextField(onChanged: (value) => setState(() => cityQuery = value), decoration: const InputDecoration(labelText: 'Filter city / village', prefixIcon: Icon(Icons.location_city), border: OutlineInputBorder())),
        const SizedBox(height: 16),
        SummaryMetricCard(label: widget.showHistory ? 'Remaining debt' : 'Outstanding credit · ${entries.length} open orders', value: 'Rs ${total.toStringAsFixed(2)}', icon: Icons.account_balance_wallet_outlined, color: Colors.deepOrange),
        const SizedBox(height: 16),
        if (!snapshot.hasData) const Center(child: CircularProgressIndicator()),
        if (snapshot.hasData && entries.isEmpty) Card(child: ListTile(leading: const Icon(Icons.check_circle_outline), title: Text(widget.showHistory ? 'No credit orders' : 'No open credit orders'), subtitle: const Text('Try changing the filters.'))),
        ...entries.map((entry) {
          final docs = entry.value;
          final data = docs.first.data();
          final billTotal = docs.fold<double>(0, (runningTotal, doc) => runningTotal + ((doc.data()['quantity'] as num?)?.toDouble() ?? 0) * ((doc.data()['unitPrice'] as num?)?.toDouble() ?? 0));
          final amount = docs.fold<double>(0, (runningTotal, doc) => runningTotal + _outstanding(doc.data()));
          final paid = billTotal - amount;
          final date = _date(data);
          final open = amount > .005;
          final color = open ? Colors.deepOrange : Colors.green;
          final progress = billTotal > 0 ? (paid / billTotal).clamp(0.0, 1.0).toDouble() : 0.0;
          Widget money(String label, double value, Color? tint) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              Text('Rs ${value.toStringAsFixed(2)}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: tint)),
            ],
          );
          final details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${data['party'] ?? 'Customer not specified'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            if ('${data['city'] ?? ''}'.trim().isNotEmpty) Text('${data['city']}'),
            Text(date == null ? '-' : _dateLabel(date), style: Theme.of(context).textTheme.bodySmall),
          ]);
          final payment = Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('Remaining amount', style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.end),
            Text('Rs ${amount.toStringAsFixed(2)}', textAlign: TextAlign.end, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
            if (!widget.readOnly && open)
              FilledButton.tonalIcon(onPressed: () => _recordPayment(entry.key, docs, amount), icon: const Icon(Icons.add, size: 18), label: const Text('Add payment')),
          ]);
          return Card(child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(Icons.credit_score, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(data['note']?.toString() ?? 'Credit order', style: TextStyle(fontWeight: FontWeight.w800, color: color))),
                const SizedBox(width: 8),
                Text(open ? 'OPEN' : 'PAID', style: TextStyle(fontWeight: FontWeight.w800, color: color)),
              ]),
              const SizedBox(height: 12),
              LayoutBuilder(builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                if (constraints.maxWidth / (scale < 1 ? 1 : scale) < 280) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [details, const SizedBox(height: 8), payment]);
                }
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: details),
                  const SizedBox(width: 8),
                  Expanded(flex: 2, child: payment),
                ]);
              }),
              const Divider(height: 24),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: money('Order total', billTotal, null)),
                const SizedBox(width: 8),
                Expanded(child: money('Amount paid', paid, Colors.green)),
              ]),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress, color: Colors.green, backgroundColor: Colors.deepOrange.withValues(alpha: .15), borderRadius: BorderRadius.circular(8)),
              const SizedBox(height: 6),
              Text('${(progress * 100).round()}% paid', style: Theme.of(context).textTheme.bodySmall),
            ]),
          ));
        }),
      ]);
    },
  );
}
