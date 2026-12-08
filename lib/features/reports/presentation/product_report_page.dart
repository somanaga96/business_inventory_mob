import '../../../app_exports.dart';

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

  Widget _metric(String label, String value, IconData icon, Color color) =>
      SizedBox(
        width: 164,
        height: 112,
        child: SummaryMetricCard(
          label: label,
          value: value,
          icon: icon,
          color: color,
        ),
      );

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
        DropdownButtonFormField<Product>(
          key: ValueKey(selectedProduct?.id),
          initialValue: selectedProduct,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Product',
            prefixIcon: Icon(Icons.inventory_2_outlined),
            border: OutlineInputBorder(),
          ),
          items: sortedProducts
              .map(
                (item) => DropdownMenuItem(
                  value: item,
                  child: Text(
                    item.productNumber == null
                        ? item.nameFor(widget.language)
                        : '#${item.productNumber}  ${item.nameFor(widget.language)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (value) => setState(() => product = value),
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
            stream: widget.controller.transactions,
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

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _metric(
                        'Opening stock',
                        '$openingStock',
                        Icons.inventory_2_outlined,
                        Colors.blueGrey,
                      ),
                      _metric(
                        'Purchased',
                        '$boughtQuantity',
                        Icons.add_shopping_cart_outlined,
                        const Color(0xFF168B57),
                      ),
                      _metric(
                        'Sold',
                        '$soldQuantity',
                        Icons.receipt_long_outlined,
                        primary,
                      ),
                      _metric(
                        'Closing stock',
                        '$closingStock',
                        Icons.warehouse_outlined,
                        const Color(0xFFC17700),
                      ),
                      _metric(
                        'Purchase amount',
                        'Rs ${boughtAmount.toStringAsFixed(2)}',
                        Icons.payments_outlined,
                        const Color(0xFF168B57),
                      ),
                      _metric(
                        'Sales amount',
                        'Rs ${soldAmount.toStringAsFixed(2)}',
                        Icons.currency_rupee,
                        primary,
                      ),
                      _metric(
                        'Current stock value',
                        'Rs ${(selectedProduct.quantity * selectedProduct.cost).toStringAsFixed(2)}',
                        Icons.account_balance_wallet_outlined,
                        Colors.blueGrey,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.swap_horiz),
                      title: Text(
                        'Other stock movement: ${otherChange >= 0 ? '+' : ''}$otherChange',
                      ),
                      subtitle: const Text(
                        'Includes returns, adjustments, damage, and stock corrections.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${period.length} transaction${period.length == 1 ? '' : 's'} in this period',
                    style: const TextStyle(color: Color(0xFF71809A)),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}
