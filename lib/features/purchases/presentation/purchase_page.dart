import '../../../core/services/test_firebase_connection.dart';
import '../../../app_exports.dart';
import 'bulk_purchase_page.dart';

class PurchasePage extends StatefulWidget {
  const PurchasePage({super.key, required this.products, required this.submit, required this.recordExpense, required this.language, this.controller});
  final List<Product> products;
  final InventoryController? controller;
  final ProductNameLanguage language;
  final Future<void> Function(
    Product,
    int,
    String,
    double,
    String,
    String,
    String,
    DateTime, {
    int? supplierPaidPaise,
    int? driverPaidPaise,
  })
  submit;
  final Future<void> Function(String, double, String, String, String, DateTime, {bool driverPaid}) recordExpense;
  @override
  State<PurchasePage> createState() => _PurchasePageState();
}

class _PurchasePageState extends State<PurchasePage> {
  Product? selected;
  String type = 'Purchase';
  final quantity = TextEditingController();
  final price = TextEditingController();
  final totalPrice = TextEditingController();
  bool byTotal = false;
  String paymentMode = 'Fully paid';
  final paid = TextEditingController();
  String payer = 'Admin';
  String driverContribution = '';
  int get purchaseTotalPaise {
    final value = byTotal ? enteredTotal : (int.tryParse(quantity.text) ?? 0) * (double.tryParse(price.text) ?? 0);
    return value == null || !value.isFinite || value < 0 || value > 1000000000 ? 0 : (value * 100).round();
  }

  double? get enteredTotal => double.tryParse(totalPrice.text);
  double? get calculatedUnitPrice {
    final count = int.tryParse(quantity.text) ?? 0;
    final total = enteredTotal;
    if (count <= 0 || total == null || !total.isFinite || total <= 0 || total > 1000000000) {
      return null;
    }
    return (total * 100).round() / 100 / count;
  }
  final party = TextEditingController();
  final city = TextEditingController();
  final note = TextEditingController();
  final expenseDescription = TextEditingController();
  DateTime date = DateTime.now();
  bool saving = false;

  DateTime _transactionTime() {
    final now = DateTime.now();
    return DateTime(date.year, date.month, date.day, now.hour, now.minute, now.second, now.millisecond, now.microsecond);
  }

  int _purchasePriority(Product product) {
    final name = product.name.trim().toLowerCase();
    if (name == 'egg') return 0;
    if (product.category.trim().toLowerCase() == 'own') return 1;
    return 2;
  }

  int _comparePurchaseProducts(Product a, Product b) {
    final priority = _purchasePriority(a).compareTo(_purchasePriority(b));
    if (priority != 0) return priority;
    final number = (a.productNumber ?? (1 << 31))
        .compareTo(b.productNumber ?? (1 << 31));
    if (number != 0) return number;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  bool get _isTamil => widget.language == ProductNameLanguage.tamil;

  String _text(String english, String tamil) => _isTamil ? tamil : english;

  String get _typeLabel => switch (type) {
    'Expense' => 'Expense / business loss',
    'Damage' => _text('Damage / loss', 'உடைதல்'),
    'Stolen' => _text('Stolen stock', 'திருட்டு'),
    _ => _text('Purchase', 'வாங்குதல்'),
  };
  @override
  void dispose() {
    paid.dispose();
    quantity.dispose();
    price.dispose();
    totalPrice.dispose();
    party.dispose();
    city.dispose();
    note.dispose();
    expenseDescription.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (type == 'Expense') {
      final expenseAmount = double.tryParse(price.text) ?? 0;
      if (expenseDescription.text.trim().isEmpty || expenseAmount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense description and amount are required.')));
        return;
      }
      setState(() => saving = true);
      try {
        await widget.recordExpense(expenseDescription.text.trim(), expenseAmount, party.text.trim(), city.text.trim(), note.text.trim(), _transactionTime(), driverPaid: payer == 'Driver');
        if (mounted) {
          setState(() {
            expenseDescription.clear();
            payer = 'Admin';
            price.clear();
            party.clear();
            city.clear();
            note.clear();
          });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense recorded as loss.')));
        }
      } finally {
        if (mounted) setState(() => saving = false);
      }
      return;
    }
    final amount = int.tryParse(quantity.text) ?? 0;
    // Damaged stock is valued at the product's current cost, so recording a
    // loss does not require entering a purchase price.
    final unitPrice = type == 'Damage' || type == 'Stolen'
        ? (selected?.cost ?? 0)
        : type == 'Purchase' && byTotal
            ? calculatedUnitPrice
            : double.tryParse(price.text);
    final currentProduct = selected == null
        ? null
        : widget.products.where((p) => p.id == selected!.id).firstOrNull;
    if (currentProduct == null ||
        amount <= 0 ||
        unitPrice == null ||
        !unitPrice.isFinite ||
        unitPrice <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(type == 'Damage' || type == 'Stolen'
            ? _text('Product and quantity are required.', 'பொருள் மற்றும் எண்ணிக்கை அவசியம்.')
            : _text(
                'Product, purchase quantity, and buy price are required.',
                'பொருள், பொருள் எண்ணிக்கை மற்றும் பொருள் விலை அவசியம்.',
              ))),
      );
      return;
    }
    int? supplierPaidPaise;
    if (type == 'Purchase' && paymentMode != 'Fully paid') {
      final value = paymentMode == 'Full credit' ? 0.0 : double.tryParse(paid.text);
      if (value == null || !value.isFinite || value < 0 || value > purchaseTotalPaise / 100 || party.text.trim().isEmpty || city.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter valid payment, supplier name and city.')));
        return;
      }
      supplierPaidPaise = (value * 100).round();
    }
    int? driverPaidPaise;
    if (type == 'Purchase') {
      final payment = supplierPaidPaise ?? purchaseTotalPaise;
      final split = double.tryParse(driverContribution);
      if (payer == 'Split' && payment > 0 && (split == null || !split.isFinite || split < 0 || split > payment / 100)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid driver contribution.')));
        return;
      }
      driverPaidPaise = payer == 'Driver' ? payment : payer == 'Split' && payment > 0 ? (split! * 100).round() : 0;
    }
    final stockOut = type == 'Sale' || type == 'Damage' || type == 'Stolen';
    if (stockOut && amount > currentProduct.quantity) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_text(
            'Cannot remove more than current stock.',
            'தற்போதைய இருப்பை விட அதிகமாகக் குறைக்க முடியாது.',
          )),
        ),
      );
      return;
    }
    setState(() => saving = true);
    try {
      await widget.submit(
        currentProduct,
        amount,
        type,
        unitPrice,
        party.text.trim(),
        city.text.trim(),
        note.text.trim(),
        _transactionTime(),
        supplierPaidPaise: supplierPaidPaise,
        driverPaidPaise: driverPaidPaise,
      );
      if (mounted) {
        setState(() {
          paymentMode = 'Fully paid';
          paid.clear();
          payer = 'Admin';
          driverContribution = '';
          selected = null;
          quantity.clear();
          price.clear();
          totalPrice.clear();
          note.clear();
          party.clear();
          city.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(type == 'Damage'
              ? _text('Damage / loss recorded.', 'உடைதல் பதிவு செய்யப்பட்டது.')
              : type == 'Stolen'
              ? _text('Stolen stock recorded.', 'திருட்டு பதிவு செய்யப்பட்டது.')
              : _text('Purchase recorded.', 'வாங்குதல் பதிவு செய்யப்பட்டது.')),
        ));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(testError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedValue = selected == null
        ? null
        : widget.products.where((p) => p.id == selected!.id).firstOrNull;
    return Stack(
      children: [
        ResponsivePage(
          children: [
        Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: InputDecoration(
                    labelText: _text('Stock movement', 'இருப்பு மாற்றம்'),
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'Purchase',
                      child: Text(_text('Purchase / stock in', 'வாங்குதல்')),
                    ),
                    DropdownMenuItem(
                      value: 'Damage',
                      child: Text(_text('Damage / loss', 'உடைதல்')),
                    ),
                    DropdownMenuItem(
                      value: 'Stolen',
                      child: Text(_text('Stolen stock', 'திருட்டு')),
                    ),
                    const DropdownMenuItem(
                      value: 'Expense',
                      child: Text('Expense / business loss'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() { type = value; payer = 'Admin'; driverContribution = ''; });
                  },
                ),
                if (type == 'Purchase' && widget.controller != null) ...[
                  const SizedBox(height: 14),
                  OutlinedButton.icon(onPressed: saving ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BulkPurchasePage(controller: widget.controller!, products: widget.products, language: widget.language))), icon: const Icon(Icons.document_scanner_outlined), label: const Text('Bulk purchase / Scan bill')),
                ],
                const SizedBox(height: 14),
                if (type == 'Expense') ...[
                  TextField(
                    controller: expenseDescription,
                    decoration: const InputDecoration(
                      labelText: 'Expense description *',
                      hintText: 'Driver salary, fuel, rent...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Expense amount *',
                      prefixText: '₹ ',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: ValueKey('expense-payer-$payer'),
                    initialValue: payer == 'Driver' ? 'Driver' : 'Admin',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: _text('Who paid the expense?', 'செலவு செய்தவர்'),
                      border: const OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Admin', child: Text('Admin')),
                      DropdownMenuItem(value: 'Driver', child: Text('Driver')),
                    ],
                    onChanged: saving ? null : (v) => setState(() => payer = v ?? 'Admin'),
                  ),
                  const SizedBox(height: 14),
                ] else ...[
                ProductSearchField(
                  products: widget.products,
                  compareProducts: type == 'Purchase' ? _comparePurchaseProducts : null,
                  selected: selectedValue,
                  language: widget.language,
                  labelText: _text('Product', 'பொருள்'),
                  hintText: _text('Search product or number', 'பொருள் அல்லது எண் தேடுக'),
                  subtitle: (product) {
                    final stock = _text(
                      '${product.quantity} available',
                      '${product.quantity} இருப்பு',
                    );
                    final tray = product.trayLabelFor(product.quantity);
                    return tray == null ? stock : '$stock\n$tray';
                  },
                  onSelected: (product) => setState(() => selected = product),
                ),
                if (selectedValue?.unitsPerTray != null)
                  Text(selectedValue!.trayLabelFor(selectedValue.quantity)!),
                const SizedBox(height: 14),
                TextField(
                  controller: quantity,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _isTamil
                        ? 'பொருள் எண்ணிக்கை *'
                        : '${type == 'Purchase' ? 'Purchase' : _typeLabel} quantity *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                if (type == 'Purchase') ...[
                  Text(_text('Calculation method', 'கணக்கிடும் முறை')),
                  Wrap(spacing: 8, children: [
                    ChoiceChip(label: Text(_text('Unit price', 'தனி விலை')), selected: !byTotal, onSelected: saving ? null : (_) => setState(() => byTotal = false)),
                    ChoiceChip(label: Text(_text('Total amount', 'மொத்த தொகை')), selected: byTotal, onSelected: saving ? null : (_) => setState(() => byTotal = true)),
                  ]),
                  const SizedBox(height: 14),
                ],
                if (type == 'Purchase' && byTotal) ...[
                  TextField(controller: totalPrice, onChanged: (_) => setState(() {}), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: _text('Total purchase amount *', 'மொத்த கொள்முதல் தொகை *'), prefixText: '₹ ', border: const OutlineInputBorder())),
                  const SizedBox(height: 8),
                  Text('Calculated unit cost: ${calculatedUnitPrice?.toStringAsFixed(6) ?? "—"}'),
                  Text('Purchase total: Rs ${calculatedUnitPrice == null ? "—" : enteredTotal!.toStringAsFixed(2)}'),
                ] else if (type != 'Damage' && type != 'Stolen') TextField(
                  controller: price,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _text('Buy price per unit *', 'பொருள் விலை *'),
                    hintText: selected == null
                        ? '0.00'
                        : selected!.cost.toStringAsFixed(2),
                    prefixText: '₹ ',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (type != 'Damage' && type != 'Stolen') const SizedBox(height: 14),
                ],
                if (type == 'Purchase') ...[
                  Text('Purchase total: Rs ${(purchaseTotalPaise / 100).toStringAsFixed(2)}'),
                  DropdownButtonFormField<String>(
                    initialValue: paymentMode,
                    decoration: const InputDecoration(labelText: 'Payment type'),
                    items: ['Fully paid', 'Partially paid', 'Full credit'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                    onChanged: saving ? null : (v) => setState(() => paymentMode = v ?? 'Fully paid'),
                  ),
                  if (paymentMode != 'Full credit') ...[
                    DropdownButtonFormField<String>(
                      initialValue: payer,
                      decoration: const InputDecoration(labelText: 'Who paid?'),
                      items: ['Admin', 'Driver', 'Split'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                      onChanged: saving ? null : (v) => setState(() => payer = v ?? 'Admin'),
                    ),
                    if (payer == 'Split') TextFormField(
                      initialValue: driverContribution,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Driver contribution (Rs)', helperText: 'Remaining paid amount comes from Admin'),
                      onChanged: (v) => driverContribution = v,
                    ),
                  ],
                  if (paymentMode == 'Partially paid') TextField(controller: paid, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount paid (Rs)'), onChanged: (_) => setState(() {})),
                  if (paymentMode != 'Fully paid') Text('Supplier name and city required. Outstanding: Rs ${(purchaseTotalPaise / 100 - (paymentMode == 'Full credit' ? 0 : double.tryParse(paid.text) ?? 0)).toStringAsFixed(2)}'),
                  const SizedBox(height: 14),
                ],
                TextField(
                  controller: party,
                  decoration: InputDecoration(
                    labelText: _text(
                      'Supplier / Party (optional)',
                      'பொருள் கொடுப்பவர் பெயர் (விருப்பம்)',
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: city,
                  decoration: InputDecoration(
                    labelText: _text('City / Village (optional)', 'ஊர் / கிராமம் (விருப்பம்)'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: date,
                    );
                    if (picked != null) setState(() => date = picked);
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    '${_text('Date', 'தேதி')}: ${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}',
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: note,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: _text('Note (optional)', 'குறிப்பு (விருப்பம்)'),
                    hintText: _text('Supplier, sale, adjustment…', 'வழங்குபவர், விற்பனை, மாற்றம்…'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 88),
              ],
            ),
          ),
        ),
          ],
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 12,
          child: FilledButton.icon(
            onPressed: saving ? null : save,
            style: FilledButton.styleFrom(
              backgroundColor: primary,
              minimumSize: const Size.fromHeight(54),
            ),
            icon: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check),
            label: Text(saving ? _text('Saving…', 'சேமிக்கிறது…') : _text('Record $_typeLabel', 'பதிவு செய்')),
          ),
        ),
      ],
    );
  }
}
