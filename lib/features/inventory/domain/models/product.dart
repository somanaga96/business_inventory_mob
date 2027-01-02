import 'package:cloud_firestore/cloud_firestore.dart';

enum ProductNameLanguage { english, tamil, marathi }

extension ProductNameLanguageLabel on ProductNameLanguage {
  String get label => switch (this) {
    ProductNameLanguage.english => 'English',
    ProductNameLanguage.tamil => 'Tamil',
    ProductNameLanguage.marathi => 'Marathi',
  };
}

class Product {
  const Product({
    required this.id,
    this.productNumber,
    required this.name,
    this.tamilName,
    this.marathiName,
    required this.category,
    required this.cost,
    required this.quantity,
    this.minStock = 10,
    this.imageUrl,
    this.aliases = const [],
  });

  final String id;
  /// Permanent human-friendly identifier, assigned and stored in Firestore.
  final int? productNumber;
  final String name;
  /// English is stored in [name] for compatibility with existing inventory.
  final String? tamilName;
  final String? marathiName;
  final String category;
  final double cost;
  final int quantity;
  final int minStock;
  final String? imageUrl;
  final List<String> aliases;

  static String normalizeAlias(String value) => value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static List<String> cleanAliases(Iterable<String> values) {
    final seen = <String>{};
    return [for (final value in values) if (normalizeAlias(value).isNotEmpty && seen.add(normalizeAlias(value))) value.trim()];
  }

  static List<Product> exactMatches(Iterable<Product> products, String input) {
    final key = normalizeAlias(input);
    if (key.isEmpty) return [];
    return products.where((p) => [p.name, p.tamilName ?? '', p.marathiName ?? '', ...p.aliases].any((n) => normalizeAlias(n) == key)).toList();
  }

  bool get low => quantity <= minStock;

  int? get unitsPerTray {
    final normalized = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (normalized.contains('sprite') ||
        normalized.contains('thumsup') ||
        normalized.contains('thumbsup')) {
      return 28;
    }
    if (normalized.contains('jeera')) {
      return 24;
    }
    if (normalized.contains('egg') ||
        normalized.contains('sting') ||
        normalized.contains('mirinda') ||
        normalized.contains('mango') ||
        normalized.contains('slice') ||
        normalized.contains('nimbu')) {
      return 30;
    }
    return null;
  }

  String? trayLabelFor(int units) {
    final size = unitsPerTray;
    if (size == null) return null;
    return '${(units / size).toStringAsFixed(2)} trays ($size units per tray)';
  }

  /// A compact label for pickers, so staff can identify the same item in all
  /// three supported product-name languages.
  String get displayName => [
    name,
    if (tamilName?.isNotEmpty ?? false) tamilName!,
    if (marathiName?.isNotEmpty ?? false) marathiName!,
  ].join(' / ');

  String nameFor(ProductNameLanguage language) => switch (language) {
    ProductNameLanguage.english => name,
    ProductNameLanguage.tamil => (tamilName?.isNotEmpty ?? false) ? tamilName! : name,
    ProductNameLanguage.marathi => (marathiName?.isNotEmpty ?? false)
        ? marathiName!
        : name,
  };

  factory Product.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) => Product.fromData(doc.id, doc.data() ?? {});

  factory Product.fromData(String id, Map<String, dynamic> data) {
    num number(dynamic value) =>
        value is num ? value : num.tryParse('$value') ?? 0;
    return Product(
      id: id,
      productNumber: number(data['productNumber']).toInt() == 0
          ? null
          : number(data['productNumber']).toInt(),
      name: '${data['name'] ?? 'Untitled product'}',
      tamilName: data['tamilName'] as String?,
      marathiName: data['marathiName'] as String?,
      category: '${data['category'] ?? 'Other'}',
      cost: number(data['price']).toDouble(),
      quantity: number(data['quantity']).toInt(),
      minStock: number(data['minStock'] ?? 10).toInt(),
      imageUrl: data['imageUrl'] as String?,
      aliases: cleanAliases((data['aliases'] is List ? data['aliases'] as List : const []).whereType<String>()),
    );
  }
}
