import '../../../app_exports.dart';
import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

/// A per-product purchase, sales, and stock report for a selected date range.
class ProductReportPage extends StatefulWidget {
  const ProductReportPage({
    super.key,
    required this.controller,
    required this.products,
    required this.language,
  });

  final InventoryController controller;
  final List<Product> products;
  final ProductNameLanguage language;

  @override
  State<ProductReportPage> createState() => _ProductReportPageState();
}

class _ProductReportPageState extends State<ProductReportPage> {
  Product? product;
  DateTime from = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime to = DateTime.now();

  DateTime? _date(Map<String, dynamic> entry) {
    final value = entry['transactionDate'] ?? entry['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }

  int _quantity(Map<String, dynamic> entry) =>
      (entry['quantity'] as num?)?.toInt() ?? 0;

  int _change(Map<String, dynamic> entry) {
    final storedChange = entry['change'];
    if (storedChange is num) return storedChange.toInt();
    final quantity = _quantity(entry);
    return switch (_type(entry)) {
      'purchase' || 'return' => quantity,
      'sale' || 'damage' || 'stolen' => -quantity,
      _ => 0,
    };
  }

  double _price(Map<String, dynamic> entry) =>
      ((entry['unitPrice'] ?? entry['buyPrice']) as num?)?.toDouble() ?? 0;

  String _type(Map<String, dynamic> entry) =>
      '${entry['type'] ?? entry['recordType'] ?? ''}'.trim().toLowerCase();

  bool _inRange(DateTime value) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    return !value.isBefore(start) && value.isBefore(end);
  }

  String _formatDate(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

  Future<void> _pickDate(bool start) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: start ? from : to,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (selected == null) return;
    setState(() {
      if (start) {
        from = selected.isAfter(to) ? to : selected;
      } else {
        to = selected.isBefore(from) ? from : selected;
      }
    });
  }

  String _number(num value, [int decimals = 0]) {
    final parts = value.abs().toStringAsFixed(decimals).split('.');
    var whole = parts.first;
    if (whole.length > 3) {
      final tail = whole.substring(whole.length - 3);
      var head = whole.substring(0, whole.length - 3);
      final groups = <String>[];
      while (head.length > 2) {
        groups.insert(0, head.substring(head.length - 2));
        head = head.substring(0, head.length - 2);
      }
      whole = [head, ...groups, tail].join(',');
    }
    return '${value < 0 ? '-' : ''}$whole${parts.length > 1 ? '.${parts.last}' : ''}';
  }

  String _money(num value) => 'Rs ${_number(value, 2)}';

  Widget _metric(String label, String value, IconData icon, Color color,
      {String? detail, VoidCallback? onTap}) => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: color.withValues(alpha: .25)),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
              if (onTap != null) const Icon(Icons.chevron_right, size: 16),
            ]),
            const SizedBox(height: 8),
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if (detail != null) Text(detail, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    ),
  );

  Widget _pair(Widget first, Widget second) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: first), const SizedBox(width: 8), Expanded(child: second),
    ]),
  );

  void _details(String title, List<Map<String, dynamic>> entries) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Column(children: [
            ListTile(title: Text(title), trailing: IconButton(
              icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context))),
            Expanded(child: entries.isEmpty
              ? const Center(child: Text('No transactions'))
              : ListView.builder(itemCount: entries.length, itemBuilder: (_, i) {
                final entry = entries[entries.length - 1 - i];
                final date = _date(entry);
                return ListTile(
                  title: Text('${_type(entry)} · ${_number(_quantity(entry))} units'),
                  subtitle: Text('${date == null ? '' : _formatDate(date)} · ${entry['party'] ?? ''}'),
                  trailing: Text(_money(_quantity(entry) * _price(entry))),
                );
              })),
          ]),
        ),
      ),
    );
  }

  Future<void> _export(List<List<dynamic>> rows) async {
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
        doc.addPage(pw.MultiPage(build: (_) => [
          pw.Text('Product report'),
          pw.TableHelper.fromTextArray(headers: ['Metric', 'Value'],
            data: rows.skip(1).map((row) => row.map((v) => '$v'.replaceAll('₹', 'Rs ')).toList()).toList()),
        ]));
        bytes = await doc.save();
        ext = 'pdf'; mime = 'application/pdf';
      } else if (format == 'Excel') {
        final book = xlsx.Excel.createExcel();
        final sheet = book['Product report'];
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
        fileNameOverrides: ['product_report.$ext'],
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export report')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sortedProducts = [...widget.products]
      ..sort(
        (a, b) =>
            a.nameFor(widget.language).compareTo(b.nameFor(widget.language)),
      );
    final selectedMatches = product == null
        ? const <Product>[]
        : widget.products.where((item) => item.id == product!.id).toList();
    final Product? selectedProduct = selectedMatches.isEmpty
        ? null
        : selectedMatches.first;

    return ResponsivePage(
      children: [
        const Text(
          'Product report',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Review one item’s purchases, sales, amounts, and stock for any period.',
          style: TextStyle(color: Color(0xFF8493AD)),
        ),
        const SizedBox(height: 18),
        ProductSearchField(
          products: sortedProducts,
          language: widget.language,
          selected: selectedProduct,
          onSelected: (value) => setState(() => product = value),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickDate(true),
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text('From\n${_formatDate(from)}'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickDate(false),
                icon: const Icon(Icons.event_outlined),
                label: Text('To\n${_formatDate(to)}'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (selectedProduct == null)
          const Card(
            child: ListTile(
              leading: Icon(Icons.touch_app_outlined),
              title: Text('Choose a product'),
              subtitle: Text(
                'Its purchase, sales, and stock report will appear here.',
              ),
            ),
          )
        else
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: widget.controller.productTransactions(selectedProduct.id),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Card(
                  child: ListTile(
                    leading: Icon(Icons.error_outline),
                    title: Text('Could not load product history'),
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

              final entries =
                  snapshot.data!.docs
                      .map((doc) => doc.data())
                      .where(
                        (entry) =>
                            entry['productId']?.toString() ==
                            selectedProduct.id,
                      )
                      .toList()
                    ..sort(
                      (a, b) => (_date(a) ?? DateTime(0)).compareTo(
                        _date(b) ?? DateTime(0),
                      ),
                    );
              final period = entries.where((entry) {
                final date = _date(entry);
                return date != null && _inRange(date);
              }).toList();
              final bought = period
                  .where((entry) => _type(entry) == 'purchase')
                  .toList();
              final sold = period
                  .where((entry) => _type(entry) == 'sale')
                  .toList();
              final other = period.where((entry) {
                final type = _type(entry);
                return type != 'purchase' && type != 'sale';
              }).toList();
              final boughtQuantity = bought.fold<int>(
                0,
                (total, entry) => total + _quantity(entry),
              );
              final soldQuantity = sold.fold<int>(
                0,
                (total, entry) => total + _quantity(entry),
              );
              final boughtAmount = bought.fold<double>(
                0,
                (total, entry) => total + _quantity(entry) * _price(entry),
              );
              final soldAmount = sold.fold<double>(
                0,
                (total, entry) => total + _quantity(entry) * _price(entry),
              );
              final otherChange = other.fold<int>(
                0,
                (total, entry) => total + _change(entry),
              );
              final changesSinceStart = entries
                  .where((entry) {
                    final date = _date(entry);
                    return date != null &&
                        !date.isBefore(
                          DateTime(from.year, from.month, from.day),
                        );
                  })
                  .fold<int>(0, (total, entry) => total + _change(entry));
              final openingStock = selectedProduct.quantity - changesSinceStart;
              final closingStock =
                  openingStock +
                  period.fold<int>(0, (total, entry) => total + _change(entry));

              final avgBuy = boughtQuantity > 0 ? boughtAmount / boughtQuantity : null;
              final avgSell = soldQuantity > 0 ? soldAmount / soldQuantity : null;
              final currentValue = selectedProduct.quantity * selectedProduct.cost;
              final estimatedProfit = soldAmount - soldQuantity * selectedProduct.cost;
              final margin = soldAmount > 0 ? estimatedProfit / soldAmount * 100 : null;
              int movement(String type) => other.where((e) => _type(e) == type)
                  .fold<int>(0, (total, e) => total + _quantity(e));
              String? trays(int units) => selectedProduct.trayLabelFor(units);
              final traySize = selectedProduct.unitsPerTray;
              const green = Color(0xFF168B57);
              const amber = Color(0xFFC17700);
              final rows = <List<dynamic>>[
                ['Metric', 'Value'],
                ['Product', selectedProduct.name],
                ['From', _formatDate(from)], ['To', _formatDate(to)],
                ['Opening stock', openingStock], ['Purchased', boughtQuantity],
                ['Sold', soldQuantity], ['Closing stock', closingStock],
                if (traySize != null) ...[
                  ['Units per tray', traySize],
                  ['Opening trays', openingStock / traySize],
                  ['Purchased trays', boughtQuantity / traySize],
                  ['Sold trays', soldQuantity / traySize],
                  ['Closing trays', closingStock / traySize],
                ],
                ['Purchase amount (Rs)', boughtAmount], ['Sales amount (Rs)', soldAmount],
                ['Average purchase price (Rs)', avgBuy ?? 'N/A'],
                ['Average selling price (Rs)', avgSell ?? 'N/A'],
                ['Current stock value (Rs)', currentValue],
                ['Current unit cost (Rs)', selectedProduct.cost],
                ['Estimated gross profit (Rs)', estimatedProfit],
                ['Estimated margin (%)', margin ?? 'N/A'],
                ['Estimated profit per unit (Rs)', soldQuantity > 0 ? estimatedProfit / soldQuantity : 'N/A'],
                if (traySize != null) ['Estimated profit per tray (Rs)', soldQuantity > 0 ? estimatedProfit / soldQuantity * traySize : 'N/A'],
                ['Profit basis', 'Current unit cost, not historical COGS'],
                ['Damage units', movement('damage')], ['Stolen units', movement('stolen')],
                ['Return units', movement('return')], ['Other net movement', otherChange],
                ['Transactions', period.length],
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Stock summary', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _pair(
                    _metric('Opening stock', _number(openingStock), Icons.inventory_2_outlined, Colors.blueGrey, detail: trays(openingStock)),
                    _metric('Purchased', _number(boughtQuantity), Icons.add_shopping_cart_outlined, green, detail: trays(boughtQuantity), onTap: () => _details('Purchases', bought)),
                  ),
                  _pair(
                    _metric('Sold', _number(soldQuantity), Icons.receipt_long_outlined, primary, detail: trays(soldQuantity), onTap: () => _details('Sales', sold)),
                    _metric('Closing stock', _number(closingStock), Icons.warehouse_outlined, amber, detail: trays(closingStock)),
                  ),
                  const SizedBox(height: 12),
                  const Text('Financial summary', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _pair(
                    _metric('Purchase amount', _money(boughtAmount), Icons.payments_outlined, green),
                    _metric('Sales amount', _money(soldAmount), Icons.currency_rupee, primary),
                  ),
                  _pair(
                    _metric('Avg. purchase price', avgBuy == null ? 'N/A' : _money(avgBuy), Icons.shopping_cart_outlined, green),
                    _metric('Avg. selling price', avgSell == null ? 'N/A' : _money(avgSell), Icons.sell_outlined, primary),
                  ),
                  _pair(
                    _metric('Current stock value', _money(currentValue), Icons.account_balance_wallet_outlined, Colors.blueGrey, detail: 'Today, not closing date'),
                    _metric('Current unit cost', _money(selectedProduct.cost), Icons.price_check, Colors.blueGrey),
                  ),
                  const SizedBox(height: 12),
                  const Text('Estimated profitability', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const Text('Based on current unit cost, not historical cost of goods sold. Actual profit may differ.'),
                  const SizedBox(height: 8),
                  _pair(
                    _metric('Est. gross profit', _money(estimatedProfit), Icons.trending_up, estimatedProfit < 0 ? Colors.red : green),
                    _metric('Est. margin', margin == null ? 'N/A' : '${_number(margin, 2)}%', Icons.percent, primary),
                  ),
                  _pair(
                    _metric('Est. profit / unit', soldQuantity == 0 ? 'N/A' : _money(estimatedProfit / soldQuantity), Icons.calculate_outlined, green),
                    _metric(traySize == null ? 'Units sold' : 'Est. profit / tray', traySize == null ? _number(soldQuantity) : soldQuantity == 0 ? 'N/A' : _money(estimatedProfit / soldQuantity * traySize), Icons.inventory_2_outlined, amber),
                  ),
                  const SizedBox(height: 12),
                  const Text('Stock movement', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Card(child: ListTile(
                    leading: const Icon(Icons.swap_horiz),
                    title: Text('Other net movement: ${_number(otherChange)}'),
                    subtitle: Text('Damage: ${_number(movement('damage'))} · Stolen: ${_number(movement('stolen'))} · Returns: ${_number(movement('return'))}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _details('Other stock movements', other),
                  )),
                  ListTile(title: Text('${_number(period.length)} transactions in this period'),
                    trailing: const Icon(Icons.chevron_right), onTap: () => _details('All transactions', period)),
                  OutlinedButton.icon(onPressed: () => _export(rows),
                    icon: const Icon(Icons.download_outlined), label: const Text('Export report')),
                ],
              );
            },
          ),
      ],
    );
  }
}
