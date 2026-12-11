import '../../../app_exports.dart';

class Alerts extends StatefulWidget {
  const Alerts({
    super.key,
    required this.products,
    required this.language,
  });
  final List<Product> products;
  final ProductNameLanguage language;
  @override
  State<Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<Alerts> {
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
          'Stock alerts',
          style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
        ),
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
    );
  }
}
