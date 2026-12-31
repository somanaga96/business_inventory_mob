import '../../../core/services/test_firebase_connection.dart';
import '../../../app_exports.dart';
import 'daily_collection_summary.dart';

class Bills extends StatefulWidget {
  const Bills({
    super.key,
    required this.products,
    required this.submit,
    required this.controller,
    required this.language,
    this.showLastCompletedOrder = false,
    this.showDailySummary = false,
    this.lockPreviousOnNewOrder = false,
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
  final bool showLastCompletedOrder;
  final bool showDailySummary;
  final bool lockPreviousOnNewOrder;
  @override
  State<Bills> createState() => _BillsState();
}

class _BillsState extends State<Bills> {
  Product? product;
  final quantity = TextEditingController(text: '1');
  final price = TextEditingController();
  final customer = TextEditingController();
  final city = TextEditingController();
  final creditPayment = TextEditingController(text: '0');
  final cart = <String, int>{};
  final prices = <String, double>{};
  int billSequence = 1;
  late String billNumber;
  bool billNumberReady = false;
  bool detailsCollapsed = false;
  bool isCredit = false;
  _LastCompletedOrder? lastCompletedOrder;
  _LastCompletedOrder? editingOrder;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? billSubscription;
  Timer? _billDayTimer;
  String? _billDayPrefix;
  static const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String datePrefix(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}_${months[date.month - 1]}_${date.year}';

  String billNumberFor(DateTime date, int sequence) =>
      '${datePrefix(date)}_$sequence';

  @override
  void initState() {
    super.initState();
    billNumber = '${datePrefix(DateTime.now())}_…';
    _loadInitialBillNumber();
    _watchBillDay();
    _billDayTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && _billDayPrefix != datePrefix(DateTime.now())) {
        _watchBillDay();
        _loadInitialBillNumber();
      }
    });
  }

  void _watchBillDay() {
    final day = DateTime.now();
    _billDayPrefix = datePrefix(day);
    billSubscription?.cancel();
    billSubscription = widget.controller.transactionsForDate(day).listen((snapshot) {
      final today = DateTime.now();
      final prefix = datePrefix(day);
      if (datePrefix(today) != prefix) return;
      final pattern = RegExp('^${RegExp.escape(prefix)}_(\\d+)\$');
      var highest = 0;
      for (final doc in snapshot.docs) {
        final match = pattern.firstMatch(doc.data()['note']?.toString() ?? '');
        final number = int.tryParse(match?.group(1) ?? '') ?? 0;
        if (number > highest) highest = number;
      }
      final nextSequence = highest + 1;
      final nextBillNumber = billNumberFor(today, nextSequence);
      if (mounted && billNumberReady && nextSequence > billSequence) {
        setState(() {
          billSequence = nextSequence;
          billNumber = nextBillNumber;
        });
      }
    }, onError: (Object error) {
      if (mounted) debugPrint('Bill sequence listener: $error');
    });
  }

  Future<void> _loadInitialBillNumber() async {
    final today = DateTime.now();
    final nextSequence = await widget.controller.nextBillSequence(today);
    if (!mounted || datePrefix(today) != datePrefix(DateTime.now())) return;
    setState(() {
      billSequence = nextSequence;
      billNumber = billNumberFor(today, nextSequence);
      billNumberReady = true;
    });
  }

  @override
  void dispose() {
    quantity.dispose();
    price.dispose();
    customer.dispose();
    city.dispose();
    creditPayment.dispose();
    _billDayTimer?.cancel();
    billSubscription?.cancel();
    super.dispose();
  }

  Product? find(String id) =>
      widget.products.where((p) => p.id == id).firstOrNull;
  double get total => cart.entries.fold(
    0,
    (totalValue, e) =>
        totalValue + (prices[e.key] ?? find(e.key)?.cost ?? 0) * e.value,
  );
  Product? get selectedProduct {
    final selected = product == null ? null : find(product!.id);
    return selected == null || availableQuantity(selected) == 0 ? null : selected;
  }

  int availableQuantity(Product item) =>
      item.quantity +
      (editingOrder?.items
              .where((line) => line.productId == item.id)
              .firstOrNull
              ?.quantity ??
          0) -
      (cart[item.id] ?? 0);

  int maximumQuantity(Product item) =>
      item.quantity +
      (editingOrder?.items
              .where((line) => line.productId == item.id)
              .firstOrNull
              ?.quantity ??
          0);

  void add() {
    final qty = int.tryParse(quantity.text) ?? 0;
    if (product == null || qty <= 0) return;
    final salePrice = double.tryParse(price.text) ?? product!.cost;
    final existing = cart[product!.id] ?? 0;
    if (existing + qty > maximumQuantity(product!)) return;
    setState(() {
      if (widget.lockPreviousOnNewOrder && editingOrder == null) lastCompletedOrder = null;
      cart[product!.id] = existing + qty;
      prices[product!.id] = salePrice;
      product = null;
    });
    quantity.text = '1';
    price.clear();
  }

  Future<void> editCartItem(String productId) async {
    final item = find(productId);
    if (item == null) return;
    final quantityController = TextEditingController(
      text: (cart[productId] ?? 1).toString(),
    );
    final priceController = TextEditingController(
      text: (prices[productId] ?? item.cost).toStringAsFixed(2),
    );
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Edit ${item.nameFor(widget.language)}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: quantityController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Quantity',
                helperText: '${item.quantity} available',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: priceController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Sale price per unit'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save changes'),
          ),
        ],
      ),
    );
    if (save != true || !mounted) return;

    final newQuantity = int.tryParse(quantityController.text) ?? 0;
    final newPrice = double.tryParse(priceController.text);
    if (newQuantity <= 0 || newQuantity > maximumQuantity(item) || newPrice == null || newPrice < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enter a quantity from 1 to ${maximumQuantity(item)} and a valid price.')),
      );
      return;
    }
    setState(() {
      cart[productId] = newQuantity;
      prices[productId] = newPrice;
    });
  }

  void removeCartItem(String productId) {
    setState(() {
      cart.remove(productId);
      prices.remove(productId);
    });
  }

  void _collapseDetails() {
    if (customer.text.trim().isNotEmpty && city.text.trim().isNotEmpty) {
      setState(() => detailsCollapsed = true);
    }
  }

  Future<void> complete() async {
    if (cart.isEmpty) return;
    if (customer.text.trim().isEmpty || city.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Shop/customer name and city are required.')),
      );
      return;
    }
    final paidNow = double.tryParse(creditPayment.text) ?? 0;
    if (paidNow < 0 || paidNow > total + .005) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enter an amount from 0 to Rs ${total.toStringAsFixed(2)}.')),
      );
      return;
    }
    final shouldComplete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Complete sale?'),
        content: Text(
          'Save this bill with ${cart.length} item(s) for '
          'Rs ${total.toStringAsFixed(2)}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Complete sale'),
          ),
        ],
      ),
    );
    if (shouldComplete != true) return;
    await _completeSale();
  }

  Future<void> _completeSale() async {
    if (cart.isEmpty) return;
    // Keep an immutable receipt before the sale dialog can clear this draft.
    // This lets users print immediately after completing an order.
    List<int>? completedReceipt;
    try {
      completedReceipt = await _receiptBytes();
    } catch (_) {
      // The sale can still be recorded; a later print will regenerate it.
    }
    final saleItems = <({Product product, int quantity, double unitPrice})>[];
    for (final entry in cart.entries) {
      final item = find(entry.key);
      if (item == null) continue;
      saleItems.add((
        product: item,
        quantity: entry.value,
        unitPrice: prices[entry.key] ?? item.cost,
      ));
    }
    if (saleItems.length != cart.length) return;
    final completedBillNumber = billNumber;
    final completedCustomer = customer.text.trim();
    final completedCity = city.text.trim();
    final completedTotal = total;
    final completedAt = DateTime.now();
    final paidNow = double.tryParse(creditPayment.text) ?? 0;
    late List<_LastOrderItem> completedItems;
    try {
      final transactionIds = await widget.controller.recordSale(
        items: saleItems,
        party: customer.text.trim(),
        city: city.text.trim(),
        billNumber: billNumber,
        date: completedAt,
        isCredit: isCredit,
        creditPaidAmount: isCredit ? paidNow : total,
        driverCollected: widget.lockPreviousOnNewOrder,
      );
      completedItems = List.generate(
        saleItems.length,
        (index) => _LastOrderItem(
          transactionId: transactionIds[index],
          productId: saleItems[index].product.id,
          name: saleItems[index].product.nameFor(widget.language),
          quantity: saleItems[index].quantity,
          unitPrice: saleItems[index].unitPrice,
        ),
      );
    } catch (error) {
      widget.controller.diagnostics.record('recordSale', 'error', errorCode: testError(error));
      if (mounted) {
        final message = testError(error);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    }
    if (mounted) {
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Order generated'),
          content: Text(
            'Order: $billNumber\nItems: ${cart.length}\nTotal: ₹${total.toStringAsFixed(2)}\n\nConnect a Bluetooth thermal printer in the device settings, then use Print order to print this receipt.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.pop(c);
                await _printCurrentBill(receiptBytes: completedReceipt);
              },
              child: const Text('Print order'),
            ),
          ],
        ),
      );
      setState(() {
        cart.clear();
        prices.clear();
        if (widget.showLastCompletedOrder) {
          lastCompletedOrder = _LastCompletedOrder(
            billNumber: completedBillNumber,
            customer: completedCustomer,
            city: completedCity,
            items: completedItems,
            total: completedTotal,
            completedAt: completedAt,
            receiptBytes: completedReceipt,
            isCredit: isCredit,
            paidAmount: isCredit ? paidNow : completedTotal,
          );
        }
        customer.clear();
        city.clear();
        isCredit = false;
        creditPayment.text = '0';
        quantity.text = '1';
        price.clear();
        product = null;
        billSequence++;
        billNumber = billNumberFor(DateTime.now(), billSequence);
      });
    }
  }

  Future<void> _deleteLastOrder() async {
    final order = lastCompletedOrder;
    if (order == null || editingOrder != null) return;
    final confirmed = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Delete last order?'),
      content: Text('Delete ${order.billNumber} and restore its stock? Confirm any received money has been returned.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    try {
      await widget.controller.editLastSaleOrder(
        items: order.items.map((item) => (transactionId: item.transactionId, productId: item.productId, oldQuantity: item.quantity, quantity: 0, unitPrice: item.unitPrice)).toList(),
        newItems: [], party: order.customer, city: order.city, billNumber: order.billNumber,
        date: order.completedAt, isCredit: false, creditPaidAmount: 0,
      );
      if (mounted) setState(() => lastCompletedOrder = null);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  void _editLastOrder() {
    final order = lastCompletedOrder;
    if (order == null) {
      return;
    }
    setState(() {
      editingOrder = order;
      isCredit = order.isCredit;
      creditPayment.text = order.paidAmount.toStringAsFixed(2);
      cart
        ..clear()
        ..addEntries(order.items.map((item) => MapEntry(item.productId, item.quantity)));
      prices
        ..clear()
        ..addEntries(order.items.map((item) => MapEntry(item.productId, item.unitPrice)));
      customer.text = order.customer;
      city.text = order.city;
      detailsCollapsed = false;
    });
  }

  void _cancelLastOrderEdit() {
    setState(() {
      editingOrder = null;
      isCredit = false;
      creditPayment.text = '0';
      cart.clear();
      prices.clear();
      customer.clear();
      city.clear();
      detailsCollapsed = false;
      quantity.text = '1';
      price.clear();
      product = null;
    });
  }

  Future<void> _saveLastOrderChanges() async {
    final order = editingOrder;
    if (order == null || cart.isEmpty) {
      return;
    }
    if (customer.text.trim().isEmpty || city.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Shop/customer name and city are required.')),
      );
      return;
    }
    final paidNow = isCredit ? double.tryParse(creditPayment.text) : total;
    if (paidNow == null || !paidNow.isFinite || paidNow < 0 || paidNow > total + .005) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid paid amount.')));
      return;
    }
    final existingItems = order.items.map((item) => (
      transactionId: item.transactionId,
      productId: item.productId,
      oldQuantity: item.quantity,
      quantity: cart[item.productId] ?? 0,
      unitPrice: prices[item.productId] ?? item.unitPrice,
    )).toList();
    final existingProductIds = order.items.map((item) => item.productId).toSet();
    final newItems = <({Product product, int quantity, double unitPrice})>[];
    for (final entry in cart.entries) {
      if (existingProductIds.contains(entry.key)) {
        continue;
      }
      final item = find(entry.key);
      if (item == null) {
        return;
      }
      newItems.add((
        product: item,
        quantity: entry.value,
        unitPrice: prices[entry.key] ?? item.cost,
      ));
    }
    try {
      final newTransactionIds = await widget.controller.editLastSaleOrder(
        items: existingItems,
        newItems: newItems,
        party: customer.text.trim(),
        city: city.text.trim(),
        billNumber: order.billNumber,
        date: order.completedAt,
        isCredit: isCredit,
        creditPaidAmount: paidNow,
      );
      final updatedItems = <_LastOrderItem>[];
      for (final item in order.items) {
        final updatedQuantity = cart[item.productId] ?? 0;
        if (updatedQuantity == 0) {
          continue;
        }
        updatedItems.add(_LastOrderItem(
          transactionId: item.transactionId,
          productId: item.productId,
          name: item.name,
          quantity: updatedQuantity,
          unitPrice: prices[item.productId] ?? item.unitPrice,
        ));
      }
      for (var index = 0; index < newItems.length; index++) {
        final item = newItems[index];
        updatedItems.add(_LastOrderItem(
          transactionId: newTransactionIds[index],
          productId: item.product.id,
          name: item.product.nameFor(widget.language),
          quantity: item.quantity,
          unitPrice: item.unitPrice,
        ));
      }
      final updatedOrder = _LastCompletedOrder(
        billNumber: order.billNumber,
        customer: customer.text.trim(),
        city: city.text.trim(),
        items: updatedItems,
        total: updatedItems.fold(
          0,
          (totalValue, item) => totalValue + item.lineTotal,
        ),
        completedAt: order.completedAt,
        receiptBytes: null,
        isCredit: isCredit,
        paidAmount: paidNow,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        lastCompletedOrder = updatedOrder;
        editingOrder = null;
      isCredit = false;
      creditPayment.text = '0';
        cart.clear();
        prices.clear();
        customer.clear();
        city.clear();
        detailsCollapsed = false;
        quantity.text = '1';
        price.clear();
        product = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Last order updated.')),
      );
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message.toString())),
        );
      }
    } catch (error) {
      widget.controller.diagnostics.record('editSale', 'error', errorCode: testError(error));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(testError(error))),
        );
      }
    }
  }

  Future<List<int>> _receiptBytes() async {
    // Capture the bill before awaiting. Completing a sale clears the cart while
    // the Bluetooth printer picker/profile is loading.
    final items = <({String name, int quantity, double unitPrice})>[];
    for (final entry in cart.entries) {
      final item = find(entry.key);
      if (item == null) continue;
      items.add((
        name: item.nameFor(widget.language),
        quantity: entry.value,
        unitPrice: prices[entry.key] ?? item.cost,
      ));
    }
    final receiptBillNumber = editingOrder?.billNumber ?? billNumber;
    final receiptCustomer = customer.text.trim();
    final receiptCity = city.text.trim();
    final receiptTime = DateTime.now();
    final receiptTotal = items.fold<double>(
      0,
      (value, item) => value + item.quantity * item.unitPrice,
    );
    final generator = Generator(
      ThermalReceiptPrinter.paperSize,
      await CapabilityProfile.load(),
    );
    final bytes = <int>[];
    bytes.addAll(
      generator.text(
        'INVENTORYPRO',
        styles: ThermalReceiptPrinter.centerBoldStyle,
      ),
    );
    bytes.addAll(
      generator.row([
        PosColumn(
          text: 'Order: $receiptBillNumber',
          width: 7,
          styles: ThermalReceiptPrinter.normalStyle,
        ),
        PosColumn(
          text: 'Time: ${receiptTime.hour.toString().padLeft(2, '0')}:${receiptTime.minute.toString().padLeft(2, '0')}',
          width: 5,
          styles: ThermalReceiptPrinter.rightStyle,
        ),
      ]),
    );
    if (receiptCustomer.isNotEmpty || receiptCity.isNotEmpty) {
      bytes.addAll(
        generator.row([
          PosColumn(
            text: receiptCustomer.isEmpty ? '' : 'Customer: $receiptCustomer',
            width: 6,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: receiptCity.isEmpty ? '' : 'City: $receiptCity',
            width: 6,
            styles: ThermalReceiptPrinter.rightStyle,
          ),
        ]),
      );
    }
    bytes.addAll(generator.hr());
    for (final item in items) {
      bytes.addAll(await ThermalReceiptPrinter.receiptItemRow(
        generator,
        name: item.name,
        amount: '${item.quantity} x ${item.unitPrice.toStringAsFixed(2)} = '
            '${(item.quantity * item.unitPrice).toStringAsFixed(2)}',
      ));
    }
    bytes.addAll(generator.hr());
    bytes.addAll(
      generator.text(
        'TOTAL: Rs ${receiptTotal.toStringAsFixed(2)}',
        styles: ThermalReceiptPrinter.rightBoldStyle,
      ),
    );
    bytes.addAll(generator.feed(3));
    // Partial cut without Generator.cut(), which adds five extra blank lines.
    bytes.addAll(const [0x1D, 0x56, 0x01]);
    return bytes;
  }

  Future<void> _printCurrentBill({List<int>? receiptBytes}) async {
    try {
      final bytes = receiptBytes ?? await _receiptBytes();
      if (!mounted) return;
      await ThermalReceiptPrinter.print(context, bytes);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not prepare the receipt: $error')),
        );
      }
    }
  }

  Future<void> _printLastOrder(_LastCompletedOrder order) async {
    final receiptBytes = order.receiptBytes;
    if (receiptBytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt is not available for this order.')),
      );
      return;
    }
    try {
      await ThermalReceiptPrinter.print(context, receiptBytes);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not print the order: $error')),
        );
      }
    }
  }

  Future<void> printBill() async {
    if (customer.text.trim().isEmpty || city.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Shop/customer name and city are required.')),
      );
      return;
    }
    await showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Print order'),
      content: Text('Order $billNumber\nTotal ₹${total.toStringAsFixed(2)}'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.pop(c);
            await _printCurrentBill();
          },
          child: const Text('Print'),
        ),
      ],
    ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final billNumberWidth = screenWidth * .28;
    final quantityWidth = screenWidth * .18;
    final detailsEntered = detailsCollapsed &&
        customer.text.trim().isNotEmpty &&
        city.text.trim().isNotEmpty;
    return Stack(
      children: [
        ResponsivePage(
          children: [
        if (widget.showDailySummary) DailyCollectionSummary(controller: widget.controller, compact: true),
        if (!detailsEntered) ...[
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: customer,
                decoration: const InputDecoration(
                  labelText: 'Shop / customer name *',
                  border: OutlineInputBorder(),
                ),
                onEditingComplete: _collapseDetails,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: billNumberWidth,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Bill no.',
                  border: OutlineInputBorder(),
                ),
                child: Text(editingOrder?.billNumber ?? billNumber, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: city,
          decoration: const InputDecoration(
            labelText: 'City / Village *',
            border: OutlineInputBorder(),
          ),
          onEditingComplete: _collapseDetails,
        ),
        ] else ...[
          Row(
            children: [
              Expanded(child: Text('${customer.text} • ${city.text}', style: const TextStyle(fontWeight: FontWeight.w700))),
              IconButton(
                tooltip: 'Edit customer details',
                onPressed: () => setState(() => detailsCollapsed = false),
                icon: const Icon(Icons.edit_outlined),
              ),
              SizedBox(
                width: billNumberWidth,
                child: Text('Bill no.\n${editingOrder?.billNumber ?? billNumber}', textAlign: TextAlign.right, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Credit order'),
          subtitle: Text(isCredit ? 'Payment is due from this customer.' : 'Paid now'),
          value: isCredit,
          onChanged: (value) => setState(() => isCredit = value),
        ),
        if (isCredit) ...[
          const SizedBox(height: 10),
          TextField(
            controller: creditPayment,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Amount received now',
              helperText: 'The remaining total becomes credit.',
              prefixText: 'Rs ',
              border: OutlineInputBorder(),
            ),
          ),
        ],
        Row(
          children: [
            Expanded(
              child: ProductSearchField(
                products: widget.products
                    .where((item) => availableQuantity(item) > 0)
                    .toList(),
                selected: selectedProduct,
                language: widget.language,
                subtitle: (item) {
                  final units = availableQuantity(item);
                  final trays = item.trayLabelFor(units);
                  return trays == null ? '$units available' : '$units available · $trays';
                },
                onSelected: (item) {
                  _collapseDetails();
                  setState(() => product = item);
                },
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: quantityWidth,
              child: TextField(
                controller: quantity,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Qty',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Sale price per unit',
            hintText: selectedProduct == null
                ? 'Enter price'
                : selectedProduct!.cost.toStringAsFixed(2),
            prefixText: '₹ ',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: add,
          icon: const Icon(Icons.add),
          label: const Text('Add item'),
        ),
        const SizedBox(height: 14),
        ...cart.entries.map((e) {
          final p = find(e.key)!;
          final salePrice = prices[e.key] ?? p.cost;
          return ListTile(
            title: Text(p.nameFor(widget.language)),
            subtitle: Text('${e.value} × ₹${salePrice.toStringAsFixed(2)}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('₹${(e.value * salePrice).toStringAsFixed(2)}'),
                IconButton(
                  tooltip: 'Edit item',
                  onPressed: () => editCartItem(e.key),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'Remove item',
                  onPressed: () => removeCartItem(e.key),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          );
        }),
        const Divider(),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Total ₹${total.toStringAsFixed(2)}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        if (widget.showLastCompletedOrder && lastCompletedOrder != null) ...[
          const SizedBox(height: 18),
          _LastOrderCard(
            order: lastCompletedOrder!,
            onPrint: () => _printLastOrder(lastCompletedOrder!),
            onEdit: editingOrder == null ? _editLastOrder : null,
            onDelete: editingOrder == null ? _deleteLastOrder : null,
          ),
        ],
        const SizedBox(height: 88),
          ],
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 12,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 8,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  if (editingOrder != null) ...[
                    IconButton(
                      tooltip: 'Cancel editing last order',
                      onPressed: _cancelLastOrderEdit,
                      icon: const Icon(Icons.close),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: cart.isEmpty || !billNumberReady ? null : printBill,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        minimumSize: const Size.fromHeight(54),
                      ),
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('Print order'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: cart.isEmpty || !billNumberReady
                          ? null
                          : editingOrder == null
                          ? complete
                          : _saveLastOrderChanges,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(54),
                      ),
                      icon: const Icon(Icons.receipt_long),
                      label: Text(
                        editingOrder == null ? 'Complete sale' : 'Save changes',
                      ),
                    ),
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

class _LastCompletedOrder {
  const _LastCompletedOrder({
    required this.billNumber,
    required this.customer,
    required this.city,
    required this.items,
    required this.total,
    required this.completedAt,
    required this.receiptBytes,
    required this.isCredit,
    required this.paidAmount,
  });

  final String billNumber;
  final String customer;
  final String city;
  final List<_LastOrderItem> items;
  final double total;
  final DateTime completedAt;
  final List<int>? receiptBytes;
  final bool isCredit;
  final double paidAmount;
}

class _LastOrderItem {
  const _LastOrderItem({
    required this.transactionId,
    required this.productId,
    required this.name,
    required this.quantity,
    required this.unitPrice,
  });

  final String transactionId;
  final String productId;
  final String name;
  final int quantity;
  final double unitPrice;

  double get lineTotal => quantity * unitPrice;
}

class _LastOrderCard extends StatelessWidget {
  const _LastOrderCard({
    required this.order,
    required this.onPrint,
    this.onEdit,
    this.onDelete,
  });

  final _LastCompletedOrder order;
  final VoidCallback onPrint;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Last order',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text('Order: ${order.billNumber}'),
          Text(
            'Completed: ${order.completedAt.day.toString().padLeft(2, '0')}/'
            '${order.completedAt.month.toString().padLeft(2, '0')}/'
            '${order.completedAt.year} at '
            '${order.completedAt.hour.toString().padLeft(2, '0')}:'
            '${order.completedAt.minute.toString().padLeft(2, '0')}',
          ),
          Text(
            'Customer: '
            '${order.customer.isEmpty ? 'Not provided' : order.customer}',
          ),
          Text(
            'City / Village: '
            '${order.city.isEmpty ? 'Not provided' : order.city}',
          ),
          const SizedBox(height: 8),
          const Text(
            'Items',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text('${item.name} × ${item.quantity}')),
                  const SizedBox(width: 12),
                  Text(
                    '₹${item.unitPrice.toStringAsFixed(2)} × '
                    '${item.quantity} = ₹${item.lineTotal.toStringAsFixed(2)}',
                    textAlign: TextAlign.right,
                  ),
                ],
              ),
            ),
          ),
          const Divider(),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Total ₹${order.total.toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: order.receiptBytes == null ? null : onPrint,
              icon: const Icon(Icons.print_outlined),
              label: const Text('Print order'),
            ),
          ),
          Text('Paid Rs ${order.paidAmount.toStringAsFixed(2)} · Remaining Rs ${(order.total - order.paidAmount).clamp(0.0, double.infinity).toStringAsFixed(2)}'),
          if (onDelete != null) TextButton.icon(onPressed: onDelete, icon: const Icon(Icons.delete_outline), label: const Text('Delete last order')),
          if (onEdit != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit last order'),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
