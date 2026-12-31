import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Test branch is Android-only and must never fall back to production.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('InventoryPro Test supports Android only.');
    }
    return android;
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAqGDd6Kz2p8E5n7dGdEwn4ujAbF5SXjLU',
    appId: '1:693596706519:android:24366fda30e3747f5b4292',
    messagingSenderId: '693596706519',
    projectId: 'inventorypro-test',
    storageBucket: 'inventorypro-test.firebasestorage.app',
  );
}
