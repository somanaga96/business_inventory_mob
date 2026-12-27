import '../../../app_exports.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

/// Reconstructs the closing quantity for every current product on a past date.
class InventoryHistoryPage extends StatefulWidget {
  const InventoryHistoryPage({
    super.key,
    required this.products,
    required this.controller,
    required this.language,
  });

  final List<Product> products;
  final InventoryController controller;
  final ProductNameLanguage language;

  @override
  State<InventoryHistoryPage> createState() => _InventoryHistoryPageState();
}

class _InventoryHistoryPageState extends State<InventoryHistoryPage> {
  DateTime selectedDate = DateTime.now();
  String query = '';

  DateTime? _transactionDate(Map<String, dynamic> entry) {
    final value = entry['transactionDate'] ?? entry['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }

  int _quantity(Map<String, dynamic> entry) =>
      (entry['quantity'] as num?)?.toInt() ?? 0;

  String _type(Map<String, dynamic> entry) =>
      '${entry['type'] ?? entry['recordType'] ?? ''}'.trim().toLowerCase();

  int _change(Map<String, dynamic> entry) {
    final value = entry['change'];
    if (value is num) return value.toInt();
    return switch (_type(entry)) {
      'purchase' || 'return' => _quantity(entry),
      'sale' || 'damage' || 'stolen' => -_quantity(entry),
      _ => 0,
    };
  }

  String _formatDate(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

  void _moveDate(int days) {
    final next = DateTime(selectedDate.year, selectedDate.month, selectedDate.day + days);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (next.isBefore(DateTime(2020)) || next.isAfter(today)) return;
    setState(() => selectedDate = next);
  }

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (value != null && mounted) setState(() => selectedDate = value);
  }

  Future<void> _export(List<List<dynamic>> rows, DateTime date) async {
    final format = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final option in ['PDF', 'Excel', 'CSV'])
          ListTile(title: Text('Export $option'), onTap: () => Navigator.pop(sheet, option)),
      ])),
    );
    if (format == null || !mounted) return;
    try {
      final List<int> bytes;
      final String ext;
      final String mime;
      if (format == 'PDF') {
        final doc = pw.Document();
        doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4.landscape, build: (_) => [
          pw.Text('Inventory history - ${_formatDate(date)}'),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: rows.first.map((v) => '$v').toList(),
            data: rows.skip(1).map((row) => row.map((v) => '$v'.replaceAll('₹', 'Rs ')).toList()).toList(),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          ),
        ]));
        bytes = await doc.save();
        ext = 'pdf'; mime = 'application/pdf';
      } else if (format == 'Excel') {
        final book = xlsx.Excel.createExcel();
        final sheet = book['Inventory history'];
        for (final row in rows) {
          sheet.appendRow(row.map((v) => v is int ? xlsx.IntCellValue(v)
            : v is double ? xlsx.DoubleCellValue(v) : xlsx.TextCellValue('$v')).toList());
        }
        bytes = book.encode() ?? (throw StateError('Excel export failed'));
        ext = 'xlsx'; mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      } else {
        bytes = utf8.encode(csv.encode(rows.map((row) => row.map((v) =>
          v is String && RegExp(r'^\s*[=+@-]').hasMatch(v) ? "'$v" : v).toList()).toList()));
        ext = 'csv'; mime = 'text/csv';
      }
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: mime)],
        fileNameOverrides: ['inventory_history_${_formatDate(date).replaceAll('/', '-') }.$ext'],
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export inventory history')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(selectedDate.year, selectedDate.month, selectedDate.day);
    final selectedEnd = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day + 1,
    );
    return ResponsivePage(
      children: [
        const Text(
          'Inventory history',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'See the stock available at the end of any day.',
          style: TextStyle(color: Color(0xFF8493AD)),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            IconButton.outlined(
              tooltip: 'Previous day',
              onPressed: day.isAfter(DateTime(2020)) ? () => _moveDate(-1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(_formatDate(selectedDate), textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              tooltip: 'Next day',
              onPressed: day.isBefore(today) ? () => _moveDate(1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: const InputDecoration(
            labelText: 'Search inventory',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.controller.transactionsSince(selectedDate),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Card(
                child: ListTile(
                  leading: Icon(Icons.error_outline),
                  title: Text('Could not load inventory history'),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              );
            }

            // Start at today's stock, then reverse every movement made after
            // the selected day to get that day's closing quantity.
            final stockAtDate = {
              for (final product in widget.products)
                product.id: product.quantity,
            };
            final selectedStart = DateTime(selectedDate.year, selectedDate.month, selectedDate.day);
            final daily = <String, List<Map<String, dynamic>>>{};
            for (final document in snapshot.data!.docs) {
              final entry = document.data();
              final productId = entry['productId']?.toString();
              final date = _transactionDate(entry);
              if (productId == null ||
                  date == null ||
                  !stockAtDate.containsKey(productId)) {
                continue;
              }
              if (!date.isBefore(selectedStart) && date.isBefore(selectedEnd)) {
                daily.putIfAbsent(productId, () => []).add(entry);
              }
              if (!date.isBefore(selectedEnd)) {
                stockAtDate[productId] =
                    stockAtDate[productId]! - _change(entry);
              }
            }

            final normalizedQuery = query.trim().toLowerCase();
            final visible =
                widget.products.where((product) {
                  final text = [
                    product.productNumber?.toString(),
                    product.name,
                    product.tamilName,
                    product.marathiName,
                    product.category,
                  ].whereType<String>().join(' ').toLowerCase();
                  return text.contains(normalizedQuery);
                }).toList()..sort(
                  (a, b) => a
                      .nameFor(widget.language)
                      .compareTo(b.nameFor(widget.language)),
                );
            final totalUnits = visible.fold<int>(
              0,
              (total, product) => total + (stockAtDate[product.id] ?? 0),
            );

            List<int> metrics(Product product) {
              final entries = daily[product.id] ?? [];
              int units(String type) => entries.where((e) => _type(e) == type)
                  .fold<int>(0, (total, e) => total + _quantity(e));
              final net = entries.fold<int>(0, (total, e) => total + _change(e));
              final closing = stockAtDate[product.id] ?? 0;
              final purchase = units('purchase');
              final sale = units('sale');
              final damage = units('damage');
              final stolen = units('stolen');
              final returned = units('return');
              final adjustment = net - (purchase - sale - damage - stolen + returned);
              return [closing - net, purchase, sale, damage, stolen, returned, adjustment, closing];
            }
            const labels = ['Opening', 'Purchased', 'Sold', 'Damage', 'Stolen', 'Returns', 'Other net', 'Closing'];
            final rows = <List<dynamic>>[
              ['Date', 'Product no', 'Product', 'Category', ...labels, 'Units per tray', 'Closing trays'],
              for (final product in visible)
                [_formatDate(selectedDate), product.productNumber ?? '', product.name, product.category,
                  ...metrics(product), product.unitsPerTray ?? '',
                  product.unitsPerTray == null ? '' : double.parse(((stockAtDate[product.id] ?? 0) / product.unitsPerTray!).toStringAsFixed(2))],
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined, color: primary),
                  title: Text('$totalUnits units in ${visible.length} products'),
                  subtitle: Text('Closing stock on ${_formatDate(selectedDate)}'),
                )),
                OutlinedButton.icon(
                  onPressed: visible.isEmpty ? null : () => _export(rows, selectedDate),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Export inventory history'),
                ),
                const SizedBox(height: 8),
                if (visible.isEmpty) const Card(child: ListTile(title: Text('No matching products'))),
                for (final product in visible)
                  Card(child: ExpansionTile(
                    key: ValueKey(product.id),
                    leading: product.imageUrl?.isNotEmpty == true
                      ? Image.network(product.imageUrl!, width: 40, height: 40, fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Icon(Icons.inventory_2_outlined))
                      : const Icon(Icons.inventory_2_outlined),
                    title: Text(product.nameFor(widget.language)),
                    subtitle: Text([product.category, if (product.unitsPerTray != null)
                      product.trayLabelFor(stockAtDate[product.id] ?? 0)!].join(' · ')),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('${stockAtDate[product.id] ?? 0}', style: TextStyle(fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: (stockAtDate[product.id] ?? 0) <= product.minStock ? const Color(0xFFC17700) : const Color(0xFF168B57))),
                      const Icon(Icons.expand_more),
                    ]),
                    children: [
                      for (var i = 0; i < labels.length; i++)
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                          child: Row(children: [
                            Expanded(child: Text(labels[i])),
                            Text('${metrics(product)[i]}', style: TextStyle(fontWeight: i == 7 ? FontWeight.bold : FontWeight.normal)),
                          ])),
                      const SizedBox(height: 8),
                    ],
                  )),
                const Padding(padding: EdgeInsets.all(8), child: Text(
                  'Historical quantities are reconstructed from current stock and recorded movements. Only current products are included.',
                  style: TextStyle(fontSize: 12))),
              ],
            );
          },
        ),
      ],
    );
  }
}
