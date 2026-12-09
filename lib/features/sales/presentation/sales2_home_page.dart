import '../../../app_exports.dart';
import '../../bills/presentation/bills_page.dart';

/// Restricted workspace for the second sales account.
/// Inventory quantities are visible, but buying costs and stock values are not.
class Sales2HomePage extends StatefulWidget {
  const Sales2HomePage({
    super.key,
    required this.products,
    required this.submit,
    required this.controller,
    required this.language,
    required this.onLogout,
  });

  final List<Product> products;
  final Future<void> Function(
    Product,
    int,
    String,
    double,
    String,
    String,
    String,
    DateTime,
  )
  submit;
  final InventoryController controller;
  final ProductNameLanguage language;
  final VoidCallback onLogout;

  @override
  State<Sales2HomePage> createState() => _Sales2HomePageState();
}

class _Sales2HomePageState extends State<Sales2HomePage> {
  var tab = 0;
  String query = '';

  @override
  Widget build(BuildContext context) {
    final visibleProducts = widget.products.where((product) {
      final search = [
        product.productNumber?.toString(),
        product.name,
        product.tamilName,
        product.marathiName,
        product.category,
      ].whereType<String>().join(' ').toLowerCase();
      return search.contains(query.trim().toLowerCase());
    }).toList();
    final inStock = widget.products
        .where((product) => product.quantity > 0)
        .length;

    final pages = [
      ResponsivePage(
        bottomPaddingFactor: .12,
        children: [
          const Text(
            'Home',
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Sales workspace',
            style: TextStyle(color: Color(0xFF8493AD)),
          ),
          const SizedBox(height: 20),
          Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: const Text('Sales 2'),
              subtitle: const Text(
                'Place orders and check stock availability.',
              ),
              trailing: IconButton(
                tooltip: 'Logout',
                onPressed: widget.onLogout,
                icon: const Icon(Icons.logout),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _CountCard(
                  label: 'Products',
                  value: '${widget.products.length}',
                  icon: Icons.inventory_2_outlined,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _CountCard(
                  label: 'Available',
                  value: '$inStock',
                  icon: Icons.check_circle_outline,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => setState(() => tab = 2),
            icon: const Icon(Icons.add_shopping_cart_outlined),
            label: const Text('Place order'),
          ),
        ],
      ),
      ResponsivePage(
        bottomPaddingFactor: .12,
        children: [
          const Text(
            'Inventory',
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Stock availability only. Prices and values are hidden.',
            style: TextStyle(color: Color(0xFF8493AD)),
          ),
          const SizedBox(height: 16),
          TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              labelText: 'Search inventory',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (visibleProducts.isEmpty)
            const Card(child: ListTile(title: Text('No matching products'))),
          ...visibleProducts.map(
            (product) => Card(
              child: ListTile(
                leading: product.imageUrl?.isNotEmpty == true
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          product.imageUrl!,
                          width: 42,
                          height: 42,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.inventory_2_outlined),
                        ),
                      )
                    : const Icon(Icons.inventory_2_outlined),
                title: Text(product.nameFor(widget.language)),
                subtitle: Text([
                  product.category,
                  if (product.unitsPerTray != null) product.trayLabelFor(product.quantity)!,
                ].join('\n')),
                trailing: Text(
                  product.quantity > 0
                      ? '${product.quantity} available'
                      : 'Out of stock',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: product.quantity > 0
                        ? const Color(0xFF168B57)
                        : Colors.red,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      Bills(
        products: widget.products,
        submit: widget.submit,
        controller: widget.controller,
        language: widget.language,
        showLastCompletedOrder: true,
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(['Home', 'Inventory', 'Place order'][tab])),
      body: SafeArea(child: pages[tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (value) => setState(() => tab = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Inventory',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Orders',
          ),
        ],
      ),
      floatingActionButton: tab == 2
          ? null
          : FloatingActionButton.extended(
              onPressed: () => setState(() => tab = 2),
              icon: const Icon(Icons.add_shopping_cart_outlined),
              label: const Text('Place order'),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: primary),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24),
          ),
          Text(label, style: const TextStyle(color: Color(0xFF8493AD))),
        ],
      ),
    ),
  );
}
