import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import '../../../app_exports.dart';
import 'dart:math' as math;
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

typedef _Deduction = ({String label, bool loss, int paise, bool known});

typedef _Totals = ({int quantity, double value, double cost, int missing});

_Totals _add(_Totals? a, _Totals b) => (
  quantity: (a?.quantity ?? 0) + b.quantity,
  value: (a?.value ?? 0) + b.value,
  cost: (a?.cost ?? 0) + b.cost,
  missing: (a?.missing ?? 0) + b.missing,
);

class CumulativeHistoryPage extends StatefulWidget {
  const CumulativeHistoryPage({super.key, required this.controller, required this.products, this.showAmounts = true, this.todayOnly = false, this.language, this.localHistory});
  final TestLiveShadowSync? localHistory;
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
  DateTime? _queryFrom, _queryTo;
  Stream<List<HistoryRecord>>? _records;
  Stream<List<HistoryRecord>> get records {
    final now = DateTime.now();
    final from = widget.todayOnly ? DateTime(now.year, now.month, now.day) : month;
    final to = widget.todayOnly ? from : DateTime(month.year, month.month + 1, 0);
    if (_records == null || _queryFrom != from || _queryTo != to) {
      _queryFrom = from;
      _queryTo = to;
      _records = widget.localHistory?.cumulativeRecords(from, to, widget.controller.diagnostics) ?? widget.controller.transactionsForRange(from, to).map((snapshot) => snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList());
    }
    return _records!;
  }
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);

  String view = 'Daily';
  String search = '';
  int limit = 10, page = 0;
  bool quantityMetric = false;
  final Map<String, String> _expandedProducts = {};

  String quantityLabel(int units, int? size) {
    if (size == null) return units.toString();
    final trays = units ~/ size;
    final remainder = units.remainder(size);
    final label = '$trays ${trays == 1 ? 'tray' : 'trays'}';
    return remainder == 0 ? label : trays == 0 ? '$remainder units' : '$label + $remainder units';
  }

  String averagePrice(int quantity, double value) =>
      quantity > 0 ? (value / quantity).toStringAsFixed(2) : '—';

  String costText(_Totals t) => t.missing > 0 ? 'Unknown' : t.cost.toStringAsFixed(2);
  String buyAverage(_Totals t) => t.missing > 0 ? 'Unknown' : averagePrice(t.quantity, t.cost);
  String profitText(_Totals t) => t.missing > 0 ? 'Unknown' : (t.value - t.cost).toStringAsFixed(2);
  String marginText(_Totals t) => t.missing > 0 || t.value <= 0 ? '—' : ((t.value - t.cost) / t.value * 100).toStringAsFixed(2);
  String money(double value) {
    final parts = value.abs().toStringAsFixed(2).split('.');
    final digits = parts.first;
    var grouped = digits;
    if (digits.length > 3) {
      final prefix = digits.substring(0, digits.length - 3);
      final chunks = <String>[];
      for (var end = prefix.length; end > 0; end -= 2) {
        chunks.insert(0, prefix.substring(math.max(0, end - 2), end));
      }
      grouped = '${chunks.join(',')},${digits.substring(digits.length - 3)}';
    }
    return '${value < 0 ? '-' : ''}$grouped.${parts.last}';
  }

  Color profitColor(_Totals t) => t.missing > 0
      ? Theme.of(context).colorScheme.onSurfaceVariant
      : t.value < t.cost ? Colors.redAccent : Colors.green;
  String displayCost(_Totals t) => t.missing > 0 ? 'Unknown' : money(t.cost);
  String displayProfit(_Totals t) => t.missing > 0 ? 'Unknown' : money(t.value - t.cost);
  String displayMargin(_Totals t) => t.missing > 0 || t.value <= 0 ? '—' : '${marginText(t)}%';

  Widget metric(String label, String value, {Color? color}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 3),
      Text(value, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
    ],
  );

  int deductionTotal(List<_Deduction> entries, bool loss) => entries.where((e) => e.loss == loss).fold<int>(0, (v, e) => v + e.paise);

  Widget netSummary(_Totals t, List<_Deduction> entries) {
    final known = t.missing == 0 && entries.every((e) => e.known);
    final net = ((t.value - t.cost) * 100).round() / 100 - (deductionTotal(entries, false) + deductionTotal(entries, true)) / 100;
    final color = !known ? Theme.of(context).colorScheme.onSurfaceVariant : net < 0 ? Colors.redAccent : Colors.green;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Expanded(child: metric(known && net < 0 ? 'Net loss' : 'Net profit', known ? money(net) : 'Unknown', color: color)),
        Expanded(child: metric('Net margin', known && t.value > 0 ? '${(net / t.value * 100).toStringAsFixed(2)}%' : '—', color: color)),
      ]),
    );
  }

  String deductionText(List<_Deduction> entries, bool loss) => entries.any((e) => e.loss == loss && !e.known) ? 'Unknown' : money(-deductionTotal(entries, loss) / 100);

  Widget summary(_Totals t, List<_Deduction> entries) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: metric('Buying cost', displayCost(t))),
        Expanded(child: metric('Gross profit', displayProfit(t), color: profitColor(t))),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: metric('Expenses', deductionText(entries, false), color: Colors.redAccent)),
        Expanded(child: metric('Loss / Stolen', deductionText(entries, true), color: Colors.redAccent)),
      ]),
      const SizedBox(height: 12),
      netSummary(t, entries),
      if (t.missing > 0) Text('${t.missing} sales records missing historical cost'),
    ]),
  );

  Widget deductionTile(String date, List<_Deduction> entries) => ExpansionTile(
    key: PageStorageKey('deductions-$date'),
    dense: true,
    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
    title: const Text('Expenses & losses'),
    subtitle: Text(entries.any((e) => !e.known) ? 'Unknown' : money(-(deductionTotal(entries, false) + deductionTotal(entries, true)) / 100), style: const TextStyle(color: Colors.redAccent)),
    childrenPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    children: [
      for (final e in entries.where((e) => !e.loss)) detailLine(e.label, e.known ? money(e.paise / 100) : 'Unknown'),
      detailLine('Total expenses', deductionText(entries, false), color: Colors.redAccent),
      const Divider(),
      for (final e in entries.where((e) => e.loss)) detailLine(e.label, e.known ? money(e.paise / 100) : 'Unknown'),
      detailLine('Loss / Stolen', deductionText(entries, true), color: Colors.redAccent),
    ],
  );

  Widget dailyHeader(String date, _Totals t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.calendar_today_outlined, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(date, style: const TextStyle(fontWeight: FontWeight.w800))),
        Text(displayMargin(t), style: TextStyle(fontWeight: FontWeight.w700, color: profitColor(t))),
      ]),
      const Divider(height: 20),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: metric('Buying cost', displayCost(t))),
        const SizedBox(width: 6),
        Expanded(child: metric('Sales', money(t.value))),
        const SizedBox(width: 6),
        Expanded(child: metric('Gross profit', displayProfit(t), color: profitColor(t))),
      ]),
      if (t.missing > 0) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('${t.missing} sales records missing historical cost', style: Theme.of(context).textTheme.bodySmall),
      ),
    ]),
  );

  Widget detailLine(String label, String value, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [Expanded(child: Text(label)), Text(value, style: TextStyle(fontWeight: FontWeight.w600, color: color))]),
  );

  Widget productCard(String date, int index, String name, _Totals t, int? traySize) {
    final open = _expandedProducts[date] == name;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      color: scheme.surfaceContainerHigh,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        InkWell(
          onTap: () => setState(() {
            if (open) {
              _expandedProducts.remove(date);
            } else {
              _expandedProducts[date] = name;
            }
          }),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Row(children: [
            Text(index.toString().padLeft(2, '0'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(width: 8),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(quantityLabel(t.quantity, traySize), style: Theme.of(context).textTheme.bodySmall),
            ])),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(money(t.value), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(t.missing == 0 && t.value >= t.cost ? '+${displayProfit(t)}' : displayProfit(t), style: TextStyle(color: profitColor(t))),
            ]),
            const SizedBox(width: 4),
            Icon(open ? Icons.expand_less : Icons.expand_more, size: 20),
          ])),
        ),
        if (open) Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(10)),
          child: Column(children: [
            Row(children: [
              Expanded(child: metric('Avg. buying / unit', buyAverage(t))),
              Expanded(child: metric('Avg. selling / unit', averagePrice(t.quantity, t.value))),
            ]),
            const Divider(),
            detailLine('Total units', t.quantity.toString()),
            detailLine('Buying cost', displayCost(t)),
            detailLine('Selling amount', money(t.value)),
            const Divider(),
            detailLine('Gross profit', displayProfit(t), color: profitColor(t)),
            detailLine('Profit margin', displayMargin(t), color: profitColor(t)),
          ]),
        ),
      ]),
    );
  }

  Future<void> export(List<List<String>> rows, String period) async {
    final format = await showModalBottomSheet<String>(context: context, builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final item in ['PDF', 'Excel', 'CSV']) ListTile(title: Text(item), onTap: () => Navigator.pop(ctx, item))])));
    if (format == null || !mounted) return;
    try {
      final List<int> bytes;
      final String extension;
      if (format == 'PDF') {
        final pdf = pw.Document();
        String safe(String value) => value.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
        pdf.addPage(pw.MultiPage(build: (_) => [pw.Text('Sales order cumulative - $period'), pw.TableHelper.fromTextArray(headers: rows.first.map(safe).toList(), data: rows.skip(1).map((r) => r.map(safe).toList()).toList(), cellStyle: const pw.TextStyle(fontSize: 8))]));
        bytes = await pdf.save();
        extension = 'pdf';
      } else if (format == 'Excel') {
        final book = xlsx.Excel.createExcel();
        final sheet = book['Sales'];
        for (final row in rows) { sheet.appendRow(row.map((v) => xlsx.TextCellValue(v)).toList()); }
        bytes = book.encode() ?? (throw StateError('Excel export failed'));
        extension = 'xlsx';
      } else {
        bytes = utf8.encode(rows.map((row) => row.map((v) { final safe = RegExp(r'^\s*[=+@-]').hasMatch(v) ? "'$v" : v; return '"${safe.replaceAll('"', '""')}"'; }).join(',')).join('\r\n'));
        extension = 'csv';
      }
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: format == 'PDF' ? 'application/pdf' : format == 'Excel' ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv')], fileNameOverrides: ['cumulative_sales.$extension']));
    } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Export failed'))); }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<HistoryRecord>>(
    stream: records,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('Unable to load sales'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final today = DateTime.now();
      final traySizes = <String, int>{};
      final grouped = <String, Map<String, _Totals>>{};
      final deductions = <String, List<_Deduction>>{};
      for (final doc in snapshot.data ?? []) {
        final data = doc.data();
        final stamp = data['transactionDate'] ?? data['createdAt'];
        if (stamp is! Timestamp) continue;
        final date = stamp.toDate();
        if (widget.todayOnly) {
          if (date.year != today.year || date.month != today.month || date.day != today.day) continue;
        } else if (date.year != month.year || date.month != month.month) {
          continue;
        }
        final key = '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
        final type = '${data['type'] ?? data['recordType'] ?? ''}'.trim().toLowerCase();
        if (widget.showAmounts && (type == 'expense' || type == 'damage' || type == 'stolen')) {
          final quantity = data['purchaseQuantity'] ?? data['quantity'];
          final price = data['buyPrice'] ?? data['unitPrice'];
          final known = quantity is num && price is num && quantity.isFinite && price.isFinite && quantity >= 0 && price >= 0;
          deductions.putIfAbsent(key, () => []).add((label: '${data['productName'] ?? type}', loss: type != 'expense', paise: known ? (quantity * price * 100).round() : 0, known: known));
          grouped.putIfAbsent(key, () => {});
        }
        if (type != 'sale') continue;
        final product = widget.name('${data['productId']}', data);
        final keyProduct = product;
        for (final item in widget.products) {
          if (item.id == '${data['productId']}') {
            final size = item.unitsPerTray;
            if (size != null) {
              traySizes[keyProduct] = size;
            }
            break;
          }
        }
        final quantity = (data['quantity'] as num?)?.toInt() ?? 0;
        final price = widget.showAmounts ? ((data['unitPrice'] as num?)?.toDouble() ?? 0) : 0.0;
        final old = grouped.putIfAbsent(key, () => {})[keyProduct];
        final historicalCost = data['mrp'];
        final known = historicalCost is num && historicalCost.isFinite && historicalCost > 0;
        grouped[key]![keyProduct] = _add(old, (quantity: quantity, value: quantity * price, cost: widget.showAmounts && known ? quantity * historicalCost.toDouble() : 0.0, missing: widget.showAmounts && !known ? 1 : 0));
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
      final products = <String, _Totals>{};
      for (final items in grouped.values) { for (final e in items.entries) { final old = products[e.key]; products[e.key] = _add(old, e.value); } }
      final monthStats = products.values.fold<_Totals>((quantity: 0, value: 0.0, cost: 0.0, missing: 0), _add);
      final useQuantity = quantityMetric || !widget.showAmounts;
      final ranked = products.entries.where((e) => e.key.toLowerCase().contains(search.trim().toLowerCase())).toList()..sort((a,b) => useQuantity ? (b.value.quantity / (traySizes[b.key] ?? 1)).compareTo(a.value.quantity / (traySizes[a.key] ?? 1)) : b.value.value.compareTo(a.value.value));
      final pageCount = math.max(1, (ranked.length / 25).ceil());
      final currentPage = page.clamp(0, pageCount - 1).toInt();
      final daily = <String,double>{for (final d in dates.reversed) d: grouped[d]!.values.fold<double>(0, (v,e) => v + (useQuantity ? e.quantity : e.value))};
      final productValues = <String,double>{for (final e in ranked) e.key: useQuantity ? e.value.quantity / (traySizes[e.key] ?? 1) : e.value.value};
      final period = widget.todayOnly ? 'Today' : '${month.month}/${month.year}';
      final rows = <List<String>>[['Date','Product','Quantity (units)','Tray quantity',if (widget.showAmounts) 'Avg. price per unit',if (widget.showAmounts) 'Sales amount',if (widget.showAmounts) ...['Avg. buy price','Buying cost','Gross profit','Margin %','Missing cost records']], for (final d in dates) for (final e in grouped[d]!.entries) if (e.key.toLowerCase().contains(search.trim().toLowerCase())) [d,e.key,e.value.quantity.toString(),if (traySizes.containsKey(e.key)) quantityLabel(e.value.quantity, traySizes[e.key]) else '',if (widget.showAmounts) averagePrice(e.value.quantity, e.value.value),if (widget.showAmounts) e.value.value.toStringAsFixed(2),if (widget.showAmounts) ...[buyAverage(e.value),costText(e.value),profitText(e.value),marginText(e.value),e.value.missing.toString()]]];
      return ResponsivePage(children: [
        const Text('Sales order cumulative', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Daily totals grouped by product. Product charts and tables use trays where applicable. Daily trend uses total individual units.', style: TextStyle(color: Color(0xFF8493AD))),
        if (widget.showAmounts) const Text('Average buy and sell prices are per unit. Buying cost is historical cost of goods sold.'),
        if (widget.todayOnly)
          ListTile(leading: const Icon(Icons.today), title: Text('Today - ${today.day.toString().padLeft(2, '0')}/${today.month.toString().padLeft(2, '0')}/${today.year}'))
        else Row(children: [
          IconButton.outlined(onPressed: () => setState(() => month = DateTime(month.year, month.month - 1)), icon: const Icon(Icons.chevron_left)),
          Expanded(child: OutlinedButton.icon(onPressed: () async { final picked = await showDatePicker(context: context, initialDate: month, firstDate: DateTime(2020), lastDate: DateTime(2100)); if (picked != null) setState(() => month = DateTime(picked.year, picked.month)); }, icon: const Icon(Icons.calendar_month), label: Text('${month.month}/${month.year}'))),
          IconButton.outlined(onPressed: () => setState(() => month = DateTime(month.year, month.month + 1)), icon: const Icon(Icons.chevron_right)),
        ]),
        const SizedBox(height: 12),
        if (widget.showAmounts) Card(
          child: Column(children: [ListTile(
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text(
              'Overall month total',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('${month.month.toString().padLeft(2, '0')}/${month.year}'),
            trailing: Text(
              money(monthTotal),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ), summary(monthStats, deductions.values.expand((e) => e).toList())]),
        ),
        const SizedBox(height: 8),
        if (dates.isEmpty) const Card(child: ListTile(title: Text('No transactions found.'))),
        if (widget.showAmounts && !widget.todayOnly) ...[
          Wrap(spacing: 6, children: [for (final mode in ['Daily','Table','Bar','Pie','Trend']) ChoiceChip(label: Text(mode), selected: view == mode, onSelected: (_) => setState(() { view = mode; page = 0; }))]),
          if (view != 'Daily') ...[
            Wrap(spacing: 6, children: [for (final qty in [false,true]) ChoiceChip(label: Text(qty ? 'Qty / trays' : 'Sales value'), selected: quantityMetric == qty, onSelected: (_) => setState(() { quantityMetric = qty; page = 0; }))]),
            if (view != 'Trend') TextField(onChanged: (v) => setState(() { search = v; page = 0; }), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search products')),
          ],
          OutlinedButton.icon(onPressed: rows.length <= 1 ? null : () => export(rows, period), icon: const Icon(Icons.download), label: const Text('Export monthly product details')),
          if (view == 'Table') ...[
            Row(children: [IconButton(onPressed: currentPage > 0 ? () => setState(() => page = currentPage - 1) : null, icon: const Icon(Icons.chevron_left)), Expanded(child: Text('Page ${currentPage + 1} of $pageCount · ${ranked.length} products', textAlign: TextAlign.center)), IconButton(onPressed: currentPage + 1 < pageCount ? () => setState(() => page = currentPage + 1) : null, icon: const Icon(Icons.chevron_right))]),
            Card(child: Column(children: [
              const Padding(padding: EdgeInsets.all(12), child: Row(children: [Expanded(child: Text('Product / Qty')), Expanded(child: Text('Buy / Sell avg.', textAlign: TextAlign.end)), Expanded(child: Text('Buy / Sell total', textAlign: TextAlign.end))])),
              for (final e in ranked.skip(currentPage * 25).take(25)) ...[
                const Divider(height: 1),
                Padding(padding: const EdgeInsets.all(12), child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(e.key), Text(quantityLabel(e.value.quantity, traySizes[e.key]), style: Theme.of(context).textTheme.bodySmall)])),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(buyAverage(e.value)), Text(averagePrice(e.value.quantity, e.value.value), style: const TextStyle(fontWeight: FontWeight.bold))])),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(costText(e.value)), Text(e.value.value.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.bold))])),
                ])),
              ],
            ])),

          ],
          if (view == 'Bar' || view == 'Pie') Wrap(spacing: 6, children: [for (final n in [5,10,20]) ChoiceChip(label: Text('Top $n'), selected: limit == n, onSelected: (_) => setState(() => limit = n))]),
          if (view == 'Bar' || view == 'Pie' || view == 'Trend') _CumulativeChart(mode: view, values: view == 'Trend' ? daily : productValues, limit: limit, quantity: useQuantity, traySizes: view == 'Trend' ? const {} : traySizes),
        ],
        if (view == 'Daily' || !widget.showAmounts || widget.todayOnly) ...dates.map((date) {
          final stats = grouped[date]!.values.fold<_Totals>((quantity: 0, value: 0.0, cost: 0.0, missing: 0), _add);
          if (widget.showAmounts) {
            final entries = deductions[date] ?? const <_Deduction>[];
            return Card(child: Column(children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: dailyHeader(date, stats)),
              deductionTile(date, entries),
              Padding(padding: const EdgeInsets.all(12), child: netSummary(stats, entries)),
              ExpansionTile(
                key: PageStorageKey('products-$date'),
                title: const Text('Product breakdown'),
                subtitle: Text('${grouped[date]!.length} products'),
                children: [
                  for (final (index, e) in grouped[date]!.entries.indexed) productCard(date, index + 1, e.key, e.value, traySizes[e.key]),
                  Padding(padding: const EdgeInsets.all(12), child: Column(children: [
                    detailLine('Total quantity', '${stats.quantity} units'),
                    detailLine('Total product sales', money(stats.value)),
                    detailLine('Total product gross profit', displayProfit(stats), color: profitColor(stats)),
                  ])),
                ],
              ),
            ]));
          }
          return Card(child: ExpansionTile(
            key: PageStorageKey(date),
            initiallyExpanded: widget.todayOnly || date == dates.first,
            title: widget.showAmounts ? dailyHeader(date, stats) : Text(date, style: const TextStyle(fontWeight: FontWeight.w800)),
            children: [
          if (widget.showAmounts) ...[const Padding(padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Row(children: [Expanded(child: Text('Product breakdown', style: TextStyle(fontWeight: FontWeight.bold))), Text('Sales / Profit')])), for (final (index, e) in grouped[date]!.entries.indexed) productCard(date, index + 1, e.key, e.value, traySizes[e.key]), Padding(padding: const EdgeInsets.all(12), child: Text('Total quantity: ${stats.quantity} units'))] else SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
            columns: [const DataColumn(label: Text('Name')), const DataColumn(label: Text('Qty / trays')), if (widget.showAmounts) const DataColumn(label: Text('Avg. price')), if (widget.showAmounts) const DataColumn(label: Text('Amount'))],
            rows: [
              ...grouped[date]!.entries.map((e) => DataRow(cells: [DataCell(Text(e.key)), DataCell(Text(quantityLabel(e.value.quantity, traySizes[e.key]))), if (widget.showAmounts) DataCell(Text(averagePrice(e.value.quantity, e.value.value))), if (widget.showAmounts) DataCell(Text('Rs ${e.value.value.toStringAsFixed(2)}'))])),
              DataRow(cells: [
                const DataCell(Text('Total', style: TextStyle(fontWeight: FontWeight.w800))),
                DataCell(Text('${grouped[date]!.values.fold<int>(0, (totalQuantity, item) => totalQuantity + item.quantity)} units', style: const TextStyle(fontWeight: FontWeight.w800))),
                if (widget.showAmounts) const DataCell(Text('—')),
                if (widget.showAmounts) DataCell(Text('Rs ${stats.value.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800))),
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

class _CumulativeChart extends StatelessWidget {
  const _CumulativeChart({required this.mode, required this.values, required this.limit, required this.quantity, this.full = false, this.traySizes = const {}});
  final String mode;
  final Map<String,double> values;
  final int limit;
  final bool quantity, full;
  final Map<String, int> traySizes;
  @override
  Widget build(BuildContext context) {
    final entries = values.entries.where((e) => e.value.isFinite && (mode != 'Pie' || e.value > 0)).toList();
    final shown = mode == 'Trend' ? entries : entries.take(limit).toList();
    if (mode == 'Pie' && entries.length > limit && !quantity) shown.add(MapEntry('Other', entries.skip(limit).fold<double>(0, (v,e) => v + e.value)));
    if (shown.isEmpty) return const Text('No chart data');
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Row(children: [Expanded(child: Text('${mode == 'Trend' ? 'Daily trend' : 'Product breakdown'} · ${quantity ? (mode == 'Trend' ? 'Units' : 'Trays / other units') : 'Sales value'}')), if (!full) IconButton(icon: const Icon(Icons.fullscreen), onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: Text(mode)), body: SafeArea(child: SingleChildScrollView(child: _CumulativeChart(mode: mode, values: values, limit: limit, quantity: quantity, full: true, traySizes: traySizes))))))) ]),
      SizedBox(height: full ? 350 : 220, width: double.infinity, child: CustomPaint(painter: _CumulativePainter(mode, shown.map((e) => e.value).toList(), Theme.of(context).colorScheme.onSurface))),
      for (var i = 0; i < shown.length; i++) Row(children: [Container(width: 10,height: 10,color: Colors.primaries[i % Colors.primaries.length]),const SizedBox(width: 8),Expanded(child: Text(shown[i].key)),Text(quantity && traySizes.containsKey(shown[i].key) ? '${shown[i].value.toStringAsFixed(2)} trays' : shown[i].value.toStringAsFixed(2))]),
    ])));
  }
}
class _CumulativePainter extends CustomPainter {
  _CumulativePainter(this.mode,this.values,this.ink);
  final String mode;
  final List<double> values;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    if (mode == 'Pie') {
      final total = values.fold<double>(0,(v,e) => v+e);
      if (total <= 0) return;
      final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: math.min(size.width,size.height)/2-8);
      var start = -math.pi/2;
      for (var i=0;i<values.length;i++) {
        final sweep = values[i]/total*2*math.pi;
        canvas.drawArc(rect,start,sweep,true,paint..color=Colors.primaries[i%Colors.primaries.length]);
        start += sweep;
      }
      return;
    }
    final high = values.fold<double>(0,(v,e)=>math.max(v,e));
    final low = values.fold<double>(0,(v,e)=>math.min(v,e));
    final span = high == low ? 1.0 : high-low;
    double y(double v) => 8+(high-v)/span*(size.height-16);
    final step = size.width/values.length;
    canvas.drawLine(Offset(0,y(0)),Offset(size.width,y(0)),paint..color=ink);
    Offset? previous;
    for(var i=0;i<values.length;i++){
      final point=Offset(step*(i+.5),y(values[i]));
      paint.color=Colors.primaries[i%Colors.primaries.length];
      if(mode=='Trend'){
        if(previous!=null) canvas.drawLine(previous,point,paint..strokeWidth=2);
        canvas.drawCircle(point,3,paint);
        previous=point;
      }else{
        canvas.drawRect(Rect.fromPoints(Offset(point.dx-step*.32,y(0)),Offset(point.dx+step*.32,point.dy)),paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _CumulativePainter oldDelegate)=>true;
}
