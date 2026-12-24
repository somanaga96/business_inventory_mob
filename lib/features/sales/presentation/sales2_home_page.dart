import '../../reports/presentation/driver_ledger_page.dart';
import '../../reports/presentation/cash_settlement_page.dart';
import '../../../app_exports.dart';
import '../../bills/presentation/bills_page.dart';
import '../../bills/presentation/bills_history_page.dart';
import '../../bills/presentation/debt_page.dart';
import '../../reports/presentation/daily_reconciliation_page.dart';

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
  String historySection = 'Orders';
  String query = '';
  String? category;

  @override
  Widget build(BuildContext context) {
    final categories = widget.products.map((p) => p.category.trim()).where((c) => c.isNotEmpty).toSet().toList()..sort();
    final selectedCategory = categories.contains(category) ? category : null;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Color stockColor(Product p) => p.quantity <= 0 ? scheme.error : p.low ? (dark ? Colors.orange.shade200 : Colors.orange.shade900) : (dark ? Colors.green.shade200 : Colors.green.shade900);
    final visibleProducts = widget.products.where((product) {
      if (product.quantity <= 0) return false;
      final search = [
        product.productNumber?.toString(),
        product.name,
        product.tamilName,
        product.marathiName,
        product.category,
      ].whereType<String>().join(' ').toLowerCase();
      if (selectedCategory != null && product.category.trim() != selectedCategory) return false;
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
      Bills(
        products: widget.products,
        submit: widget.submit,
        controller: widget.controller,
        language: widget.language,
        showLastCompletedOrder: true,
        lockPreviousOnNewOrder: true,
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
          InputDecorator(
            decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
            child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              isExpanded: true,
              value: selectedCategory,
              hint: const Text('All categories'),
              items: [
                const DropdownMenuItem<String>(value: null, child: Text('All categories')),
                for (final c in categories) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => category = value),
            )),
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
                title: Text(product.nameFor(widget.language), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([
                  product.category,
                  if (product.unitsPerTray != null) product.trayLabelFor(product.quantity)!,
                ].join('\n')),
                trailing: Text(
                  '${product.quantity} available',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: stockColor(product),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      Column(children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Wrap(spacing: 8, children: [
          for (final section in ['Orders', 'Purchases', 'Expenses', 'Withdrawals'])
            ChoiceChip(label: Text(section), selected: historySection == section, onSelected: (_) => setState(() => historySection = section)),
        ])),
        Expanded(child: historySection == 'Orders'
          ? BillsHistory(controller: widget.controller, products: widget.products, todayOnly: true, readOnly: true, showDailySummary: true, language: widget.language)
          : DriverLedgerPage(key: ValueKey(historySection), embedded: true, category: historySection)),
      ]),
      DebtPage(controller: widget.controller, driverCollected: true),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(['Place order', 'Inventory', 'History', 'Credit'][tab])),
      drawer: Drawer(
        child: SafeArea(child: ListView(children: [
          const ListTile(leading: Icon(Icons.person_outline), title: Text('Sales 2')),
          const Divider(),
          for (final entry in ['Orders', 'Inventory', 'History', 'Credit'].asMap().entries)
            ListTile(
              selected: tab == entry.key,
              leading: Icon([Icons.receipt_long_outlined, Icons.inventory_2_outlined, Icons.history, Icons.account_balance_wallet_outlined][entry.key]),
              title: Text(entry.value),
              onTap: () { setState(() => tab = entry.key); Navigator.pop(context); },
            ),
          ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Daily Business Ledger'), onTap: () {
            Navigator.pop(context);
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DriverLedgerPage()));
          }),
          ListTile(leading: const Icon(Icons.swap_horiz), title: const Text('Cash Settlement'), onTap: () {
            Navigator.pop(context);
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CashSettlementPage(admin: false)));
          }),
          ListTile(leading: const Icon(Icons.fact_check_outlined), title: const Text('Daily Driver Report'), onTap: () {
            Navigator.pop(context);
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: SafeArea(child: DailyReconciliationPage(admin: false)))));
          }),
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
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Orders',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Inventory',
          ),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Credit'),
        ],
      ),
      floatingActionButton: tab != 1
          ? null
          : FloatingActionButton.extended(
              onPressed: () => setState(() => tab = 0),
              icon: const Icon(Icons.add_shopping_cart_outlined),
              label: const Text('Place order'),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}
