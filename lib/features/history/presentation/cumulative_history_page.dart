import '../../../app_exports.dart';

class CumulativeHistoryPage extends StatefulWidget {
  const CumulativeHistoryPage({super.key, required this.controller, required this.products, this.showAmounts = true, this.todayOnly = false, this.language});
  final bool showAmounts;
  final bool todayOnly;
  final ProductNameLanguage? language;
  final InventoryController controller;
  final List<Product> products;

  String name(String id, Map<String, dynamic> data) {
    for (final product in products) {
      if (product.id == id) return language == null ? product.name : product.nameFor(language!);
    }
    return '${data['productName'] ?? 'Product'}';
  }

  @override
  State<CumulativeHistoryPage> createState() => _CumulativeHistoryPageState();
}

class _CumulativeHistoryPageState extends State<CumulativeHistoryPage> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: widget.controller.transactions,
    builder: (context, snapshot) {
      final today = DateTime.now();
      final grouped = <String, Map<String, ({int quantity, double value})>>{};
      for (final doc in snapshot.data?.docs ?? []) {
        final data = doc.data();
        final stamp = data['transactionDate'] ?? data['createdAt'];
        if (stamp is! Timestamp) continue;
        final date = stamp.toDate();
        if (widget.todayOnly) {
          if (date.year != today.year || date.month != today.month || date.day != today.day) continue;
        } else if (date.year != month.year || date.month != month.month) {
          continue;
        }
        if ('${data['type'] ?? ''}'.toLowerCase() != 'sale') continue;
        final key = '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
        final product = widget.name('${data['productId']}', data);
        final keyProduct = product;
        final quantity = (data['quantity'] as num?)?.toInt() ?? 0;
        final price = widget.showAmounts ? ((data['unitPrice'] as num?)?.toDouble() ?? 0) : 0.0;
        final old = grouped.putIfAbsent(key, () => {})[keyProduct];
        grouped[key]![keyProduct] = (quantity: (old?.quantity ?? 0) + quantity, value: (old?.value ?? 0) + quantity * price);
      }
      final dates = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
      final monthTotal = grouped.values.fold<double>(
        0,
        (runningTotal, products) => runningTotal +
            products.values.fold<double>(
              0,
              (dailyTotal, item) => dailyTotal + item.value,
            ),
      );
      return ResponsivePage(children: [
        const Text('Sales order cumulative', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Daily totals grouped by product.', style: TextStyle(color: Color(0xFF8493AD))),
        if (widget.todayOnly)
          ListTile(leading: const Icon(Icons.today), title: Text('Today - ${today.day.toString().padLeft(2, '0')}/${today.month.toString().padLeft(2, '0')}/${today.year}'))
        else Row(children: [
          IconButton.outlined(onPressed: () => setState(() => month = DateTime(month.year, month.month - 1)), icon: const Icon(Icons.chevron_left)),
          Expanded(child: OutlinedButton.icon(onPressed: () async { final picked = await showDatePicker(context: context, initialDate: month, firstDate: DateTime(2020), lastDate: DateTime(2100)); if (picked != null) setState(() => month = DateTime(picked.year, picked.month)); }, icon: const Icon(Icons.calendar_month), label: Text('${month.month}/${month.year}'))),
          IconButton.outlined(onPressed: () => setState(() => month = DateTime(month.year, month.month + 1)), icon: const Icon(Icons.chevron_right)),
        ]),
        const SizedBox(height: 12),
        if (widget.showAmounts) Card(
          child: ListTile(
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text(
              'Overall month total',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('${month.month.toString().padLeft(2, '0')}/${month.year}'),
            trailing: Text(
              'Rs ${monthTotal.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (dates.isEmpty) const Card(child: ListTile(title: Text('No transactions found.'))),
        ...dates.map((date) {
          final dailyTotal = grouped[date]!.values.fold<double>(
            0,
            (totalAmount, item) => totalAmount + item.value,
          );
          return Card(child: ExpansionTile(
            initiallyExpanded: widget.todayOnly,
            title: Text(date, style: const TextStyle(fontWeight: FontWeight.w800)),
            trailing: widget.showAmounts ? Text(
              'Rs ${dailyTotal.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ) : null,
            children: [
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
            columns: [const DataColumn(label: Text('Name')), const DataColumn(label: Text('Quantity')), if (widget.showAmounts) const DataColumn(label: Text('Amount'))],
            rows: [
              ...grouped[date]!.entries.map((e) => DataRow(cells: [DataCell(Text(e.key)), DataCell(Text('${e.value.quantity}')), if (widget.showAmounts) DataCell(Text('Rs ${e.value.value.toStringAsFixed(2)}'))])),
              DataRow(cells: [
                const DataCell(Text('Total', style: TextStyle(fontWeight: FontWeight.w800))),
                DataCell(Text('${grouped[date]!.values.fold<int>(0, (totalQuantity, item) => totalQuantity + item.quantity)}', style: const TextStyle(fontWeight: FontWeight.w800))),
                if (widget.showAmounts) DataCell(Text('Rs ${dailyTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800))),
              ]),
            ],
          )),
            ],
          ));
        }),
      ]);
    },
  );
}
