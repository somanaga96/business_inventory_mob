from pathlib import Path
import re

# This runs only in the disposable web CI checkout.
main = Path('lib/main.dart')
s = main.read_text()
start = s.index('Future<void> main() async {')
end = s.index('Future<String> driverPasswordHash', start)
s = s[:start] + """Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorWidget.builder = (details) => Material(
    child: Center(child: Text('Preview screen error: ${details.exceptionAsString()}')),
  );
  runApp(const PreviewStartup());
}

class PreviewStartup extends StatefulWidget {
  const PreviewStartup({super.key});
  @override
  State<PreviewStartup> createState() => _PreviewStartupState();
}

class _PreviewStartupState extends State<PreviewStartup> {
  late final Future<void> startup = Future<void>.sync(seedPreview)
      .timeout(const Duration(seconds: 20));

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: startup,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Preview startup failed: ${snapshot.error}'),
              ),
            ),
          ),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const MaterialApp(
          home: Scaffold(body: Center(child: CircularProgressIndicator())),
        );
      }
      return const PreviewApp();
    },
  );
}

class PreviewApp extends StatefulWidget {
  const PreviewApp({super.key});
  @override
  State<PreviewApp> createState() => _PreviewAppState();
}

class _PreviewAppState extends State<PreviewApp> {
  bool dark = false;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    home: Banner(
      message: 'DEMO',
      location: BannerLocation.topEnd,
      child: InventoryHome(
        user: const AppUser(username: 'demo', role: UserRole.admin),
        onToggleTheme: () => setState(() => dark = !dark),
        onLogout: () {},
      ),
    ),
  );
}

""" + s[end:]
s = s.replace("import 'package:firebase_core/firebase_core.dart';\n", '')
s = s.replace("import 'firebase/firebase_options.dart';\n", '')
s = s.replace("('admin', 'admin123')", "('demo', 'demo-only')").replace("('sales1', 'sales567')", "('demo-sales', 'demo-only')")
main.write_text(s)
for p in Path('lib').rglob('*.dart'):
    s = p.read_text()
    if 'FirebaseFirestore.instanceFor' in s:
        raise SystemExit(f'Unsupported Firestore instanceFor in {p}')
    if 'FirebaseFirestore.instance' in s or p == main:
        s = "import 'package:business_inventory_mob/preview_store.dart';\n" + s.replace('FirebaseFirestore.instance', 'previewFirestore')
        p.write_text(s)
Path('lib/firebase/firebase_options.dart').unlink()
Path('lib/preview_store.dart').write_text("""import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';

final FirebaseFirestore previewFirestore = FakeFirebaseFirestore();

Future<void> seedPreview() async {
  final now = Timestamp.now();
  for (final (id, name, quantity, price, number) in [
    ('egg', 'Egg', 3000, 7.0, 1),
    ('sprite', 'Sprite', 280, 20.0, 2),
    ('sting', 'Sting', 300, 20.0, 3),
  ]) {
    await previewFirestore.collection('inventory').doc(id).set({
      'name': name,
      'category': 'Other',
      'quantity': quantity,
      'price': price,
      'minStock': 30,
      'productNumber': number,
      'createdAt': now,
      'updatedAt': now,
    });
  }
  await previewFirestore.collection('metadata').doc('productNumberCounter')
      .set({'lastProductNumber': 3});
}
""")
