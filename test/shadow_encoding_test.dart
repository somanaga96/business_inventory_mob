import 'package:business_inventory_mob/core/storage/firestore_sync_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shadow payload round trip preserves nested values and numeric types', () {
    final original = <String, dynamic>{'quantity': 2, 'price': 2.5, 'nested': {'items': [null, true, 'Egg']}};
    final encoded = FirestoreSyncSource.encodeDocument(original);
    final decoded = FirestoreSyncSource.decodeDocument(encoded);
    expect(decoded, original);
    expect(FirestoreSyncSource.encodeDocument(decoded), encoded);
  });
  test('unknown payload version fails closed', () {
    expect(() => FirestoreSyncSource.decodeDocument('{"version":2}'), throwsFormatException);
  });
  test('map ordering does not change encoded payload', () {
    expect(
      FirestoreSyncSource.encodeDocument({'b': 2, 'a': {'y': 1, 'x': 2}}),
      FirestoreSyncSource.encodeDocument({'a': {'x': 2, 'y': 1}, 'b': 2}),
    );
  });
  test('changed quantity and numeric type remain distinguishable', () {
    final original = FirestoreSyncSource.encodeDocument({'quantity': 2});
    expect(FirestoreSyncSource.encodeDocument({'quantity': 3}), isNot(original));
    expect(FirestoreSyncSource.encodeDocument({'quantity': 2.0}), isNot(original));
  });
}
