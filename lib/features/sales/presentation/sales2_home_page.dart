import '../../../app_exports.dart';
import '../../bills/presentation/bills_page.dart';
import '../../bills/presentation/bills_history_page.dart';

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
    required this.onLanguageChanged,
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
  final ValueChanged<ProductNameLanguage> onLanguageChanged;

  @override
  State<Sales2HomePage> createState() => _Sales2HomePageState();
}

class _Sales2HomePageState extends State<Sales2HomePage> {
  var tab = 0;
  String query = '';

  @override
  Widget build(BuildContext context) {
    final visibleProducts = widget.products.where((product) {
      if (product.quantity <= 0) return false;
      final search = [
        product.productNumber?.toString(),
        product.name,
        product.tamilName,
        product.marathiName,
        product.category,
      ].whereType<String>().join(' ').toLowerCase();
      return search.contains(query.trim().toLowerCase());
    }).toList();
    int priority(Product product) {
      if (product.name.trim().toLowerCase() == 'egg') return 0;
      if (product.category.trim().toLowerCase() == 'own') return 1;
      return 2;
    }
    final orderedProducts = [
      for (var rank = 0; rank < 3; rank++)
        ...visibleProducts.where((product) => priority(product) == rank),
    ];
    visibleProducts
      ..clear()
      ..addAll(orderedProducts);

    final pages = [
      ResponsivePage(
        bottomPaddingFactor: .12,
        children: [
          const Text('Sales 2', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Place orders and check stock availability.'),
          const SizedBox(height: 24),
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
      BillsHistory(controller: widget.controller, products: widget.products, todayOnly: true, readOnly: true, language: widget.language),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(['Home', 'Inventory', 'Place order', 'History'][tab])),
      drawer: Drawer(
        child: SafeArea(child: ListView(children: [
          const ListTile(leading: Icon(Icons.person_outline), title: Text('Sales 2')),
          const Divider(),
          for (final entry in ['Home', 'Inventory', 'Orders', 'History'].asMap().entries)
            ListTile(
              selected: tab == entry.key,
              leading: Icon([Icons.home_outlined, Icons.inventory_2_outlined, Icons.receipt_long_outlined, Icons.history][entry.key]),
              title: Text(entry.value),
              onTap: () { setState(() => tab = entry.key); Navigator.pop(context); },
            ),
          const Divider(),
          const ListTile(leading: Icon(Icons.translate), title: Text('Product name language')),
          for (final language in ProductNameLanguage.values)
            ListTile(
              title: Text(language.label),
              selected: widget.language == language,
              trailing: widget.language == language ? const Icon(Icons.check) : null,
              onTap: () { widget.onLanguageChanged(language); Navigator.pop(context); },
            ),
          const Divider(),
          ListTile(leading: const Icon(Icons.logout), title: const Text('Logout'),
            onTap: () { Navigator.pop(context); widget.onLogout(); }),
        ])),
      ),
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
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
        ],
      ),
      floatingActionButton: tab != 1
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
