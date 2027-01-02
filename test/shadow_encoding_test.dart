import 'package:business_inventory_mob/core/storage/firestore_sync_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
