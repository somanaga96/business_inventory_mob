import '../../../app_exports.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class Stock extends StatefulWidget {
  const Stock({
    super.key,
    required this.products,
    required this.adjust,
    required this.language,
  });
  final List<Product> products;
  final Future<void> Function(Product, int) adjust;
  final ProductNameLanguage language;

  @override
  State<Stock> createState() => _StockState();
}

class _StockState extends State<Stock> {
  String query = '';
  String? category;
  String stockStatus = 'In stock';

  Future<void> _export(List<Product> products) async {
    final format = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in ['PDF', 'Excel', 'CSV'])
              ListTile(
                leading: Icon(option == 'PDF'
                    ? Icons.picture_as_pdf_outlined
                    : Icons.table_chart_outlined),
                title: Text('Export $option'),
                onTap: () => Navigator.pop(sheet, option),
              ),
          ],
        ),
      ),
    );
    if (format == null || !mounted) return;
    try {
      final rows = <List<dynamic>>[
        ['Product No', 'Product', 'Category', 'Quantity', 'Avg cost (Rs)', 'Stock value (Rs)'],
        for (final p in products)
          [p.productNumber?.toString() ?? '', p.name, p.category, p.quantity,
            double.parse(p.cost.toStringAsFixed(2)),
            double.parse((p.quantity * p.cost).toStringAsFixed(2))],
        [
          '',
          'Total',
          '',
          products.fold<int>(0, (totalQuantity, p) => totalQuantity + p.quantity),
          '',
          double.parse(
            products
                .fold<double>(
                  0,
                  (totalValue, p) => totalValue + p.quantity * p.cost,
                )
                .toStringAsFixed(2),
          ),
        ],
      ];
      final List<int> bytes;
      final String extension;
      final String mime;
      if (format == 'PDF') {
        final pdf = pw.Document();
        pdf.addPage(pw.MultiPage(
          build: (_) => [
            pw.Text('Current inventory', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: rows.first.map((v) => '$v').toList(),
              data: rows.skip(1).toList(),
              cellStyle: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ));
        bytes = await pdf.save();
        extension = 'pdf';
        mime = 'application/pdf';
      } else if (format == 'Excel') {
        final book = xlsx.Excel.createExcel();
        final sheet = book['Inventory'];
        for (final row in rows) {
          sheet.appendRow(row.map((v) => v is int
              ? xlsx.IntCellValue(v)
              : v is double
              ? xlsx.DoubleCellValue(v)
              : xlsx.TextCellValue('$v')).toList());
        }
        bytes = book.encode() ?? (throw StateError('Could not create Excel file'));
        extension = 'xlsx';
        mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      } else {
        bytes = utf8.encode(csv.encode(rows.map((row) => row.map((v) {
          if (v is String && RegExp(r'^\s*[=+@-]').hasMatch(v)) return "'$v";
          return v;
        }).toList()).toList()));
        extension = 'csv';
        mime = 'text/csv';
      }
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: mime)],
        fileNameOverrides: ['inventory.$extension'],
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export inventory.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.products.map((p) => p.category.trim()).where((c) => c.isNotEmpty).toSet().toList()..sort();
    final selectedCategory = categories.contains(category) ? category : null;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Color stockColor(Product p) => p.quantity <= 0 ? scheme.error : p.low ? (dark ? Colors.orange.shade200 : Colors.orange.shade900) : (dark ? Colors.green.shade200 : Colors.green.shade900);
    final normalizedQuery = query.trim().toLowerCase();
    final inStockProducts = widget.products.where((product) {
      final searchableText = [
        product.productNumber?.toString(),
        product.name,
        product.tamilName,
        product.marathiName,
        product.category,
      ].whereType<String>().join(' ').toLowerCase();
      if (selectedCategory != null && product.category.trim() != selectedCategory) return false;
      final matchesStock = switch (stockStatus) {
        'In stock' => product.quantity > 0,
        'Low stock' => product.quantity > 0 && product.low,
        'Out of stock' => product.quantity <= 0,
        _ => true,
      };
      return matchesStock && searchableText.contains(normalizedQuery);
    }).toList();
    int priority(Product product) {
      if (product.name.trim().toLowerCase() == 'egg') return 0;
      if (product.category.trim().toLowerCase() == 'own') return 1;
      return 2;
    }
    // Preserve the existing order within each priority group.
    final orderedProducts = [
      for (var rank = 0; rank < 3; rank++)
        ...inStockProducts.where((product) => priority(product) == rank),
    ];
    inStockProducts
      ..clear()
      ..addAll(orderedProducts);
    return ResponsivePage(
      children: [
        const Text(
          'Inventory',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Update quantities as stock moves.',
          style: TextStyle(color: Color(0xFF8493AD)),
        ),
        const SizedBox(height: 18),
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: const InputDecoration(
            labelText: 'Search inventory',
            hintText: 'Product name, number, or category',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
          Row(children: [
            Expanded(child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
              child: DropdownButtonHideUnderline(child: DropdownButton<String>(
                isExpanded: true, value: selectedCategory, hint: const Text('All categories'),
                items: [const DropdownMenuItem<String>(value: null, child: Text('All categories')), for (final c in categories) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))],
                onChanged: (value) => setState(() => category = value),
              )),
            )),
            const SizedBox(width: 8),
            Expanded(child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Stock status', border: OutlineInputBorder()),
              child: DropdownButtonHideUnderline(child: DropdownButton<String>(
                isExpanded: true, value: stockStatus,
                items: [for (final status in ['All stock', 'In stock', 'Low stock', 'Out of stock']) DropdownMenuItem(value: status, child: Text(status, overflow: TextOverflow.ellipsis))],
                onChanged: (value) { if (value != null) setState(() => stockStatus = value); },
              )),
            )),
          ]),
          const SizedBox(height: 12),
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Filtered inventory value (Rs)'),
            Text(inStockProducts.fold<double>(0, (sum, p) => sum + p.quantity * p.cost).toStringAsFixed(2), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(spacing: 16, runSpacing: 6, children: [
              Text('Products: ${inStockProducts.length}'),
              Text('In stock: ${inStockProducts.where((p) => p.quantity > 0).length}'),
              Text('Alerts: ${inStockProducts.where((p) => p.low).length}'),
            ]),
          ]))),
          const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: inStockProducts.isEmpty ? null : () => _export(inStockProducts),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Export'),
        ),
        const SizedBox(height: 12),
        if (inStockProducts.isEmpty)
          Card(
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(
                'No matching products',
              ),
              subtitle: Text(
                'Try changing the search or filters.',
              ),
            ),
          ),
        if (inStockProducts.isNotEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: Row(children: [Expanded(child: Text('Product / Avg. cost')), Text('Stock / Value (Rs)')])),
        ...inStockProducts.map(
          (p) => Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: p.imageUrl == null || p.imageUrl!.isEmpty
                        ? const Icon(Icons.inventory_2_outlined, color: primary)
                        : Image.network(
                            p.imageUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.inventory_2_outlined,
                              color: primary,
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.nameFor(widget.language),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'Avg. cost: ${p.cost.toStringAsFixed(2)}',
                          style: const TextStyle(color: Color(0xFF71809A)),
                        ),
                        if (p.unitsPerTray != null)
                          Text(
                            p.trayLabelFor(p.quantity)!,
                            style: const TextStyle(
                              color: Color(0xFFC17700),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${p.quantity} units', textAlign: TextAlign.end, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: stockColor(p))),
                      Text((p.quantity * p.cost).toStringAsFixed(2), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  )),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
