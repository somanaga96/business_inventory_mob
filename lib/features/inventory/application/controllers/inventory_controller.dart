import 'dart:async';
import '../../../../core/services/firestore_diagnostics.dart';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/models/product.dart';
import '../../data/datasources/firebase_inventory_data_source.dart';

class InventoryController {
  InventoryController({FirebaseInventoryDataSource? dataSource, String role = 'unknown'})
    : diagnostics = FirestoreDiagnostics(role), _injectedDataSource = dataSource;
  final FirestoreDiagnostics diagnostics;
  final FirebaseInventoryDataSource? _injectedDataSource;
  late final FirebaseInventoryDataSource _dataSource =
      _injectedDataSource ?? FirebaseInventoryDataSource(diagnostics: diagnostics);

  final _queries = <String, SessionReplay<QuerySnapshot<Map<String, dynamic>>>>{};
  late final _products = SessionReplay<List<Product>>(_dataSource.watchProducts, onReuse: () => diagnostics.record('inventory', 'replay'));
  final _documents = <String, SessionReplay<DocumentSnapshot<Map<String, dynamic>>>>{};
  bool _disposed = false;

  Stream<DocumentSnapshot<Map<String, dynamic>>> financialDocument(DocumentReference<Map<String, dynamic>> ref) {
    if (_disposed) return Stream.error(StateError('Inventory session closed'));
    return _documents.putIfAbsent(ref.path, () => SessionReplay(() => diagnostics.watch(ref.path, ref.snapshots(includeMetadataChanges: true)), onReuse: () => diagnostics.record(ref.path, 'replay'))).stream;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> financialCollection(CollectionReference<Map<String, dynamic>> ref) =>
      _query('financial:${ref.path}', () => ref.snapshots(includeMetadataChanges: true));

  Stream<QuerySnapshot<Map<String, dynamic>>> get supplierPurchases =>
      _query('supplierPurchases', () => FirebaseFirestore.instance.collection('transactions').where('type', isEqualTo: 'Purchase').snapshots(includeMetadataChanges: true));

  Stream<QuerySnapshot<Map<String, dynamic>>> get creditSales =>
      _query('creditSales', () => FirebaseFirestore.instance.collection('transactions').where('isCredit', isEqualTo: true).snapshots());

  Stream<List<Product>> get products => _products.stream;
  Stream<QuerySnapshot<Map<String, dynamic>>> _query(
    String key,
    Stream<QuerySnapshot<Map<String, dynamic>>> Function() source,
  ) {
    if (_disposed) return Stream.error(StateError('Inventory session closed'));
    return _queries.putIfAbsent(key, () => SessionReplay(() => diagnostics.watch(key, source()), onReuse: () => diagnostics.record(key, 'replay'))).stream;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> get transactions =>
      _query('transactions', _dataSource.watchTransactions);
  Stream<QuerySnapshot<Map<String, dynamic>>> get purchases =>
      _query('purchases', _dataSource.watchPurchases);
  Future<Map<String, dynamic>> createBackup() => _dataSource.createBackup();
  Future<int> restoreMissingProducts(List<Map<String, dynamic>> products) =>
      _dataSource.restoreMissingProducts(products);
  Stream<QuerySnapshot<Map<String, dynamic>>> transactionsForDate(DateTime date) =>
      _query('day:${DateTime(date.year, date.month, date.day)}', () => _dataSource.watchTransactionsForDate(date));
  Stream<QuerySnapshot<Map<String, dynamic>>> transactionsForRange(
    DateTime from,
    DateTime to,
  ) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    return _query('range:$start:$end', () => _dataSource.watchTransactionsForRange(start, end));
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> productTransactions(String productId) =>
      _query('product:$productId', () => _dataSource.watchProductTransactions(productId));

  Stream<QuerySnapshot<Map<String, dynamic>>> transactionsSince(DateTime date) {
    final start = DateTime(date.year, date.month, date.day);
    return _query('since:$start', () => _dataSource.watchTransactionsSince(start));
  }

  void dispose() {
    _disposed = true;
    _products.dispose();
    for (final query in _queries.values) {
      query.dispose();
    }
    _queries.clear();
    for (final document in _documents.values) {
      document.dispose();
    }
    _documents.clear();
    diagnostics.dispose();
  }

  Future<int> nextBillSequence(DateTime date) =>
      _dataSource.nextBillSequence(date);
  Future<void> addProduct({
    required String name,
    required String category,
    required double cost,
    required int quantity,
    required int threshold,
    String? imageUrl,
    String? tamilName,
    String? marathiName,
    List<String>? aliases,
  }) => _dataSource.addProduct(
    name: name,
    category: category,
    cost: cost,
    quantity: quantity,
    threshold: threshold,
    imageUrl: imageUrl,
    tamilName: tamilName,
    marathiName: marathiName,
    aliases: aliases,
  );
  Future<void> assignMissingProductNumbers(List<Product> products) =>
      _dataSource.assignMissingProductNumbers(products);
  Future<void> adjustStock(Product product, int delta) =>
      _dataSource.adjustStock(product, delta);
  Future<void> updateProduct({
    required Product product,
    required String name,
    required String category,
    required double cost,
    required int threshold,
    String? imageUrl,
    String? tamilName,
    String? marathiName,
    List<String>? aliases,
  }) => _dataSource.updateProduct(
    product: product,
    name: name,
    category: category,
    cost: cost,
    threshold: threshold,
    imageUrl: imageUrl,
    tamilName: tamilName,
    marathiName: marathiName,
    aliases: aliases,
  );
  Future<void> deleteProduct(Product product) =>
      _dataSource.deleteProduct(product);
  Future<void> recordBulkPurchase({
    required List<({Product product, int quantity, double unitPrice, String alias})> items,
    required String party, required String bill, required DateTime date,
    String city = '', int? supplierPaidPaise, int driverPaidPaise = 0,
  }) => _dataSource.recordBulkPurchase(items: items, party: party, bill: bill, date: date, city: city, supplierPaidPaise: supplierPaidPaise, driverPaidPaise: driverPaidPaise);

  Future<void> recordTransaction({
    required Product product,
    required int quantity,
    required String type,
    required double unitPrice,
    required String party,
    required String city,
    required String note,
    required DateTime date,
    int? supplierPaidPaise,
    int? driverPaidPaise,
  }) => _dataSource.recordTransaction(
    product: product,
    quantity: quantity,
    type: type,
    unitPrice: unitPrice,
    party: party,
    city: city,
    note: note,
    date: date,
    supplierPaidPaise: supplierPaidPaise,
    driverPaidPaise: driverPaidPaise,
  );
  Future<void> recordExpense({
    required String description,
    required double amount,
    required String party,
    required String city,
    required String note,
    required DateTime date,
    bool driverPaid = false,
  }) => _dataSource.recordExpense(
    description: description,
    amount: amount,
    party: party,
    city: city,
    note: note,
    date: date,
    driverPaid: driverPaid,
  );

  Future<List<String>> recordSale({
    required List<({Product product, int quantity, double unitPrice})> items,
    required String party,
    required String city,
    required String billNumber,
    required DateTime date,
    bool isCredit = false,
    double creditPaidAmount = 0,
    bool driverCollected = false,
  }) => _dataSource.recordSale(
    items: items,
    party: party,
    city: city,
    billNumber: billNumber,
    date: date,
    isCredit: isCredit,
    creditPaidAmount: creditPaidAmount,
    driverCollected: driverCollected,
  );

  Future<void> settleSaleDebt(List<String> transactionIds) =>
      _dataSource.settleSaleDebt(transactionIds);
  Future<void> markSaleCredit(List<String> transactionIds) =>
      _dataSource.markSaleCredit(transactionIds);
  Future<void> recordDebtPayment({
    required List<({String id, double total, double paid})> items,
    required double amount,
    bool driverCollected = false,
  }) => _dataSource.recordDebtPayment(items: items, amount: amount, driverCollected: driverCollected);

  Future<List<String>> editLastSaleOrder({
    required List<
      ({String transactionId, String productId, int oldQuantity, int quantity, double unitPrice})
    > items,
    required List<({Product product, int quantity, double unitPrice})> newItems,
    required String party,
    required String city,
    required String billNumber,
    required DateTime date,
    required bool isCredit,
    required double creditPaidAmount,
  }) => _dataSource.editLastSaleOrder(
    items: items,
    newItems: newItems,
    party: party,
    city: city,
    billNumber: billNumber,
    date: date,
    isCredit: isCredit,
    creditPaidAmount: creditPaidAmount,
  );

  Future<void> updateSaleOrder({
    required List<
      ({String transactionId, String productId, int oldQuantity, int quantity, double unitPrice})
    > items,
    required String party,
    required String city,
    double? correctedInitialPaid,
    double? expectedPaid,
  }) => _dataSource.updateSaleOrder(items: items, party: party, city: city, correctedInitialPaid: correctedInitialPaid, expectedPaid: expectedPaid);

  Future<void> updateStockMovement({
    required String transactionId,
    required String productId,
    required int oldChange,
    required int quantity,
    required String type,
    required double unitPrice,
    required String party,
    required String city,
    required String note,
    required DateTime date,
    int? correctedSupplierInitialPaidPaise,
    int? expectedSupplierPaidPaise,
    int? correctedDriverPaidPaise,
    int? expectedDriverPaidPaise,
  }) => _dataSource.updateStockMovement(
    transactionId: transactionId,
    productId: productId,
    oldChange: oldChange,
    quantity: quantity,
    type: type,
    unitPrice: unitPrice,
    party: party,
    city: city,
    note: note,
    date: date,
    correctedSupplierInitialPaidPaise: correctedSupplierInitialPaidPaise,
    expectedSupplierPaidPaise: expectedSupplierPaidPaise,
    correctedDriverPaidPaise: correctedDriverPaidPaise,
    expectedDriverPaidPaise: expectedDriverPaidPaise,
  );

  Future<void> deleteStockMovement({
    required String transactionId,
    required String productId,
    required int change,
    int? confirmedSupplierPaidPaise,
  }) => _dataSource.deleteStockMovement(
    transactionId: transactionId,
    productId: productId,
    change: change,
    confirmedSupplierPaidPaise: confirmedSupplierPaidPaise,
  );
}


/// Replays the latest SDK snapshot within one login session. A short idle
/// grace period avoids restarting listeners during normal navigation.
class SessionReplay<T> {
  SessionReplay(this.source, {this.idleDuration = const Duration(minutes: 2), this.onReuse});
  final Duration idleDuration;
  final void Function()? onReuse;
  final Stream<T> Function() source;
  final _listeners = <MultiStreamController<T>>{};
  StreamSubscription<T>? _subscription;
  Timer? _idle;
  T? _latest;
  bool _hasLatest = false;
  bool _closed = false;
  late final Stream<T> stream = Stream<T>.multi((listener) {
    if (_closed) {
      listener.closeSync();
      return;
    }
    _idle?.cancel();
    _listeners.add(listener);
    if (_hasLatest) {
      onReuse?.call();
      listener.addSync(_latest as T);
    }
    _subscription ??= source().listen((value) {
      _latest = value;
      _hasLatest = true;
      for (final target in List.of(_listeners)) {
        target.addSync(value);
      }
    }, onError: (Object error, StackTrace stack) {
      _hasLatest = false;
      _latest = null;
      for (final target in List.of(_listeners)) {
        target.addErrorSync(error, stack);
      }
    }, onDone: () {
      _subscription = null;
      _hasLatest = false;
      _latest = null;
      for (final target in List.of(_listeners)) {
        target.closeSync();
      }
      _listeners.clear();
    });
    listener.onCancel = () {
      _listeners.remove(listener);
      if (_listeners.isEmpty && !_closed) {
        _idle?.cancel();
        _idle = Timer(idleDuration, () {
          if (_listeners.isNotEmpty || _closed) return;
          unawaited(_subscription?.cancel());
          _subscription = null;
          _latest = null;
          _hasLatest = false;
        });
      }
    };
  }, isBroadcast: true);

  void dispose() {
    _closed = true;
    _idle?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
    _latest = null;
    _hasLatest = false;
    for (final listener in List.of(_listeners)) {
      listener.closeSync();
    }
    _listeners.clear();
  }
}
