import '../../../core/storage/sales2_day_cache.dart';
import '../../../core/storage/history_record.dart';
import '../../../core/services/test_live_shadow_sync.dart';
import '../../reports/presentation/driver_ledger_page.dart';
import '../../../app_exports.dart';
import 'daily_collection_summary.dart';

import 'package:excel_plus/excel_plus.dart' as xlsx;
import 'package:pdf/widgets.dart' as pw;

class BillsHistory extends StatefulWidget {
  const BillsHistory({
    super.key,
    required this.controller,
    this.localHistory,
    required this.products,
    required this.language,
    this.todayOnly = false,
    this.readOnly = false,
    this.showDailySummary = false,
  });
  final bool todayOnly;
  final bool readOnly;
  final bool showDailySummary;
  final InventoryController controller;
  final TestLiveShadowSync? localHistory;
  final List<Product> products;
  final ProductNameLanguage language;
  @override
  State<BillsHistory> createState() => _BillsHistoryState();
}

class _BillsHistoryState extends State<BillsHistory> {
  DateTime selectedDate = DateTime.now();
  Timer? _dayTimer;
  DateTime? _historyDate;
  Stream<List<HistoryRecord>>? _history;
  Stream<List<HistoryRecord>> get history {
    if (_history == null || _historyDate != selectedDate) {
      _historyDate = selectedDate;
      _history = widget.localHistory?.historyRecords(selectedDate, selectedDate, descending: true) ?? (widget.todayOnly ? sales2DayCache(widget.controller.transactionsForDate(selectedDate), selectedDate, widget.controller.diagnostics) : widget.controller.transactionsForDate(selectedDate).map((snapshot) => snapshot.docs.map((doc) => HistoryRecord(doc.id, doc.data())).toList()));
    }
    return _history!;
  }
  String paymentFilter = 'All';

  @override
  void initState() {
    super.initState();
    if (widget.todayOnly) {
      _dayTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final now = DateTime.now();
        if (!sameDay(selectedDate, now)) {
          setState(() => selectedDate = now);
        }
      });
    }
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    super.dispose();
  }
  String productName(Map<String, dynamic> data) {
    final productId = data['productId']?.toString();
    for (final product in widget.products) {
      if (product.id == productId) return product.nameFor(widget.language);
    }
    return '${data['productName'] ?? 'Product'}';
  }

  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  String dateLabel(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  void changeSelectedDate(int days) {
    setState(() => selectedDate = selectedDate.add(Duration(days: days)));
  }

  List<List<dynamic>> exportRows(
    Map<String, List<HistoryRecord>> grouped,
  ) {
    final rows = <List<dynamic>>[
      [
        'Bill number',
        'Date',
        'Time',
        'Customer',
        'City/Village',
        'Product',
        'Quantity',
        'MRP',
        'Unit price',
        'Item total',
        'Paid amount (item)',
        'Pending credit (item)',
        'Order status',
      ],
    ];
    for (final entry in grouped.entries) {
      final docs = entry.value;
      final firstData = docs.first.data();
      final customer = '${firstData['party'] ?? ''}'.trim();
      final city = '${firstData['city'] ?? ''}'.trim();
      final rawDate = firstData['transactionDate'] ?? firstData['createdAt'];
      final orderDate = rawDate is Timestamp ? rawDate.toDate() : null;
      for (final doc in docs) {
        final data = doc.data();
        final quantity = (data['quantity'] as num?)?.toDouble() ?? 0;
        final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
        final mrp = (data['mrp'] as num?)?.toDouble() ?? price;
        rows.add([
          entry.key,
          orderDate == null ? '' : dateLabel(orderDate),
          orderDate == null ? '' : _timeLabel(orderDate),
          customer.isEmpty ? 'Not specified' : customer,
          city.isEmpty ? 'Not specified' : city,
          productName(data),
          quantity.toInt(),
          mrp,
          price,
          quantity * price,
          quantity * price - saleDue(data),
          saleDue(data),
          docs.any((d) => saleDue(d.data()) > .005) ? 'CREDIT' : 'PAID',
        ]);
      }
    }
    return rows;
  }

  List<List<dynamic>> billTotalRows(
    Map<String, List<HistoryRecord>> grouped,
  ) {
    final rows = <List<dynamic>>[
      [
        'Bill number',
        'Date',
        'Time',
        'Customer',
        'City/Village',
        'Items',
        'Quantity',
        'Bill total',
        'Paid amount',
        'Pending credit',
        'Status',
      ],
    ];
    for (final entry in grouped.entries) {
      final docs = entry.value;
      final firstData = docs.first.data();
      final customer = '${firstData['party'] ?? ''}'.trim();
      final city = '${firstData['city'] ?? ''}'.trim();
      final rawDate = firstData['transactionDate'] ?? firstData['createdAt'];
      final orderDate = rawDate is Timestamp ? rawDate.toDate() : null;
      var quantity = 0;
      var total = 0.0;
      for (final doc in docs) {
        final data = doc.data();
        final itemQuantity = (data['quantity'] as num?)?.toDouble() ?? 0;
        final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
        quantity += itemQuantity.toInt();
        total += itemQuantity * price;
      }
      rows.add([
        entry.key,
        orderDate == null ? '' : dateLabel(orderDate),
        orderDate == null ? '' : _timeLabel(orderDate),
        customer.isEmpty ? 'Not specified' : customer,
        city.isEmpty ? 'Not specified' : city,
        docs.length,
        quantity,
        total,
        total - docs.fold<double>(0, (amount, doc) => amount + saleDue(doc.data())),
        docs.fold<double>(0, (amount, doc) => amount + saleDue(doc.data())),
        docs.any((doc) => saleDue(doc.data()) > .005) ? 'CREDIT' : 'PAID',
      ]);
    }
    return rows;
  }

  Future<void> shareExport(
    List<int> bytes, {
    required String filename,
    required String mimeType,
  }) => SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: mimeType)],
      fileNameOverrides: [filename],
    ),
  );

  Future<void> exportCsv(
    Map<String, List<HistoryRecord>> grouped,
  ) async {
    final content = csv.encode(exportRows(grouped));
    await shareExport(
      utf8.encode(content),
      filename: 'orders_${dateLabel(selectedDate)}.csv',
      mimeType: 'text/csv',
    );
  }

  Future<void> exportExcel(
    Map<String, List<HistoryRecord>> grouped,
  ) async {
    final workbook = xlsx.Excel.createExcel();
    final sheet = workbook['Order summary'];
    for (final row in exportRows(grouped)) {
      sheet.appendRow(
        row.map((value) {
          if (value is int) return xlsx.IntCellValue(value);
          if (value is double) return xlsx.DoubleCellValue(value);
          return xlsx.TextCellValue('$value');
        }).toList(),
      );
    }
    final totalsSheet = workbook['Bill totals'];
    for (final row in billTotalRows(grouped)) {
      totalsSheet.appendRow(
        row.map((value) {
          if (value is int) return xlsx.IntCellValue(value);
          if (value is double) return xlsx.DoubleCellValue(value);
          return xlsx.TextCellValue('$value');
        }).toList(),
      );
    }
    final bytes = workbook.encode();
    if (bytes == null) throw StateError('Could not create the Excel file.');
    await shareExport(
      bytes,
      filename: 'orders_${dateLabel(selectedDate)}.xlsx',
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  Future<void> exportPdf(
    Map<String, List<HistoryRecord>> grouped,
  ) async {
    // Built-in PDF fonts do not support the rupee glyph.
    String pdfText(String value) => value.replaceAll(RegExp(r'₹\s*'), 'Rs ');
    final document = pw.Document();
    double billTotal(List<HistoryRecord> docs) =>
        docs.fold(0.0, (total, doc) {
          final data = doc.data();
          final quantity = (data['quantity'] as num?)?.toDouble() ?? 0;
          final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
          return total + quantity * price;
        });
    final totalSales = grouped.values.fold(
      0.0,
      (total, docs) => total + billTotal(docs),
    );
    final pendingCredit = grouped.values.fold<double>(
      0,
      (amount, docs) =>
          amount + docs.fold<double>(0, (due, doc) => due + saleDue(doc.data())),
    );
    final paidSales = totalSales - pendingCredit;
    final itemsSold = grouped.values.fold<int>(
      0,
      (total, docs) =>
          total +
          docs.fold<int>(
            0,
            (runningTotal, doc) =>
                runningTotal + ((doc.data()['quantity'] as num?)?.toInt() ?? 0),
          ),
    );
    final averageBill = grouped.isEmpty ? 0.0 : totalSales / grouped.length;
    final itemRows = <List<dynamic>>[];
    for (final entry in grouped.entries) {
      final docs = entry.value;
      final firstData = docs.first.data();
      final customer = '${firstData['party'] ?? ''}'.trim();
      final city = '${firstData['city'] ?? ''}'.trim();
      final rawOrderDate =
          firstData['transactionDate'] ?? firstData['createdAt'];
      final orderDate = rawOrderDate is Timestamp
          ? rawOrderDate.toDate()
          : null;
      final total = billTotal(docs);
      for (var index = 0; index < docs.length; index++) {
        final data = docs[index].data();
        final quantity = (data['quantity'] as num?)?.toDouble() ?? 0;
        final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
        final firstItem = index == 0;
        itemRows.add([
          firstItem ? pdfText(entry.key) : '',
          firstItem && orderDate != null ? dateLabel(orderDate) : '',
          firstItem && orderDate != null ? _timeLabel(orderDate) : '',
          firstItem ? pdfText(customer.isEmpty ? 'Not specified' : customer) : '',
          firstItem ? pdfText(city.isEmpty ? 'Not specified' : city) : '',
          pdfText(productName(data)),
          quantity.toInt(),
          'Rs ${price.toStringAsFixed(2)}',
          'Rs ${(quantity * price).toStringAsFixed(2)}',
          firstItem ? 'Rs ${total.toStringAsFixed(2)}' : '',
        ]);
      }
    }

    pw.Widget tableCell(
      String value, {
      bool header = false,
      pw.Alignment alignment = pw.Alignment.centerLeft,
    }) => pw.Container(
      alignment: alignment,
      padding: const pw.EdgeInsets.all(6),
      color: header ? PdfColors.blueGrey800 : null,
      child: pw.Text(
        pdfText(value),
        style: pw.TextStyle(
          color: header ? PdfColors.white : PdfColors.black,
          fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontSize: 9,
        ),
      ),
    );

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8),
          ),
        ),
        build: (_) => [
          pw.Text(
            'Order history - ${dateLabel(selectedDate)}',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 5),
          pw.Text(
            'Daily bill summary',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 14),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400),
            children: [
              pw.TableRow(
                children: [
                  tableCell('Total sales', header: true),
                  tableCell('Orders', header: true),
                  tableCell('Items sold', header: true),
                  tableCell('Average bill', header: true),
                  tableCell('Paid sales', header: true),
                  tableCell('Pending credit', header: true),
                ],
              ),
              pw.TableRow(
                children: [
                  tableCell('Rs ${totalSales.toStringAsFixed(2)}'),
                  tableCell('${grouped.length}'),
                  tableCell('$itemsSold'),
                  tableCell('Rs ${averageBill.toStringAsFixed(2)}'),
                  tableCell('Rs ${paidSales.toStringAsFixed(2)}'),
                  tableCell('Rs ${pendingCredit.toStringAsFixed(2)}'),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 18),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Bill number',
              'Date',
              'Time',
              'Customer',
              'City/Village',
              'Product',
              'Quantity',
              'Unit price',
              'Item total',
              'Bill total',
            ],
            data: itemRows,
            border: pw.TableBorder.all(color: PdfColors.grey400),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 9,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.all(3),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.4),
              1: pw.FlexColumnWidth(1),
              2: pw.FlexColumnWidth(.7),
              3: pw.FlexColumnWidth(1.1),
              4: pw.FlexColumnWidth(1),
              5: pw.FlexColumnWidth(1.4),
              6: pw.FlexColumnWidth(.7),
              7: pw.FlexColumnWidth(.9),
              8: pw.FlexColumnWidth(.9),
              9: pw.FlexColumnWidth(.9),
            },
          ),
          ...grouped.entries.where((entry) { final due = entry.value.fold<double>(0, (amount, doc) => amount + saleDue(doc.data())); return !widget.readOnly || paymentFilter == 'All' || (paymentFilter == 'Credit' ? due > .005 : due <= .005); }).map((entry) {
              final docs = entry.value;
              final firstData = docs.first.data();
              final customer = '${firstData['party'] ?? ''}'.trim();
              final city = '${firstData['city'] ?? ''}'.trim();
              final rawOrderDate =
                  firstData['transactionDate'] ?? firstData['createdAt'];
              final orderDate = rawOrderDate is Timestamp
                  ? rawOrderDate.toDate()
                  : null;
              final total = billTotal(docs);
              final due = docs.fold<double>(
                0,
                (amount, doc) => amount + saleDue(doc.data()),
              );
              return pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 16),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: double.infinity,
                      color: PdfColors.blueGrey50,
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Row(
                        children: [
                          pw.Expanded(
                            child: pw.Text(
                              pdfText(entry.key),
                              style: pw.TextStyle(
                                fontWeight: pw.FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                          ),
                          pw.Text(
                            'Bill total: Rs ${total.toStringAsFixed(2)}',
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(vertical: 6),
                      child: pw.Text(
                        'Date: ${orderDate == null ? '-' : dateLabel(orderDate)}  Time: ${orderDate == null ? '-' : _timeLabel(orderDate)}\nCustomer: ${pdfText(customer.isEmpty ? 'Not specified' : customer)}    City/Village: ${pdfText(city.isEmpty ? 'Not specified' : city)}',
                        style: const pw.TextStyle(fontSize: 9),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(bottom: 8),
                      child: pw.Text('Status: ${due > .005 ? 'CREDIT' : 'PAID'}    Paid: Rs ${(total - due).toStringAsFixed(2)}    Pending: Rs ${due.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Table(
                      border: pw.TableBorder.all(color: PdfColors.grey400),
                      columnWidths: const {
                        0: pw.FlexColumnWidth(3),
                        1: pw.FlexColumnWidth(1),
                        2: pw.FlexColumnWidth(1.2),
                        3: pw.FlexColumnWidth(1.2),
                        4: pw.FlexColumnWidth(1.4),
                      },
                      children: [
                        pw.TableRow(
                          children: [
                            tableCell('Product', header: true),
                            tableCell(
                              'Qty',
                              header: true,
                              alignment: pw.Alignment.centerRight,
                            ),
                            tableCell(
                              'MRP',
                              header: true,
                              alignment: pw.Alignment.centerRight,
                            ),
                            tableCell(
                              'Price',
                              header: true,
                              alignment: pw.Alignment.centerRight,
                            ),
                            tableCell(
                              'Amount',
                              header: true,
                              alignment: pw.Alignment.centerRight,
                            ),
                          ],
                        ),
                        ...docs.map((doc) {
                          final data = doc.data();
                          final quantity =
                              (data['quantity'] as num?)?.toDouble() ?? 0;
                          final price =
                              (data['unitPrice'] as num?)?.toDouble() ?? 0;
                          final mrp =
                              (data['mrp'] as num?)?.toDouble() ?? price;
                          return pw.TableRow(
                            children: [
                              tableCell(productName(data)),
                              tableCell(
                                '${quantity.toInt()}',
                                alignment: pw.Alignment.centerRight,
                              ),
                              tableCell(
                                'Rs ${mrp.toStringAsFixed(2)}',
                                alignment: pw.Alignment.centerRight,
                              ),
                              tableCell(
                                'Rs ${price.toStringAsFixed(2)}',
                                alignment: pw.Alignment.centerRight,
                              ),
                              tableCell(
                                'Rs ${(quantity * price).toStringAsFixed(2)}',
                                alignment: pw.Alignment.centerRight,
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
    await shareExport(
      await document.save(),
      filename: 'orders_${dateLabel(selectedDate).replaceAll('/', '-')}.pdf',
      mimeType: 'application/pdf',
    );
  }

  Future<List<int>> _receiptBytes(
    String billNumber,
    List<HistoryRecord> docs,
  ) async {
    final generator = Generator(
      ThermalReceiptPrinter.paperSize,
      await CapabilityProfile.load(),
    );
    final firstData = docs.first.data();
    final customer = '${firstData['party'] ?? ''}'.trim();
    final city = '${firstData['city'] ?? ''}'.trim();
    final rawOrderDate = firstData['transactionDate'] ?? firstData['createdAt'];
    final orderTime = rawOrderDate is Timestamp
        ? _timeLabel(rawOrderDate.toDate())
        : '-';
    var total = 0.0;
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
          text: 'Order: $billNumber',
          width: 7,
          styles: ThermalReceiptPrinter.normalStyle,
        ),
        PosColumn(
          text: 'Time: $orderTime',
          width: 5,
          styles: ThermalReceiptPrinter.rightStyle,
        ),
      ]),
    );
    if (customer.isNotEmpty || city.isNotEmpty) {
      bytes.addAll(
        generator.row([
          PosColumn(
            text: customer.isEmpty ? '' : 'Customer: $customer',
            width: 6,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: city.isEmpty ? '' : 'City: $city',
            width: 6,
            styles: ThermalReceiptPrinter.rightStyle,
          ),
        ]),
      );
    }
    bytes.addAll(generator.hr());
    for (final doc in docs) {
      final data = doc.data();
      final quantity = (data['quantity'] as num?)?.toDouble() ?? 0;
      final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
      final amount = quantity * price;
      total += amount;
      bytes.addAll(
        await ThermalReceiptPrinter.receiptItemRow(
          generator,
          name: productName(data),
          amount:
              '${quantity.toInt()} x ${price.toStringAsFixed(2)} = '
              '${amount.toStringAsFixed(2)}',
        ),
      );
    }
    bytes.addAll(generator.hr());
    bytes.addAll(
      generator.text(
        'TOTAL: Rs ${total.toStringAsFixed(2)}',
        styles: ThermalReceiptPrinter.rightBoldStyle,
      ),
    );
    bytes.addAll(generator.feed(3));
    // Partial cut without Generator.cut(), which adds five extra blank lines.
    bytes.addAll(const [0x1D, 0x56, 0x01]);
    return bytes;
  }

  Future<void> _printHistoryBill(
    BuildContext context,
    String billNumber,
    List<HistoryRecord> docs,
  ) async {
    if (docs.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This order has no items to print.')),
        );
      }
      return;
    }
    try {
      final bytes = await _receiptBytes(billNumber, List.of(docs));
      if (!context.mounted) return;
      await ThermalReceiptPrinter.print(context, bytes);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not prepare this order for printing: $error'),
          ),
        );
      }
    }
  }

  // ignore: unused_element
  Future<void> _editTodayOrder(
    String orderNumber,
    List<HistoryRecord> docs,
  ) async {
    if (widget.readOnly) return;
    final first = docs.first.data();
    final customer = TextEditingController(text: '${first['party'] ?? ''}');
    final city = TextEditingController(text: '${first['city'] ?? ''}');
    final quantities = docs.map((doc) {
      return TextEditingController(text: '${doc.data()['quantity'] ?? 0}');
    }).toList();
    final prices = docs.map((doc) {
      return TextEditingController(text: '${doc.data()['unitPrice'] ?? 0}');
    }).toList();

    final originalPaid = docs.fold<double>(0, (value, doc) => value + ((doc.data()['creditPaidAmount'] as num?)?.toDouble() ?? 0));
    final repayments = docs.fold<double>(0, (value, doc) {
      final events = doc.data()['creditPayments'];
      return value + (events is List ? events.fold<double>(0, (totalValue, event) => totalValue + (event is Map ? (event['amount'] as num?)?.toDouble() ?? 0 : 0)) : 0);
    });
    final initialPaid = TextEditingController(text: (originalPaid - repayments).clamp(0.0, double.infinity).toStringAsFixed(2));
    var correctPayment = false;
    var fullyPaid = false;
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, refresh) => AlertDialog(
        title: Text('Edit order $orderNumber'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (docs.any((doc) => doc.data()['isCredit'] == true))
                  const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Credit order: saving changes recalculates the outstanding balance while retaining recorded repayments. To delete the entire order, use Delete and confirm the refund.')),
                TextField(
                  controller: customer,
                  decoration: const InputDecoration(labelText: 'Customer'),
                ),
                TextField(
                  controller: city,
                  decoration: const InputDecoration(
                    labelText: 'City / Village',
                  ),
                ),
                const SizedBox(height: 12),
                ...List.generate(docs.length, (index) {
                  final data = docs[index].data();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(child: Text(productName(data))),
                        SizedBox(
                          width: 70,
                          child: TextField(
                            controller: quantities[index],
                            onChanged: (_) => refresh(() {}),
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Qty',
                              helperText: '0 removes',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 90,
                          child: TextField(
                            controller: prices[index],
                            onChanged: (_) => refresh(() {}),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Price',
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove item from order',
                          onPressed: () {
                            refresh(() => quantities[index].text = '0');
                            ScaffoldMessenger.of(dialogContext).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Item will be removed when you save changes.',
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  );
                }),
                const Divider(),
                Text('Order total: Rs ${List.generate(docs.length, (index) => (int.tryParse(quantities[index].text) ?? 0) * (double.tryParse(prices[index].text) ?? 0)).fold<double>(0, (value, amount) => value + amount).toStringAsFixed(2)}'),
                Text('Recorded repayments: Rs ${repayments.toStringAsFixed(2)}'),
                SwitchListTile(title: const Text('Correct original payment'), value: correctPayment, onChanged: (value) => refresh(() => correctPayment = value)),
                if (correctPayment) ...[
                  SwitchListTile(title: const Text('Fully paid'), value: fullyPaid, onChanged: (value) => refresh(() => fullyPaid = value)),
                  if (!fullyPaid) TextField(controller: initialPaid, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Original paid amount')),
                  const Text('Corrects payment on the original order date. For new collections use Add payment. Existing repayments are retained.'),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save changes'),
          ),
        ],
      )),
    );
    if (save == true) {
      final updates =
          <
            ({
              String transactionId,
              String productId,
              int oldQuantity,
              int quantity,
              double unitPrice,
            })
          >[];
      for (var index = 0; index < docs.length; index++) {
        final data = docs[index].data();
        final quantity = int.tryParse(quantities[index].text) ?? -1;
        final price = double.tryParse(prices[index].text) ?? -1;
        if (quantity < 0 || (quantity > 0 && (!price.isFinite || price < 0))) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Enter a valid quantity and price.'),
              ),
            );
          }
          initialPaid.dispose();
          customer.dispose();
          city.dispose();
          for (final controller in [...quantities, ...prices]) {
            controller.dispose();
          }
          return;
        }
        updates.add((
          transactionId: docs[index].id,
          productId: '${data['productId']}',
          oldQuantity: (data['quantity'] as num?)?.toInt() ?? 0,
          quantity: quantity,
          unitPrice: price,
        ));
      }
      try {
        if (updates.every((item) => item.quantity == 0)) throw StateError('Use Delete order to remove all items and confirm the refund.');
        await widget.controller.updateSaleOrder(
          items: updates,
          party: customer.text.trim(),
          city: city.text.trim(),
          correctedInitialPaid: correctPayment ? (fullyPaid ? updates.fold<double>(0, (value, item) => value + item.quantity * item.unitPrice) - repayments : double.tryParse(initialPaid.text) ?? -1) : null,
          expectedPaid: correctPayment ? originalPaid : null,
        );
      } on StateError catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.message.toString())));
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not update this order.')),
          );
        }
      }
    }
    initialPaid.dispose();
    customer.dispose();
    city.dispose();
    for (final controller in [...quantities, ...prices]) {
      controller.dispose();
    }
  }

  // ignore: unused_element
  Future<void> _deleteTodayOrder(
    String orderNumber,
    List<HistoryRecord> docs,
  ) async {
    if (widget.readOnly) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete order?'),
        content: Text('Delete order $orderNumber and restore its stock? All associated credit and repayment records will be removed from reports. Confirm any received money has been refunded.'),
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
      await widget.controller.updateSaleOrder(
        items: docs.map((doc) {
          final data = doc.data();
          return (
            transactionId: doc.id,
            productId: '${data['productId']}',
            oldQuantity: (data['quantity'] as num?)?.toInt() ?? 0,
            quantity: 0,
            unitPrice: (data['unitPrice'] as num?)?.toDouble() ?? 0,
          );
        }).toList(),
        party: '',
        city: '',
      );
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not delete this order.')),
        );
      }
    }
  }

  Future<void> _printSelectedDate(
    BuildContext context,
    Map<String, List<HistoryRecord>> grouped,
  ) async {
    if (grouped.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No orders exist for the selected date.')),
      );
      return;
    }
    final bytes = await _summaryBytes(grouped);
    if (!context.mounted) return;
    await ThermalReceiptPrinter.print(context, bytes);
  }

  Future<List<int>> _summaryBytes(
    Map<String, List<HistoryRecord>> grouped,
  ) async {
    final generator = Generator(
      ThermalReceiptPrinter.paperSize,
      await CapabilityProfile.load(),
    );
    final bytes = <int>[];
    var dailyTotal = 0.0;
    bytes.addAll(
      generator.text(
        'INVENTORYPRO',
        styles: ThermalReceiptPrinter.centerBoldStyle,
      ),
    );
    bytes.addAll(
      generator.text(
        'Order summary - ${dateLabel(selectedDate)}',
        styles: ThermalReceiptPrinter.centerStyle,
      ),
    );
    bytes.addAll(generator.hr());
    bytes.addAll(
      generator.row([
        PosColumn(
          text: 'No',
          width: 2,
          styles: ThermalReceiptPrinter.boldStyle,
        ),
        PosColumn(
          text: 'Cust',
          width: 3,
          styles: ThermalReceiptPrinter.boldStyle,
        ),
        PosColumn(
          text: 'City',
          width: 2,
          styles: ThermalReceiptPrinter.boldStyle,
        ),
        PosColumn(
          text: 'Time',
          width: 2,
          styles: ThermalReceiptPrinter.boldStyle,
        ),
        PosColumn(
          text: 'Total',
          width: 3,
          styles: ThermalReceiptPrinter.rightBoldStyle,
        ),
      ]),
    );
    bytes.addAll(generator.hr());
    for (final entry in grouped.entries) {
      final docs = entry.value;
      final first = docs.first.data();
      final customer = '${first['party'] ?? ''}'.trim();
      final city = '${first['city'] ?? ''}'.trim();
      final rawOrderDate = first['transactionDate'] ?? first['createdAt'];
      final orderTime = rawOrderDate is Timestamp
          ? _timeLabel(rawOrderDate.toDate())
          : '-';
      final billTotal = docs.fold<double>(0, (total, doc) {
        final data = doc.data();
        return total +
            ((data['quantity'] as num?)?.toDouble() ?? 0) *
                ((data['unitPrice'] as num?)?.toDouble() ?? 0);
      });
      dailyTotal += billTotal;
      bytes.addAll(
        generator.row([
          PosColumn(
            text: _shortBillNumber(entry.key),
            width: 2,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: _shortText(customer.isEmpty ? '-' : customer, 7),
            width: 3,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: _shortText(city.isEmpty ? '-' : city, 5),
            width: 2,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: orderTime,
            width: 2,
            styles: ThermalReceiptPrinter.normalStyle,
          ),
          PosColumn(
            text: billTotal.toStringAsFixed(0),
            width: 3,
            styles: ThermalReceiptPrinter.rightStyle,
          ),
        ]),
      );
    }
    bytes.addAll(generator.hr());
    bytes.addAll(
      generator.text(
        'DAILY TOTAL: Rs ${dailyTotal.toStringAsFixed(2)}',
        styles: ThermalReceiptPrinter.rightBoldStyle,
      ),
    );
    bytes.addAll(generator.feed(3));
    // Partial cut without Generator.cut(), which adds five extra blank lines.
    bytes.addAll(const [0x1D, 0x56, 0x01]);
    return bytes;
  }

  String _shortBillNumber(String value) => value.split('_').last;

  String _shortText(String value, int length) =>
      value.length <= length ? value : '${value.substring(0, length - 1)}.';

  String _timeLabel(DateTime value) {
    final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
    final period = value.hour < 12 ? 'AM' : 'PM';
    return '${hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')} $period';
  }

  void showExportOptions(
    BuildContext context,
    Map<String, List<HistoryRecord>> grouped,
  ) => showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.print_outlined),
            title: const Text('Print with Bluetooth thermal printer'),
            onTap: () async {
              Navigator.pop(sheetContext);
              await _printSelectedDate(context, grouped);
            },
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('Export PDF'),
            onTap: () async {
              Navigator.pop(sheetContext);
              await exportPdf(grouped);
            },
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: const Text('Export Excel'),
            onTap: () async {
              Navigator.pop(sheetContext);
              await exportExcel(grouped);
            },
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Export CSV'),
            onTap: () async {
              Navigator.pop(sheetContext);
              await exportCsv(grouped);
            },
          ),
        ],
      ),
    ),
  );
  Widget oldCreditCollections() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: widget.controller.financialCollection(FirebaseFirestore.instance.collection('transactions')),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Text('Could not load credit collections.');
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final receipts = <({String customer, String city, String bill, DateTime date, DateTime orderDate, int paise})>[];
      for (final doc in snapshot.data!.docs) {
        final data = doc.data();
        if (data['type'] != 'Sale') continue;
        final raw = data['transactionDate'] ?? data['createdAt'];
        if (raw is! Timestamp) continue;
        final orderDate = raw.toDate();
        if (!orderDate.isBefore(DateTime(selectedDate.year, selectedDate.month, selectedDate.day))) continue;
        final payments = data['creditPayments'];
        if (payments is! List) continue;
        for (final payment in payments) {
          if (payment is! Map || payment['driverCollected'] != true) continue;
          final date = payment['date'];
          final amount = payment['amount'];
          if (date is! Timestamp || amount is! num || !sameDay(date.toDate(), selectedDate)) continue;
          receipts.add((
            customer: '${data['party'] ?? 'Customer'}',
            city: '${data['city'] ?? ''}',
            bill: '${data['note'] ?? ''}',
            date: date.toDate(),
            orderDate: orderDate,
            paise: (amount * 100).round(),
          ));
        }
      }
      receipts.sort((a, b) => b.date.compareTo(a.date));
      final grouped = <String, ({String customer, String city, String bill, DateTime date, DateTime orderDate, int paise})>{};
      for (final receipt in receipts) {
        final key = '${receipt.bill}|${receipt.customer}|${receipt.city}|${receipt.date.microsecondsSinceEpoch}';
        final previous = grouped[key];
        grouped[key] = (
          customer: receipt.customer,
          city: receipt.city,
          bill: receipt.bill,
          date: receipt.date,
          orderDate: receipt.orderDate,
          paise: receipt.paise + (previous?.paise ?? 0),
        );
      }
      final total = receipts.fold<int>(0, (runningTotal, receipt) => runningTotal + receipt.paise);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(child: ListTile(
            title: const Text('Old credit collected by driver'),
            subtitle: Text('${grouped.length} collection(s)'),
            trailing: Text('Rs ${(total / 100).toStringAsFixed(2)}', style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
          )),
          if (snapshot.data!.metadata.isFromCache)
            const Text('Offline estimate; collections may be incomplete.'),
          if (grouped.isEmpty)
            const Card(child: ListTile(title: Text('No old credit collections for this date'))),
          for (final receipt in grouped.values)
            Card(child: ListTile(
              title: Text(receipt.customer),
              subtitle: Text('${receipt.city}\nBill: ${receipt.bill}\nOrder: ${dateLabel(receipt.orderDate)} · Collected: ${_timeLabel(receipt.date)}'),
              isThreeLine: true,
              trailing: Text('Rs ${(receipt.paise / 100).toStringAsFixed(2)}', style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
            )),
        ],
      );
    },
  );

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<List<HistoryRecord>>(
    stream: history,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('History unavailable. Check synchronization.'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final grouped =
          <String, List<HistoryRecord>>{};
      for (final doc in snapshot.data ?? []) {
        final data = doc.data();
        final rawDate = data['transactionDate'] ?? data['createdAt'];
        final date = rawDate is Timestamp ? rawDate.toDate() : null;
        if (date == null || !sameDay(date, selectedDate)) continue;
        if (widget.todayOnly && !sameDay(date, DateTime.now())) continue;
        if (widget.todayOnly && '${data['type'] ?? ''}'.toLowerCase() != 'sale') continue;
        final bill = '${data['note'] ?? ''}'.trim();
        if (bill.isEmpty) continue;
        grouped.putIfAbsent(bill, () => []).add(doc);
      }
      double dailySales = 0;
      for (final docs in grouped.values) {
        for (final doc in docs) {
          final data = doc.data();
          final qty = (data['quantity'] as num?)?.toDouble() ?? 0;
          final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
          dailySales += qty * price;
        }
      }
      return ResponsivePage(
        children: [
          const Text(
            'Order history',
            style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Daily cumulative orders and their item details.',
            style: TextStyle(color: Color(0xFF8493AD)),
          ),
          const SizedBox(height: 18),
          if (widget.todayOnly)
            ListTile(leading: const Icon(Icons.today), title: Text('Today - ${dateLabel(selectedDate)}'))
          else Row(
            children: [
              IconButton.outlined(
                onPressed: () => changeSelectedDate(-1),
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Previous day',
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: selectedDate,
                    );
                    if (picked != null) setState(() => selectedDate = picked);
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('Showing ${dateLabel(selectedDate)}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                onPressed: () => changeSelectedDate(1),
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Next day',
              ),
            ],
          ),
          if (widget.showDailySummary)
            DriverLedgerPage(
              embedded: true,
              summaryOnly: true,
              summaryDate: widget.todayOnly ? null : selectedDate,
            ),
          const SizedBox(height: 10),
          if (!widget.readOnly) Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showExportOptions(context, grouped),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Export'),
                ),
              ),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _printSelectedDate(context, grouped),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Print'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!widget.showDailySummary) Text('Sales Rs ${dailySales.toStringAsFixed(2)} · ${grouped.length} orders'),
          Text(paymentFilter == 'Old credit' ? 'Credit collections' : 'Completed orders', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, children: [
            for (final filter in ['All', 'Paid', 'Credit', 'Old credit'])
              ChoiceChip(label: Text(filter), selected: paymentFilter == filter, onSelected: (_) => setState(() => paymentFilter = filter)),
          ]),
          const SizedBox(height: 8),
          if (paymentFilter == 'Old credit') oldCreditCollections(),
          if (paymentFilter != 'Old credit' && !snapshot.hasData)
            const Center(child: CircularProgressIndicator()),
          if (paymentFilter != 'Old credit' && snapshot.hasData && grouped.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.receipt_long_outlined),
                title: Text('No orders for this date'),
                subtitle: Text('Completed orders will appear here.'),
              ),
            ),
          ...grouped.entries.where((entry) => paymentFilter != 'Old credit' && (paymentFilter == 'All' || (paymentFilter == 'Credit' ? entry.value.any((doc) => saleDue(doc.data()) > .005) : !entry.value.any((doc) => saleDue(doc.data()) > .005)))).map((entry) {
            final docs = entry.value;
            final firstData = docs.first.data();
            final customerName = '${firstData['party'] ?? ''}'.trim();
            final villageName = '${firstData['city'] ?? ''}'.trim();
            final rawOrderDate =
                firstData['transactionDate'] ?? firstData['createdAt'];
            final orderTime = rawOrderDate is Timestamp
                ? _timeLabel(rawOrderDate.toDate())
                : '-';
            final due = docs.fold<double>(0, (amount, doc) => amount + saleDue(doc.data()));
            final isCredit = due > .005;
            double total = 0;
            for (final doc in docs) {
              final data = doc.data();
              final qty = (data['quantity'] as num?)?.toDouble() ?? 0;
              final price = (data['unitPrice'] as num?)?.toDouble() ?? 0;
              total += qty * price;
            }
            final paid = (total-due).clamp(0.0, double.infinity).toDouble();
            final progress = total > 0 ? (paid / total).clamp(0.0, 1.0).toDouble() : 0.0;
            final units = docs.fold<int>(
              0,
              (totalUnits, doc) =>
                  totalUnits + ((doc.data()['quantity'] as num?)?.toInt() ?? 0),
            );
            Widget amount(String label, double value, Color? color) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(label, style: Theme.of(context).textTheme.bodySmall),
                Text('Rs ${value.toStringAsFixed(2)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color))],
            );
            return Card(
              key: ValueKey(entry.key),
              margin: const EdgeInsets.only(bottom: 10),
              child: ExpansionTile(
                key: PageStorageKey('order-${dateLabel(selectedDate)}-${entry.key}'),
                initiallyExpanded: false,
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                title: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          customerName.isEmpty ? 'Customer not specified' : customerName,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          orderTime,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('Rs ${total.toStringAsFixed(2)}', textAlign: TextAlign.end, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ]),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(villageName.isEmpty ? 'City not specified' : villageName)),
                    const SizedBox(width: 8),
                    Text(isCredit ? 'CREDIT' : 'PAID', style: TextStyle(color: isCredit ? Colors.deepOrange : Colors.green, fontWeight: FontWeight.w800)),
                  ]),
                  const SizedBox(height: 4),
                  Text(entry.key, style: Theme.of(context).textTheme.bodySmall),
                ]),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(),
                  amount('Order total', total, null),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: amount('Paid amount', paid, Colors.green)),
                    const SizedBox(width: 8),
                    Expanded(child: amount('Remaining', due, isCredit ? Colors.deepOrange : null)),
                  ]),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: progress, color: Colors.green, backgroundColor: Colors.deepOrange.withValues(alpha: .15)),
                  const Divider(),
                  Text('${docs.length} product(s) · $units units', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                      for (final doc in docs)
                        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(productName(doc.data()), style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('${doc.data()['quantity']} × Rs ${((doc.data()['unitPrice'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}'),
                          ])),
                          const SizedBox(width: 8),
                          Text('Rs ${saleValue(doc.data()).toStringAsFixed(2)}'),
                        ])),
                  if (!widget.readOnly) Wrap(spacing: 8, runSpacing: 8, children: [
                    _OrderActionButton(onPressed: () => _editTodayOrder(entry.key, docs), icon: Icons.edit_outlined, label: 'Edit'),
                    _OrderActionButton(onPressed: () => _deleteTodayOrder(entry.key, docs), icon: Icons.delete_outline, label: 'Delete'),
                    _OrderActionButton(onPressed: () => _printHistoryBill(context, entry.key, docs), icon: Icons.print_outlined, label: 'Print'),
                  ]),
                ],
              ),
            );
          }),
        ],
      );
    },
  );
}

class _OrderActionButton extends StatelessWidget {
  const _OrderActionButton({
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  final VoidCallback onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 17),
    label: Text(label, maxLines: 1, overflow: TextOverflow.fade),
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(0, 42),
      visualDensity: VisualDensity.compact,
    ),
  );
}
