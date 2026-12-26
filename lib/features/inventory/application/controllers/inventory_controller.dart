import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/models/product.dart';
import '../../data/datasources/firebase_inventory_data_source.dart';

class InventoryController {
  InventoryController({FirebaseInventoryDataSource? dataSource})
    : _injectedDataSource = dataSource;
  final FirebaseInventoryDataSource? _injectedDataSource;
  late final FirebaseInventoryDataSource _dataSource =
      _injectedDataSource ?? FirebaseInventoryDataSource();

  Stream<List<Product>> get products => _dataSource.watchProducts();
  Stream<QuerySnapshot<Map<String, dynamic>>> get transactions =>
      _dataSource.watchTransactions();
  Stream<QuerySnapshot<Map<String, dynamic>>> get purchases =>
      _dataSource.watchPurchases();
  Future<Map<String, dynamic>> createBackup() => _dataSource.createBackup();
  Future<int> restoreMissingProducts(List<Map<String, dynamic>> products) =>
      _dataSource.restoreMissingProducts(products);
  Stream<QuerySnapshot<Map<String, dynamic>>> transactionsForDate(
    DateTime date,
  ) => _dataSource.watchTransactionsForDate(date);
  Stream<QuerySnapshot<Map<String, dynamic>>> transactionsForRange(
    DateTime from,
    DateTime to,
  ) => _dataSource.watchTransactionsForRange(from, to);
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
  }) => _dataSource.recordBulkPurchase(items: items, party: party, bill: bill, date: date);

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
