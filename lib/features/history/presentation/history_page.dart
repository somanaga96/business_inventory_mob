import '../../../app_exports.dart';

/// One place to review every stock and sales movement.
class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.controller,
    required this.language,
    required this.products,
  });

  final InventoryController controller;
  final ProductNameLanguage language;
  final List<Product> products;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  DateTime from = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime to = DateTime.now();
  Set<String> filters = {};
  static const stockTypes = ['Purchases', 'Orders', 'Loss', 'Damage', 'Stolen', 'Adjustments', 'Returns'];
  static const financialTypes = ['Expenses', 'Add cash', 'Withdraw cash', 'Cash given to driver', 'Cash received from driver'];
  String get filter => filters.isEmpty ? 'All transactions' : filters.join(', ');

  Future<void> _selectTypes() async {
    final draft = {...filters};
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refresh) => FractionallySizedBox(
          heightFactor: .85,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Row(children: [
                const Expanded(child: Text('Transaction types', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                TextButton(onPressed: () => refresh(draft.clear), child: const Text('Clear')),
                IconButton(tooltip: 'Cancel', onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close)),
              ]),
              Expanded(child: ListView(children: [
                CheckboxListTile(title: const Text('All transactions'), value: draft.isEmpty, onChanged: (_) => refresh(draft.clear)),
                for (final group in [('Stock transactions', stockTypes), ('Financial transactions', financialTypes)]) ...[
                  const Divider(),
                  Row(children: [
                    Expanded(child: Text(group.$1)),
                    TextButton(
                      onPressed: () => refresh(() {
                        if (group.$2.every(draft.contains)) {
                          draft.removeAll(group.$2);
                        } else {
                          draft.addAll(group.$2);
                        }
                      }),
                      child: Text(group.$2.every(draft.contains) ? 'Deselect all' : 'Select all'),
                    ),
                  ]),
                  for (final type in group.$2)
                    CheckboxListTile(title: Text(type), value: draft.contains(type), onChanged: (checked) => refresh(() {
                      if (checked == true) { draft.add(type); } else { draft.remove(type); }
                    })),
                ],
              ])),
              SafeArea(top: false, child: SizedBox(width: double.infinity, child: FilledButton(
                onPressed: () => Navigator.pop(sheetContext, draft),
                child: Text(draft.isEmpty ? 'Apply all transactions' : 'Apply filters (${draft.length})'),
              ))),
            ]),
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() => filters = result);
  }
  final search = TextEditingController();
  bool filtersOpen = true;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool get _isTamil => widget.language == ProductNameLanguage.tamil;
  String _text(String english, String tamil) => _isTamil ? tamil : english;
  bool _transfer(Map<String, dynamic> data) =>
      data['at'] is Timestamp && data['amount'] is num &&
      (data['kind'] == 'handover' || data['kind'] == null) &&
      data['type'] == null && data['recordType'] == null;
  bool _cash(Map<String, dynamic> data) => _transfer(data) || ['Add cash', 'Withdraw cash'].contains(data['kind']);
  DateTime? _cashFrom, _cashTo;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _cashEntries, _transferEntries;

  void _ensureCashStreams() {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    if (_cashFrom == start && _cashTo == end) return;
    _cashFrom = start;
    _cashTo = end;
    Stream<QuerySnapshot<Map<String, dynamic>>> range(String book, String collection) =>
        FirebaseFirestore.instance.collection('cashBook').doc(book).collection(collection)
            .where('at', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
            .where('at', isLessThan: Timestamp.fromDate(end))
            .snapshots(includeMetadataChanges: true);
    _cashEntries = range('main', 'entries');
    _transferEntries = range('driver', 'transfers');
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> get cashEntries {
    _ensureCashStreams();
    return _cashEntries!;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> get transferEntries {
    _ensureCashStreams();
    return _transferEntries!;
  }

  String _productName(Map<String, dynamic> data) {
    if (_transfer(data)) return _label(data);
    if (_cash(data)) return '${data['reason'] ?? data['kind']}';
    final productId = data['productId']?.toString();
    for (final product in widget.products) {
      if (product.id == productId) return product.nameFor(widget.language);
    }
    return '${data['productName'] ?? 'Product'}';
  }

  DateTime? _when(Map<String, dynamic> data) {
    final value = _cash(data) ? data['at'] : data['transactionDate'] ?? data['createdAt'];
    return value is Timestamp ? value.toDate() : null;
  }

  String _type(Map<String, dynamic> data) =>
      _transfer(data) ? ((data['amount'] as num) < 0 ? 'cash received from driver' : 'cash given to driver') : '${data['kind'] ?? data['type'] ?? data['recordType'] ?? ''}'.trim().toLowerCase();

  String _label(Map<String, dynamic> data) {
    switch (_type(data)) {
      case 'cash given to driver': return 'Cash given to driver';
      case 'cash received from driver': return 'Cash received from driver';
      case 'add cash': return 'Add cash';
      case 'withdraw cash': return 'Withdraw cash';
      case 'expense': return 'Expense';
      case 'return': return 'Stock return';
      case 'purchase':
        return 'Purchase';
      case 'sale':
        return 'Order';
      case 'damage':
        return 'Damage';
      case 'stolen':
        return 'Stolen';
      case 'adjustment':
        return 'Adjustment';
      default:
        return 'Stock movement';
    }
  }

  bool _matches(Map<String, dynamic> data) => filters.isEmpty || filters.any((type) => _matchesType(data, type));

  bool _matchesType(Map<String, dynamic> data, String type) => switch (type) {
    'Cash given to driver' => _type(data) == 'cash given to driver',
    'Cash received from driver' => _type(data) == 'cash received from driver',
    'Add cash' => _type(data) == 'add cash',
    'Withdraw cash' => _type(data) == 'withdraw cash',
    'Expenses' => _type(data) == 'expense',
    'Returns' => _type(data) == 'return',
    'Loss' => _movementCode(data) == 'L',
    'Purchases' => _type(data) == 'purchase',
    'Orders' => _type(data) == 'sale',
    'Damage' => _type(data) == 'damage',
    'Stolen' => _type(data) == 'stolen',
    'Adjustments' => _type(data) == 'adjustment',
    _ => true,
  };

  String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';

  /// Compact movement labels: Buy, Sell, and Loss.
  String _movementCode(Map<String, dynamic> data) => switch (_type(data)) {
    'cash given to driver' => 'G',
    'cash received from driver' => 'H',
    'add cash' => 'A',
    'withdraw cash' => 'W',
    'expense' => 'E',
    'return' => 'R',
    'purchase' => 'B',
    'sale' => 'S',
    'adjustment' => 'J',
    'damage' || 'stolen' => 'L',
    _ => 'O',
  };

  Future<void> _pickDate(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isFrom ? from : to,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        from = picked.isAfter(to) ? to : picked;
      } else {
        to = picked.isBefore(from) ? from : picked;
      }
    });
  }

  double _price(Map<String, dynamic> data) =>
      _cash(data) ? ((data['amount'] as num?) ?? 0).abs() / 100 : ((data['unitPrice'] ?? data['buyPrice']) as num?)?.toDouble() ?? 0;

  int _quantity(Map<String, dynamic> data) =>
      _cash(data) ? 1 : (data['quantity'] as num?)?.toInt() ?? 0;

  Future<void> _export(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> entries,
  ) async {
    final rows = <List<dynamic>>[
      ['Date', 'Type', 'Product', 'Quantity', 'Unit value', 'Total', 'Party', 'City/Village', 'Note'],
      ...entries.map((doc) {
        final data = doc.data();
        final quantity = _quantity(data);
        final price = _price(data);
        final date = _when(data);
        return [
          date == null ? '' : _date(date),
          _label(data),
          _productName(data),
          quantity,
          price,
          quantity * price,
          '${data['party'] ?? ''}',
          '${data['city'] ?? ''}',
          _transfer(data) ? 'Internal transfer; overall cash unchanged' : _cash(data) ? (data['driverSource'] == true ? 'Driver cash' : 'Overall business cash') : '${data['note'] ?? ''}',
        ];
      }),
    ];
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(Uint8List.fromList(utf8.encode(csv.encode(rows))), mimeType: 'text/csv')],
        fileNameOverrides: ['inventory_history.csv'],
      ),
    );
  }

  Future<void> _print(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> entries,
  ) async {
    final generator = Generator(
      ThermalReceiptPrinter.paperSize,
      await CapabilityProfile.load(),
    );
    final bytes = <int>[];
    var purchaseTotal = 0.0;
    var orderTotal = 0.0;
    var lossTotal = 0.0;
    bytes.addAll(generator.text('INVENTORYPRO', styles: ThermalReceiptPrinter.centerBoldStyle));
    bytes.addAll(generator.text('HISTORY REPORT', styles: ThermalReceiptPrinter.centerStyle));
    bytes.addAll(generator.row([
      PosColumn(
        text: 'FROM ${_date(from)}',
        width: 6,
        styles: ThermalReceiptPrinter.normalStyle,
      ),
      PosColumn(
        text: 'TO ${_date(to)}',
        width: 6,
        styles: ThermalReceiptPrinter.rightStyle,
      ),
    ]));
    bytes.addAll(generator.text('CATEGORY: $filter', styles: ThermalReceiptPrinter.centerStyle));
    final sortedEntries = List<QueryDocumentSnapshot<Map<String, dynamic>>>.from(entries)
      ..sort((a, b) => (_when(b.data()) ?? DateTime(0)).compareTo(_when(a.data()) ?? DateTime(0)));
    DateTime? printedDay;
    for (final doc in sortedEntries) {
      final data = doc.data();
      final quantity = _quantity(data);
      final price = _price(data);
      final total = quantity * price;
      final date = _when(data) ?? DateTime.now();
      final day = DateTime(date.year, date.month, date.day);
      if (printedDay != day) {
        printedDay = day;
        bytes.addAll(generator.hr());
        bytes.addAll(generator.text(_date(day), styles: ThermalReceiptPrinter.boldStyle));
        bytes.addAll(generator.row([
          PosColumn(text: 'B/S/L | PRODUCT', width: 6, styles: ThermalReceiptPrinter.boldStyle),
          PosColumn(text: 'QTY x PRICE = AMOUNT', width: 6, styles: ThermalReceiptPrinter.rightStyle),
        ]));
      }
      switch (_type(data)) {
        case 'purchase':
          purchaseTotal += total;
          break;
        case 'sale':
          orderTotal += total;
          break;
        case 'damage':
        case 'stolen':
          lossTotal += total;
          break;
      }
      bytes.addAll(await ThermalReceiptPrinter.receiptItemRow(
        generator,
        name: '${_movementCode(data)} | ${_productName(data)}',
        amount: '$quantity × ${price.toStringAsFixed(2)} = ${total.toStringAsFixed(2)}',
      ));
    }
    bytes.addAll(generator.hr());
    bytes.addAll(generator.row([
      PosColumn(
        text: 'ENTRIES: ${entries.length}',
        width: 5,
        styles: ThermalReceiptPrinter.boldStyle,
      ),
      PosColumn(
        text: purchaseTotal > 0 ? 'BUY ${purchaseTotal.toStringAsFixed(2)}' : '',
        width: 7,
        styles: ThermalReceiptPrinter.rightStyle,
      ),
    ]));
    final stockOutTotal = orderTotal + lossTotal;
    if (stockOutTotal > 0) {
      bytes.addAll(generator.text('SELL/LOSS ${stockOutTotal.toStringAsFixed(2)}', styles: ThermalReceiptPrinter.rightStyle));
    }
    bytes.addAll(generator.hr());
    bytes.addAll(generator.feed(3));
    bytes.addAll([0x1D, 0x56, 0x01]);
    if (mounted) await ThermalReceiptPrinter.print(context, bytes);
  }

  Future<void> _printWithFeedback(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> entries,
  ) async {
    try {
      await _print(entries);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not prepare the history print: $error')),
      );
    }
  }

  double _sum(List<QueryDocumentSnapshot<Map<String, dynamic>>> entries, String code) =>
      entries.where((doc) => _movementCode(doc.data()) == code).fold<double>(0, (total, doc) => total + _quantity(doc.data()) * _price(doc.data()));

  Widget _metric(String label, double value, Color color) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [Text(label), Text(value.toStringAsFixed(2), style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color))],
  );

  String _category(Map<String, dynamic> data) {
    final type = _type(data);
    return const ['sale', 'purchase', 'expense', 'add cash', 'withdraw cash', 'cash given to driver', 'cash received from driver', 'damage', 'stolen', 'adjustment', 'return'].contains(type) ? type : 'other';
  }

  String _categoryTitle(String type) => switch (type) {
    'sale' => 'Sales',
    'purchase' => 'Purchases',
    'expense' => 'Expenses',
    'cash given to driver' => 'Cash given to driver',
    'cash received from driver' => 'Cash received from driver',
    'add cash' => 'Cash added',
    'withdraw cash' => 'Cash withdrawn',
    'damage' => 'Damage',
    'stolen' => 'Stolen',
    'adjustment' => 'Stock adjustments',
    'return' => 'Stock returns',
    _ => 'Other records',
  };

  Widget _historyRow(Map<String, dynamic> data, int index) {
    if (_transfer(data)) {
      return ListTile(title: Text(_label(data)), subtitle: const Text('Internal transfer · Overall cash unchanged'), trailing: Text('Rs ${_price(data).toStringAsFixed(2)}'));
    }
    if (_cash(data)) {
      final added = _type(data) == 'add cash';
      return ListTile(title: Text(_label(data)), subtitle: Text('${_productName(data)} · ${data['driverSource'] == true ? 'Driver cash' : 'Overall business cash'}'), trailing: Text('${added ? '+' : '-'} Rs ${_price(data).toStringAsFixed(2)}', style: TextStyle(color: added ? Colors.green : Theme.of(context).colorScheme.error)));
    }
    final code = _type(data) == 'expense' ? 'E' : _movementCode(data);
    final qty = _quantity(data);
    final price = _price(data);
    final total = qty * price;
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
    return content;
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: widget.controller.transactionsForRange(from, to),
    builder: (context, snapshot) {
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(stream: cashEntries, builder: (context, cash) {
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(stream: transferEntries, builder: (context, transfers) {
      final entries = [...?snapshot.data?.docs, ...[...?cash.data?.docs, ...?transfers.data?.docs].where((doc) {
        final at = _when(doc.data());
        return _cash(doc.data()) && at != null && !at.isBefore(DateTime(from.year, from.month, from.day)) && at.isBefore(DateTime(to.year, to.month, to.day + 1));
      })]
          .where((doc) => _matches(doc.data()) && '${_productName(doc.data())} ${doc.data()['party'] ?? ''} ${doc.data()['note'] ?? ''}'.toLowerCase().contains(search.text.trim().toLowerCase()))
          .toList()
        ..sort((a, b) => (_when(b.data()) ?? DateTime(0)).compareTo(_when(a.data()) ?? DateTime(0)));
      final byDate = <DateTime, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
      for (final entry in entries) {
        final value = _when(entry.data()) ?? DateTime.now();
        final day = DateTime(value.year, value.month, value.day);
        byDate.putIfAbsent(day, () => []).add(entry);
      }
      return ResponsivePage(
        horizontalPaddingFactor: .015,
        children: [
          Text(_text('History', 'வரலாறு'), style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Stock and financial transactions'),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(children: [
                    const Icon(Icons.filter_list),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_text('Filters', 'வடிகட்டிகள்'), style: const TextStyle(fontWeight: FontWeight.bold))),
                    TextButton(onPressed: () => setState(() {
                      final now = DateTime.now();
                      from = DateTime(now.year, now.month, 1);
                      to = now;
                      filters.clear();
                      search.clear();
                    }), child: Text(_text('Reset', 'மீட்டமை'))),
                    IconButton(tooltip: 'Toggle filters', onPressed: () => setState(() => filtersOpen = !filtersOpen), icon: Icon(filtersOpen ? Icons.expand_less : Icons.expand_more)),
                  ]),
                  if (filtersOpen) ...[
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(onPressed: () => _pickDate(true), icon: const Icon(Icons.calendar_today_outlined), label: Text('${_text('From', 'முதல்')} ${_date(from)}')),
                      OutlinedButton.icon(onPressed: () => _pickDate(false), icon: const Icon(Icons.calendar_today_outlined), label: Text('${_text('To', 'வரை')} ${_date(to)}')),
                    ]),
                    const SizedBox(height: 10),
                    TextField(controller: search, onChanged: (_) => setState(() {}), decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: _text('Search product or reason', 'பொருள் அல்லது காரணம் தேடுக'), border: const OutlineInputBorder())),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _selectTypes,
                      child: Row(children: [
                        Expanded(child: Text(filters.isEmpty ? 'All transactions' : '${filters.length} types selected')),
                        const Icon(Icons.expand_more),
                      ]),
                    ),
                    if (filters.isNotEmpty)
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        for (final type in filters)
                          InputChip(label: Text(type), onDeleted: () => setState(() => filters.remove(type))),
                      ]),
                  ] else
                    Text('${_date(from)} – ${_date(to)} · $filter${search.text.isEmpty ? '' : ' · ${search.text}'}'),
                ],
              ),
            ),
          ),
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_text('Summary', 'சுருக்கம்'), style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              LayoutBuilder(builder: (context, constraints) {
                final metrics = <Widget>[
                  for (final item in [
                    ('Purchases', 'Purchase', 'B', const Color(0xFF8B80EF)),
                    ('Orders', 'Sales', 'S', Colors.green),
                    ('Expenses', 'Expenses', 'E', Colors.red),
                    ('Add cash', 'Cash added', 'A', Colors.green),
                    ('Withdraw cash', 'Cash withdrawn', 'W', Colors.red),
                    ('Cash given to driver', 'Cash given to driver', 'G', Colors.blue),
                    ('Cash received from driver', 'Cash received from driver', 'H', Colors.blue),
                    ('Loss', 'Loss', 'L', Colors.deepOrange),
                    ('Adjustments', 'Adjustments', 'J', Colors.orange),
                    ('Returns', 'Returns', 'R', Colors.blue),
                  ])
                    if (filters.isEmpty || filters.contains(item.$1) ||
                        (item.$1 == 'Loss' && (filters.contains('Damage') || filters.contains('Stolen'))))
                      _metric(item.$2, _sum(entries, item.$3), item.$4),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_text('Transactions', 'பதிவுகள்')),
                    Text('${entries.length}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  ]),
                ];
                return Wrap(spacing: 12, runSpacing: 12, children: [
                  for (final metric in metrics)
                    SizedBox(width: (constraints.maxWidth - 12) / 2, child: metric),
                ]);
              }),
            ],
          ))),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: entries.isEmpty ? null : () => _export(entries),
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(_text('Export', 'ஏற்றுமதி')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: entries.isEmpty ? null : () => _printWithFeedback(entries),
                  icon: const Icon(Icons.print_outlined),
                  label: Text(_text('Print', 'அச்சிடு')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (transfers.hasError) const Text('Unable to load cash transfers.'),
          if (transfers.data?.metadata.isFromCache == true) const Text('Cash transfers may be offline.'),
          if (cash.hasError) const Text('Unable to load cash adjustments.'),
          if (cash.data?.metadata.isFromCache == true) const Text('Cash adjustments may be offline.'),
          if (!snapshot.hasData || !cash.hasData || !transfers.hasData) const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
          if (snapshot.hasError) Card(child: ListTile(leading: const Icon(Icons.error_outline), title: Text(_text('Unable to load history.', 'வரலாற்றை ஏற்ற முடியவில்லை.')))),
          if (snapshot.hasData && entries.isEmpty) Card(child: ListTile(leading: const Icon(Icons.history_outlined), title: Text(_text('No matching history', 'பொருந்தும் வரலாறு இல்லை')), subtitle: Text(_text('Try a different date range or category.', 'வேறு தேதி வரம்பு அல்லது வகையை முயற்சிக்கவும்.')))),
          ...byDate.entries.map((entry) => Card(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: PageStorageKey('transaction-history-${entry.key.toIso8601String()}'),
              initiallyExpanded: false,
              title: Text(_date(entry.key), style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${entry.value.length} ${_text('records', 'பதிவுகள்')}'),
                Wrap(spacing: 10, runSpacing: 4, children: [
                  for (final category in const ['sale', 'purchase', 'expense', 'add cash', 'withdraw cash', 'cash given to driver', 'cash received from driver', 'damage', 'stolen', 'adjustment', 'return', 'other'])
                    if (entry.value.any((doc) => _category(doc.data()) == category))
                      Text('${_categoryTitle(category)}: ${entry.value.where((doc) => _category(doc.data()) == category).fold<double>(0, (total, doc) => total + _quantity(doc.data()) * _price(doc.data())).toStringAsFixed(2)}'),
                ]),
              ]),
              children: [
                for (final category in const ['sale', 'purchase', 'expense', 'add cash', 'withdraw cash', 'cash given to driver', 'cash received from driver', 'damage', 'stolen', 'adjustment', 'return', 'other'])
                  if (entry.value.any((doc) => _category(doc.data()) == category))
                    ExpansionTile(
                      key: PageStorageKey('history-${entry.key.toIso8601String()}-$category'),
                      title: Text(_categoryTitle(category)),
                      subtitle: Text('${entry.value.where((doc) => _category(doc.data()) == category).length} records'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(entry.value.where((doc) => _category(doc.data()) == category).fold<double>(0, (total, doc) => total + _quantity(doc.data()) * _price(doc.data())).toStringAsFixed(2)),
                        const Icon(Icons.expand_more),
                      ]),
                      children: [
                        for (final (index, doc) in entry.value.where((doc) => _category(doc.data()) == category).indexed)
                          _historyRow(doc.data(), index + 1),
                      ],
                    ),
              ],
            ),
          )),
        ],
      );
      });
      });
    },
  );
}
