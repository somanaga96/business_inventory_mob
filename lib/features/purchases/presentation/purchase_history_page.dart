import '../../../app_exports.dart';

import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class PurchaseHistoryPage extends StatefulWidget {
  const PurchaseHistoryPage({
    super.key,
    required this.controller,
    required this.language,
    required this.products,
  });
  final InventoryController controller;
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
  String cumulativeMode = 'Daily';
  final searchController = TextEditingController();

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<String> get tabLabels => [_text('Purchase', 'கொள்முதல்'), _text('Expenses', 'செலவு'), _text('Stock loss', 'இருப்பு இழப்பு'), _text('Cumulative', 'மொத்தம்')];
  String get reportName => ['Purchase', 'Expenses', 'Stock loss', 'Cumulative'][tab];
  String? expandedId;
  late final _withdrawals = FirebaseFirestore.instance.collection('cashBook').doc('main').collection('entries').snapshots(includeMetadataChanges: true);

  double _withdrawalTotal(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) => docs.fold<double>(0, (value, doc) => value + (doc.data()['amount'] as num) / 100);

  List<Widget> _withdrawalSummary(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, double expenses) => [
    Card(child: Column(children: [
      ListTile(title: Text(_text('Business expenses', 'வணிக செலவுகள்')), trailing: Text(expenses.toStringAsFixed(2))),
      ListTile(title: Text(_text('Own withdrawals', 'சொந்த பயன்பாட்டிற்கு எடுத்த பணம்')), trailing: Text(_withdrawalTotal(docs).toStringAsFixed(2))),
      ListTile(title: Text(_text('Total expenses and withdrawals', 'மொத்த செலவு மற்றும் எடுத்த பணம்')), trailing: Text((expenses + _withdrawalTotal(docs)).toStringAsFixed(2))),
    ])),
  ];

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
  bool _isPurchase(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'purchase';
  bool _isDamage(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'damage';
  bool _isExpense(Map<String, dynamic> d) =>
      '${d['type'] ?? d['recordType'] ?? ''}'.toLowerCase() == 'expense';
  bool _isStolen(Map<String, dynamic> d) => '${d['type'] ?? ''}'.toLowerCase() == 'stolen';
  bool _isSale(Map<String, dynamic> d) => '${d['type'] ?? ''}'.toLowerCase() == 'sale';
  bool _isLoss(Map<String, dynamic> d) => _isDamage(d) || _isStolen(d);
  int _kind(Map<String, dynamic> d) => _isPurchase(d) ? 0 : _isSale(d) ? 1 : _isExpense(d) ? 2 : _isLoss(d) ? 3 : -1;
  bool _matchesTab(Map<String, dynamic> d) => tab == 0 ? _isPurchase(d) : tab == 1 ? _isExpense(d) : tab == 2 ? _isLoss(d) : _kind(d) >= 0;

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
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = doc.data();
    final expense = _isExpense(data);
    final purchase = _isPurchase(data);
    bool byTotal = purchase;
    final totalAmount = TextEditingController(text: _total(data).toStringAsFixed(2));
    final description = TextEditingController(text: _productName(data));
    final quantity = TextEditingController(text: '${_qty(data)}');
    final price = TextEditingController(text: expense ? _total(data).toStringAsFixed(2) : _price(data).toString());
    final party = TextEditingController(text: '${data['party'] ?? ''}');
    final city = TextEditingController(text: '${data['city'] ?? ''}');
    final note = TextEditingController(text: '${data['note'] ?? ''}');
    DateTime date = _when(data) ?? DateTime.now();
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
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(labelText: expense ? 'Amount (Rs)' : 'Buy price'),
                  ),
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
              onPressed: () => Navigator.pop(dialogContext, true),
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
            );
          }
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(error.toString())));
          }
        }
      }
    }
    for (final controller in [description, quantity, price, totalAmount, party, city, note]) {
      controller.dispose();
    }
  }

  Future<void> _deleteMovement(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete movement?'),
        content: Text(
          _isExpense(doc.data()) ? 'Delete ${_productName(doc.data())}? Cash balance will be recalculated; stock is unchanged.' : 'Delete ${_productName(doc.data())}? Stock will be adjusted.',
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
        );
      }
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _printAll(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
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
        <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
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
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) => [
    [
      'Date',
      'Time',
      'Type',
      'Product',
      'Quantity',
      'Unit cost',
      'Total',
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
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) => _share(
    utf8.encode(csv.encode(_rows(docs))),
    'purchase_history.csv',
    'text/csv',
  );

  Future<void> _exportExcel(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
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
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    final pdf = pw.Document();
    final rows = _rows(docs);
    pdf.addPage(
      pw.MultiPage(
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

  void _export(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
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

  Widget _movementRow(QueryDocumentSnapshot<Map<String, dynamic>> doc, int index) {
    final data = doc.data();
    final open = expandedId == doc.id;
    final code = _isExpense(data) ? 'E' : _isPurchase(data) ? 'B' : 'L';
    final qty = _qty(data);
    final price = _price(data);
    final total = _total(data);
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
          Text('$qty × ${price.toStringAsFixed(2)}', style: Theme.of(context).textTheme.bodySmall),
        ])),
        const SizedBox(width: 6),
        Tooltip(message: code == 'B' ? 'Buy' : code == 'S' ? 'Sale' : code == 'E' ? 'Expense' : 'Loss', child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5), decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(7)), child: Text(code, style: TextStyle(color: color, fontWeight: FontWeight.bold)))),
        const SizedBox(width: 8),
        Flexible(flex: 3, child: Align(alignment: Alignment.centerRight, child: Text(total.toStringAsFixed(2), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w800)))),
      ]),
    );
    return Column(key: ValueKey(doc.id), children: [
      GestureDetector(onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -30) setState(() => expandedId = doc.id);
        if (velocity > 30 && open) setState(() => expandedId = null);
      }, child: InkWell(onTap: () => setState(() => expandedId = open ? null : doc.id), child: content)),
      if (open) Wrap(alignment: WrapAlignment.end, children: [
        TextButton.icon(onPressed: () { setState(() => expandedId = null); _editMovement(doc); }, icon: const Icon(Icons.edit_outlined), label: Text(_text('Edit', 'திருத்து'))),
        TextButton.icon(style: TextButton.styleFrom(foregroundColor: scheme.error), onPressed: () { setState(() => expandedId = null); _deleteMovement(doc); }, icon: const Icon(Icons.delete_outline), label: Text(_text('Delete', 'நீக்கு'))),
      ]),
    ]);
  }

  List<double> _totals(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final values = List<double>.filled(4, 0);
    for (final doc in docs) {
      final d = doc.data();
      final kind = _kind(d);
      if (kind >= 0) {
        values[kind] += _total(d);
      }
    }
    return values;
  }

  DateTime _withdrawalDay(QueryDocumentSnapshot<Map<String, dynamic>> doc, {bool monthly = false}) {
    final date = (doc.data()['at'] as Timestamp).toDate();
    return DateTime(date.year, date.month, monthly ? 1 : date.day);
  }

  Widget _withdrawalRow(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    return ListTile(
      leading: const Icon(Icons.account_balance_wallet_outlined, color: Colors.orange),
      title: Text('${data['reason'] ?? 'Withdrawal'}'),
      subtitle: Text(_text('Own withdrawal · Edit in Cash Flow', 'சொந்த செலவு · பணப்புழக்கத்தில் திருத்தவும்')),
      trailing: Text(((data['amount'] as num) / 100).toStringAsFixed(2)),
    );
  }

  List<String> get _metricLabels => [_text('Purchase', 'கொள்முதல்'), _text('Sales', 'விற்பனை'), _text('Expenses', 'செலவு'), _text('Stock loss', 'இருப்பு இழப்பு'), _text('Own withdrawals', 'சொந்த செலவு')];
  List<MaterialColor> get _metricColors => [Colors.blue, Colors.green, Colors.red, Colors.orange, Colors.purple];

  List<Widget> _cumulative(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, List<QueryDocumentSnapshot<Map<String, dynamic>>> withdrawals) {
    final totals = [..._totals(docs), _withdrawalTotal(withdrawals)];
    final groups = <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
    for (final doc in docs) {
      final date = _when(doc.data());
      if (date == null) {
        continue;
      }
      final key = DateTime(date.year, date.month, cumulativeMode == 'Monthly' ? 1 : date.day);
      groups.putIfAbsent(key, () => []).add(doc);
    }
    final withdrawalGroups = <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
    for (final doc in withdrawals) {
      final key = _withdrawalDay(doc, monthly: cumulativeMode == 'Monthly');
      withdrawalGroups.putIfAbsent(key, () => []).add(doc);
    }
    final dates = {...groups.keys, ...withdrawalGroups.keys}.toList()..sort((a, b) => b.compareTo(a));
    List<double> dayTotals(DateTime date) => [..._totals(groups[date] ?? []), _withdrawalTotal(withdrawalGroups[date] ?? [])];
    final maxValue = totals.fold<double>(0, (largest, value) => value > largest ? value : largest);
    final deductionTotal = totals[0] + totals[2] + totals[3] + totals[4];
    return [
      Text(_text('Sales include credit; these totals are not cash flow or profit.', 'விற்பனையில் கடன் விற்பனையும் அடங்கும். இது பண இருப்பு அல்லது லாபம் அல்ல.')),
      for (var i = 0; i < totals.length; i += 2)
        Row(children: [
          for (var j = i; j < i + 2 && j < totals.length; j++)
            Expanded(child: Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_metricLabels[j]),
              Text(totals[j].toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            ])))),
        ]),
      Wrap(spacing: 6, children: [
        for (final mode in ['Daily', 'Monthly', 'Table', 'Bar', 'Pie'])
          ChoiceChip(label: Text(mode), selected: cumulativeMode == mode, onSelected: (_) => setState(() => cumulativeMode = mode)),
      ]),
      if (cumulativeMode == 'Daily' || cumulativeMode == 'Monthly')
        for (final date in dates)
          Card(child: ExpansionTile(key: PageStorageKey('cumulative-$cumulativeMode-$date'), title: Text(cumulativeMode == 'Monthly' ? '${date.month}/${date.year}' : _date(date)), children: [
            for (var i = 0; i < totals.length; i++)
              ListTile(title: Text(_metricLabels[i]), trailing: Text(dayTotals(date)[i].toStringAsFixed(2))),
          ])),
      if (cumulativeMode == 'Table')
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: [
          const DataColumn(label: Text('Date')),
          for (final label in _metricLabels) DataColumn(label: Text(label), numeric: true),
        ], rows: [
          for (final date in dates) DataRow(cells: [
            DataCell(Text(_date(date))),
            for (final value in dayTotals(date)) DataCell(Text(value.toStringAsFixed(2))),
          ]),
          DataRow(cells: [const DataCell(Text('Total')), for (final value in totals) DataCell(Text(value.toStringAsFixed(2)))]),
        ])),
      if (cumulativeMode == 'Bar')
        for (var i = 0; i < totals.length; i++)
          Padding(padding: const EdgeInsets.all(8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_metricLabels[i]}: ${totals[i].toStringAsFixed(2)}'),
            LinearProgressIndicator(value: maxValue > 0 ? (totals[i] / maxValue).clamp(0.0, 1.0).toDouble() : 0, color: _metricColors[i], minHeight: 18),
          ])),
      if (cumulativeMode == 'Pie') ...[
        const Text('Purchase, expenses, stock loss and withdrawals (not cash outflow)'),
        if (deductionTotal > 0)
          SizedBox(height: 180, child: CustomPaint(painter: _HistoryPie([totals[0], totals[2], totals[3], totals[4]], [_metricColors[0], _metricColors[2], _metricColors[3], _metricColors[4]]), child: const SizedBox.expand())),
        for (final i in [0, 2, 3, 4])
          ListTile(leading: Icon(Icons.circle, color: _metricColors[i]), title: Text(_metricLabels[i]), trailing: Text('${deductionTotal > 0 ? (totals[i] / deductionTotal * 100).toStringAsFixed(1) : "0"}%')),
      ],
    ];
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: widget.controller.transactionsForRange(from, to),
    builder: (context, snapshot) {
      final docs =
          (snapshot.data?.docs ?? []).where((doc) {
            final d = doc.data();
            final search =
                '${d['productName'] ?? ''} ${d['party'] ?? ''} ${d['note'] ?? ''}'
                    .toLowerCase();
            return _matchesTab(d) &&
                search.contains(query.toLowerCase());
          }).toList()..sort(
            (a, b) => (_when(b.data()) ?? DateTime(0)).compareTo(
              _when(a.data()) ?? DateTime(0),
            ),
          );
      final sum = docs.fold<double>(0, (v, doc) => v + _total(doc.data()));
      final byDate =
          <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
      for (final doc in docs) {
        final value = _when(doc.data()) ?? DateTime.now();
        final day = DateTime(value.year, value.month, value.day);
        byDate.putIfAbsent(day, () => []).add(doc);
      }
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _withdrawals,
        builder: (context, withdrawalSnapshot) {
          final end = DateTime(to.year, to.month, to.day + 1);
          final start = DateTime(from.year, from.month, from.day);
          final withdrawals = (withdrawalSnapshot.data?.docs ?? []).where((doc) {
            final d = doc.data();
            final at = d['at'];
            final amount = d['amount'];
            return d['kind'] == 'Withdraw cash' && at is Timestamp && amount is num && amount > 0 && !at.toDate().isBefore(start) && at.toDate().isBefore(end) && '${d['reason'] ?? ''}'.toLowerCase().contains(query.toLowerCase());
          }).toList()..sort((a, b) => (b.data()['at'] as Timestamp).compareTo(a.data()['at'] as Timestamp));
          final ownByDate = <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
          if (tab == 1) {
            for (final doc in withdrawals) {
              ownByDate.putIfAbsent(_withdrawalDay(doc), () => []).add(doc);
            }
          }
          final days = {...byDate.keys, ...ownByDate.keys}.toList()..sort((a, b) => b.compareTo(a));
          return ResponsivePage(
        horizontalPaddingFactor: .015,
        children: [
          Text(
            _text('Transaction history', 'பரிவர்த்தனை வரலாறு'),
            style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < tabLabels.length; i++)
              ChoiceChip(label: Text(tabLabels[i]), selected: tab == i, onSelected: (_) => setState(() { tab = i; expandedId = null; query = ''; searchController.clear(); })),
          ]),
          const SizedBox(height: 18),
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
          const SizedBox(height: 14),
          if (tab != 3) TextField(
            controller: searchController,
            onChanged: (v) => setState(() => query = v),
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
          if (tab != 3) Card(
            child: ListTile(
              leading: const Icon(Icons.shopping_bag_outlined, color: primary),
              title: Text(
                _isTamil
                    ? '${docs.length} பதிவுகள்'
                    : '${docs.length} movement ${docs.length == 1 ? 'entry' : 'entries'}',
              ),
              trailing: Text(
                sum.toStringAsFixed(2),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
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
          if (snapshot.hasData && docs.isEmpty && (tab != 1 || withdrawals.isEmpty))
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
          if ((tab == 1 || tab == 3) && snapshot.hasData) ...[
            if (withdrawalSnapshot.hasError || !withdrawalSnapshot.hasData)
              const ListTile(title: Text('Withdrawal totals unavailable or loading.'))
            else ...[
              if (withdrawalSnapshot.data!.metadata.isFromCache)
                const Text('Withdrawal totals may be incomplete (cached data).'),
              ..._withdrawalSummary(withdrawals, _totals(docs)[2]),
            ],
          ],
          if (tab == 3 && snapshot.hasData) ..._cumulative(docs, withdrawals),
          if (tab != 3) ...days.map((day) {
            final entries = byDate[day] ?? [];
            final own = ownByDate[day] ?? [];
            final businessTotal = entries.fold<double>(0, (totalValue, doc) => totalValue + _total(doc.data()));
            final dailyTotal = businessTotal + _withdrawalTotal(own);
            return Card(
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                key: PageStorageKey('purchase-history-$tab-${day.toIso8601String()}'),
                initiallyExpanded: false,
                title: Text(_date(day), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${entries.length + own.length} ${_text('transactions', 'பதிவுகள்')}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(dailyTotal.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    const Icon(Icons.unfold_more),
                  ],
                ),
                children: [
                  for (var index = 0; index < entries.length; index++)
                    _movementRow(entries[index], index + 1),
                  if (tab == 1) ...[
                    ListTile(title: Text(_text('Business expenses', 'வணிக செலவுகள்')), trailing: Text(businessTotal.toStringAsFixed(2))),
                    ListTile(title: Text(_text('Own withdrawals', 'சொந்த செலவு')), trailing: Text(_withdrawalTotal(own).toStringAsFixed(2))),
                    for (final doc in own) _withdrawalRow(doc),
                  ],
                ],
              ),
            );
          }),
        ],
          );
        },
      );
    },
  );
}


class _HistoryPie extends CustomPainter {
  _HistoryPie(this.values, this.colors);
  final List<double> values;
  final List<Color> colors;
  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (value, item) => value + item);
    if (total <= 0) { return; }
    final radius = (size.width < size.height ? size.width : size.height) / 2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: radius);
    double start = -1.5707963267948966;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * 6.283185307179586;
      canvas.drawArc(rect, start, sweep, true, Paint()..color = colors[i]);
      start += sweep;
    }
  }
  @override
  bool shouldRepaint(covariant _HistoryPie oldDelegate) => true;
}
