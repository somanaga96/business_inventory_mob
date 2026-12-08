import '../../../app_exports.dart';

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

  @override
  Widget build(BuildContext context) {
    int? traySizeFor(Product product) {
      final name = product.displayName.toLowerCase();
      if (name.contains('egg') ||
          name.contains('sting') ||
          name.contains('sprite') ||
          name.contains('thumsup') ||
          name.contains('thumbsup') ||
          name.contains('nimbu')) {
        return 30;
      }
      if (name.contains('jeera soda')) return 24;
      return null;
    }

    final normalizedQuery = query.trim().toLowerCase();
    final inStockProducts = widget.products.where((product) {
      final searchableText = [
        product.productNumber?.toString(),
        product.name,
        product.tamilName,
        product.marathiName,
        product.category,
      ].whereType<String>().join(' ').toLowerCase();
      return product.quantity > 0 && searchableText.contains(normalizedQuery);
    }).toList();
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
        if (inStockProducts.isEmpty)
          Card(
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(
                normalizedQuery.isEmpty
                    ? 'No products in inventory'
                    : 'No matching products',
              ),
              subtitle: Text(
                normalizedQuery.isEmpty
                    ? 'Products with zero stock are hidden here.'
                    : 'Try another product name, number, or category.',
              ),
            ),
          ),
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
                          '${p.quantity} x Rs ${p.cost.toStringAsFixed(2)} avg. cost',
                          style: const TextStyle(color: Color(0xFF71809A)),
                        ),
                        if (traySizeFor(p) != null)
                          Text(
                            '${(p.quantity / traySizeFor(p)!).toStringAsFixed(2)} trays (${traySizeFor(p)} units per tray)',
                            style: const TextStyle(
                              color: Color(0xFFC17700),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Rs ${(p.quantity * p.cost).toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'total stock value',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.low
                              ? const Color(0xFFC17700)
                              : const Color(0xFF71809A),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
