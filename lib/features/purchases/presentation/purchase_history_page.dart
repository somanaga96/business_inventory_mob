import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import '../../../app_exports.dart';
import '../../reports/presentation/supplier_debt_page.dart';

import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class PurchaseHistoryPage extends StatefulWidget {
  const PurchaseHistoryPage({
    super.key,
    required this.controller,
    this.localHistory,
    required this.language,
    required this.products,
  });
  final InventoryController controller;
  final TestLiveShadowSync? localHistory;
  final ProductNameLanguage language;
  final List<Product> products;

  @override
  State<PurchaseHistoryPage> createState() => _PurchaseHistoryPageState();
}

class _PurchaseHistoryPageState extends State<PurchaseHistoryPage> {
  DateTime from = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime to = DateTime.now();
  String query = '';
  int tab = 0;
  int paymentFilter = 0;
  final searchController = TextEditingController();
  bool _editingMovement = false;
  DateTime? _queryFrom, _queryTo;
  Stream<List<HistoryRecord>>? _records;
  Stream<List<HistoryRecord>> get records {
    if (_records == null || _queryFrom != from || _queryTo != to) {
      _queryFrom = from;
      _queryTo = to;
      _records = widget.localHistory?.historyRecords(from, to) ?? widget.controller.transactionsForRange(from, to).map((snapshot) => snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList());
    }
    return _records!;
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<String> get tabLabels => [_text('Purchase', 'கொள்முதல்'), _text('Stock loss', 'இருப்பு இழப்பு'), _text('Expense', 'செலவு')];
  String get reportName => ['Purchase', 'Stock loss', 'Expense'][tab];
  String? expandedId;
  bool get _isTamil => widget.language == ProductNameLanguage.tamil;
  String _text(String english, String tamil) => _isTamil ? tamil : english;
  String _productName(Map<String, dynamic> data) {
    final productId = data['productId']?.toString();
    for (final product in widget.products) {
      if (product.id == productId) return product.nameFor(widget.language);
    }
    return '${data['productName'] ?? 'Product'}';
  }

  String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  DateTime? _when(Map<String, dynamic> d) {
    final value = d['transactionDate'] ?? d['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }

  String _time(Map<String, dynamic> d) {
    final value = _when(d);
    return value == null
        ? '--:--'
        : '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  }

  int _qty(Map<String, dynamic> d) =>
      ((d['purchaseQuantity'] ?? d['quantity']) as num?)?.toInt() ?? 0;
  double _price(Map<String, dynamic> d) =>
      ((d['buyPrice'] ?? d['unitPrice']) as num?)?.toDouble() ?? 0;
  double _total(Map<String, dynamic> d) {
    final exact = d['purchaseAmountPaise'];
    return _isPurchase(d) && exact is num ? exact / 100 : _qty(d) * _price(d);
  }
  int _initialPaise(Map<String, dynamic> d) => (d['supplierInitialPaidPaise'] as num?)?.round() ?? (_total(d) * 100).round();
  int _paidPaise(Map<String, dynamic> d) {
    final payments = d['supplierPayments'];
    return _initialPaise(d) + (payments is List ? payments.whereType<Map>().fold<int>(0, (runningTotal, p) => runningTotal + ((p['paise'] as num?)?.round() ?? 0)) : 0);
  }
  int _duePaise(Map<String, dynamic> d) => (_total(d) * 100).round() - _paidPaise(d);
  String _format(double value) {
    final parts = value.abs().toStringAsFixed(2).split('.');
    var whole = parts.first;
    if (whole.length > 3) {
      final last = whole.substring(whole.length - 3);
      var prefix = whole.substring(0, whole.length - 3);
      final groups = <String>[];
      while (prefix.length > 2) {
        groups.insert(0, prefix.substring(prefix.length - 2));
        prefix = prefix.substring(0, prefix.length - 2);
      }
      whole = [prefix, ...groups, last].join(',');
    }
    return '${value < 0 ? '-' : ''}$whole.${parts.last}';
  }
  String _money(int paise) => _format(paise / 100);
  int _status(Map<String, dynamic> d) => _duePaise(d) <= 0 ? 1 : _paidPaise(d) > 0 ? 2 : 3;
  List<String> get _statuses => [_text('All', 'அனைத்தும்'), _text('Paid', 'செலுத்தியது'), _text('Partial', 'பகுதி'), _text('Unpaid', 'செலுத்தவில்லை')];
  Widget _paymentSummary(List<HistoryRecord> docs) {
    final paid = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _paidPaise(doc.data()));
    final due = docs.fold<int>(0, (runningTotal, doc) => runningTotal + _duePaise(doc.data()));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: Wrap(spacing: 16, runSpacing: 4, children: [
        Text('${_text('Paid', 'செலுத்தியது')}: ${_money(paid)}', style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? Colors.green.shade200 : Colors.green.shade900)),
        Text('${_text('Pending', 'நிலுவை')}: ${_money(due)}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]),
    );
  }
  bool _isPurchase(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'purchase';
  bool _isDamage(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'damage';
  bool _isExpense(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'expense';
  bool _isStolen(Map<String, dynamic> d) => '${d['type'] ?? ''}'.toLowerCase() == 'stolen';
  bool _isSale(Map<String, dynamic> d) => '${d['type'] ?? ''}'.toLowerCase() == 'sale';
  bool _isLoss(Map<String, dynamic> d) => _isDamage(d) || _isStolen(d);
  bool _matchesTab(Map<String, dynamic> d) => tab == 0 ? _isPurchase(d) : tab == 1 ? _isLoss(d) : _isExpense(d);

  String _movementLabel(Map<String, dynamic> d) => _isExpense(d)
      ? _text('Expense', 'செலவு')
      : _isSale(d)
      ? _text('Sale', 'விற்பனை')
      : _isLoss(d)
      ? _text('Damage / loss', 'சேதம் / இழப்பு')
      : _text('Purchase', 'கொள்முதல்');
  String _short(String value, int maxLength) => value.length <= maxLength
      ? value
      : '${value.substring(0, maxLength - 1)}.';

  Future<void> _pick(bool isFrom) async {
    final value = await showDatePicker(
      context: context,
      initialDate: isFrom ? from : to,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (value == null) return;
    setState(() {
      if (isFrom) {
        from = value.isAfter(to) ? to : value;
      } else {
        to = value.isBefore(from) ? from : value;
      }
    });
  }

  int _change(Map<String, dynamic> data) =>
      (data['change'] as num?)?.toInt() ??
      (_isPurchase(data) ? _qty(data) : -_qty(data));

  Future<void> _editMovement(
    HistoryRecord doc,
  ) async {
    final data = doc.data();
    if (_editingMovement) return;
    _editingMovement = true;
    try {
    final expense = _isExpense(data);
    bool driverPaid = data['expensePaidByDriver'] == true;
    final purchase = _isPurchase(data);
    bool byTotal = purchase;
    final laterPaid = _paidPaise(data) - _initialPaise(data);
    final oldDriverPaid = (data['driverPaidPaise'] as num?)?.round() ?? 0;
    var payer = oldDriverPaid == 0 ? 'Admin' : oldDriverPaid == _initialPaise(data) ? 'Driver' : 'Split';
    final driverAmount = TextEditingController(text: (oldDriverPaid / 100).toStringAsFixed(2));
    int? driverAllocation(int? paid) {
      if (paid == null || paid < 0) return null;
      if (paid == 0 || payer == 'Admin') return 0;
      if (payer == 'Driver') return paid;
      final value = double.tryParse(driverAmount.text);
      if (value == null || !value.isFinite || value < 0 || value > paid / 100) return null;
      return (value * 100).round();
    }
    final initialPaid = TextEditingController(text: (_initialPaise(data) / 100).toStringAsFixed(2));
    var paymentMode = _initialPaise(data) == 0 ? 2 : _duePaise(data) == 0 && laterPaid == 0 ? 0 : 1;
    final totalAmount = TextEditingController(text: _total(data).toStringAsFixed(2));
    final description = TextEditingController(text: _productName(data));
    final quantity = TextEditingController(text: '${_qty(data)}');
    final price = TextEditingController(text: expense ? _total(data).toStringAsFixed(2) : _price(data).toString());
    final party = TextEditingController(text: '${data['party'] ?? ''}');
    final city = TextEditingController(text: '${data['city'] ?? ''}');
    final note = TextEditingController(text: '${data['note'] ?? ''}');
    DateTime date = _when(data) ?? DateTime.now();
    int? purchaseTotal() {
      final count = int.tryParse(quantity.text);
      final amount = double.tryParse(byTotal ? totalAmount.text : price.text);
      if (count == null || count <= 0 || amount == null || !amount.isFinite || amount < 0) return null;
      final total = byTotal ? amount : amount * count;
      return total.isFinite && total <= 1000000000 ? (total * 100).round() : null;
    }
    int? correctedPaid(int? total) {
      if (total == null) return null;
      if (paymentMode == 0) return total - laterPaid;
      if (paymentMode == 2) return 0;
      final amount = double.tryParse(initialPaid.text);
      return amount != null && amount.isFinite && amount >= 0 && amount <= 1000000000 ? (amount * 100).round() : null;
    }
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Edit ${_movementLabel(data).toLowerCase()}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (expense)
                  TextField(controller: description, decoration: const InputDecoration(labelText: 'Expense description'))
                else Text(
                  _productName(data),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (!expense) TextField(
                  controller: quantity,
                  onChanged: (_) => setDialogState(() {}),
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Quantity'),
                ),
                if (purchase) Wrap(spacing: 8, children: [
                  ChoiceChip(label: const Text('Unit price'), selected: !byTotal, onSelected: (_) => setDialogState(() => byTotal = false)),
                  ChoiceChip(label: const Text('Total amount'), selected: byTotal, onSelected: (_) => setDialogState(() => byTotal = true)),
                ]),
                if (purchase && byTotal) ...[
                  TextField(controller: totalAmount, onChanged: (_) => setDialogState(() {}), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Total purchase amount (Rs)')),
                  Builder(builder: (context) {
                    final count = int.tryParse(quantity.text) ?? 0;
                    final amount = double.tryParse(totalAmount.text);
                    return Text(count > 0 && amount != null && amount.isFinite ? 'Calculated unit cost: ${(amount / count).toStringAsFixed(6)}' : 'Enter quantity and amount');
                  }),
                ] else if (purchase || expense)
                  TextField(
                    controller: price,
                    onChanged: (_) => setDialogState(() {}),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(labelText: expense ? 'Amount (Rs)' : 'Buy price'),
                  ),
                if (expense) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<bool>(
                    initialValue: driverPaid,
                    decoration: const InputDecoration(labelText: 'Who paid?', border: OutlineInputBorder()),
                    items: const [DropdownMenuItem(value: false, child: Text('Admin')), DropdownMenuItem(value: true, child: Text('Driver'))],
                    onChanged: (value) => setDialogState(() => driverPaid = value ?? false),
                  ),
                ],
                if (purchase) ...[
                  const Divider(),
                  const Text('Payment details', style: TextStyle(fontWeight: FontWeight.bold)),
                  Wrap(spacing: 6, children: [
                    ChoiceChip(label: const Text('Fully paid'), selected: paymentMode == 0, onSelected: (_) => setDialogState(() => paymentMode = 0)),
                    ChoiceChip(label: const Text('Partial'), selected: paymentMode == 1, onSelected: (_) => setDialogState(() => paymentMode = 1)),
                    ChoiceChip(label: const Text('Full credit'), selected: paymentMode == 2, onSelected: (_) => setDialogState(() => paymentMode = 2)),
                  ]),
                  if (paymentMode == 1)
                    TextField(controller: initialPaid, onChanged: (_) => setDialogState(() {}),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Paid at purchase (Rs)')),
                  if (paymentMode != 2) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: payer,
                      decoration: const InputDecoration(labelText: 'Who paid at purchase?', border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 'Admin', child: Text('Admin')),
                        DropdownMenuItem(value: 'Driver', child: Text('Driver')),
                        DropdownMenuItem(value: 'Split', child: Text('Split')),
                      ],
                      onChanged: (value) => setDialogState(() => payer = value ?? 'Admin'),
                    ),
                    if (payer == 'Split') TextField(controller: driverAmount, onChanged: (_) => setDialogState(() {}), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Driver contribution (Rs)')),
                  ],
                  Builder(builder: (context) {
                    final total = purchaseTotal();
                    final paid = correctedPaid(total);
                    if (total == null || paid == null || paid < 0 || paid + laterPaid > total) {
                      return const Text('Check purchase amount and payments.');
                    }
                    final driver = driverAllocation(paid);
                    if (driver == null) return const Text('Check driver contribution.');
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Admin paid: ${_money(paid - driver)}'),
                      Text('Driver paid: ${_money(driver)}'),
                      Text('Initial paid: ${_money(paid)}'),
                      if (laterPaid > 0) Text('Later payments (retained): ${_money(laterPaid)}'),
                      Text('Pending supplier credit: ${_money(total - paid - laterPaid)}'),
                      const Text('Corrects recorded cash on the purchase date. No new payment is made.'),
                    ]);
                  }),
                ],
                TextField(
                  controller: party,
                  decoration: const InputDecoration(
                    labelText: 'Supplier / party',
                  ),
                ),
                TextField(
                  controller: city,
                  decoration: const InputDecoration(
                    labelText: 'City / village',
                  ),
                ),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Note'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: date,
                    );
                    if (picked != null) setDialogState(() => date = DateTime(picked.year, picked.month, picked.day, date.hour, date.minute, date.second, date.millisecond, date.microsecond));
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(_date(date)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (purchase) {
                  final total = purchaseTotal();
                  final paid = correctedPaid(total);
                  if (total == null || paid == null || paid < 0 || paid + laterPaid > total || driverAllocation(paid) == null ||
                      (paid + laterPaid < total && party.text.trim().isEmpty)) {
                    ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Check payment amounts and enter supplier name for credit.')));
                    return;
                  }
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      final newQuantity = expense ? 1 : int.tryParse(quantity.text) ?? 0;
      final enteredTotal = double.tryParse(totalAmount.text);
      final newPrice = purchase && byTotal
          ? (enteredTotal != null && enteredTotal.isFinite && enteredTotal > 0 && enteredTotal <= 1000000000 && newQuantity > 0 ? (enteredTotal * 100).round() / 100 / newQuantity : null)
          : (purchase || expense)
          ? double.tryParse(price.text)
          : _price(data);
      if (newQuantity <= 0 || newPrice == null || !newPrice.isFinite || newPrice < 0 || (expense && (newPrice <= 0 || description.text.trim().isEmpty))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Enter a valid quantity and price.')),
          );
        }
      } else {
        try {
          if (expense) {
            await FirebaseFirestore.instance.runTransaction((tx) async {
              final current = await tx.get(doc.reference);
              if (!current.exists || !_isExpense(current.data()!)) throw StateError('Expense no longer exists.');
              if (_total(current.data()!) != _total(data)) throw StateError('Expense changed. Reload and try again.');
              tx.update(doc.reference, {
                'productName': description.text.trim(),
                'expensePaidByDriver': driverPaid,
                'quantity': 1,
                'change': 0,
                'unitPrice': newPrice,
                'party': party.text.trim(),
                'city': city.text.trim(),
                'note': note.text.trim(),
                'transactionDate': Timestamp.fromDate(date),
                'updatedAt': FieldValue.serverTimestamp(),
              });
            });
          } else {
            await widget.controller.updateStockMovement(
              transactionId: doc.id,
              productId: '${data['productId']}',
              oldChange: _change(data),
              quantity: newQuantity,
              type: '${data['type']}',
              unitPrice: newPrice,
              party: party.text.trim(),
              city: city.text.trim(),
              note: note.text.trim(),
              date: date,
              correctedSupplierInitialPaidPaise: purchase ? correctedPaid(purchaseTotal()) : null,
              expectedSupplierPaidPaise: purchase ? _paidPaise(data) : null,
              correctedDriverPaidPaise: purchase ? driverAllocation(correctedPaid(purchaseTotal())) : null,
              expectedDriverPaidPaise: purchase ? oldDriverPaid : null,
            );
          }
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(error is FirebaseException && error.code == 'resource-exhausted' ? 'Firestore quota reached. Refresh and verify the record before retrying after the quota resets.' : error.toString())));
          }
        }
      }
    }
    for (final controller in [description, quantity, price, totalAmount, party, city, note, initialPaid, driverAmount]) {
      controller.dispose();
    }
    } finally {
      _editingMovement = false;
    }
  }

  Future<void> _deleteMovement(
    HistoryRecord doc,
  ) async {
    final data = doc.data();
    final linked = _isPurchase(data) && data['supplierInitialPaidPaise'] != null;
    final paid = _paidPaise(data);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete movement?'),
        content: Text(
          linked ? 'Delete ${_productName(data)}?\n\nQuantity: ${_qty(data)}\nPurchase total: ${_total(data).toStringAsFixed(2)}\nPaid: ${_money(paid)}\nPending: ${_money(_duePaise(data))}\n\nStock, supplier debt and recorded cash payments will be reversed. This does not refund actual money.' : _isExpense(doc.data()) ? 'Delete ${_productName(doc.data())}? Cash balance will be recalculated; stock is unchanged.' : 'Delete ${_productName(doc.data())}? Stock will be adjusted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      if (_isExpense(doc.data())) {
        await FirebaseFirestore.instance.runTransaction((tx) async {
          final current = await tx.get(doc.reference);
          if (!current.exists || !_isExpense(current.data()!)) throw StateError('Expense no longer exists.');
          if (_total(current.data()!) != _total(doc.data())) throw StateError('Expense changed. Reload and try again.');
          tx.delete(doc.reference);
        });
      } else {
        await widget.controller.deleteStockMovement(
          transactionId: doc.id,
          productId: '${doc.data()['productId']}',
          change: _change(doc.data()),
          confirmedSupplierPaidPaise: linked ? paid : null,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _printAll(
    List<HistoryRecord> docs,
  ) async {
    final g = Generator(
      ThermalReceiptPrinter.paperSize,
      await CapabilityProfile.load(),
    );
    final sum = docs.fold<double>(0, (v, doc) => v + _total(doc.data()));
    final bytes = <int>[];
    bytes.addAll(
      g.text('INVENTORYPRO', styles: ThermalReceiptPrinter.centerBoldStyle),
    );
    bytes.addAll(
      g.text(
        '$reportName summary',
        styles: ThermalReceiptPrinter.centerStyle,
      ),
    );
    bytes.addAll(
      g.text(
        '${_date(from)} - ${_date(to)}',
        styles: ThermalReceiptPrinter.centerStyle,
      ),
    );
    bytes.addAll(g.hr());
    final byDate =
        <DateTime, List<HistoryRecord>>{};
    for (final doc in docs) {
      final value = _when(doc.data()) ?? DateTime.now();
      final day = DateTime(value.year, value.month, value.day);
      byDate.putIfAbsent(day, () => []).add(doc);
    }
    final dates = byDate.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final day in dates) {
      final transactions = byDate[day]!;
      bytes.addAll(g.hr());
      bytes.addAll(
        await ThermalReceiptPrinter.receiptText(
          g,
          _date(day),
          styles: ThermalReceiptPrinter.boldStyle,
        ),
      );
      bytes.addAll(
        g.row([
          PosColumn(
            text: 'Product',
            width: 6,
            styles: ThermalReceiptPrinter.boldStyle,
          ),
          PosColumn(
            text: 'Qty x Rate = Total',
            width: 6,
            styles: ThermalReceiptPrinter.rightBoldStyle,
          ),
        ]),
      );
      for (var index = 0; index < transactions.length; index++) {
        final d = transactions[index].data();
        final title = '${index + 1}. ${_short(_productName(d), 18)}';
        final amount =
            '${_qty(d)} x ${_price(d).toStringAsFixed(2)} = ${_total(d).toStringAsFixed(2)}';
        bytes.addAll(
          await ThermalReceiptPrinter.receiptItemRow(
            g,
            name: title,
            amount: amount,
          ),
        );
      }
      if (tab == 0) {
        final paid = transactions.fold<int>(0, (runningTotal, doc) => runningTotal + _paidPaise(doc.data()));
        final due = transactions.fold<int>(0, (runningTotal, doc) => runningTotal + _duePaise(doc.data()));
        bytes.addAll(g.text('Paid: ${_money(paid)} Pending: ${_money(due)}'));
      }
      final dailyTotal = transactions.fold<double>(
        0,
        (total, doc) => total + _total(doc.data()),
      );
      bytes.addAll(
        g.text(
          'Date total: Rs ${dailyTotal.toStringAsFixed(2)}',
          styles: ThermalReceiptPrinter.rightStyle,
        ),
      );
    }
    bytes.addAll(g.hr());
    bytes.addAll(
      g.text(
        'TOTAL: Rs ${sum.toStringAsFixed(2)}',
        styles: ThermalReceiptPrinter.rightBoldStyle,
      ),
    );
    bytes.addAll(g.feed(3));
    bytes.addAll([0x1D, 0x56, 0x01]);
    if (mounted) await ThermalReceiptPrinter.print(context, bytes);
  }

  List<List<dynamic>> _rows(
    List<HistoryRecord> docs,
  ) => [
    [
      'Date',
      'Time',
      'Type',
      'Product',
      'Quantity',
      'Unit cost',
      'Total',
      if (tab == 0) ...['Initial paid', 'Later payments', 'Total paid', 'Pending', 'Payment status'],
      'Supplier',
      'City/Village',
      'Note',
    ],
    ...docs.map((doc) {
      final d = doc.data();
      final when = _when(d);
      return [
        when == null ? '' : _date(when),
        _time(d),
        _movementLabel(d),
        '${d['productName'] ?? ''}',
        _qty(d),
        _price(d),
        _total(d),
        if (tab == 0) ...[_initialPaise(d) / 100, (_paidPaise(d) - _initialPaise(d)) / 100, _paidPaise(d) / 100, _duePaise(d) / 100, ['All', 'Paid', 'Partial', 'Unpaid'][_status(d)]],
        '${d['party'] ?? ''}',
        '${d['city'] ?? ''}',
        '${d['note'] ?? ''}',
      ];
    }),
  ];

  Future<void> _share(List<int> bytes, String fileName, String mimeType) =>
      SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(Uint8List.fromList(bytes), mimeType: mimeType),
          ],
          fileNameOverrides: [fileName],
        ),
      );

  Future<void> _exportCsv(
    List<HistoryRecord> docs,
  ) => _share(
    utf8.encode(csv.encode(_rows(docs))),
    'purchase_history.csv',
    'text/csv',
  );

  Future<void> _exportExcel(
    List<HistoryRecord> docs,
  ) async {
    final book = xlsx.Excel.createExcel();
    final sheet = book['Purchase history'];
    for (final row in _rows(docs)) {
      sheet.appendRow(
        row
            .map(
              (v) => v is int
                  ? xlsx.IntCellValue(v)
                  : v is double
                  ? xlsx.DoubleCellValue(v)
                  : xlsx.TextCellValue('$v'),
            )
            .toList(),
      );
    }
    final bytes = book.encode();
    if (bytes == null) throw StateError('Could not create Excel file');
    await _share(
      bytes,
      'purchase_history.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  Future<void> _exportPdf(
    List<HistoryRecord> docs,
  ) async {
    final pdf = pw.Document();
    final rows = _rows(docs);
    pdf.addPage(
      pw.MultiPage(
        pageFormat: tab == 0 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        build: (_) => [
          pw.Text(
            '$reportName history: ${_date(from)} to ${_date(to)}',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: rows.first.map((e) => '$e').toList(),
            data: rows.skip(1).toList(),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 9,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
          ),
        ],
      ),
    );
    await _share(await pdf.save(), 'purchase_history.pdf', 'application/pdf');
  }

  void _export(List<HistoryRecord> docs) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('Export PDF'),
              onTap: () async {
                Navigator.pop(sheet);
                await _exportPdf(docs);
              },
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined),
              title: const Text('Export Excel'),
              onTap: () async {
                Navigator.pop(sheet);
                await _exportExcel(docs);
              },
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Export CSV'),
              onTap: () async {
                Navigator.pop(sheet);
                await _exportCsv(docs);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _movementRow(HistoryRecord doc, int index) {
    final data = doc.data();
    final open = expandedId == doc.id;
    final code = _isExpense(data) ? 'E' : _isPurchase(data) ? 'B' : 'L';
    final qty = _qty(data);
    final price = _price(data);
    final total = _total(data);
    final purchase = _isPurchase(data);
    final linked = purchase && data['supplierInitialPaidPaise'] != null;
    final pending = purchase && _duePaise(data) > 0;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = code == 'B' ? Colors.green : code == 'S' ? Colors.blue : code == 'E' ? Colors.red : Colors.deepOrange;
    final color = dark ? base.shade200 : base.shade900;
    final content = Container(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(10), border: Border(left: BorderSide(color: color, width: 4))),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      child: Row(children: [
        Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: scheme.secondaryContainer, shape: BoxShape.circle), child: Text('$index', style: TextStyle(color: scheme.onSecondaryContainer, fontWeight: FontWeight.bold))),
        const SizedBox(width: 8),
        Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_productName(data), style: const TextStyle(fontWeight: FontWeight.w700)),
          if (_isExpense(data)) Text(data['expensePaidByDriver'] == true ? 'Paid by Driver' : 'Paid by Admin', style: Theme.of(context).textTheme.bodySmall) else Text('$qty × ${price.toStringAsFixed(2)}', style: Theme.of(context).textTheme.bodySmall),
          if (purchase) Text(_statuses[_status(data)], style: TextStyle(color: pending ? scheme.error : color, fontSize: 11)),
        ])),
        const SizedBox(width: 6),
        if (!purchase) Tooltip(message: code == 'B' ? 'Buy' : code == 'S' ? 'Sale' : code == 'E' ? 'Expense' : 'Loss', child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5), decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(7)), child: Text(code, style: TextStyle(color: color, fontWeight: FontWeight.bold)))),
        const SizedBox(width: 8),
        Flexible(flex: 3, child: Align(alignment: Alignment.centerRight, child: Text(_format(total), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w800)))),
        const SizedBox(width: 4),
        Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: scheme.onSurfaceVariant),
      ]),
    );
    return Column(key: ValueKey(doc.id), children: [
      GestureDetector(onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -30) setState(() => expandedId = doc.id);
        if (velocity > 30 && open) setState(() => expandedId = null);
      }, child: InkWell(onTap: () => setState(() => expandedId = open ? null : doc.id), child: content)),
      if (pending) ...[
        _paymentSummary([doc]),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: LinearProgressIndicator(value: (_paidPaise(data) / (total * 100)).clamp(0.0, 1.0).toDouble(), color: Colors.green, backgroundColor: scheme.errorContainer, borderRadius: BorderRadius.circular(5))),
      ],
      if (linked) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Align(alignment: Alignment.centerLeft, child: Text('${data['party']} · ${data['city']}'))),
      if (linked && open) TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: Text(_text('Supplier Debt', 'வழங்குநர் கடன்'))), body: SupplierDebtPage(purchaseId: doc.id, controller: widget.controller)))), icon: const Icon(Icons.account_balance_wallet_outlined), label: Text(_text('Payment', 'பணம் செலுத்து'))),
      if (open && linked) ExpansionTile(title: Text(_text('Payment history', 'பணம் செலுத்திய வரலாறு')), dense: true, children: [
        ListTile(dense: true, title: Text(_text('Initial payment', 'முதல் செலுத்துதல்')), trailing: Text(_money(_initialPaise(data)))),
        ListTile(dense: true, title: Text(_text('Later payments', 'பின்னர் செலுத்தியது')), trailing: Text(_money(_paidPaise(data) - _initialPaise(data)))),
        if (data['supplierPayments'] is List) for (final payment in (data['supplierPayments'] as List).whereType<Map>()) ListTile(dense: true, title: Text(payment['date'] is Timestamp ? _date((payment['date'] as Timestamp).toDate()) : 'Unknown date'), subtitle: Text('${payment['paidFrom'] ?? 'Source not recorded'}'), trailing: Text(_money((payment['paise'] as num?)?.round() ?? 0))),
      ]),
      if (open || _isExpense(data)) Wrap(alignment: WrapAlignment.end, children: [
        TextButton.icon(onPressed: () { setState(() => expandedId = null); _editMovement(doc); }, icon: const Icon(Icons.edit_outlined), label: Text(_text('Edit', 'திருத்து'))),
        TextButton.icon(style: TextButton.styleFrom(foregroundColor: scheme.error), onPressed: () { setState(() => expandedId = null); _deleteMovement(doc); }, icon: const Icon(Icons.delete_outline), label: Text(_text('Delete', 'நீக்கு'))),
      ]),
    ]);
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<List<HistoryRecord>>(
    stream: records,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('History unavailable. Check synchronization.'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final docs =
          (snapshot.data ?? []).where((doc) {
            final d = doc.data();
            final search =
                '${d['productName'] ?? ''} ${d['party'] ?? ''} ${d['city'] ?? ''} ${d['note'] ?? ''}'
                    .toLowerCase();
            return _matchesTab(d) &&
                (tab != 0 || paymentFilter == 0 || _status(d) == paymentFilter) &&
                search.contains(query.toLowerCase());
          }).toList()..sort(
            (a, b) => (_when(b.data()) ?? DateTime(0)).compareTo(
              _when(a.data()) ?? DateTime(0),
            ),
          );
      final sum = docs.fold<double>(0, (v, doc) => v + _total(doc.data()));
      final byDate =
          <DateTime, List<HistoryRecord>>{};
      for (final doc in docs) {
        final value = _when(doc.data()) ?? DateTime.now();
        final day = DateTime(value.year, value.month, value.day);
        byDate.putIfAbsent(day, () => []).add(doc);
      }
      final days = byDate.keys.toList()..sort((a,b) => b.compareTo(a));
      return ResponsivePage(
        horizontalPaddingFactor: .015,
        children: [
          Text(
            _text('Purchase history', 'கொள்முதல் வரலாறு'),
            style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < tabLabels.length; i++)
              ChoiceChip(label: Text(tabLabels[i]), selected: tab == i, onSelected: (_) => setState(() { tab = i; expandedId = null; query = ''; searchController.clear(); })),
          ]),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pick(true),
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('${_text('From', 'முதல்')} ${_date(from)}'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pick(false),
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('${_text('To', 'வரை')} ${_date(to)}'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: docs.isEmpty ? null : () => _export(docs),
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(_text('Export', 'ஏற்றுமதி')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: docs.isEmpty ? null : () => _printAll(docs),
                  icon: const Icon(Icons.print_outlined),
                  label: Text(_text('Print', 'அச்சிடு')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: searchController,
            onChanged: (v) => setState(() { query = v; expandedId = null; }),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: _text(
                'Search product, supplier or note',
                'பொருள், வழங்குநர் அல்லது குறிப்பைத் தேடவும்',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          if (tab == 0) Wrap(spacing: 6, children: [for (var i = 0; i < _statuses.length; i++) ChoiceChip(label: Text(_statuses[i]), selected: paymentFilter == i, onSelected: (_) => setState(() { paymentFilter = i; expandedId = null; }))]),
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tab == 0 ? _text('Total purchases', 'மொத்த கொள்முதல்') : tab == 1 ? _text('Total loss', 'மொத்த இழப்பு') : _text('Total expenses', 'மொத்த செலவு'))),
              Text('${docs.length} ${_text('records', 'பதிவுகள்')}'),
              if (tab == 0) Tooltip(message: _text('Current purchase balances, not cash paid during selected dates.', 'தற்போதைய கொள்முதல் நிலுவை'), child: const Icon(Icons.info_outline, size: 18)),
            ]),
            Text(_format(sum), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            if (tab == 0) ...[
              const Divider(),
              _paymentSummary(docs),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: sum > 0 ? (docs.fold<int>(0, (v, doc) => v + _paidPaise(doc.data())) / (sum * 100)).clamp(0.0, 1.0).toDouble() : 0, color: Colors.green, backgroundColor: Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(5)),
            ],
          ]))),
          const SizedBox(height: 10),
          if (snapshot.hasError)
            Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(
                  _text(
                    'Unable to load purchase history.',
                    'கொள்முதல் வரலாற்றை ஏற்ற முடியவில்லை.',
                  ),
                ),
              ),
            ),
          if (!snapshot.hasData)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(30),
                child: CircularProgressIndicator(),
              ),
            ),
          if (snapshot.hasData && docs.isEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(
                  _text(
                    'No matching transactions in this date range',
                    'இந்த தேதி வரம்பில் பதிவுகள் இல்லை',
                  ),
                ),
                subtitle: Text(
                  _text(
                    'Change the dates or record a stock movement from the Purchase tab.',
                    'தேதிகளை மாற்றவும் அல்லது கொள்முதல் பக்கத்தில் இருப்பு நகர்வைப் பதிவு செய்யவும்.',
                  ),
                ),
              ),
            ),
          ...days.map((day) {
            final entries = byDate[day] ?? [];
            final businessTotal = entries.fold<double>(0, (totalValue, doc) => totalValue + _total(doc.data()));
            final dailyTotal = businessTotal;
            final due = entries.fold<int>(0, (v, doc) => v + _duePaise(doc.data()));
            return Card(
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                key: PageStorageKey('purchase-history-$tab-${day.toIso8601String()}'),
                initiallyExpanded: false,
                onExpansionChanged: (isExpanded) {
                  if (expandedId != null && (isExpanded || entries.any((doc) => doc.id == expandedId))) {
                    setState(() => expandedId = null);
                  }
                },
                title: Text(_date(day), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Wrap(spacing: 8, children: [Text('${entries.length} ${_text('transactions', 'பதிவுகள்')}'), if (tab == 0) Text(due <= 0 ? _text('Fully paid', 'முழுவதும் செலுத்தியது') : '${_text('Due', 'நிலுவை')} ${_money(due)}', style: TextStyle(color: due <= 0 ? (Theme.of(context).brightness == Brightness.dark ? Colors.green.shade200 : Colors.green.shade900) : Theme.of(context).colorScheme.error))]),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_format(dailyTotal), style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    const Icon(Icons.expand_more),
                  ],
                ),
                children: [
                  for (var index = 0; index < entries.length; index++)
                    _movementRow(entries[index], index + 1),
                ],
              ),
            );
          }),
        ],
      );
    },
  );
}


