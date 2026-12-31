import 'dart:async';
import '../../../../core/services/firestore_diagnostics.dart';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/models/product.dart';
import 'product_catalog_cache.dart';

class FirebaseInventoryDataSource {
  FirebaseInventoryDataSource({FirebaseFirestore? firestore, this.diagnostics})
    : _firestore = firestore ?? FirebaseFirestore.instance;
  final FirebaseFirestore _firestore;
  final FirestoreDiagnostics? diagnostics;
  final ProductCatalogCache _catalogCache = ProductCatalogCache();

  Stream<List<Product>> watchProducts() async* {
    final cachedProducts = await _catalogCache.read();
    if (cachedProducts.isNotEmpty) {
      diagnostics?.record('inventory', 'diskCache', documents: cachedProducts.length);
      yield cachedProducts;
    }
    final source = _firestore.collection('inventory').snapshots();
    await for (final snapshot in diagnostics?.watch('inventory', source) ?? source) {
      final products = snapshot.docs.map(Product.fromFirestore).toList();
      // Do not replace a saved catalogue with an empty offline Firestore cache.
      if (products.isEmpty && cachedProducts.isNotEmpty && snapshot.metadata.isFromCache) {
        continue;
      }
      await _catalogCache.save(products);
      yield products;
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTransactions() => _firestore
      .collection('transactions')
      .orderBy('createdAt', descending: true)
      .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchPurchases() => _firestore
      .collection('transactions')
      .where('type', isEqualTo: 'Purchase')
      .snapshots();

  /// Exports the business data stored by this app in a portable JSON shape.
  /// Only collections allowed by the signed-in user's Firestore rules can be
  /// included in a client-side backup.
  Future<Map<String, dynamic>> createBackup() async {
    final results = await Future.wait([
      _firestore.collection('inventory').get(),
    ]);
    Map<String, dynamic> documentData(
      QueryDocumentSnapshot<Map<String, dynamic>> document,
    ) => {
      'id': document.id,
      ..._jsonSafe(document.data()),
    };
    return {
      'format': 'inventorypro.firestore-backup',
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'collections': {
        'inventory': results[0].docs.map(documentData).toList(),
      },
    };
  }

  /// Restores only products whose document IDs are not already in inventory.
  /// Existing products are deliberately left unchanged.
  Future<int> restoreMissingProducts(List<Map<String, dynamic>> products) async {
    var restored = 0;
    WriteBatch? batch;
    var writesInBatch = 0;
    for (final product in products) {
      final id = '${product['id'] ?? ''}'.trim();
      if (id.isEmpty) continue;
      final reference = _firestore.collection('inventory').doc(id);
      if ((await reference.get()).exists) continue;
      batch ??= _firestore.batch();
      final data = Map<String, dynamic>.from(product)..remove('id');
      batch.set(reference, data);
      restored++;
      writesInBatch++;
      if (writesInBatch == 450) {
        await batch.commit();
        batch = null;
        writesInBatch = 0;
      }
    }
    if (batch != null) await batch.commit();
    return restored;
  }

  dynamic _jsonSafe(dynamic value) {
    if (value is Timestamp) return value.toDate().toIso8601String();
    if (value is GeoPoint) {
      return {'latitude': value.latitude, 'longitude': value.longitude};
    }
    if (value is DocumentReference) return value.path;
    if (value is Map) {
      return value.map((key, nested) => MapEntry('$key', _jsonSafe(nested)));
    }
    if (value is Iterable) return value.map(_jsonSafe).toList();
    return value;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTransactionsForDate(
    DateTime date,
  ) {
    final start = DateTime(date.year, date.month, date.day);
    final end = start.add(const Duration(days: 1));
    return _firestore
        .collection('transactions')
        .where(
          'transactionDate',
          isGreaterThanOrEqualTo: Timestamp.fromDate(start),
        )
        .where('transactionDate', isLessThan: Timestamp.fromDate(end))
        .orderBy('transactionDate', descending: true)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTransactionsForRange(
    DateTime from,
    DateTime to,
  ) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    return _firestore
        .collection('transactions')
        .where(
          'transactionDate',
          isGreaterThanOrEqualTo: Timestamp.fromDate(start),
        )
        .where('transactionDate', isLessThan: Timestamp.fromDate(end))
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchProductTransactions(String productId) =>
      _firestore.collection('transactions').where('productId', isEqualTo: productId).snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTransactionsSince(DateTime date) =>
      _firestore.collection('transactions')
          .where('transactionDate', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(date.year, date.month, date.day)))
          .snapshots();

  Future<int> nextBillSequence(DateTime date) async {
    final start = DateTime(date.year, date.month, date.day);
    final end = start.add(const Duration(days: 1));
    QuerySnapshot<Map<String, dynamic>> snapshot;
    diagnostics?.record('billSequence', 'get');
    try {
      snapshot = await _firestore
          .collection('transactions')
          .where(
            'transactionDate',
            isGreaterThanOrEqualTo: Timestamp.fromDate(start),
          )
          .where('transactionDate', isLessThan: Timestamp.fromDate(end))
          .get();
      diagnostics?.record('billSequence', snapshot.metadata.isFromCache ? 'sdkCache' : 'serverSnapshot', reads: snapshot.metadata.isFromCache ? 0 : (snapshot.docs.isEmpty ? 1 : snapshot.docs.length), documents: snapshot.docs.length);
    } catch (_) {
      diagnostics?.record('billSequence', 'error');
      // A new device without cached orders can still issue an offline bill.
      // Document IDs remain unique even if the displayed sequence is reused.
      return 1;
    }
    const months = [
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
    final prefix =
        '${date.day.toString().padLeft(2, '0')}_${months[date.month - 1]}_${date.year}';
    final pattern = RegExp('^${RegExp.escape(prefix)}_(\\d+)\$');
    var highest = 0;
    for (final doc in snapshot.docs) {
      final match = pattern.firstMatch(doc.data()['note']?.toString() ?? '');
      final sequence = int.tryParse(match?.group(1) ?? '') ?? 0;
      if (sequence > highest) highest = sequence;
    }
    return highest + 1;
  }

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
  }) async {
    await _validateAliases(name, tamilName, marathiName, aliases ?? const []);
    final productNumber = await _reserveProductNumbers(1).then((numbers) => numbers.single);
    final inventory = _firestore.collection('inventory').doc();
    final batch = _firestore.batch();
    final image = imageUrl?.trim();
    batch.set(inventory, {
      'name': name,
      'aliases': Product.cleanAliases(aliases ?? const []),
      'productNumber': productNumber,
      if (tamilName?.trim().isNotEmpty ?? false) 'tamilName': tamilName!.trim(),
      if (marathiName?.trim().isNotEmpty ?? false) 'marathiName': marathiName!.trim(),
      'category': category,
      'quantity': quantity,
      'minStock': threshold,
      'price': cost,
      if (image?.isNotEmpty ?? false) 'imageUrl': image,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // The initial quantity is stock bought for the business, so retain it in
    // the same audit trail as purchases.  Without this record, newly added
    // stock appears in inventory but cannot appear in purchase history or
    // purchase totals.
    if (quantity > 0) {
      batch.set(_firestore.collection('transactions').doc(), {
        'productId': inventory.id,
        'productName': name,
        'imageUrl': image,
        'quantity': quantity,
        'purchaseQuantity': quantity,
        'change': quantity,
        'type': 'Purchase',
        'recordType': 'purchase',
        'unitPrice': cost,
        'buyPrice': cost,
        'purchaseAmountPaise': (quantity * cost * 100).round(),
        'mrp': cost,
        'party': '',
        'city': '',
        'note': 'Opening stock',
        'inventoryAfter': quantity,
        'transactionDate': Timestamp.fromDate(DateTime.now()),
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// Assigns permanent numbers to products created before product numbers were
  /// introduced. It is safe to call repeatedly; only missing values are set.
  Future<void> assignMissingProductNumbers(List<Product> products) async {
    final missing = products.where((product) => product.productNumber == null).toList();
    if (missing.isEmpty) return;
    final numbers = await _reserveProductNumbers(missing.length);
    final batch = _firestore.batch();
    for (var index = 0; index < missing.length; index++) {
      batch.update(_firestore.collection('inventory').doc(missing[index].id), {
        'productNumber': numbers[index],
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  Future<List<int>> _reserveProductNumbers(int count) => _firestore.runTransaction((transaction) async {
    final counter = _firestore.collection('metadata').doc('productNumberCounter');
    final snapshot = await transaction.get(counter);
    final last = (snapshot.data()?['lastProductNumber'] as num?)?.toInt() ?? 0;
    final first = last + 1;
    transaction.set(counter, {
      'lastProductNumber': last + count,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return List<int>.generate(count, (index) => first + index);
  });

  Future<void> adjustStock(Product product, int delta) async {
    final after = (product.quantity + delta).clamp(0, 1 << 31);
    final batch = _firestore.batch();
    batch.update(_firestore.collection('inventory').doc(product.id), {
      'quantity': after,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.set(_firestore.collection('transactions').doc(), {
      'productId': product.id,
      'productName': product.name,
      'imageUrl': product.imageUrl,
      'quantity': delta.abs(),
      'change': delta,
      'type': 'Adjustment',
      'unitPrice': product.cost,
      'inventoryAfter': after,
      'transactionDate': Timestamp.fromDate(DateTime.now()),
      'createdAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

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
  }) async {
    final image = imageUrl?.trim();
    await _validateAliases(name, tamilName, marathiName, aliases ?? product.aliases, excludeId: product.id);
    final productData = {
      'name': name,
      if (aliases != null) 'aliases': Product.cleanAliases(aliases),
      'tamilName': tamilName?.trim() ?? '',
      'marathiName': marathiName?.trim() ?? '',
      'category': category,
      'minStock': threshold,
      'imageUrl': image,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    final inventoryData = {
      ...productData,
      'price': cost,
    };
    await _firestore.collection('inventory').doc(product.id).update(inventoryData);
  }

  Future<void> _validateAliases(String name, String? tamilName, String? marathiName, List<String> aliases, {String? excludeId}) async {
    final snapshot = await _firestore.collection('inventory').get();
    final others = snapshot.docs.where((doc) => doc.id != excludeId).map(Product.fromFirestore).toList();
    final names = [name, tamilName ?? '', marathiName ?? '', ...aliases];
    for (final value in names.where((v) => v.trim().isNotEmpty)) {
      final matches = Product.exactMatches(others, value);
      if (matches.isNotEmpty) throw StateError('Name or alias "$value" already belongs to ${matches.first.name}.');
    }
  }

  Future<void> deleteProduct(Product product) async {
    await _firestore.collection('inventory').doc(product.id).delete();
  }

  Future<void> recordBulkPurchase({
    required List<({Product product, int quantity, double unitPrice, String alias})> items,
    required String party, required String bill, required DateTime date,
    String city = '', int? supplierPaidPaise, int driverPaidPaise = 0,
  }) async {
    if (items.isEmpty || items.length > 200 || party.trim().isEmpty || bill.trim().isEmpty) {
      throw StateError('Supplier, bill number and 1–200 items are required.');
    }
    final catalog = (await _firestore.collection('inventory').get()).docs.map(Product.fromFirestore).toList();
    final claimed = <String, String>{};
    for (final item in items) {
      if (item.quantity <= 0 || !item.unitPrice.isFinite || item.unitPrice <= 0) throw StateError('Invalid quantity or price.');
      final alias = Product.normalizeAlias(item.alias);
      if (alias.isEmpty) continue;
      if (Product.exactMatches(catalog, alias).any((p) => p.id != item.product.id) ||
          (claimed.containsKey(alias) && claimed[alias] != item.product.id)) {
        throw StateError('Conflicting alias: ${item.alias}');
      }
      claimed[alias] = item.product.id;
    }
    final totalPaise = items.fold<int>(0, (runningTotal, item) => runningTotal + (item.quantity * item.unitPrice * 100).round());
    final paid = supplierPaidPaise ?? totalPaise;
    if (paid < 0 || paid > totalPaise || driverPaidPaise < 0 || driverPaidPaise > paid || (supplierPaidPaise != null && city.trim().isEmpty)) {
      throw StateError('Invalid payment or supplier city.');
    }
    final key = Uri.encodeComponent('${Product.normalizeAlias(party)}|${date.year}-${date.month}-${date.day}|${Product.normalizeAlias(bill)}');
    final marker = _firestore.collection('bulkPurchaseBills').doc(key);
    final refs = {for (final item in items) item.product.id: _firestore.collection('inventory').doc(item.product.id)};
    await _firestore.runTransaction((tx) async {
      if ((await tx.get(marker)).exists) throw StateError('This supplier bill is already imported.');
      final quantities = <String, int>{};
      final costs = <String, double>{};
      for (final entry in refs.entries) {
        final snap = await tx.get(entry.value);
        if (!snap.exists) throw StateError('Product no longer exists.');
        quantities[entry.key] = (snap.data()?['quantity'] as num?)?.toInt() ?? 0;
        costs[entry.key] = (snap.data()?['price'] as num?)?.toDouble() ?? 0;
      }
      var remainingPaid = paid;
      var remainingDriver = driverPaidPaise;
      for (final item in items) {
        final lineTotal = (item.quantity * item.unitPrice * 100).round();
        final linePaid = remainingPaid < lineTotal ? remainingPaid : lineTotal;
        final lineDriver = remainingDriver < linePaid ? remainingDriver : linePaid;
        remainingPaid -= linePaid;
        remainingDriver -= lineDriver;
        final id = item.product.id;
        final old = quantities[id]!;
        final after = old + item.quantity;
        final cost = (old * costs[id]! + item.quantity * item.unitPrice) / after;
        quantities[id] = after;
        costs[id] = cost;
        tx.set(_firestore.collection('transactions').doc(), {
          'productId': id, 'productName': item.product.name, 'imageUrl': item.product.imageUrl,
          'quantity': item.quantity, 'purchaseQuantity': item.quantity, 'change': item.quantity,
          'type': 'Purchase', 'recordType': 'purchase', 'unitPrice': item.unitPrice,
          'purchaseAmountPaise': (item.quantity * item.unitPrice * 100).round(),
          'buyPrice': item.unitPrice, 'mrp': cost, 'party': party, 'city': city, 'note': bill,
          'supplierInitialPaidPaise': linePaid, 'driverPaidPaise': lineDriver,
          'inventoryAfter': after, 'transactionDate': Timestamp.fromDate(date),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      for (final entry in refs.entries) {
        final aliases = Product.cleanAliases(items.where((i) => i.product.id == entry.key).map((i) => i.alias));
        tx.update(entry.value, {
          'quantity': quantities[entry.key], 'price': costs[entry.key],
          if (aliases.isNotEmpty) 'aliases': FieldValue.arrayUnion(aliases),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      tx.set(marker, {'party': party, 'bill': bill, 'date': Timestamp.fromDate(date)});
    });
  }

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
  }) async {
    final totalPaise = (quantity * unitPrice * 100).round();
    if (supplierPaidPaise != null && (type != 'Purchase' || supplierPaidPaise < 0 || supplierPaidPaise > totalPaise || party.trim().isEmpty || city.trim().isEmpty)) {
      throw StateError('Invalid supplier payment or supplier details.');
    }
    if (driverPaidPaise != null && (type != 'Purchase' || driverPaidPaise < 0 || driverPaidPaise > (supplierPaidPaise ?? totalPaise))) {
      throw StateError('Invalid driver payment allocation.');
    }
    final stockIn = type == 'Purchase' || type == 'Return';
    final change = stockIn ? quantity : -quantity;
    final isPurchase = type == 'Purchase';
    final inventory = _firestore.collection('inventory').doc(product.id);
    final transaction = _firestore.collection('transactions').doc();
    await _firestore.runTransaction((dbTransaction) async {
      final snapshot = await dbTransaction.get(inventory);
      if (!snapshot.exists) throw StateError('Product no longer exists.');
      final data = snapshot.data() ?? {};
      final currentQuantity = (data['quantity'] as num?)?.toInt() ?? 0;
      final currentCost = (data['price'] as num?)?.toDouble() ?? 0;
      if (!stockIn && quantity > currentQuantity) {
        throw StateError('Cannot remove more than current stock.');
      }
      final after = currentQuantity + change;
      final nextCost = isPurchase
          ? ((currentQuantity * currentCost) + (quantity * unitPrice)) / after
          : currentCost;
      dbTransaction.update(inventory, {
        'quantity': after,
        'price': nextCost,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      dbTransaction.set(transaction, {
      'productId': product.id,
      'productName': product.name,
      'imageUrl': product.imageUrl,
      'quantity': quantity,
      'change': change,
      'type': type,
      'recordType': type == 'Purchase' ? 'purchase' : 'inventory_transaction',
      'unitPrice': unitPrice,
      if (type == 'Purchase') 'purchaseQuantity': quantity,
      if (type == 'Purchase') 'buyPrice': unitPrice,
      if (type == 'Purchase') 'purchaseAmountPaise': totalPaise,
      'supplierInitialPaidPaise': ?supplierPaidPaise,
      if (isPurchase) 'driverPaidPaise': driverPaidPaise ?? 0,
      'mrp': nextCost,
      'party': party,
      'city': city,
      'note': note,
      'inventoryAfter': after,
      'transactionDate': Timestamp.fromDate(date),
      'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Records a business expense without changing inventory quantities.
  Future<void> recordExpense({
    required String description,
    required double amount,
    required String party,
    required String city,
    required String note,
    required DateTime date,
    bool driverPaid = false,
  }) => _firestore.collection('transactions').add({
    'productId': '',
    'productName': description,
    'quantity': 1,
    'change': 0,
    'type': 'Expense',
    'expensePaidByDriver': driverPaid,
    'recordType': 'expense',
    'unitPrice': amount,
    'mrp': 0,
    'party': party,
    'city': city,
    'note': note,
    'transactionDate': Timestamp.fromDate(date),
    'createdAt': FieldValue.serverTimestamp(),
  });

  /// Saves every line of one bill in a single Firestore batch.
  Future<List<String>> recordSale({
    required List<({Product product, int quantity, double unitPrice})> items,
    required String party,
    required String city,
    required String billNumber,
    required DateTime date,
    bool isCredit = false,
    double creditPaidAmount = 0,
    bool driverCollected = false,
  }) async {
    // Batches are persisted locally by Firestore, unlike transactions which
    // need a live server round trip. This lets both roles create bills offline
    // and automatically uploads them once the device reconnects.
    final batch = _firestore.batch();
    final transactionIds = <String>[];
    var remainingCreditPayment = creditPaidAmount;
    for (final saleItem in items) {
      final product = saleItem.product;
      if (saleItem.quantity > product.quantity) {
        throw StateError('${product.name} does not have enough stock.');
      }
      final after = product.quantity - saleItem.quantity;
      final lineTotal = saleItem.quantity * saleItem.unitPrice;
      final paidOnLine = isCredit
          ? (remainingCreditPayment > lineTotal
              ? lineTotal
              : remainingCreditPayment)
          : lineTotal;
      if (isCredit) remainingCreditPayment -= paidOnLine;
      batch.update(_firestore.collection('inventory').doc(product.id), {
        'quantity': FieldValue.increment(-saleItem.quantity),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      final transaction = _firestore.collection('transactions').doc();
      transactionIds.add(transaction.id);
      batch.set(transaction, {
          'productId': product.id,
          'productName': product.name,
          'imageUrl': product.imageUrl,
          'quantity': saleItem.quantity,
          'change': -saleItem.quantity,
          'type': 'Sale',
          'recordType': 'inventory_transaction',
          'unitPrice': saleItem.unitPrice,
          'mrp': product.cost,
          'party': party,
          'city': city,
          'note': billNumber,
          'isCredit': isCredit,
          'debtStatus': paidOnLine >= lineTotal - .005 ? 'paid' : 'open',
          'creditPaidAmount': paidOnLine,
          'initialPaidAmount': paidOnLine,
          'driverCollected': driverCollected,
          'inventoryAfter': after,
          'transactionDate': Timestamp.fromDate(date),
          'createdAt': FieldValue.serverTimestamp(),
        });
    }
    // Do not wait for a server acknowledgement: when offline this batch is
    // stored in Firestore's local queue, while the order receipt must remain
    // available to print immediately.
    await batch.commit();
    return transactionIds;
  }

  Future<void> settleSaleDebt(List<String> transactionIds) async {
    await _applyDebtPayment(transactionIds, null);
  }

  Future<void> recordDebtPayment({
    required List<({String id, double total, double paid})> items,
    required double amount,
    bool driverCollected = false,
  }) async {
    if (!amount.isFinite || amount <= 0) throw StateError('Invalid payment');
    await _applyDebtPayment(items.map((i) => i.id).toList(), amount, driverCollected: driverCollected);
  }

  Future<void> _applyDebtPayment(List<String> ids, double? amount, {bool driverCollected = false}) async {
    if (ids.isEmpty) return;
    final now = Timestamp.now();
    await _firestore.runTransaction((tx) async {
      final snapshots = <DocumentSnapshot<Map<String, dynamic>>>[];
      for (final id in ids.toSet()) {
        snapshots.add(await tx.get(_firestore.collection('transactions').doc(id)));
      }
      var remaining = amount ?? double.infinity;
      for (final snap in snapshots) {
        final data = snap.data();
        if (data == null || data['isCredit'] != true || data['debtStatus'] == 'paid') continue;
        final total = ((data['quantity'] as num?)?.toDouble() ?? 0) * ((data['unitPrice'] as num?)?.toDouble() ?? 0);
        final paid = (data['creditPaidAmount'] as num?)?.toDouble() ?? 0;
        final due = total - paid;
        if (due <= 0 || remaining <= 0) continue;
        final applied = remaining < due ? remaining : due;
        final next = paid + applied;
        tx.update(snap.reference, {
          'creditPaidAmount': next,
          'debtStatus': next >= total - .005 ? 'paid' : 'open',
          if (next >= total - .005) 'paidAt': FieldValue.serverTimestamp(),
          'creditPayments': FieldValue.arrayUnion([{'amount': applied, 'date': now, 'driverCollected': driverCollected}]),
        });
        remaining -= applied;
      }
      if (amount != null && remaining > .005) throw StateError('Payment exceeds current outstanding balance.');
    });
  }

  Future<void> markSaleCredit(List<String> transactionIds) async {
    if (transactionIds.isEmpty) return;
    final batch = _firestore.batch();
    for (final id in transactionIds) {
      batch.update(_firestore.collection('transactions').doc(id), {
        'isCredit': true,
        'debtStatus': 'open',
      });
    }
    await batch.commit();
  }

  /// Updates a just-completed sale and can also add new product lines.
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
  }) async {
    final total =
        items.fold<double>(
          0,
          (amount, item) => amount + item.quantity * item.unitPrice,
        ) +
        newItems.fold<double>(
          0,
          (amount, item) => amount + item.quantity * item.unitPrice,
        );
    if (!creditPaidAmount.isFinite || creditPaidAmount < 0 || creditPaidAmount > total + .005) throw StateError('Invalid paid amount.');
    final stockChanges = <String, int>{};
    for (final item in items) {
      stockChanges.update(
        item.productId,
        (change) => change + item.oldQuantity - item.quantity,
        ifAbsent: () => item.oldQuantity - item.quantity,
      );
    }
    for (final item in newItems) {
      stockChanges.update(
        item.product.id,
        (change) => change - item.quantity,
        ifAbsent: () => -item.quantity,
      );
    }
    final newTransactionReferences = newItems
        .map((_) => _firestore.collection('transactions').doc())
        .toList();
    await _firestore.runTransaction((transaction) async {
      for (final item in items) {
        final snap = await transaction.get(_firestore.collection('transactions').doc(item.transactionId));
        final data = snap.data();
        if (data == null || data['note'] != billNumber || data['productId'] != item.productId || data['quantity'] != item.oldQuantity || data['type'] != 'Sale') throw StateError('Order changed. Reload before editing.');
        if ((data['creditPayments'] as List?)?.isNotEmpty == true || (data['isCredit'] == true && data['paidAt'] != null)) throw StateError('Orders with subsequent repayments cannot be changed here.');
      }
      var remaining = isCredit ? creditPaidAmount : total;
      Map<String, dynamic> payment(double lineTotal) {
        final paid = remaining.clamp(0.0, lineTotal).toDouble();
        remaining -= paid;
        return {'isCredit': isCredit, 'creditPaidAmount': paid, 'initialPaidAmount': paid, 'debtStatus': paid >= lineTotal - .005 ? 'paid' : 'open'};
      }
      final inventory = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final productId in stockChanges.keys) {
        final reference = _firestore.collection('inventory').doc(productId);
        final snapshot = await transaction.get(reference);
        if (!snapshot.exists) throw StateError('A product in this order no longer exists.');
        final current = (snapshot.data()?['quantity'] as num?)?.toInt() ?? 0;
        if (current + stockChanges[productId]! < 0) {
          throw StateError('Not enough stock to update this order.');
        }
        inventory[productId] = snapshot;
      }
      for (final entry in stockChanges.entries) {
        final current = (inventory[entry.key]!.data()?['quantity'] as num?)?.toInt() ?? 0;
        transaction.update(_firestore.collection('inventory').doc(entry.key), {
          'quantity': current + entry.value,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      for (final item in items) {
        final reference = _firestore.collection('transactions').doc(item.transactionId);
        if (item.quantity == 0) {
          transaction.delete(reference);
        } else {
          transaction.update(reference, {
            ...payment(item.quantity * item.unitPrice),
            'quantity': item.quantity,
            'change': -item.quantity,
            'unitPrice': item.unitPrice,
            'party': party,
            'city': city,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }
      for (var index = 0; index < newItems.length; index++) {
        final item = newItems[index];
        final reference = newTransactionReferences[index];
        transaction.set(reference, {
          ...payment(item.quantity * item.unitPrice),
          'productId': item.product.id,
          'productName': item.product.name,
          'imageUrl': item.product.imageUrl,
          'quantity': item.quantity,
          'change': -item.quantity,
          'type': 'Sale',
          'recordType': 'inventory_transaction',
          'unitPrice': item.unitPrice,
          'mrp': item.product.cost,
          'party': party,
          'city': city,
          'note': billNumber,
          'inventoryAfter': (inventory[item.product.id]!.data()?['quantity'] as num?)?.toInt() ?? 0,
          'transactionDate': Timestamp.fromDate(date),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
    return newTransactionReferences.map((reference) => reference.id).toList();
  }

  /// Corrects an existing sale, restores stock for reductions, and removes
  /// sale lines whose quantity is set to zero.
  Future<void> updateSaleOrder({
    required List<
      ({String transactionId, String productId, int oldQuantity, int quantity, double unitPrice})
    > items,
    required String party,
    required String city,
    double? correctedInitialPaid,
    double? expectedPaid,
  }) async {
    final stockChanges = <String, int>{};
    for (final item in items) {
      if (item.quantity < 0 || (item.quantity > 0 && (!item.unitPrice.isFinite || item.unitPrice < 0))) {
        throw ArgumentError.value(item.quantity, 'quantity', 'Cannot be negative');
      }
      stockChanges.update(
        item.productId,
        (change) => change + item.oldQuantity - item.quantity,
        ifAbsent: () => item.oldQuantity - item.quantity,
      );
    }
    await _firestore.runTransaction((transaction) async {
      final original = <String, Map<String, dynamic>>{};
      for (final item in items) {
        final snap = await transaction.get(_firestore.collection('transactions').doc(item.transactionId));
        final data = snap.data();
        if (data == null || data['type'] != 'Sale' || data['productId'] != item.productId || data['quantity'] != item.oldQuantity) {
          throw StateError('Order changed. Reload before editing.');
        }
        original[item.transactionId] = data;
      }
      var credit = original.values.any((data) => data['isCredit'] == true);
      var remainingPaid = original.values.fold<double>(
        0,
        (amount, data) =>
            amount + ((data['creditPaidAmount'] as num?)?.toDouble() ?? 0),
      );
      final newTotal = items.fold<double>(
        0,
        (amount, item) =>
            amount +
            (item.quantity == 0 ? 0 : item.quantity * item.unitPrice),
      );
      
      final payments = <Map<String, dynamic>>[];
      for (final data in original.values) {
        for (final event in (data['creditPayments'] as List? ?? [])) {
          payments.add(Map<String, dynamic>.from(event as Map));
        }
      }
      final repaymentTotal = payments.fold<double>(0, (amount, event) => amount + ((event['amount'] as num?)?.toDouble() ?? 0));
      if (correctedInitialPaid != null) {
        if (expectedPaid == null || (remainingPaid - expectedPaid).abs() > .005) throw StateError('Payments changed. Reload before editing.');
        if (!correctedInitialPaid.isFinite || correctedInitialPaid < 0 || correctedInitialPaid + repaymentTotal > newTotal + .005) throw StateError('Invalid initial payment or total below recorded repayments.');
        remainingPaid = correctedInitialPaid + repaymentTotal;
        credit = remainingPaid < newTotal - .005 || payments.isNotEmpty;
      }
      if (credit && newTotal > 0 && remainingPaid > newTotal + .005) throw StateError('New total is below the amount already received.');
      var initialRemaining = remainingPaid -
          payments.fold<double>(
            0,
            (amount, event) =>
                amount + ((event['amount'] as num?)?.toDouble() ?? 0),
          );
      initialRemaining = initialRemaining.clamp(0.0, double.infinity).toDouble();
      var paymentIndex = 0;
      var eventRemaining = payments.isEmpty ? 0.0 : (payments.first['amount'] as num).toDouble();
      final inventory = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final productId in stockChanges.keys) {
        final reference = _firestore.collection('inventory').doc(productId);
        final snapshot = await transaction.get(reference);
        if (!snapshot.exists) throw StateError('A product in this order no longer exists.');
        inventory[productId] = snapshot;
      }
      for (final entry in stockChanges.entries) {
        final current = (inventory[entry.key]!.data()?['quantity'] as num?)?.toInt() ?? 0;
        final next = current + entry.value;
        if (next < 0) throw StateError('Not enough stock to increase this order quantity.');
        transaction.update(_firestore.collection('inventory').doc(entry.key), {
          'quantity': next,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      for (final item in items) {
        final reference = _firestore.collection('transactions').doc(item.transactionId);
        if (item.quantity == 0) {
          transaction.delete(reference);
        } else {
          final lineTotal = item.quantity * item.unitPrice;
          final paid = credit ? remainingPaid.clamp(0.0, lineTotal).toDouble() : lineTotal;
          remainingPaid -= paid;
          final initial = credit ? initialRemaining.clamp(0.0, paid).toDouble() : paid;
          initialRemaining -= initial;
          var capacity = paid - initial;
          final linePayments = <Map<String, dynamic>>[];
          while (capacity > .0000001 && paymentIndex < payments.length) {
            final applied = eventRemaining.clamp(0.0, capacity).toDouble();
            if (applied > 0) linePayments.add({...payments[paymentIndex], 'amount': applied});
            capacity -= applied;
            eventRemaining -= applied;
            if (eventRemaining <= .0000001) {
              paymentIndex++;
              if (paymentIndex < payments.length) eventRemaining = (payments[paymentIndex]['amount'] as num).toDouble();
            }
          }
          transaction.update(reference, {
            'isCredit': credit,
            'creditPaidAmount': paid,
            'initialPaidAmount': initial,
            'creditPayments': linePayments,
            'paidAt': FieldValue.delete(),
            'debtStatus': paid >= lineTotal - .005 ? 'paid' : 'open',
            'quantity': item.quantity,
            'change': -item.quantity,
            'unitPrice': item.unitPrice,
            'party': party,
            'city': city,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    });
  }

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
  }) async {
    if (quantity <= 0 || !unitPrice.isFinite || unitPrice < 0) {
      throw StateError('Invalid quantity or price.');
    }
    final inventory = _firestore.collection('inventory').doc(productId);
    final movement = _firestore.collection('transactions').doc(transactionId);
    final newChange = type == 'Purchase' ? quantity : -quantity;
    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(inventory);
      final original = await transaction.get(movement);
      final data = original.data();

      if (data == null || data['productId'] != productId || data['type'] != type || (data['change'] as num?)?.toInt() != oldChange) {
        throw StateError('Movement changed or no longer exists. Reload first.');
      }
      final total = (quantity * unitPrice * 100).round();
      if (type == 'Purchase') {
        final oldTotal = (data['purchaseAmountPaise'] as num?)?.round() ??
            (((data['purchaseQuantity'] ?? data['quantity']) as num) *
             ((data['buyPrice'] ?? data['unitPrice']) as num) * 100).round();
        final initial = (data['supplierInitialPaidPaise'] as num?)?.round() ?? oldTotal;
        final payments = data['supplierPayments'];
        final later = payments is List ? payments.whereType<Map>().fold<int>(0,
            (runningTotal, payment) => runningTotal + ((payment['paise'] as num?)?.round() ?? 0)) : 0;
        if (correctedSupplierInitialPaidPaise != null && expectedSupplierPaidPaise != initial + later) {
          throw StateError('Supplier payments changed. Reload first.');
        }
        final corrected = correctedSupplierInitialPaidPaise ?? initial;
        final oldDriver = (data['driverPaidPaise'] as num?)?.round() ?? 0;
        if (correctedDriverPaidPaise != null && expectedDriverPaidPaise != oldDriver) {
          throw StateError('Payment allocation changed. Reload first.');
        }
        final nextDriver = correctedDriverPaidPaise ?? oldDriver;
        if (nextDriver < 0 || nextDriver > (correctedSupplierInitialPaidPaise == null && data['supplierInitialPaidPaise'] == null ? total : corrected)) {
          throw StateError('Driver payment cannot exceed initial payment.');
        }
        if ((correctedSupplierInitialPaidPaise != null || data['supplierInitialPaidPaise'] != null) &&
            (corrected < 0 || corrected + later > total)) {
          throw StateError('Purchase total cannot be below recorded payments.');
        }
        if (correctedSupplierInitialPaidPaise != null && corrected + later < total && party.trim().isEmpty) {
          throw StateError('Enter supplier name for credit purchases.');
        }
        if ((later > 0 || (data['supplierInitialPaidPaise'] != null && correctedSupplierInitialPaidPaise == null)) &&
            (party != data['party'] || city != data['city'] || Timestamp.fromDate(date) != data['transactionDate'])) {
          throw StateError('Keep supplier, city and date unchanged for linked payments.');
        }
      }
      if (!snapshot.exists) throw StateError('Product no longer exists.');
      final current = (snapshot.data()?['quantity'] as num?)?.toInt() ?? 0;
      final after = current - oldChange + newChange;
      if (after < 0) throw StateError('This change would make stock negative.');
      if (newChange != oldChange || (type == 'Purchase' && unitPrice != ((data['buyPrice'] ?? data['unitPrice']) as num?)?.toDouble())) {
      transaction.update(inventory, {
        'quantity': after,
        // A corrected purchase price must also be reflected in the inventory
        // card and its total value on the dashboard.
        if (type == 'Purchase') 'price': unitPrice,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      }
      transaction.update(movement, {
        'quantity': quantity,
        'change': newChange,
        'unitPrice': unitPrice,
        if (type == 'Purchase') 'purchaseQuantity': quantity,
        if (type == 'Purchase') 'buyPrice': unitPrice,
        if (type == 'Purchase') 'purchaseAmountPaise': (quantity * unitPrice * 100).round(),
        if (type == 'Purchase' && correctedSupplierInitialPaidPaise != null)
          'supplierInitialPaidPaise': correctedSupplierInitialPaidPaise,
        if (type == 'Purchase' && correctedDriverPaidPaise != null)
          'driverPaidPaise': correctedDriverPaidPaise,
        'party': party,
        'city': city,
        'note': note,
        'transactionDate': Timestamp.fromDate(date),
        'inventoryAfter': after,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> deleteStockMovement({
    required String transactionId,
    required String productId,
    required int change,
    int? confirmedSupplierPaidPaise,
  }) async {
    final inventory = _firestore.collection('inventory').doc(productId);
    final movement = _firestore.collection('transactions').doc(transactionId);
    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(inventory);
      final original = await transaction.get(movement);
      final data = original.data();
      if (data != null && data['supplierInitialPaidPaise'] != null) {
        final payments = data['supplierPayments'];
        final paid = (data['supplierInitialPaidPaise'] as num).round() +
            (payments is List ? payments.whereType<Map>().fold<int>(0, (runningTotal, payment) => runningTotal + ((payment['paise'] as num?)?.round() ?? 0)) : 0);
        if (confirmedSupplierPaidPaise != paid) {
          throw StateError('Supplier payments changed or deletion was not confirmed. Reload first.');
        }
      }
      if (data == null || data['productId'] != productId || (data['change'] as num?)?.toInt() != change) {
        throw StateError('Movement changed or no longer exists. Reload first.');
      }
      if (!snapshot.exists) throw StateError('Product no longer exists.');
      final current = (snapshot.data()?['quantity'] as num?)?.toInt() ?? 0;
      final after = current - change;
      if (after < 0) throw StateError('Cannot delete this purchase because its stock has already been used.');
      transaction.update(inventory, {
        'quantity': after,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      transaction.delete(movement);
    });
  }
}
