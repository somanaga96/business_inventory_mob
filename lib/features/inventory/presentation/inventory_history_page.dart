import '../../../app_exports.dart';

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

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (value != null) setState(() => selectedDate = value);
  }

  @override
  Widget build(BuildContext context) {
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
        OutlinedButton.icon(
          onPressed: _pickDate,
          icon: const Icon(Icons.calendar_month_outlined),
          label: Text('Stock on ${_formatDate(selectedDate)}'),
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
          stream: widget.controller.transactions,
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
            for (final document in snapshot.data!.docs) {
              final entry = document.data();
              final productId = entry['productId']?.toString();
              final date = _transactionDate(entry);
              if (productId == null ||
                  date == null ||
                  !stockAtDate.containsKey(productId)) {
                continue;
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

            return Column(
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.inventory_2_outlined,
                      color: primary,
                    ),
                    title: Text(
                      '$totalUnits units in ${visible.length} products',
                    ),
                    subtitle: Text(
                      'Closing stock on ${_formatDate(selectedDate)}',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (visible.isEmpty)
                  const Card(
                    child: ListTile(title: Text('No matching products')),
                  ),
                ...visible.map((product) {
                  final quantity = stockAtDate[product.id] ?? 0;
                  return Card(
                    child: ListTile(
                      leading: product.imageUrl?.isNotEmpty == true
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                product.imageUrl!,
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.inventory_2_outlined),
                              ),
                            )
                          : const Icon(Icons.inventory_2_outlined),
                      title: Text(product.nameFor(widget.language)),
                      subtitle: Text(product.category),
                      trailing: Text(
                        '$quantity',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: quantity <= product.minStock
                              ? const Color(0xFFC17700)
                              : const Color(0xFF168B57),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            );
          },
        ),
      ],
    );
  }
}
