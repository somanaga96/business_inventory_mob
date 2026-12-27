import '../../../app_exports.dart';
import '../../bills/presentation/daily_collection_summary.dart';

class Alerts extends StatefulWidget {
  const Alerts({
    super.key,
    required this.products,
    required this.language,
    this.controller,
  });
  final InventoryController? controller;
  final List<Product> products;
  final ProductNameLanguage language;
  @override
  State<Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<Alerts> {
  bool important = false;
  String query = '';
  String? category;
  String status = 'All alerts';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final alertSurface = isDark
        ? const Color(0xFF1A1F2A)
        : const Color(0xFFFFF8E7);
    final imageSurface = isDark
        ? const Color(0xFF252B38)
        : const Color(0xFFFFE6A7);
    final allAlerts = widget.products.where((p) => p.low || p.quantity <= 0).toList();
    final categories = widget.products.map((p) => p.category.trim()).where((c) => c.isNotEmpty).toSet().toList()..sort();
    final selectedCategory = categories.contains(category) ? category : null;
    final normalizedQuery = query.trim().toLowerCase();
    final alerts = allAlerts.where((p) {
      if (selectedCategory != null && p.category.trim() != selectedCategory) return false;
      if (status == 'Low stock' && p.quantity <= 0) return false;
      if (status == 'Out of stock' && p.quantity > 0) return false;
      final searchable = [p.productNumber?.toString(), p.name, p.tamilName, p.marathiName, p.category, ...p.aliases].whereType<String>().join(' ').toLowerCase();
      return searchable.contains(normalizedQuery);
    }).toList();
    alerts.sort((a, b) => a.quantity.compareTo(b.quantity));
    return ResponsivePage(
      children: [
        const Text(
          'Alerts',
          style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
        ),
        if (widget.controller != null) Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Stock alerts'), selected: !important, onSelected: (_) => setState(() => important = false)),
          ChoiceChip(label: const Text('Important products'), selected: important, onSelected: (_) => setState(() => important = true)),
        ]),
        if (important && widget.controller != null)
          _ImportantProducts(controller: widget.controller!, products: widget.products, language: widget.language)
        else ...[
        const SizedBox(height: 18),
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: const InputDecoration(labelText: 'Search products', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: InputDecorator(
            decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
            child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              isExpanded: true, value: selectedCategory, hint: const Text('All categories'),
              items: [
                const DropdownMenuItem<String>(value: null, child: Text('All categories')),
                for (final c in categories) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => category = value),
            )),
          )),
          const SizedBox(width: 8),
          Expanded(child: InputDecorator(
            decoration: const InputDecoration(labelText: 'Stock status', border: OutlineInputBorder()),
            child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              isExpanded: true, value: status,
              items: [for (final s in ['All alerts', 'Low stock', 'Out of stock']) DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))],
              onChanged: (value) { if (value != null) setState(() => status = value); },
            )),
          )),
        ]),
        const SizedBox(height: 12),
        Text('${alerts.length} matching alerts'),
        const SizedBox(height: 8),
        if (alerts.isEmpty)
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.check_circle_outline,
                color: Color(0xFF22B573),
              ),
              title: Text(allAlerts.isEmpty ? 'All stock levels look good' : 'No matching alerts'),
            ),
          ),
        ...alerts.map(
          (p) => Card(
            color: alertSurface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: isDark
                    ? const Color(0xFFE59A00).withValues(alpha: .35)
                    : const Color(0xFFE59A00).withValues(alpha: .28),
              ),
            ),
            child: ListTile(
              leading: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: imageSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: p.imageUrl == null || p.imageUrl!.isEmpty
                        ? Icon(
                            Icons.inventory_2_outlined,
                          color: isDark
                              ? const Color(0xFFFFD56A)
                              : const Color(0xFF6B4A00),
                          )
                        : Image.network(
                            p.imageUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.inventory_2_outlined,
                            color: isDark
                                ? const Color(0xFFFFD56A)
                                : const Color(0xFF6B4A00),
                            ),
                          ),
                  ),
                  Positioned(
                    right: -5,
                    bottom: -5,
                    child: CircleAvatar(
                      radius: 11,
                      backgroundColor: isDark
                          ? const Color(0xFF1A1F2A)
                          : alertSurface,
                      child: const Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: Color(0xFFE59A00),
                      ),
                    ),
                  ),
                ],
              ),
              title: Text(
                p.nameFor(widget.language),
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                '${p.quantity <= 0 ? 'Out of stock' : 'Low stock'} · ${p.quantity} left · reorder level ${p.minStock}',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
        ],
      ],
    );
  }
}

class _ProductPerformance {
  int units = 0;
  double revenue = 0, cost = 0;
  bool incomplete = false;
  double get profit => revenue - cost;
  double get margin => revenue > 0 ? profit / revenue * 100 : 0;
}

class _ImportantProducts extends StatefulWidget {
  const _ImportantProducts({required this.controller, required this.products, required this.language});
  final InventoryController controller;
  final List<Product> products;
  final ProductNameLanguage language;
  @override
  State<_ImportantProducts> createState() => _ImportantProductsState();
}

class _ImportantProductsState extends State<_ImportantProducts> {
  DateTime? _queryFrom, _queryTo;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _records;
  Stream<QuerySnapshot<Map<String, dynamic>>> recordsFor(DateTime from, DateTime to) {
    if (_records == null || _queryFrom != from || _queryTo != to) {
      _queryFrom = from;
      _queryTo = to;
      _records = widget.controller.transactionsForRange(from, to);
    }
    return _records!;
  }
  int period = 7, limit = 10, target = 3;
  DateTimeRange? custom;
  String category = 'All', status = 'All', priority = 'High sales + high profit', sort = 'Gross profit', query = '';
  String quantity(Product p, num units) => p.unitsPerTray == null ? '${units.toStringAsFixed(0)} units' : '${(units / p.unitsPerTray!).toStringAsFixed(2)} trays';
  String money(double amount) => '₹${amount.toStringAsFixed(2)}';
  Widget filter(String label, String value, List<String> options, ValueChanged<String> change) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      child: DropdownButtonHideUnderline(child: DropdownButton<String>(
        isExpanded: true, value: options.contains(value) ? value : options.first,
        items: [for (final option in options) DropdownMenuItem(value: option, child: Text(option, overflow: TextOverflow.ellipsis))],
        onChanged: (v) { if (v != null) change(v); },
      )),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = custom?.start ?? DateTime(today.year, today.month, today.day - period + 1);
    final end = custom?.end ?? today;
    final until = DateTime(end.year, end.month, end.day + 1);
    final days = DateTime.utc(end.year, end.month, end.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays + 1;
    final categories = widget.products.map((p) => p.category).where((v) => v.isNotEmpty && v != 'All').toSet().toList()..sort();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 6, children: [
        for (final n in [7, 15, 30]) ChoiceChip(label: Text('$n days'), selected: custom == null && period == n, onSelected: (_) => setState(() { period = n; custom = null; })),
        ActionChip(label: const Text('Custom dates'), onPressed: () async {
          final picked = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: today, initialDateRange: DateTimeRange(start: from, end: end));
          if (picked != null && mounted) setState(() => custom = picked);
        }),
      ]),
      Text('${from.day}/${from.month}/${from.year} – ${end.day}/${end.month}/${end.year}'),
      const SizedBox(height: 8),
      TextField(onChanged: (v) => setState(() => query = v), decoration: const InputDecoration(labelText: 'Search products', prefixIcon: Icon(Icons.search), border: OutlineInputBorder())),
      const SizedBox(height: 8),
      filter('Priority', priority, ['High sales + high profit', 'High selling', 'High profit', 'High margin', 'Restock priority', 'All products'], (v) => setState(() => priority = v)),
      filter('Category', category, ['All', ...categories], (v) => setState(() => category = v)),
      filter('Stock status', status, ['All', 'In stock', 'Low stock', 'Out of stock'], (v) => setState(() => status = v)),
      ExpansionTile(title: const Text('More filters'), children: [
        filter('Sort by', sort, ['Gross profit', 'Sales quantity', 'Margin', 'Restock urgency'], (v) => setState(() => sort = v)),
        filter('Show', limit == 1000000 ? 'All' : '$limit', ['5', '10', '20', '50', 'All'], (v) => setState(() => limit = v == 'All' ? 1000000 : int.parse(v))),
        filter('Target stock days', '$target', ['1', '3', '5', '7', '14'], (v) => setState(() => target = int.parse(v))),
      ]),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: recordsFor(from, end),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('Unable to load sales history');
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final stats = <String, _ProductPerformance>{};
          final catalog = {for (final p in widget.products) p.id: p};
          for (final doc in snapshot.data!.docs) {
            final d = doc.data();
            if ('${d['type']}'.toLowerCase() != 'sale') continue;
            final stamp = d['transactionDate'] ?? d['createdAt'];
            if (stamp is! Timestamp) continue;
            final date = stamp.toDate();
            if (date.isBefore(from) || !date.isBefore(until)) continue;
            final id = (d['productId'] ?? '').toString();
            if (!catalog.containsKey(id)) continue;
            final units = (d['quantity'] as num?)?.toInt() ?? 0;
            if (units <= 0) continue;
            final item = stats.putIfAbsent(id, _ProductPerformance.new);
            item.units += units;
            item.revenue += saleValue(d);
            final cost = d['mrp'];
            if (cost is num && cost > 0) { item.cost += cost.toDouble() * units; } else { item.incomplete = true; }
          }
          final sold = widget.products.where((p) => stats.containsKey(p.id)).toList();
          double volume(Product p) => stats[p.id]!.units / (p.unitsPerTray ?? 1);
          double cover(Product p) => (p.quantity > 0 ? p.quantity : 0) * days / stats[p.id]!.units;
          final highSales = <String>{}, highProfit = <String>{}, highMargin = <String>{};
          for (final c in sold.map((p) => p.category).toSet()) {
            final group = sold.where((p) => p.category == c).toList();
            final count = (group.length * .25).ceil();
            group.sort((a,b) => volume(b).compareTo(volume(a)));
            highSales.addAll(group.take(count).map((p) => p.id));
            final known = group.where((p) => !stats[p.id]!.incomplete && stats[p.id]!.profit > 0).toList();
            known.sort((a,b) => stats[b.id]!.profit.compareTo(stats[a.id]!.profit));
            highProfit.addAll(known.take(count).map((p) => p.id));
            known.sort((a,b) => stats[b.id]!.margin.compareTo(stats[a.id]!.margin));
            highMargin.addAll(known.take(count).map((p) => p.id));
          }
          bool star(Product p) => highSales.contains(p.id) && highProfit.contains(p.id);
          String stock(Product p) => p.quantity <= 0 ? 'Out of stock' : p.low ? 'Low stock' : 'In stock';
          final stars = sold.where(star).toList();
          final visible = sold.where((p) {
            if (categories.contains(category) && p.category != category) return false;
            if (status != 'All' && stock(p) != status) return false;
            if (![p.displayName, p.category, p.productNumber?.toString() ?? '', ...p.aliases].join(' ').toLowerCase().contains(query.trim().toLowerCase())) return false;
            return switch (priority) {
              'High sales + high profit' => star(p),
              'High selling' => highSales.contains(p.id),
              'High profit' => highProfit.contains(p.id),
              'High margin' => highMargin.contains(p.id),
              'Restock priority' => (highSales.contains(p.id) || highProfit.contains(p.id)) && (p.low || cover(p) < target),
              _ => true,
            };
          }).toList();
          visible.sort((a,b) {
            final x = stats[a.id]!, y = stats[b.id]!;
            if (priority == 'Restock priority' || sort == 'Restock urgency') return cover(a).compareTo(cover(b));
            if (sort == 'Sales quantity') return volume(b).compareTo(volume(a));
            if (x.incomplete != y.incomplete) return x.incomplete ? 1 : -1;
            return sort == 'Margin' ? y.margin.compareTo(x.margin) : y.profit.compareTo(x.profit);
          });
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (snapshot.data!.metadata.isFromCache) const Text('Cached sales data — may be incomplete'),
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 20, runSpacing: 8, children: [
              Text('Star products: ${stars.length}'),
              Text('Need restocking: ${stars.where((p) => p.low || cover(p) < target).length}'),
            ]))),
            const Text('High = top 25% within category. Profit uses saved sale-time cost.'),
            Text('${visible.length} matching products'),
            if (visible.isEmpty) const Text('No matching products for this period'),
            for (final p in visible.take(limit)) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.nameFor(widget.language), style: Theme.of(context).textTheme.titleMedium),
              Text('${p.category} · ${stock(p)} · ${quantity(p, p.quantity)} left'),
              const Divider(),
              Wrap(spacing: 16, runSpacing: 8, children: [
                Text('Sold: ${quantity(p, stats[p.id]!.units)}'),
                Text('Profit: ${stats[p.id]!.incomplete ? 'Incomplete' : money(stats[p.id]!.profit)}'),
                Text('Margin: ${stats[p.id]!.incomplete ? 'Unknown' : '${stats[p.id]!.margin.toStringAsFixed(1)}%'}'),
              ]),
              Text('${cover(p).toStringAsFixed(1)} days of stock at observed sales rate'),
              Text('Suggested purchase: ${quantity(p, ((stats[p.id]!.units / days * target - p.quantity) / (p.unitsPerTray ?? 1)).ceil().clamp(0, 1000000000) * (p.unitsPerTray ?? 1))}'),
            ]))),
          ]);
        },
      ),
    ]);
  }
}
