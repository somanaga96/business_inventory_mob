import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:business_inventory_mob/features/inventory/application/controllers/inventory_controller.dart';

void main() {
  test('shares source, replays latest, forwards updates and closes on logout', () async {
    final upstream = StreamController<int>.broadcast();
    var starts = 0;
    final cache = SessionReplay<int>(() {
      starts++;
      return upstream.stream;
    });
    final first = <int>[];
    final second = <int>[];
    final a = cache.stream.listen(first.add);
    upstream.add(10);
    await Future<void>.delayed(Duration.zero);
    final b = cache.stream.listen(second.add);
    await Future<void>.delayed(Duration.zero);
    expect(starts, 1);
    expect(second, [10]);
    upstream.add(20);
    await Future<void>.delayed(Duration.zero);
    expect(first, [10, 20]);
    expect(second, [10, 20]);
    await a.cancel();
    await b.cancel();
    cache.dispose();
    expect(await cache.stream.toList(), isEmpty);
    await upstream.close();
  });

  test('idle cache releases source and does not replay expired data', () async {
    final upstream = StreamController<int>.broadcast();
    var starts = 0;
    final cache = SessionReplay<int>(() {
      starts++;
      return upstream.stream;
    }, idleDuration: Duration.zero);
    final a = cache.stream.listen((_) {});
    upstream.add(1);
    await Future<void>.delayed(Duration.zero);
    await a.cancel();
    await Future<void>.delayed(Duration.zero);
    final values = <int>[];
    final b = cache.stream.listen(values.add);
    await Future<void>.delayed(Duration.zero);
    expect(starts, 2);
    expect(values, isEmpty);
    await b.cancel();
    cache.dispose();
    await upstream.close();
  });
}
