import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import '../../../app_exports.dart';
import 'dart:math' as math;
import '../../bills/presentation/daily_collection_summary.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class BusinessIntelligencePage extends StatefulWidget {
  const BusinessIntelligencePage({super.key, required this.controller, required this.products, required this.language, this.localHistory});
  final TestLiveShadowSync? localHistory;
  final InventoryController controller;
  final List<Product> products;
  final ProductNameLanguage language;

  @override
  State<BusinessIntelligencePage> createState() => _BusinessIntelligencePageState();
}

String _reportQuantity(num units, Product? product) {
  final size = product?.unitsPerTray;
  return size == null ? '${units.toStringAsFixed(2)} units' : '${(units / size).toStringAsFixed(2)} trays';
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
  late final Stream<List<HistoryRecord>> records = widget.localHistory?.reportRecords(widget.controller.diagnostics, 'BI') ?? widget.controller.transactions.map((snapshot) => snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList());
  DateTime from = DateTime.now().subtract(const Duration(days: 29));
  DateTime to = DateTime.now();
  String section = 'Customers';
  String? city, customer, category, product;
  int targetDays = 7;
  String visual = 'Cards';
  String search = '', sort = 'Default';
  int page = 0, pageSize = 25, chartLimit = 10;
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

  Future<void> exportRows(List<List<String>> rows, {String? title}) async {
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
          pw.Text(title ?? 'Business intelligence - $section'),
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
  Widget build(BuildContext context) => StreamBuilder<List<HistoryRecord>>(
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
      for (final doc in snapshot.data!) {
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
      final metrics = <double?>[];
      final orderCounts = <int>[];
      final actions = <VoidCallback>[];
      final daily = <DateTime, double>{};
      final matching = <Map<String, dynamic>>[];
      final allMatching = <Map<String, dynamic>>[];
      for (final doc in snapshot.data!) {
        final d = doc.data();
        final date = dateOf(d);
        if (date == null) continue;
        final id = field(d, 'productId');
        final pid = id.isEmpty ? 'name:${key(field(d, 'productName'))}' : id;
        final place = key(field(d, 'city'));
        final party = key(field(d, 'party'));
        final isSale = key(field(d, 'type')) == 'sale';
        if ((product != null && product != pid) || (category != null && catalog[id]?.category != category)) continue;
        if (isSale && ((city != null && city != place) || (customer != null && customer != '$party | $place'))) continue;
        if (!isSale && (city != null || customer != null)) continue;
        final entry = {...d, '_id': doc.id, '_pid': pid};
        allMatching.add(entry);
        if (!inside(date)) continue;
        matching.add(entry);
        if (isSale) daily.update(day(date), (v) => v + saleValue(d), ifAbsent: () => saleValue(d));
      }
      void open(String title, List<Map<String, dynamic>> data, {bool financial = false}) {
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _InsightDetails(title: title, period: '${dateLabel(from)} - ${dateLabel(to)}', data: data, products: widget.products, financial: financial, export: (rows) => exportRows(rows, title: title))));
      }
      List<Map<String, dynamic>> byCustomer(String id, {bool history = false}) => (history ? allMatching : matching).where((d) => key(field(d, 'type')) == 'sale' && '${key(field(d, 'party'))} | ${key(field(d, 'city'))}' == id).toList();
      List<Map<String, dynamic>> byProduct(String id) => matching.where((d) => d['_pid'] == id).toList();
      List<Map<String, dynamic>> byType(Set<String> types) => matching.where((d) => types.contains(key(field(d, 'type')))).toList();
      List<Map<String, dynamic>> financialRows(String title) {
        final result = <Map<String, dynamic>>[];
        void add(Map<String, dynamic> d, String type, double amount, dynamic stamp) {
          result.add({...d, 'type': type, 'transactionDate': stamp, '_detailAmount': amount});
        }
        final cash = title == 'Collections in period' || title == 'Old credit collected' || title == 'Estimated cash movement';
        if (cash) {
          for (final d in allMatching.where((d) => key(field(d, 'type')) == 'sale')) {
            final date = dateOf(d)!;
            double recorded = 0;
            final payments = d['creditPayments'];
            if (payments is List) {
              for (final payment in payments) {
                if (payment is! Map) continue;
                final amount = (payment['amount'] as num?)?.toDouble() ?? 0;
                recorded += amount;
                final stamp = payment['date'];
                if (stamp is Timestamp && inside(stamp.toDate()) && (title != 'Old credit collected' || date.isBefore(day(from)))) {
                  add(d, 'Credit repayment', amount, stamp);
                }
              }
            }
            if (title != 'Old credit collected' && inside(date)) {
              final initial = d['initialPaidAmount'];
              final amount = initial is num ? initial.toDouble() : d['isCredit'] != true ? saleValue(d) : (saleValue(d) - saleDue(d) - recorded).clamp(0.0, double.infinity).toDouble();
              if (amount != 0) {
                add(d, 'Initial payment', amount, Timestamp.fromDate(date));
              }
            }
          }
        }
        for (final d in matching) {
          final type = key(field(d, 'type'));
          final stamp = d['transactionDate'] ?? d['createdAt'];
          final quantity = ((d['quantity'] ?? d['purchaseQuantity']) as num?)?.toDouble() ?? 0;
          final price = ((d['unitPrice'] ?? d['buyPrice']) as num?)?.toDouble() ?? 0;
          final cost = d['mrp'];
          if ((title == 'Expenses' && type == 'expense') || (title == 'Purchase spend' && type == 'purchase')) {
            add(d, type, quantity * price, stamp);
          } else if ((title == 'Stock loss' || title == 'Estimated net profit') && (type == 'damage' || type == 'stolen')) {
            add(d, type, cost is num && cost > 0 ? quantity * cost.toDouble() * (title == 'Estimated net profit' ? -1 : 1) : 0, stamp);
          } else if ((title == 'Estimated net profit' || title == 'Gross profit') && type == 'sale') {
            add(d, 'Gross profit', cost is num && cost > 0 ? saleValue(d) - quantity * cost.toDouble() : 0, stamp);
          } else if ((title == 'Estimated cash movement' && (type == 'purchase' || type == 'expense')) || (title == 'Estimated net profit' && type == 'expense')) {
            add(d, type, -quantity * price, stamp);
          }
        }
        return result;
      }
      void line(String title, String details, String value, {List<Map<String, dynamic>> Function()? data, double? metric, int orders = 0}) {
        void action() {
          final financial = data == null && {'Expenses', 'Stock loss', 'Purchase spend', 'Gross profit', 'Estimated net profit', 'Collections in period', 'Old credit collected', 'Estimated cash movement'}.contains(title);
          open(title, financial ? financialRows(title) : data?.call() ?? byType({'sale'}), financial: financial);
        }
        actions.add(action);
        rows.add([title, details, value]);
        metrics.add(metric ?? double.tryParse(value.replaceFirst('Rs ', '')));
        orderCounts.add(orders);
      }
      List<MapEntry<String, _Insight>> ranked(Map<String, _Insight> values) => values.entries.toList()..sort((a, b) => b.value.revenue.compareTo(a.value.revenue));
      switch (section) {
        case 'Customers':
          for (final entry in ranked(customerStats)) {
            final v = entry.value;
            final dates = v.dates.toList()..sort();
            final top = v.products.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
            line(customerNames[entry.key] ?? entry.key, '${v.orders.length} orders · Avg ${money(v.revenue / v.orders.length)}\nLast: ${dateLabel(dates.last)} · Credit ${money(v.due)}\nTop products: ${top.take(3).map((e) => names[e.key] ?? e.key).join(', ')}', money(v.revenue), data: () => byCustomer(entry.key), orders: v.orders.length);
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
            line(customerNames[item.id] ?? item.id, 'Typical interval: ${item.gap} days · Last order ${item.elapsed} days ago\nBased on ${item.visits} distinct order days', '${item.overdue}d overdue', data: () => byCustomer(item.id, history: true), metric: item.overdue.toDouble());
          }
          break;
        case 'Cities':
          for (final entry in ranked(cityStats)) {
            final v = entry.value;
            line(entry.key, '${v.customers.length} customers · ${v.orders.length} orders\nAverage order ${money(v.revenue / v.orders.length)}', money(v.revenue), data: () => matching.where((d) => key(field(d, 'type')) == 'sale' && (key(field(d, 'city')).isEmpty ? 'Unknown city' : key(field(d, 'city'))) == entry.key).toList(), orders: v.orders.length);
          }
          break;
        case 'Products':
        case 'Purchase planning':
          final items = widget.products.where((p) => (category == null || p.category == category) && (product == null || p.id == product)).toList();
          items.sort((a, b) => ((productStats[b.id]?.units ?? 0) / (b.unitsPerTray ?? 1)).compareTo((productStats[a.id]?.units ?? 0) / (a.unitsPerTray ?? 1)));
          for (final p in items) {
            final v = productStats[p.id] ?? _Insight();
            final rate = v.units / observedDays;
            final cover = rate > 0 ? (p.quantity > 0 ? p.quantity : 0) / rate : null;
            final needed = (rate * targetDays - p.quantity).ceil().clamp(0, 1000000000);
            if (section == 'Products') {
              line(p.nameFor(widget.language), '${_reportQuantity(v.units, p)} sold · Current stock ${_reportQuantity(p.quantity, p)}\n${_reportQuantity(rate, p)}/day · Purchases ${money(v.purchases)}', money(v.revenue), data: () => byProduct(p.id));
            } else {
              line(p.nameFor(widget.language), 'Current stock ${_reportQuantity(p.quantity, p)} · ${_reportQuantity(rate, p)}/day\n${cover == null ? 'No observed demand' : '${cover.toStringAsFixed(1)} days of stock'}', rate > 0 ? 'Buy ${_reportQuantity(needed, p)}' : 'Review', data: () => byProduct(p.id), metric: needed / (p.unitsPerTray ?? 1));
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
            line(names[entry.key] ?? entry.key, 'Sales ${money(v.revenue)} · ${v.unknownCost == 0 ? 'Margin ${margin.toStringAsFixed(1)}%' : 'Missing cost'}', v.unknownCost == 0 ? money(v.revenue - v.cost) : 'Incomplete', data: () => byProduct(entry.key));
          }
          break;
        case 'Cash & credit':
          line('Sales revenue', 'Selected order dates', money(overall.revenue));
          line('Current credit on selected sales', 'Latest outstanding balance, not historical balance', money(overall.due), data: () => matching.where((d) => key(field(d, 'type')) == 'sale' && saleDue(d) > 0).toList());
          line('Overall outstanding credit', 'All order dates, matching filters', money(allDue), data: () => allMatching.where((d) => key(field(d, 'type')) == 'sale' && saleDue(d) > 0).toList());
          line('Collections in period', 'Initial payments and dated repayments', money(collected));
          line('Old credit collected', 'Orders before selected period', money(oldCollected));
          if (city == null && customer == null && product == null && category == null) {
            line('Purchase spend', 'Recorded purchases; payment timing not tracked', money(purchases));
            line('Expenses', 'Recorded business expenses', money(expenses));
            line('Estimated cash movement', 'Collections less purchase spend and expenses', money(collected - purchases - expenses));
          }
          break;
      }
      final indices = List<int>.generate(rows.length - 1, (i) => i).where((i) => rows[i + 1].join(' ').toLowerCase().contains(search.toLowerCase().trim())).toList();
      if (sort != 'Default') {
        indices.sort((a, b) {
          if (sort == 'Name A-Z') {
            return rows[a + 1][0].compareTo(rows[b + 1][0]);
          }
          if (sort == 'Most orders') {
            return orderCounts[b].compareTo(orderCounts[a]);
          }
          final av = metrics[a], bv = metrics[b];
          if (av == null) {
            return bv == null ? 0 : 1;
          }
          if (bv == null) {
            return -1;
          }
          return sort == 'Lowest value' ? av.compareTo(bv) : bv.compareTo(av);
        });
      }
      final pageCount = math.max(1, (indices.length / pageSize).ceil());
      final currentPage = page.clamp(0, pageCount - 1).toInt();
      final visible = indices.skip(currentPage * pageSize).take(pageSize).toList();
      final filteredChart = <String, double>{for (final i in indices) if (metrics[i] != null) rows[i + 1][0]: metrics[i]!};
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
        Wrap(spacing: 6, runSpacing: 4, children: [for (final option in ['Customers', 'Follow-up', 'Cities', 'Products', 'Purchase planning', 'Profit', 'Cash & credit']) ChoiceChip(label: Text(option), selected: section == option, onSelected: (_) => setState(() { section = option; page = 0; sort = 'Default'; }))]),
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
        TextField(onChanged: (value) => setState(() { search = value; page = 0; }), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search report records')),
        filter('Sort', sort, ['Default', 'Name A-Z', 'Highest value', 'Lowest value', if (section == 'Customers' || section == 'Cities') 'Most orders'], (value) => setState(() { sort = value ?? 'Default'; page = 0; })),
        Wrap(spacing: 8, children: [OutlinedButton(onPressed: indices.isEmpty ? null : () => exportRows([rows.first, for (final i in indices) rows[i + 1]]), child: const Text('Export all filtered')), OutlinedButton(onPressed: visible.isEmpty ? null : () => exportRows([rows.first, for (final i in visible) rows[i + 1]]), child: const Text('Export current page'))]),
        if (indices.isEmpty) const Card(child: ListTile(title: Text('No matching insights yet'))),
        Wrap(spacing: 6, children: [for (final mode in ['Cards', 'Table', 'Bar', 'Pie', 'Trend']) ChoiceChip(label: Text(mode), selected: visual == mode, onSelected: (_) => setState(() => visual = mode))]),
        if (visual == 'Cards' || visual == 'Table') ...[
          Wrap(spacing: 6, children: [for (final n in [25, 50, 100]) ChoiceChip(label: Text('$n per page'), selected: pageSize == n, onSelected: (_) => setState(() { pageSize = n; page = 0; }))]),
          Row(children: [IconButton(onPressed: currentPage > 0 ? () => setState(() => page = currentPage - 1) : null, icon: const Icon(Icons.chevron_left)), Expanded(child: Text('Page ${currentPage + 1} of $pageCount · ${indices.length} records', textAlign: TextAlign.center)), IconButton(onPressed: currentPage + 1 < pageCount ? () => setState(() => page = currentPage + 1) : null, icon: const Icon(Icons.chevron_right))]),
        ],
        if (visual == 'Cards') for (final i in visible) Card(child: ListTile(onTap: actions[i], title: Text(rows[i + 1][0]), subtitle: Text(rows[i + 1][1]), trailing: Text(rows[i + 1][2]))),
        if (visual == 'Table') SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: rows.first.map((v) => DataColumn(label: Text(v))).toList(), rows: [for (final i in visible) DataRow(cells: rows[i + 1].map((v) => DataCell(Text(v), onTap: actions[i])).toList())])),
        if (visual == 'Bar' || visual == 'Pie') Wrap(spacing: 6, children: [for (final n in [5, 10, 20]) ChoiceChip(label: Text('Top $n'), selected: chartLimit == n, onSelected: (_) => setState(() => chartLimit = n))]),
        if (visual == 'Bar' || visual == 'Pie' || visual == 'Trend') _InsightChart(limit: chartLimit,mode: visual, values: visual == 'Trend' ? {for (final d in (daily.keys.toList()..sort())) dateLabel(d): daily[d]!} : filteredChart, pieAllowed: section != 'Profit' && section != 'Cash & credit' && section != 'Follow-up' && section != 'Purchase planning'),
      ]);
    },
  );
}

class _InsightChart extends StatelessWidget {
  const _InsightChart({required this.mode, required this.values, this.pieAllowed = true, this.limit = 10, this.fullScreen = false});
  final int limit;
  final bool fullScreen;
  final String mode;
  final Map<String, double> values;
  final bool pieAllowed;
  @override
  Widget build(BuildContext context) {
    if (mode == 'Pie' && !pieAllowed) return const Text('Pie charts are not appropriate for overlapping totals or non-share metrics. Choose Bar or Trend.');
    final entries = values.entries.where((e) => e.value.isFinite && (mode != 'Pie' || e.value > 0)).toList();
    if (mode != 'Trend') entries.sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    final shown = mode == 'Trend' ? entries : entries.take(limit).toList();
    if (mode == 'Pie' && entries.length > limit) {
      shown.add(MapEntry('Other', entries.skip(limit).fold<double>(0, (v, e) => v + e.value)));
    }
    if (shown.isEmpty) return const Text('No chart data');
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Text(mode == 'Trend' ? 'Daily sales revenue' : mode == 'Pie' ? 'Revenue share' : 'Top values'),
      if (!fullScreen) Align(alignment: Alignment.centerRight, child: IconButton(tooltip: 'Full screen chart', icon: const Icon(Icons.fullscreen), onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: Text(mode)), body: SafeArea(child: SingleChildScrollView(child: _InsightChart(mode: mode, values: values, pieAllowed: pieAllowed, limit: limit, fullScreen: true)))))))),
      SizedBox(height: fullScreen ? 360 : 220, width: double.infinity, child: CustomPaint(painter: _InsightPainter(mode, shown.map((e) => e.value).toList(), Theme.of(context).colorScheme.onSurface))),
      for (var i = 0; i < shown.length; i++) Row(children: [
        Container(width: 10, height: 10, color: Colors.primaries[i % Colors.primaries.length]),
        const SizedBox(width: 8),
        Expanded(child: Text(shown[i].key)),
        Text(shown[i].value.toStringAsFixed(2)),
      ]),
    ])));
  }
}

class _InsightPainter extends CustomPainter {
  _InsightPainter(this.mode, this.values, this.ink);
  final String mode;
  final List<double> values;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    if (mode == 'Pie') {
      final total = values.fold<double>(0, (v, e) => v + e);
      if (total <= 0) return;
      final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: math.min(size.width, size.height) / 2 - 8);
      var start = -math.pi / 2;
      for (var i = 0; i < values.length; i++) {
        final sweep = values[i] / total * 2 * math.pi;
        canvas.drawArc(rect, start, sweep, true, paint..color = Colors.primaries[i % Colors.primaries.length]);
        start += sweep;
      }
      return;
    }
    final high = values.fold<double>(0, (v, e) => math.max(v, e));
    final low = values.fold<double>(0, (v, e) => math.min(v, e));
    final span = high - low == 0 ? 1.0 : high - low;
    double y(double v) => 8 + (high - v) / span * (size.height - 16);
    final step = size.width / values.length;
    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)), paint..color = ink);
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final point = Offset(step * (i + .5), y(values[i]));
      paint.color = Colors.primaries[i % Colors.primaries.length];
      if (mode == 'Trend') {
        if (previous != null) canvas.drawLine(previous, point, paint..strokeWidth = 2);
        canvas.drawCircle(point, 3, paint);
        previous = point;
      } else {
        canvas.drawRect(Rect.fromPoints(Offset(point.dx - step * .32, y(0)), Offset(point.dx + step * .32, point.dy)), paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _InsightPainter oldDelegate) => true;
}

class _InsightDetails extends StatefulWidget {
  const _InsightDetails({required this.title, required this.period, required this.data, required this.export, required this.products, this.financial = false});
  final String title, period;
  final bool financial;
  final List<Product> products;
  final List<Map<String, dynamic>> data;
  final Future<void> Function(List<List<String>>) export;
  @override
  State<_InsightDetails> createState() => _InsightDetailsState();
}

class _InsightDetailsState extends State<_InsightDetails> {
  late String mode = widget.financial ? 'Movements' : 'Orders';
  String field(Map<String, dynamic> d, String k) => (d[k] ?? '').toString();
  String quantity(Map<String, dynamic> d) {
    final units = d['quantity'] ?? d['purchaseQuantity'];
    if (units is! num) return '';
    for (final p in widget.products) {
      if (p.id == field(d, 'productId')) return _reportQuantity(units, p);
    }
    return _reportQuantity(units, null);
  }
  String date(Map<String, dynamic> d) {
    final stamp = d['transactionDate'] ?? d['createdAt'];
    if (stamp is! Timestamp) return '';
    final t = stamp.toDate();
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
  String money(double v) => 'Rs ${v.toStringAsFixed(2)}';
  Widget financialDetails() {
    final data = widget.data.toList()..sort((a, b) => date(b).compareTo(date(a)));
    double amount(Map<String, dynamic> d) => (d['_detailAmount'] as num).toDouble();
    final total = data.fold<double>(0, (value, d) => value + amount(d));
    final groups = <String, double>{};
    final trend = <String, double>{};
    for (final d in data) {
      final label = field(d, 'productName').isEmpty ? field(d, 'type') : field(d, 'productName');
      groups.update(label, (value) => value + amount(d), ifAbsent: () => amount(d));
      trend.update(date(d), (value) => value + amount(d), ifAbsent: () => amount(d));
    }
    final rows = <List<String>>[
      ['Date', 'Type', 'Description', 'Party', 'Qty / trays', 'Amount'],
      for (final d in data) [date(d), field(d, 'type'), field(d, 'productName'), field(d, 'party'), quantity(d), amount(d).toStringAsFixed(2)],
    ];
    return Scaffold(appBar: AppBar(title: Text(widget.title)), body: SafeArea(child: ResponsivePage(children: [
      Text(widget.period),
      Text('Recorded total: ${money(total)} · ${data.length} entries'),
      if (widget.title.contains('profit') || widget.title == 'Stock loss') const Text('Unknown costs are excluded from the calculated amounts.'),
      Wrap(spacing: 6, children: [
        for (final value in ['Movements', 'Table', 'Bar', 'Pie', 'Trend'])
          ChoiceChip(label: Text(value == 'Movements' ? 'Details' : value), selected: mode == value, onSelected: (_) => setState(() => mode = value)),
      ]),
      OutlinedButton.icon(onPressed: () => widget.export(rows), icon: const Icon(Icons.download), label: const Text('Export details')),
      if (data.isEmpty) const Text('No matching transactions'),
      if (mode == 'Movements') for (final d in data) Card(child: ListTile(title: Text(field(d, 'productName')), subtitle: Text('${date(d)} · ${field(d, 'type')} · ${field(d, 'party')} · ${quantity(d)}'), trailing: Text(money(amount(d))))),
      if (mode == 'Table') SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: rows.first.map((v) => DataColumn(label: Text(v))).toList(), rows: rows.skip(1).map((r) => DataRow(cells: r.map((v) => DataCell(Text(v))).toList())).toList())),
      if (mode == 'Bar' || mode == 'Pie' || mode == 'Trend') _InsightChart(mode: mode, pieAllowed: data.every((d) => amount(d) >= 0), values: mode == 'Trend' ? {for (final k in (trend.keys.toList()..sort())) k: trend[k]!} : groups),
    ])));
  }

  bool sale(Map<String, dynamic> d) => field(d, 'type').toLowerCase() == 'sale';
  @override
  Widget build(BuildContext context) {
    if (widget.financial) {
      return financialDetails();
    }
    final sales = widget.data.where(sale).toList();
    final orders = <String, List<Map<String, dynamic>>>{};
    final groups = <String, double>{};
    final trend = <String, double>{};
    for (final d in sales) {
      final note = field(d, 'note');
      final id = note.isEmpty ? field(d, '_id') : '${date(d)}|$note|${field(d, 'party')}|${field(d, 'city')}';
      orders.putIfAbsent(id, () => []).add(d);
      final label = mode == 'Customers' ? '${field(d, 'party')} · ${field(d, 'city')}' : mode == 'Cities' ? field(d, 'city') : field(d, 'productName');
      groups.update(label, (v) => v + saleValue(d), ifAbsent: () => saleValue(d));
      trend.update(date(d), (v) => v + saleValue(d), ifAbsent: () => saleValue(d));
    }
    final total = sales.fold<double>(0, (v, d) => v + saleValue(d));
    final due = sales.fold<double>(0, (v, d) => v + saleDue(d));
    final rows = <List<String>>[['Date', 'Type', 'Bill', 'Customer', 'City', 'Product', 'Quantity (units)', 'Qty / trays', 'Unit price', 'Amount', 'Current due'], for (final d in widget.data) [date(d), field(d, 'type'), field(d, 'note'), field(d, 'party'), field(d, 'city'), field(d, 'productName'), field(d, 'quantity'), quantity(d), field(d, 'unitPrice'), saleValue(d).toStringAsFixed(2), sale(d) ? saleDue(d).toStringAsFixed(2) : '']];
    final ranked = groups.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Scaffold(appBar: AppBar(title: Text(widget.title)), body: SafeArea(child: ResponsivePage(children: [
      Text(widget.period),
      Text('Sales ${money(total)} · ${orders.length} orders'),
      Text('Paid ${money(total - due)} · Current credit ${money(due)}'),
      const Text('Read-only matching transaction lines; product filters may show partial orders.'),
      Wrap(spacing: 6, children: [for (final value in ['Orders', 'Customers', 'Cities', 'Products', 'Movements', 'Payments', 'Table', 'Bar', 'Pie', 'Trend']) ChoiceChip(label: Text(value), selected: mode == value, onSelected: (_) => setState(() => mode = value))]),
      OutlinedButton.icon(onPressed: () => widget.export(rows), icon: const Icon(Icons.download), label: const Text('Export details')),
      if (mode == 'Orders') for (final entry in (orders.entries.toList()..sort((a,b) => b.key.compareTo(a.key)))) Card(child: ExpansionTile(
        title: Text(field(entry.value.first, 'party')),
        subtitle: Text('${date(entry.value.first)} · ${field(entry.value.first, 'city')} · ${field(entry.value.first, 'note')}'),
        trailing: Text(money(entry.value.fold<double>(0, (v,d) => v + saleValue(d)))),
        children: [for (final d in entry.value) ListTile(title: Text(field(d, 'productName')), subtitle: Text('${quantity(d)} · Unit price ${field(d, 'unitPrice')} · Due ${money(saleDue(d))}'), trailing: Text(money(saleValue(d)))), ListTile(title: const Text('Current paid / due'), subtitle: Text('${money(entry.value.fold<double>(0, (v,d) => v + saleValue(d) - saleDue(d)))} / ${money(entry.value.fold<double>(0, (v,d) => v + saleDue(d)))}'))],
      )),
      if (mode == 'Customers' || mode == 'Cities' || mode == 'Products') for (final entry in ranked) Card(child: ListTile(title: Text(entry.key), trailing: Text(money(entry.value)), onTap: () {
        final filtered = sales.where((d) => (mode == 'Customers' ? '${field(d, 'party')} · ${field(d, 'city')}' : mode == 'Cities' ? field(d, 'city') : field(d, 'productName')) == entry.key).toList();
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _InsightDetails(title: entry.key, period: widget.period, data: filtered, products: widget.products, export: widget.export)));
      })),
      if (mode == 'Movements') for (final d in widget.data) ListTile(title: Text(field(d, 'productName')), subtitle: Text('${date(d)} · ${field(d, 'type')} · Qty ${quantity(d)}'), trailing: Text(money(saleValue(d)))),
      if (mode == 'Payments') for (final d in sales) ...[
        if (d['initialPaidAmount'] is num) ListTile(title: Text(field(d, 'party')), subtitle: Text('${date(d)} · Initial payment'), trailing: Text(money((d['initialPaidAmount'] as num).toDouble()))),
        if (d['creditPayments'] is List) for (final payment in d['creditPayments'] as List) if (payment is Map && payment['amount'] is num) ListTile(title: Text(field(d, 'party')), subtitle: Text('Repayment · ${payment['date'] is Timestamp ? (payment['date'] as Timestamp).toDate().toLocal().toString() : 'Date unavailable'}'), trailing: Text(money((payment['amount'] as num).toDouble()))),
      ],
      if (mode == 'Table') SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: rows.first.map((v) => DataColumn(label: Text(v))).toList(), rows: rows.skip(1).map((r) => DataRow(cells: r.map((v) => DataCell(Text(v))).toList())).toList())),
      if (mode == 'Bar' || mode == 'Pie' || mode == 'Trend') _InsightChart(mode: mode, values: mode == 'Trend' ? {for (final k in (trend.keys.toList()..sort())) k: trend[k]!} : groups),
    ])));
  }
}
