import '../../../app_exports.dart';
import '../../bills/presentation/daily_collection_summary.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class BusinessIntelligencePage extends StatefulWidget {
  const BusinessIntelligencePage({super.key, required this.controller, required this.products, required this.language});
  final InventoryController controller;
  final List<Product> products;
  final ProductNameLanguage language;

  @override
  State<BusinessIntelligencePage> createState() => _BusinessIntelligencePageState();
}

class _Insight {
  double revenue = 0, cost = 0, due = 0, purchases = 0;
  int units = 0, unknownCost = 0;
  final orders = <String>{};
  final customers = <String>{};
  final dates = <DateTime>{};
  final products = <String, int>{};
  void add(Map<String, dynamic> d, String order, String customer, String product, DateTime date) {
    final quantity = (d['quantity'] as num?)?.toInt() ?? 0;
    revenue += saleValue(d);
    units += quantity;
    due += saleDue(d);
    final savedCost = d['mrp'];
    if (savedCost is num && savedCost > 0) {
      cost += savedCost.toDouble() * quantity;
    } else {
      unknownCost++;
    }
    orders.add(order);
    if (customer.isNotEmpty) customers.add(customer);
    dates.add(DateTime(date.year, date.month, date.day));
    products.update(product, (value) => value + quantity, ifAbsent: () => quantity);
  }
}

class _BusinessIntelligencePageState extends State<BusinessIntelligencePage> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> records = widget.controller.transactions;
  DateTime from = DateTime.now().subtract(const Duration(days: 29));
  DateTime to = DateTime.now();
  String section = 'Customers';
  String? city, customer, category, product;
  int targetDays = 7;
  String money(double value) => 'Rs ${value.toStringAsFixed(2)}';
  String dateLabel(DateTime value) => '${value.day}/${value.month}/${value.year}';
  DateTime day(DateTime value) => DateTime(value.year, value.month, value.day);
  String field(Map<String, dynamic> d, String key) => (d[key] ?? '').toString().trim();
  String key(String value) => value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  DateTime? dateOf(Map<String, dynamic> d) {
    final value = d['transactionDate'] ?? d['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }
  bool inside(DateTime value) => !value.isBefore(day(from)) && value.isBefore(DateTime(to.year, to.month, to.day + 1));

  Future<void> pickRange() async {
    final picked = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: day(DateTime.now()), initialDateRange: DateTimeRange(start: day(from), end: day(to)));
    if (picked != null && mounted) setState(() { from = picked.start; to = picked.end; });
  }

  void preset(String value) {
    final now = day(DateTime.now());
    setState(() {
      to = now;
      from = switch (value) {
        'Today' => now,
        'Yesterday' => now.subtract(const Duration(days: 1)),
        'Last 7 days' => now.subtract(const Duration(days: 6)),
        'This month' => DateTime(now.year, now.month),
        'Last month' => DateTime(now.year, now.month - 1),
        _ => now.subtract(const Duration(days: 29)),
      };
      if (value == 'Yesterday') to = from;
      if (value == 'Last month') to = DateTime(now.year, now.month, 0);
    });
  }

  Widget filter(String label, String? value, Iterable<String> choices, ValueChanged<String?> change, {Map<String, String>? labels}) {
    final options = choices.where((v) => v.isNotEmpty).toSet().toList()..sort();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        child: DropdownButtonHideUnderline(child: DropdownButton<String>(
          isExpanded: true, value: options.contains(value) ? value : null,
          hint: const Text('All'),
          items: [const DropdownMenuItem<String>(value: null, child: Text('All')), for (final option in options) DropdownMenuItem(value: option, child: Text(labels?[option] ?? option, overflow: TextOverflow.ellipsis))],
          onChanged: change,
        )),
      ),
    );
  }

  Future<void> exportRows(List<List<String>> rows) async {
    final format = await showModalBottomSheet<String>(context: context, builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (final option in ['PDF', 'Excel', 'CSV']) ListTile(title: Text(option), onTap: () => Navigator.pop(sheet, option)),
    ])));
    if (format == null || !mounted) return;
    try {
      final List<int> bytes;
      final String extension;
      if (format == 'PDF') {
        final pdf = pw.Document();
        String safe(String value) => value.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
        pdf.addPage(pw.MultiPage(build: (_) => [
          pw.Text('Business intelligence - $section'),
          pw.Text('${dateLabel(from)} - ${dateLabel(to)}'),
          pw.TableHelper.fromTextArray(headers: rows.first.map(safe).toList(), data: rows.skip(1).map((row) => row.map(safe).toList()).toList(), cellStyle: const pw.TextStyle(fontSize: 8)),
        ]));
        bytes = await pdf.save();
        extension = 'pdf';
      } else if (format == 'Excel') {
        final book = xlsx.Excel.createExcel();
        final sheet = book['Insights'];
        for (final row in rows) {
          sheet.appendRow(row.map((value) => xlsx.TextCellValue(value)).toList());
        }
        bytes = book.encode() ?? (throw StateError('Excel export failed'));
        extension = 'xlsx';
      } else {
        bytes = utf8.encode(csv.encode(rows.map((row) => row.map((value) => RegExp(r'^\s*[=+@-]').hasMatch(value) ? "'$value" : value).toList()).toList()));
        extension = 'csv';
      }
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: format == 'PDF' ? 'application/pdf' : format == 'Excel' ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv')], fileNameOverrides: ['business_intelligence.$extension']));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Export failed')));
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: records,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('Unable to load business data'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final catalog = {for (final p in widget.products) p.id: p};
      final names = {for (final p in widget.products) p.id: p.nameFor(widget.language)};
      final customerNames = <String, String>{};
      final cities = <String>{};
      final customerStats = <String, _Insight>{};
      final cityStats = <String, _Insight>{};
      final productStats = <String, _Insight>{};
      final followStats = <String, _Insight>{};
      final overall = _Insight();
      double purchases = 0, expenses = 0, losses = 0, collected = 0, oldCollected = 0, allDue = 0;
      int incompletePayments = 0, unknownLoss = 0;
      DateTime? firstRecord;
      for (final doc in snapshot.data!.docs) {
        final d = doc.data();
        final date = dateOf(d);
        if (date == null) continue;
        if (firstRecord == null || date.isBefore(firstRecord)) firstRecord = date;
        final type = key(field(d, 'type'));
        final id = field(d, 'productId');
        final productKey = id.isEmpty ? 'name:${key(field(d, 'productName'))}' : id;
        names.putIfAbsent(productKey, () => field(d, 'productName'));
        final place = key(field(d, 'city'));
        final party = key(field(d, 'party'));
        final customerKey = party.isEmpty ? '' : '$party | $place';
        if (type == 'sale') {
          if (place.isNotEmpty) cities.add(place);
          if (customerKey.isNotEmpty) customerNames[customerKey] = '${field(d, 'party')} · ${field(d, 'city')}';
        }
        final productMatch = (product == null || product == productKey) && (category == null || catalog[id]?.category == category);
        final customerMatch = (city == null || city == place) && (customer == null || customer == customerKey);
        final selected = inside(date);
        if (type == 'sale' && productMatch && customerMatch) {
          final note = field(d, 'note');
          final order = note.isEmpty ? doc.id : '${dateLabel(date)}|$note|$customerKey';
          allDue += saleDue(d);
          if (customerKey.isNotEmpty && !day(date).isAfter(day(DateTime.now()))) {
            final item = followStats.putIfAbsent(customerKey, _Insight.new);
            item.add(d, order, customerKey, productKey, date);
          }
          double recorded = 0;
          final payments = d['creditPayments'];
          if (payments is List) {
            for (final payment in payments) {
              if (payment is! Map) continue;
              final amount = (payment['amount'] as num?)?.toDouble() ?? 0;
              recorded += amount;
              final stamp = payment['date'];
              if (stamp is Timestamp && inside(stamp.toDate())) {
                collected += amount;
                if (date.isBefore(day(from))) oldCollected += amount;
              }
            }
          }
          if (selected) {
            overall.add(d, order, customerKey, productKey, date);
            if (customerKey.isNotEmpty) customerStats.putIfAbsent(customerKey, _Insight.new).add(d, order, customerKey, productKey, date);
            cityStats.putIfAbsent(place.isEmpty ? 'Unknown city' : place, _Insight.new).add(d, order, customerKey, productKey, date);
            productStats.putIfAbsent(productKey, _Insight.new).add(d, order, customerKey, productKey, date);
            final initial = d['initialPaidAmount'];
            if (initial is num) {
              collected += initial.toDouble();
            } else if (d['isCredit'] != true) {
              collected += saleValue(d);
            } else {
              collected += (saleValue(d) - saleDue(d) - recorded).clamp(0.0, double.infinity).toDouble();
              incompletePayments++;
            }
          }
        } else if (selected && productMatch && city == null && customer == null) {
          final amount = ((d['quantity'] ?? d['purchaseQuantity']) as num?)?.toDouble() ?? 0;
          final price = ((d['unitPrice'] ?? d['buyPrice']) as num?)?.toDouble() ?? 0;
          if (type == 'purchase') {
            purchases += amount * price;
            productStats.putIfAbsent(productKey, _Insight.new).purchases += amount * price;
          } else if (type == 'expense') {
            expenses += amount * price;
          } else if (type == 'damage' || type == 'stolen') {
            final cost = d['mrp'];
            if (cost is num && cost > 0) { losses += amount * cost.toDouble(); } else { unknownLoss++; }
          }
        }
      }
      final effectiveFrom = firstRecord != null && day(firstRecord).isAfter(day(from)) ? day(firstRecord) : day(from);
      final days = day(to).difference(effectiveFrom).inDays + 1;
      final observedDays = days > 0 ? days : 1;
      final rows = <List<String>>[['Name', 'Details', 'Value']];
      final tiles = <Widget>[];
      void line(String title, String details, String value) {
        rows.add([title, details, value]);
        tiles.add(Card(child: ListTile(title: Text(title), subtitle: Text(details), trailing: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)))));
      }
      List<MapEntry<String, _Insight>> ranked(Map<String, _Insight> values) => values.entries.toList()..sort((a, b) => b.value.revenue.compareTo(a.value.revenue));
      switch (section) {
        case 'Customers':
          for (final entry in ranked(customerStats)) {
            final v = entry.value;
            final dates = v.dates.toList()..sort();
            final top = v.products.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
            line(customerNames[entry.key] ?? entry.key, '${v.orders.length} orders · Avg ${money(v.revenue / v.orders.length)}\nLast: ${dateLabel(dates.last)} · Credit ${money(v.due)}\nTop products: ${top.take(3).map((e) => names[e.key] ?? e.key).join(', ')}', money(v.revenue));
          }
          break;
        case 'Follow-up':
          final now = day(DateTime.now());
          final follow = <({String id, int overdue, int gap, int elapsed, int visits})>[];
          for (final entry in followStats.entries) {
            final dates = entry.value.dates.toList()..sort();
            if (dates.length < 3) continue;
            final gap = (dates.last.difference(dates.first).inDays / (dates.length - 1)).ceil();
            final elapsed = now.difference(dates.last).inDays;
            if (elapsed >= gap) follow.add((id: entry.key, overdue: elapsed - gap, gap: gap, elapsed: elapsed, visits: dates.length));
          }
          follow.sort((a, b) => b.overdue.compareTo(a.overdue));
          for (final item in follow) {
            line(customerNames[item.id] ?? item.id, 'Typical interval: ${item.gap} days · Last order ${item.elapsed} days ago\nBased on ${item.visits} distinct order days', '${item.overdue}d overdue');
          }
          break;
        case 'Cities':
          for (final entry in ranked(cityStats)) {
            final v = entry.value;
            line(entry.key, '${v.customers.length} customers · ${v.orders.length} orders\nAverage order ${money(v.revenue / v.orders.length)}', money(v.revenue));
          }
          break;
        case 'Products':
        case 'Purchase planning':
          final items = widget.products.where((p) => (category == null || p.category == category) && (product == null || p.id == product)).toList();
          items.sort((a, b) => (productStats[b.id]?.units ?? 0).compareTo(productStats[a.id]?.units ?? 0));
          for (final p in items) {
            final v = productStats[p.id] ?? _Insight();
            final rate = v.units / observedDays;
            final cover = rate > 0 ? (p.quantity > 0 ? p.quantity : 0) / rate : null;
            final needed = (rate * targetDays - p.quantity).ceil().clamp(0, 1000000000);
            if (section == 'Products') {
              line(p.nameFor(widget.language), '${v.units} sold · Current stock ${p.quantity}\n${rate.toStringAsFixed(2)} units/day · Purchases ${money(v.purchases)}', money(v.revenue));
            } else {
              line(p.nameFor(widget.language), 'Current stock ${p.quantity} · ${rate.toStringAsFixed(2)} units/day\n${cover == null ? 'No observed demand' : '${cover.toStringAsFixed(1)} days of stock'}', rate > 0 ? 'Buy $needed' : 'Review');
            }
          }
          break;
        case 'Profit':
          line('Gross profit', 'Saved sale-time cost; unknown cost lines: ${overall.unknownCost}', overall.unknownCost == 0 ? money(overall.revenue - overall.cost) : 'Incomplete');
          if (city == null && customer == null && product == null && category == null) {
            line('Expenses', 'Recorded expenses', money(expenses));
            line('Stock loss', 'Damage and stolen stock; unknown cost lines: $unknownLoss', money(losses));
            line('Estimated net profit', 'Before unrecorded expenses and taxes', overall.unknownCost + unknownLoss == 0 ? money(overall.revenue - overall.cost - expenses - losses) : 'Incomplete');
          }
          for (final entry in ranked(productStats)) {
            final v = entry.value;
            if (v.orders.isEmpty) continue;
            final margin = v.revenue > 0 ? (v.revenue - v.cost) / v.revenue * 100 : 0.0;
            line(names[entry.key] ?? entry.key, 'Sales ${money(v.revenue)} · ${v.unknownCost == 0 ? 'Margin ${margin.toStringAsFixed(1)}%' : 'Missing cost'}', v.unknownCost == 0 ? money(v.revenue - v.cost) : 'Incomplete');
          }
          break;
        case 'Cash & credit':
          line('Sales revenue', 'Selected order dates', money(overall.revenue));
          line('Current credit on selected sales', 'Latest outstanding balance, not historical balance', money(overall.due));
          line('Overall outstanding credit', 'All order dates, matching filters', money(allDue));
          line('Collections in period', 'Initial payments and dated repayments', money(collected));
          line('Old credit collected', 'Orders before selected period', money(oldCollected));
          if (city == null && customer == null && product == null && category == null) {
            line('Purchase spend', 'Recorded purchases; payment timing not tracked', money(purchases));
            line('Expenses', 'Recorded business expenses', money(expenses));
            line('Estimated cash movement', 'Collections less purchase spend and expenses', money(collected - purchases - expenses));
          }
          break;
      }
      return ResponsivePage(children: [
        const Text('Business Intelligence', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: pickRange, icon: const Icon(Icons.calendar_today_outlined), label: Text('${dateLabel(from)} - ${dateLabel(to)}')),
        Wrap(spacing: 6, children: [for (final option in ['Today', 'Yesterday', 'Last 7 days', 'Last 30 days', 'This month', 'Last month']) ActionChip(label: Text(option), onPressed: () => preset(option))]),
        ExpansionTile(title: const Text('Filters'), children: [
          filter('City', city, cities, (value) => setState(() => city = value)),
          filter('Customer', customer, customerNames.keys, (value) => setState(() => customer = value), labels: customerNames),
          filter('Category', category, widget.products.map((p) => p.category), (value) => setState(() => category = value)),
          filter('Product', product, names.keys, (value) => setState(() => product = value), labels: names),
          TextButton(onPressed: () => setState(() { city = null; customer = null; category = null; product = null; }), child: const Text('Reset filters')),
        ]),
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Total sales'),
          Text(money(overall.revenue), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 8, children: [
            Text('${overall.orders.length} orders'),
            Text('${overall.customers.length} customers'),
            Text('${cityStats.length} city groups'),
            Text('Avg order: ${money(overall.orders.isEmpty ? 0 : overall.revenue / overall.orders.length)}'),
          ]),
        ]))),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [for (final option in ['Customers', 'Follow-up', 'Cities', 'Products', 'Purchase planning', 'Profit', 'Cash & credit']) ChoiceChip(label: Text(option), selected: section == option, onSelected: (_) => setState(() => section = option))]),
        const SizedBox(height: 8),
        if (section == 'Follow-up') const Text('Uses all recorded order dates through today, not the selected period. At least three distinct order days required. Estimates only.'),
        if (section == 'Products' || section == 'Purchase planning') Text('Demand based on $observedDays observed calendar days. Current stock is live, not historical. Zero sales does not prove zero demand.'),
        if (section == 'Purchase planning') ...[
          const Text('Target stock coverage'),
          Wrap(spacing: 6, children: [for (final value in [3, 7, 14, 30]) ChoiceChip(label: Text('$value days'), selected: targetDays == value, onSelected: (_) => setState(() => targetDays = value))]),
          const Text('Estimates assume recent demand continues; adjust for supplier lead time and stockouts.'),
        ],
        if (section == 'Cash & credit') Text('Older undated repayments cannot be assigned to a period. $incompletePayments selected sale lines have estimated initial payments.'),
        if (city != null || customer != null || product != null || category != null) const Text('Filtered sales reflect matching lines only. Shared expenses and cash movement are not allocated to customers or products.'),
        OutlinedButton.icon(onPressed: tiles.isEmpty ? null : () => exportRows(rows), icon: const Icon(Icons.download_outlined), label: const Text('Export current report')),
        if (tiles.isEmpty) const Card(child: ListTile(title: Text('No matching insights yet'))),
        ...tiles,
      ]);
    },
  );
}
