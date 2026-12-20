import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'core/theme/app_theme.dart';
import 'core/services/app_session.dart';
import 'core/services/thermal_receipt_printer.dart';
import 'firebase/firebase_options.dart';
import 'features/alerts/presentation/alerts_page.dart';
import 'features/bills/presentation/bills_history_page.dart';
import 'features/bills/presentation/bills_page.dart';
import 'features/bills/presentation/debt_page.dart';
import 'features/dashboard/presentation/dashboard_page.dart';
import 'features/history/presentation/history_page.dart';
import 'features/history/presentation/cumulative_history_page.dart';
import 'features/inventory/application/controllers/inventory_controller.dart';
import 'features/inventory/domain/models/product.dart';
import 'features/inventory/presentation/stock_page.dart';
import 'features/inventory/presentation/inventory_history_page.dart';
import 'features/products/presentation/products_page.dart';
import 'features/reports/presentation/business_summary_page.dart';
import 'features/reports/presentation/cash_flow_page.dart';
import 'features/reports/presentation/daily_reconciliation_page.dart';
import 'features/reports/presentation/business_intelligence_page.dart';
import 'features/reports/presentation/product_report_page.dart';
import 'features/sales/presentation/sales2_home_page.dart';
import 'features/purchases/presentation/purchase_history_page.dart';
import 'features/purchases/presentation/purchase_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {}
  runApp(const InventoryProApp());
}

Future<String> driverPasswordHash(String password, List<int> salt) async {
  final algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );
  final key = await algorithm.deriveKey(
    secretKey: SecretKey(utf8.encode(password)),
    nonce: salt,
  );
  return base64Encode(await key.extractBytes());
}

enum UserRole { admin, sales1, sales2 }

class AppUser {
  const AppUser({required this.username, required this.role});

  final String username;
  final UserRole role;
}

class InventoryProApp extends StatefulWidget {
  const InventoryProApp({super.key});

  @override
  State<InventoryProApp> createState() => _InventoryProAppState();
}

class _InventoryProAppState extends State<InventoryProApp> {
  ThemeMode themeMode = ThemeMode.light;
  AppUser? currentUser;
  bool sessionReady = false;
  bool loginBusy = false;
  String? accessMessage;
  int navigationEpoch = 0;
  final driverSession = const FlutterSecureStorage();
  static const driverSessionKey = 'inventory_driver_session';
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? accessSubscription;

  DocumentReference<Map<String, dynamic>> driverAccess(String username) =>
      FirebaseFirestore.instance.collection('drivers').doc(username);

  Future<bool> checkSales2Access(String username) async {
    try {
      final snapshot = await driverAccess(username).get(const GetOptions(source: Source.server));
      if (!snapshot.exists || snapshot.data()?['enabled'] != true) {
        accessMessage = 'Your access has been revoked. Contact Admin.';
        return false;
      }
      return true;
    } catch (_) {
      accessMessage = 'Connect to the internet to verify your access.';
      return false;
    }
  }

  void watchSales2Access() {
    final username = currentUser?.username;
    if (username == null) {
      unawaited(_logout());
      return;
    }
    accessSubscription = driverAccess(username).snapshots(includeMetadataChanges: true).listen(
      (snapshot) {
        if (currentUser?.role != UserRole.sales2 || !mounted) {
          return;
        }
        if (!snapshot.exists || snapshot.data()?['enabled'] != true) {
          accessMessage = 'Your access has been revoked. Contact Admin.';
          unawaited(_logout());
        }
      },
      onError: (Object error) {
        if (mounted && currentUser?.role == UserRole.sales2) {
          accessMessage = 'Unable to verify access. Please sign in again.';
          unawaited(_logout());
        }
      },
    );
  }

  @override
  void dispose() {
    unawaited(accessSubscription?.cancel());
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _setScreenSecurity(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await const MethodChannel('inventory/screen_security')
        .invokeMethod<void>('setSecure', {'enabled': enabled});
  }

  Future<void> _restoreSession() async {
    final savedDarkTheme = await AppSession.readDarkTheme();
    var username = await AppSession.readUsername();
    if (!['admin', 'sales', 'sales1'].contains(username)) {
      username = null;
      try {
        final saved = await driverSession.read(key: driverSessionKey);
        if (saved != null) {
          final data = jsonDecode(saved) as Map<String, dynamic>;
          final driver = data['username'];
          final verifier = data['verifier'];
          if (driver is String && verifier is String &&
              RegExp(r'^[a-z0-9_]{3,32}$').hasMatch(driver) &&
              !['admin', 'sales', 'sales1'].contains(driver)) {
            final snapshot = await driverAccess(driver).get(
              const GetOptions(source: Source.server),
            );
            if (snapshot.data()?['enabled'] == true &&
                snapshot.data()?['passwordHash'] == verifier) {
              username = driver;
            } else {
              await driverSession.delete(key: driverSessionKey);
              accessMessage = 'Driver access revoked or credentials changed.';
            }
          }
        }
      } catch (_) {
        accessMessage = 'Connect to the internet to verify your session.';
      }
    }
    try {
      await _setScreenSecurity(username != null && !['admin', 'sales', 'sales1'].contains(username));
    } on PlatformException {
      if (mounted) {
        setState(() => sessionReady = true);
      }
      return;
    } on MissingPluginException {
      if (mounted) {
        setState(() => sessionReady = true);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      themeMode = savedDarkTheme == true ? ThemeMode.dark : ThemeMode.light;
      currentUser = switch (username) {
        'admin' => const AppUser(username: 'admin', role: UserRole.admin),
        'sales' || 'sales1' => const AppUser(username: 'sales1', role: UserRole.sales1),
        null => null,
        _ => AppUser(username: username, role: UserRole.sales2),
      };
      sessionReady = true;
    });
    if (currentUser?.role == UserRole.sales2) {
      watchSales2Access();
    }
  }

  Future<void> _login(AppUser user, String password) async {
    if (loginBusy) {
      return;
    }
    setState(() {
      loginBusy = true;
      accessMessage = null;
    });
    try {
      String? verifier;
      if (user.role == UserRole.sales2) {
        try {
          final snapshot = await driverAccess(user.username).get(
            const GetOptions(source: Source.server),
          );
          final data = snapshot.data();
          final salt = data?['passwordSalt'];
          final hash = data?['passwordHash'];
          if (salt is! String || hash is! String ||
              await driverPasswordHash(password, base64Decode(salt)) != hash) {
            accessMessage = 'Invalid username or password.';
            return;
          }
          if (!await checkSales2Access(user.username)) {
            return;
          }
          verifier = hash;
        } catch (_) {
          accessMessage = 'Unable to verify driver login. Check your connection.';
          return;
        }
      }
      await _completeLogin(user, verifier);
    } finally {
      if (mounted) {
        setState(() => loginBusy = false);
      }
    }
  }

  Future<void> _completeLogin(AppUser user, String? verifier) async {
    try {
      await _setScreenSecurity(user.role == UserRole.sales2);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    if (!mounted) {
      return;
    }
    try {
      if (user.role == UserRole.sales2) {
        await AppSession.clear();
        await driverSession.write(
          key: driverSessionKey,
          value: jsonEncode({'username': user.username, 'verifier': verifier}),
        );
      } else {
        await driverSession.delete(key: driverSessionKey);
        await AppSession.saveUsername(user.username);
      }
    } catch (_) {
      accessMessage = 'Unable to save your session. Please try again.';
      await _setScreenSecurity(false);
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => currentUser = user);
    if (user.role == UserRole.sales2) {
      watchSales2Access();
    }
  }

  Future<void> _logout() async {
    if (!mounted) {
      return;
    }
    setState(() {
      currentUser = null;
      navigationEpoch++;
    });
    final subscription = accessSubscription;
    accessSubscription = null;
    await subscription?.cancel();
    await AppSession.clear();
    try {
      await driverSession.delete(key: driverSessionKey);
    } finally {
      await _setScreenSecurity(false);
    }
  }

  void toggleTheme() {
    final systemBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final isDark =
        themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system && systemBrightness == Brightness.dark);
    final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;
    setState(() => themeMode = nextMode);
    AppSession.saveDarkTheme(nextMode == ThemeMode.dark);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    key: ValueKey(navigationEpoch),
    title: 'Inventory',
    debugShowCheckedModeBanner: false,
    themeMode: themeMode,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    home: !sessionReady
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : currentUser == null
        ? LoginPage(onLogin: _login, accessMessage: accessMessage, busy: loginBusy)
        : InventoryHome(
            user: currentUser!,
            onToggleTheme: toggleTheme,
            onLogout: _logout,
          ),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin, this.accessMessage, this.busy = false});

  final String? accessMessage;
  final bool busy;

  final void Function(AppUser, String) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();
  String? error;

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void login() {
    final username = usernameController.text.trim();
    final password = passwordController.text;
    final user = switch ((username, password)) {
      ('admin', 'admin123') => const AppUser(
        username: 'admin',
        role: UserRole.admin,
      ),
      ('sales1', 'sales567') => const AppUser(
        username: 'sales1',
        role: UserRole.sales1,
      ),
      _ => null,
    };
    final normalized = username.toLowerCase();
    if (user == null &&
        (['admin', 'sales', 'sales1'].contains(normalized) ||
            !RegExp(r'^[a-z0-9_]{3,32}$').hasMatch(normalized))) {
      setState(() => error = 'Invalid username or password.');
      return;
    }
    setState(() => error = null);
    widget.onLogin(
      user ?? AppUser(username: normalized, role: UserRole.sales2),
      password,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.inventory_2_outlined,
                  color: primary,
                  size: 64,
                ),
                const SizedBox(height: 16),
                Text(
                  'InventoryPro',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: usernameController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  onSubmitted: (_) => login(),
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (error != null || widget.accessMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error ?? widget.accessMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: widget.busy ? null : login,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Login'),
                ),
                const SizedBox(height: 20),
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Sales accounts: sales1 and sales2',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class InventoryHome extends StatefulWidget {
  const InventoryHome({
    super.key,
    required this.user,
    required this.onToggleTheme,
    required this.onLogout,
  });
  final AppUser user;
  final VoidCallback onToggleTheme;
  final VoidCallback onLogout;
  @override
  State<InventoryHome> createState() => _InventoryHomeState();
}

class _InventoryHomeState extends State<InventoryHome> {
  int tab = 0;
  ProductNameLanguage productLanguage = ProductNameLanguage.english;
  late final InventoryController controller;
  bool firebaseReady = false;
  bool productNumberMigrationStarted = false;
  final sample = const [
    Product(
      id: 'egg',
      name: 'Egg',
      tamilName: 'முட்டை',
      marathiName: 'अंडे',
      category: 'Other',
      cost: 5,
      quantity: 50,
      minStock: 60,
    ),
    Product(
      id: 'kurkure',
      name: 'Kurkure',
      tamilName: 'குர்குரே',
      marathiName: 'कुरकुरे',
      category: 'Kitchen',
      cost: 4,
      quantity: 50,
    ),
  ];
  @override
  void initState() {
    super.initState();
    productLanguage = switch (widget.user.role) {
      UserRole.sales2 => ProductNameLanguage.english,
      UserRole.sales1 => ProductNameLanguage.marathi,
      UserRole.admin => ProductNameLanguage.tamil,
    };
    controller = InventoryController();
    try {
      FirebaseFirestore.instance;
      firebaseReady = true;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Product>>(
    stream: firebaseReady ? controller.products : null,
    builder: (context, snapshot) {
      final products = snapshot.data ?? sample;
      if (firebaseReady &&
          snapshot.hasData &&
          !productNumberMigrationStarted &&
          products.any((product) => product.productNumber == null)) {
        productNumberMigrationStarted = true;
        controller.assignMissingProductNumbers(products).catchError((_) {
          productNumberMigrationStarted = false;
        });
      }
      if (widget.user.role == UserRole.sales2) {
        return Sales2HomePage(
          products: products,
          submit: recordTransaction,
          controller: controller,
          language: productLanguage,
          onLogout: widget.onLogout,
          onLanguageChanged: (language) => setState(() => productLanguage = language),
        );
      }
      final isSalesUser = widget.user.role == UserRole.sales1;
      if (isSalesUser) {
        return Scaffold(
          appBar: AppBar(title: const Text('Orders')),
          drawer: Drawer(
            child: SafeArea(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  const ListTile(
                    leading: CircleAvatar(
                      backgroundColor: primary,
                      child: Icon(Icons.person_outline, color: Colors.white),
                    ),
                    title: Text(
                      'Sales 1',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text('Orders only'),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.translate),
                    title: const Text('Product name language'),
                    trailing: DropdownButton<ProductNameLanguage>(
                      value: productLanguage,
                      underline: const SizedBox.shrink(),
                      items: ProductNameLanguage.values
                          .map(
                            (language) => DropdownMenuItem(
                              value: language,
                              child: Text(language.label),
                            ),
                          )
                          .toList(),
                      onChanged: (language) {
                        if (language != null) {
                          setState(() => productLanguage = language);
                        }
                      },
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      Theme.of(context).brightness == Brightness.dark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                    ),
                    title: const Text('Dark theme'),
                    trailing: Switch(
                      value: Theme.of(context).brightness == Brightness.dark,
                      onChanged: (_) => widget.onToggleTheme(),
                    ),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.logout),
                    title: const Text('Logout'),
                    onTap: widget.onLogout,
                  ),
                ],
              ),
            ),
          ),
          body: SafeArea(
            child: Bills(
              products: products,
              submit: recordTransaction,
              controller: controller,
              language: productLanguage,
              showLastCompletedOrder: true,
            ),
          ),
        );
      }
      final screenWidth = MediaQuery.sizeOf(context).width;
      final screenHeight = MediaQuery.sizeOf(context).height;
      final billButtonWidth = screenWidth * .90;
      final billButtonHeight = screenHeight * .07;
      final views = [
        Dashboard(
          products: products,
          controller: controller,
          language: productLanguage,
          openTab: (index) => setState(() => tab = index),
        ),
        Products(
          products: products,
          add: addProduct,
          edit: editProduct,
          remove: deleteProduct,
          language: productLanguage,
        ),
        Stock(products: products, adjust: adjust, language: productLanguage),
        PurchasePage(
          controller: controller,
          products: products,
          submit: recordTransaction,
          recordExpense: recordExpense,
          language: productLanguage,
        ),
        PurchaseHistoryPage(
          controller: controller,
          language: productLanguage,
          products: products,
        ),
        Bills(
          products: products,
          submit: recordTransaction,
          controller: controller,
          language: productLanguage,
          showLastCompletedOrder: true,
        ),
        BillsHistory(
          controller: controller,
          products: products,
          language: productLanguage,
          showDailySummary: true,
        ),
        CumulativeHistoryPage(controller: controller, products: products),
        Alerts(products: products, language: productLanguage),
        BusinessSummary(controller: controller),
        HistoryPage(
          controller: controller,
          language: productLanguage,
          products: products,
        ),
        ProductReportPage(
          controller: controller,
          products: products,
          language: productLanguage,
        ),
        InventoryHistoryPage(
          controller: controller,
          products: products,
          language: productLanguage,
        ),
        DebtPage(controller: controller),
        DebtPage(controller: controller, showHistory: true),
        BusinessIntelligencePage(controller: controller, products: products, language: productLanguage),
        CashFlowPage(controller: controller),
        const DailyReconciliationPage(admin: true),
        const _UserAccessPage(),
      ];
      return Scaffold(
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Theme.of(context).colorScheme.surface,
          title: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Text(
                  'IP',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'InventoryPro',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Home',
              onPressed: tab == 0 ? null : () => setState(() => tab = 0),
              icon: const Icon(Icons.home_outlined, color: primary),
            ),
          ],
        ),
        drawer: Drawer(
          child: SafeArea(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                const ListTile(
                  leading: CircleAvatar(
                    backgroundColor: primary,
                    child: Text(
                      'IP',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  title: Text(
                    'InventoryPro',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.translate),
                  title: const Text('Product name language'),
                  trailing: DropdownButton<ProductNameLanguage>(
                    value: productLanguage,
                    underline: const SizedBox.shrink(),
                    items: ProductNameLanguage.values
                        .map(
                          (language) => DropdownMenuItem(
                            value: language,
                            child: Text(language.label),
                          ),
                        )
                        .toList(),
                    onChanged: (language) {
                      if (language != null) {
                        setState(() => productLanguage = language);
                      }
                    },
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: Icon(
                    Theme.of(context).brightness == Brightness.dark
                        ? Icons.dark_mode_outlined
                        : Icons.light_mode_outlined,
                  ),
                  title: const Text('Dark theme'),
                  trailing: Switch(
                    value: Theme.of(context).brightness == Brightness.dark,
                    onChanged: (_) => widget.onToggleTheme(),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.bluetooth_searching),
                  title: const Text('Change printer'),
                  subtitle: const Text(
                    'Choose a different printer on the next print.',
                  ),
                  onTap: () {
                    ThermalReceiptPrinter.resetPrinter();
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Printer selection cleared.'),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Backup products'),
                  subtitle: const Text('Export products as JSON'),
                  onTap: exportBackup,
                ),
                ListTile(
                  leading: const Icon(Icons.restore_outlined),
                  title: const Text('Restore products'),
                  subtitle: const Text('Add missing products from JSON'),
                  onTap: restoreProducts,
                ),
                const Divider(),
                ...[
                  'Overview',
                  'Products',
                  'Inventory',
                  'பொருள் வாங்க',
                  'Purchase history',
                  'Orders',
                  'Order history',
                  'Sales order cumulative',
                  'Alerts',
                  'Business summary',
                  'History',
                  'Product report',
                  'Inventory history',
                  'Credit & debt',
                  'Credit history',
                  'Business Intelligence',
                  'Cash Flow',
                  'Daily Reconciliation',
                  'Driver Management',
                ].asMap().entries.map(
                  (entry) => ListTile(
                    selected: tab == entry.key,
                    selectedTileColor: primary.withValues(alpha: .10),
                    leading: Icon(
                      [
                        Icons.grid_view_rounded,
                        Icons.inventory_2_outlined,
                        Icons.warehouse_outlined,
                        Icons.swap_horiz,
                        Icons.history,
                        Icons.receipt_long_outlined,
                        Icons.receipt_long,
                        Icons.summarize_outlined,
                        Icons.warning_amber_outlined,
                        Icons.insights_outlined,
                        Icons.history_outlined,
                        Icons.analytics_outlined,
                        Icons.inventory_2_outlined,
                        Icons.account_balance_wallet_outlined,
                        Icons.history_toggle_off_outlined,
                        Icons.analytics_outlined,
                        Icons.account_balance_wallet_outlined,
                        Icons.fact_check_outlined,
                        Icons.manage_accounts_outlined,
                      ][entry.key],
                      color: tab == entry.key ? primary : null,
                    ),
                    title: Text(entry.value),
                    onTap: () {
                      setState(() => tab = entry.key);
                      Navigator.pop(context);
                    },
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Logout'),
                  onTap: widget.onLogout,
                ),
              ],
            ),
          ),
        ),
        body: SafeArea(child: views[tab]),
        floatingActionButton:
            tab == 1 ||
                tab == 3 ||
                tab == 5 ||
                tab == 8 ||
                tab == 9 ||
                tab == 11 ||
                tab == 12 ||
                tab == 13 ||
                tab == 14 ||
                tab == 15 ||
                tab == 16 || tab == 17 || tab == 18
            ? null
            : SizedBox(
                width: billButtonWidth,
                height: billButtonHeight,
                child: FloatingActionButton.extended(
                  tooltip: 'பொருள் வாங்க',
                  onPressed: openPurchase,
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.shopping_cart_outlined),
                  label: const Text('பொருள் வாங்க'),
                ),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      );
    },
  );

  void openNewBill() => setState(() => tab = 5);

  void openPurchase() => setState(() => tab = 3);

  Future<void> exportBackup() async {
    try {
      final backup = await controller.createBackup();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(
                utf8.encode(const JsonEncoder.withIndent('  ').convert(backup)),
              ),
              mimeType: 'application/json',
            ),
          ],
          fileNameOverrides: ['inventorypro_backup_$stamp.json'],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not create the backup. Check your Firestore access.',
            ),
          ),
        );
      }
    }
  }

  Future<void> restoreProducts() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final bytes = picked.isEmpty ? null : await picked.first.readAsBytes();
      if (bytes == null) return;
      final decoded = jsonDecode(utf8.decode(bytes));
      final collections = decoded is Map ? decoded['collections'] : null;
      final inventory = collections is Map ? collections['inventory'] : null;
      if (inventory is! List) {
        throw const FormatException('Not an InventoryPro product backup.');
      }
      final products = inventory
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore products?'),
          content: Text(
            '${products.length} product records found. Existing products will be skipped and never overwritten.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      final restored = await controller.restoreMissingProducts(products);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$restored new product${restored == 1 ? '' : 's'} restored. Existing products were skipped.',
            ),
          ),
        );
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not restore products. Check the JSON file and Firestore access.',
            ),
          ),
        );
      }
    }
  }

  Future<void> addProduct() async {
    final aliases = TextEditingController();
    final name = TextEditingController(),
        tamilName = TextEditingController(),
        marathiName = TextEditingController(),
        category = TextEditingController(text: 'Other'),
        min = TextEditingController(text: '10'),
        imageUrl = TextEditingController();
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) {
        final screenWidth = MediaQuery.sizeOf(c).width;
        final screenHeight = MediaQuery.sizeOf(c).height;
        final horizontalInset = screenWidth * .05;
        final verticalInset = screenHeight * .03;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalInset,
            verticalInset,
            horizontalInset,
            MediaQuery.viewInsetsOf(c).bottom + verticalInset,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Add product',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                field(name, 'Product name (English)'),
                field(tamilName, 'Product name (Tamil)'),
                field(marathiName, 'Product name (Marathi)'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: aliases,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: 'Product aliases', helperText: 'One supplier name per line', border: OutlineInputBorder()),
                  ),
                ),
                field(category, 'Category'),
                field(imageUrl, 'Image URL'),
                field(min, 'Low stock level', true),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: primary,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: const Text('Save product'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (save == true && name.text.trim().isNotEmpty) {
      try {
      await controller.addProduct(
        name: name.text.trim(),
        category: category.text.trim(),
        cost: 0,
        quantity: 0,
        threshold: int.tryParse(min.text) ?? 10,
        imageUrl: imageUrl.text,
        tamilName: tamilName.text,
        marathiName: marathiName.text,
        aliases: Product.cleanAliases(aliases.text.split('\n')),
      );
      } on StateError catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    }
  }

  Widget field(TextEditingController c, String label, [bool number = false]) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: number ? TextInputType.number : null,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );
  Future<void> adjust(Product p, int delta) async {
    await controller.adjustStock(p, delta);
  }

  Future<void> recordTransaction(
    Product product,
    int quantity,
    String type,
    double unitPrice,
    String party,
    String city,
    String note,
    DateTime date,
  ) async {
    if (quantity <= 0) return;
    await controller.recordTransaction(
      product: product,
      quantity: quantity,
      type: type,
      unitPrice: unitPrice,
      party: party,
      city: city,
      note: note,
      date: date,
    );
  }

  Future<void> recordExpense(
    String description,
    double amount,
    String party,
    String city,
    String note,
    DateTime date,
  ) => controller.recordExpense(
    description: description,
    amount: amount,
    party: party,
    city: city,
    note: note,
    date: date,
  );

  Future<void> editProduct(Product p) async {
    final aliases = TextEditingController(text: p.aliases.join('\n'));
    final name = TextEditingController(text: p.name);
    final tamilName = TextEditingController(text: p.tamilName ?? '');
    final marathiName = TextEditingController(text: p.marathiName ?? '');
    final category = TextEditingController(text: p.category);
    final cost = TextEditingController(text: p.cost.toString());
    final threshold = TextEditingController(text: p.minStock.toString());
    final image = TextEditingController(text: p.imageUrl ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Edit product'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              field(name, 'Product name (English)'),
              field(tamilName, 'Product name (Tamil)'),
              field(marathiName, 'Product name (Marathi)'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: aliases,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: 'Product aliases', helperText: 'One supplier name per line', border: OutlineInputBorder()),
                  ),
                ),
              field(category, 'Category'),
              field(image, 'Image URL'),
              field(cost, 'Price', true),
              field(threshold, 'Low stock level', true),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
      await controller.updateProduct(
        product: p,
        name: name.text.trim(),
        category: category.text.trim(),
        cost: double.tryParse(cost.text) ?? p.cost,
        threshold: int.tryParse(threshold.text) ?? p.minStock,
        imageUrl: image.text.trim(),
        tamilName: tamilName.text,
        marathiName: marathiName.text,
        aliases: Product.cleanAliases(aliases.text.split('\n')),
      );
      } on StateError catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    }
  }

  Future<void> deleteProduct(Product p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text('Remove ${p.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.deleteProduct(p);
  }
}


class _UserAccessPage extends StatefulWidget {
  const _UserAccessPage();

  @override
  State<_UserAccessPage> createState() => _UserAccessPageState();
}

class _UserAccessPageState extends State<_UserAccessPage> {
  final drivers = FirebaseFirestore.instance.collection('drivers');
  bool busy = false;

  Future<void> addDriver() async {
    final name = TextEditingController();
    final username = TextEditingController();
    final password = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add driver — Sales2'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Driver name')),
          TextField(controller: username, decoration: const InputDecoration(labelText: 'Username')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password (minimum 5 characters)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    final n = name.text.trim();
    final u = username.text.trim().toLowerCase();
    final p = password.text;
    name.dispose();
    username.dispose();
    password.dispose();
    if (confirmed != true || !mounted) {
      return;
    }
    if (n.isEmpty || !RegExp(r'^[a-z0-9_]{3,32}$').hasMatch(u) ||
        ['admin', 'sales', 'sales1'].contains(u) || p.length < 5) {
      notify('Enter a name, unique username (3–32 letters, digits or underscores) and a password of at least 5 characters.');
      return;
    }
    setState(() => busy = true);
    try {
      final random = Random.secure();
      final salt = List<int>.generate(16, (_) => random.nextInt(256));
      final hash = await driverPasswordHash(p, salt);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final ref = drivers.doc(u);
        final existing = await tx.get(ref);
        if (existing.exists) {
          throw StateError('Username already exists.');
        }
        tx.set(ref, {
          'name': n,
          'username': u,
          'role': 'sales2',
          'enabled': true,
          'passwordSalt': base64Encode(salt),
          'passwordHash': hash,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      notify('Driver created. Share the username and password privately.');
    } catch (error) {
      notify('Driver creation failed: $error');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> changeAccess(DocumentReference<Map<String, dynamic>> ref, bool enabled) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? 'Allow driver access?' : 'Deny driver access?'),
        content: const Text('Existing business records will remain unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => busy = true);
    try {
      await ref.update({'enabled': enabled, 'updatedAt': FieldValue.serverTimestamp()});
    } catch (error) {
      notify('Access update failed: $error');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: drivers.snapshots(includeMetadataChanges: true),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Unable to load drivers.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.data!;
      final verified = !data.metadata.isFromCache && !data.metadata.hasPendingWrites;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Driver Management', style: Theme.of(context).textTheme.headlineSmall),
        FilledButton.icon(onPressed: busy || !verified ? null : addDriver, icon: const Icon(Icons.person_add), label: const Text('Add driver')),
        if (!verified) const Text('Awaiting server confirmation'),
        for (final doc in data.docs)
          Card(child: SwitchListTile(
            title: Text(doc.data()['name']?.toString() ?? ''),
            subtitle: Text('${doc.data()['username']} · Sales2'),
            value: doc.data()['enabled'] == true,
            onChanged: busy || !verified ? null : (enabled) => changeAccess(doc.reference, enabled),
          )),
      ]);
    },
  );
}
).hasMatch(driver) &&
              !['admin', 'sales', 'sales1'].contains(driver)) {
            final snapshot = await driverAccess(driver).get(
              const GetOptions(source: Source.server),
            );
            if (snapshot.data()?['enabled'] == true &&
                snapshot.data()?['passwordHash'] == verifier) {
              username = driver;
            } else {
              await driverSession.delete(key: driverSessionKey);
              accessMessage = 'Driver access revoked or credentials changed.';
            }
          }
        }
      } catch (_) {
        accessMessage = 'Connect to the internet to verify your session.';
      }
    }
    try {
      await _setScreenSecurity(username != null && !['admin', 'sales', 'sales1'].contains(username));
    } on PlatformException {
      if (mounted) {
        setState(() => sessionReady = true);
      }
      return;
    } on MissingPluginException {
      if (mounted) {
        setState(() => sessionReady = true);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      themeMode = savedDarkTheme == true ? ThemeMode.dark : ThemeMode.light;
      currentUser = switch (username) {
        'admin' => const AppUser(username: 'admin', role: UserRole.admin),
        'sales' || 'sales1' => const AppUser(username: 'sales1', role: UserRole.sales1),
        null => null,
        _ => AppUser(username: username, role: UserRole.sales2),
      };
      sessionReady = true;
    });
    if (currentUser?.role == UserRole.sales2) {
      watchSales2Access();
    }
  }

  Future<void> _login(AppUser user, String password) async {
    if (loginBusy) {
      return;
    }
    setState(() {
      loginBusy = true;
      accessMessage = null;
    });
    try {
      if (user.role == UserRole.sales2) {
        try {
          final snapshot = await driverAccess(user.username).get(
            const GetOptions(source: Source.server),
          );
          final data = snapshot.data();
          final salt = data?['passwordSalt'];
          final hash = data?['passwordHash'];
          if (salt is! String || hash is! String ||
              await driverPasswordHash(password, base64Decode(salt)) != hash) {
            accessMessage = 'Invalid username or password.';
            return;
          }
          if (!await checkSales2Access(user.username)) {
            return;
          }
        } catch (_) {
          accessMessage = 'Unable to verify driver login. Check your connection.';
          return;
        }
      }
      await _completeLogin(user);
    } finally {
      if (mounted) {
        setState(() => loginBusy = false);
      }
    }
  }

  Future<void> _completeLogin(AppUser user) async {
    try {
      await _setScreenSecurity(user.role == UserRole.sales2);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => currentUser = user);
    if (user.role == UserRole.sales2) {
      await AppSession.clear();
    } else {
      await AppSession.saveUsername(user.username);
    }
    if (mounted && currentUser?.role == UserRole.sales2) {
      watchSales2Access();
    }
  }

  Future<void> _logout() async {
    if (!mounted) {
      return;
    }
    setState(() {
      currentUser = null;
      navigationEpoch++;
    });
    final subscription = accessSubscription;
    accessSubscription = null;
    await subscription?.cancel();
    await AppSession.clear();
    await _setScreenSecurity(false);
  }

  void toggleTheme() {
    final systemBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final isDark =
        themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system && systemBrightness == Brightness.dark);
    final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;
    setState(() => themeMode = nextMode);
    AppSession.saveDarkTheme(nextMode == ThemeMode.dark);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    key: ValueKey(navigationEpoch),
    title: 'Inventory',
    debugShowCheckedModeBanner: false,
    themeMode: themeMode,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    home: !sessionReady
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : currentUser == null
        ? LoginPage(onLogin: _login, accessMessage: accessMessage, busy: loginBusy)
        : InventoryHome(
            user: currentUser!,
            onToggleTheme: toggleTheme,
            onLogout: _logout,
          ),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin, this.accessMessage, this.busy = false});

  final String? accessMessage;
  final bool busy;

  final void Function(AppUser, String) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();
  String? error;

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void login() {
    final username = usernameController.text.trim();
    final password = passwordController.text;
    final user = switch ((username, password)) {
      ('admin', 'admin123') => const AppUser(
        username: 'admin',
        role: UserRole.admin,
      ),
      ('sales1', 'sales567') => const AppUser(
        username: 'sales1',
        role: UserRole.sales1,
      ),
      _ => null,
    };
    final normalized = username.toLowerCase();
    if (user == null &&
        (['admin', 'sales', 'sales1'].contains(normalized) ||
            !RegExp(r'^[a-z0-9_]{3,32}$').hasMatch(normalized))) {
      setState(() => error = 'Invalid username or password.');
      return;
    }
    setState(() => error = null);
    widget.onLogin(
      user ?? AppUser(username: normalized, role: UserRole.sales2),
      password,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.inventory_2_outlined,
                  color: primary,
                  size: 64,
                ),
                const SizedBox(height: 16),
                Text(
                  'InventoryPro',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: usernameController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  onSubmitted: (_) => login(),
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (error != null || widget.accessMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error ?? widget.accessMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: widget.busy ? null : login,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Login'),
                ),
                const SizedBox(height: 20),
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Sales accounts: sales1 and sales2',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class InventoryHome extends StatefulWidget {
  const InventoryHome({
    super.key,
    required this.user,
    required this.onToggleTheme,
    required this.onLogout,
  });
  final AppUser user;
  final VoidCallback onToggleTheme;
  final VoidCallback onLogout;
  @override
  State<InventoryHome> createState() => _InventoryHomeState();
}

class _InventoryHomeState extends State<InventoryHome> {
  int tab = 0;
  ProductNameLanguage productLanguage = ProductNameLanguage.english;
  late final InventoryController controller;
  bool firebaseReady = false;
  bool productNumberMigrationStarted = false;
  final sample = const [
    Product(
      id: 'egg',
      name: 'Egg',
      tamilName: 'முட்டை',
      marathiName: 'अंडे',
      category: 'Other',
      cost: 5,
      quantity: 50,
      minStock: 60,
    ),
    Product(
      id: 'kurkure',
      name: 'Kurkure',
      tamilName: 'குர்குரே',
      marathiName: 'कुरकुरे',
      category: 'Kitchen',
      cost: 4,
      quantity: 50,
    ),
  ];
  @override
  void initState() {
    super.initState();
    productLanguage = switch (widget.user.role) {
      UserRole.sales2 => ProductNameLanguage.english,
      UserRole.sales1 => ProductNameLanguage.marathi,
      UserRole.admin => ProductNameLanguage.tamil,
    };
    controller = InventoryController();
    try {
      FirebaseFirestore.instance;
      firebaseReady = true;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Product>>(
    stream: firebaseReady ? controller.products : null,
    builder: (context, snapshot) {
      final products = snapshot.data ?? sample;
      if (firebaseReady &&
          snapshot.hasData &&
          !productNumberMigrationStarted &&
          products.any((product) => product.productNumber == null)) {
        productNumberMigrationStarted = true;
        controller.assignMissingProductNumbers(products).catchError((_) {
          productNumberMigrationStarted = false;
        });
      }
      if (widget.user.role == UserRole.sales2) {
        return Sales2HomePage(
          products: products,
          submit: recordTransaction,
          controller: controller,
          language: productLanguage,
          onLogout: widget.onLogout,
          onLanguageChanged: (language) => setState(() => productLanguage = language),
        );
      }
      final isSalesUser = widget.user.role == UserRole.sales1;
      if (isSalesUser) {
        return Scaffold(
          appBar: AppBar(title: const Text('Orders')),
          drawer: Drawer(
            child: SafeArea(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  const ListTile(
                    leading: CircleAvatar(
                      backgroundColor: primary,
                      child: Icon(Icons.person_outline, color: Colors.white),
                    ),
                    title: Text(
                      'Sales 1',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text('Orders only'),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.translate),
                    title: const Text('Product name language'),
                    trailing: DropdownButton<ProductNameLanguage>(
                      value: productLanguage,
                      underline: const SizedBox.shrink(),
                      items: ProductNameLanguage.values
                          .map(
                            (language) => DropdownMenuItem(
                              value: language,
                              child: Text(language.label),
                            ),
                          )
                          .toList(),
                      onChanged: (language) {
                        if (language != null) {
                          setState(() => productLanguage = language);
                        }
                      },
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      Theme.of(context).brightness == Brightness.dark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                    ),
                    title: const Text('Dark theme'),
                    trailing: Switch(
                      value: Theme.of(context).brightness == Brightness.dark,
                      onChanged: (_) => widget.onToggleTheme(),
                    ),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.logout),
                    title: const Text('Logout'),
                    onTap: widget.onLogout,
                  ),
                ],
              ),
            ),
          ),
          body: SafeArea(
            child: Bills(
              products: products,
              submit: recordTransaction,
              controller: controller,
              language: productLanguage,
              showLastCompletedOrder: true,
            ),
          ),
        );
      }
      final screenWidth = MediaQuery.sizeOf(context).width;
      final screenHeight = MediaQuery.sizeOf(context).height;
      final billButtonWidth = screenWidth * .90;
      final billButtonHeight = screenHeight * .07;
      final views = [
        Dashboard(
          products: products,
          controller: controller,
          language: productLanguage,
          openTab: (index) => setState(() => tab = index),
        ),
        Products(
          products: products,
          add: addProduct,
          edit: editProduct,
          remove: deleteProduct,
          language: productLanguage,
        ),
        Stock(products: products, adjust: adjust, language: productLanguage),
        PurchasePage(
          controller: controller,
          products: products,
          submit: recordTransaction,
          recordExpense: recordExpense,
          language: productLanguage,
        ),
        PurchaseHistoryPage(
          controller: controller,
          language: productLanguage,
          products: products,
        ),
        Bills(
          products: products,
          submit: recordTransaction,
          controller: controller,
          language: productLanguage,
          showLastCompletedOrder: true,
        ),
        BillsHistory(
          controller: controller,
          products: products,
          language: productLanguage,
          showDailySummary: true,
        ),
        CumulativeHistoryPage(controller: controller, products: products),
        Alerts(products: products, language: productLanguage),
        BusinessSummary(controller: controller),
        HistoryPage(
          controller: controller,
          language: productLanguage,
          products: products,
        ),
        ProductReportPage(
          controller: controller,
          products: products,
          language: productLanguage,
        ),
        InventoryHistoryPage(
          controller: controller,
          products: products,
          language: productLanguage,
        ),
        DebtPage(controller: controller),
        DebtPage(controller: controller, showHistory: true),
        BusinessIntelligencePage(controller: controller, products: products, language: productLanguage),
        CashFlowPage(controller: controller),
        const DailyReconciliationPage(admin: true),
        const _UserAccessPage(),
      ];
      return Scaffold(
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Theme.of(context).colorScheme.surface,
          title: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Text(
                  'IP',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'InventoryPro',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Home',
              onPressed: tab == 0 ? null : () => setState(() => tab = 0),
              icon: const Icon(Icons.home_outlined, color: primary),
            ),
          ],
        ),
        drawer: Drawer(
          child: SafeArea(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                const ListTile(
                  leading: CircleAvatar(
                    backgroundColor: primary,
                    child: Text(
                      'IP',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  title: Text(
                    'InventoryPro',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.translate),
                  title: const Text('Product name language'),
                  trailing: DropdownButton<ProductNameLanguage>(
                    value: productLanguage,
                    underline: const SizedBox.shrink(),
                    items: ProductNameLanguage.values
                        .map(
                          (language) => DropdownMenuItem(
                            value: language,
                            child: Text(language.label),
                          ),
                        )
                        .toList(),
                    onChanged: (language) {
                      if (language != null) {
                        setState(() => productLanguage = language);
                      }
                    },
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: Icon(
                    Theme.of(context).brightness == Brightness.dark
                        ? Icons.dark_mode_outlined
                        : Icons.light_mode_outlined,
                  ),
                  title: const Text('Dark theme'),
                  trailing: Switch(
                    value: Theme.of(context).brightness == Brightness.dark,
                    onChanged: (_) => widget.onToggleTheme(),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.bluetooth_searching),
                  title: const Text('Change printer'),
                  subtitle: const Text(
                    'Choose a different printer on the next print.',
                  ),
                  onTap: () {
                    ThermalReceiptPrinter.resetPrinter();
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Printer selection cleared.'),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('Backup products'),
                  subtitle: const Text('Export products as JSON'),
                  onTap: exportBackup,
                ),
                ListTile(
                  leading: const Icon(Icons.restore_outlined),
                  title: const Text('Restore products'),
                  subtitle: const Text('Add missing products from JSON'),
                  onTap: restoreProducts,
                ),
                const Divider(),
                ...[
                  'Overview',
                  'Products',
                  'Inventory',
                  'பொருள் வாங்க',
                  'Purchase history',
                  'Orders',
                  'Order history',
                  'Sales order cumulative',
                  'Alerts',
                  'Business summary',
                  'History',
                  'Product report',
                  'Inventory history',
                  'Credit & debt',
                  'Credit history',
                  'Business Intelligence',
                  'Cash Flow',
                  'Daily Reconciliation',
                  'Driver Management',
                ].asMap().entries.map(
                  (entry) => ListTile(
                    selected: tab == entry.key,
                    selectedTileColor: primary.withValues(alpha: .10),
                    leading: Icon(
                      [
                        Icons.grid_view_rounded,
                        Icons.inventory_2_outlined,
                        Icons.warehouse_outlined,
                        Icons.swap_horiz,
                        Icons.history,
                        Icons.receipt_long_outlined,
                        Icons.receipt_long,
                        Icons.summarize_outlined,
                        Icons.warning_amber_outlined,
                        Icons.insights_outlined,
                        Icons.history_outlined,
                        Icons.analytics_outlined,
                        Icons.inventory_2_outlined,
                        Icons.account_balance_wallet_outlined,
                        Icons.history_toggle_off_outlined,
                        Icons.analytics_outlined,
                        Icons.account_balance_wallet_outlined,
                        Icons.fact_check_outlined,
                        Icons.manage_accounts_outlined,
                      ][entry.key],
                      color: tab == entry.key ? primary : null,
                    ),
                    title: Text(entry.value),
                    onTap: () {
                      setState(() => tab = entry.key);
                      Navigator.pop(context);
                    },
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Logout'),
                  onTap: widget.onLogout,
                ),
              ],
            ),
          ),
        ),
        body: SafeArea(child: views[tab]),
        floatingActionButton:
            tab == 1 ||
                tab == 3 ||
                tab == 5 ||
                tab == 8 ||
                tab == 9 ||
                tab == 11 ||
                tab == 12 ||
                tab == 13 ||
                tab == 14 ||
                tab == 15 ||
                tab == 16 || tab == 17 || tab == 18
            ? null
            : SizedBox(
                width: billButtonWidth,
                height: billButtonHeight,
                child: FloatingActionButton.extended(
                  tooltip: 'பொருள் வாங்க',
                  onPressed: openPurchase,
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.shopping_cart_outlined),
                  label: const Text('பொருள் வாங்க'),
                ),
              ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      );
    },
  );

  void openNewBill() => setState(() => tab = 5);

  void openPurchase() => setState(() => tab = 3);

  Future<void> exportBackup() async {
    try {
      final backup = await controller.createBackup();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(
                utf8.encode(const JsonEncoder.withIndent('  ').convert(backup)),
              ),
              mimeType: 'application/json',
            ),
          ],
          fileNameOverrides: ['inventorypro_backup_$stamp.json'],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not create the backup. Check your Firestore access.',
            ),
          ),
        );
      }
    }
  }

  Future<void> restoreProducts() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final bytes = picked.isEmpty ? null : await picked.first.readAsBytes();
      if (bytes == null) return;
      final decoded = jsonDecode(utf8.decode(bytes));
      final collections = decoded is Map ? decoded['collections'] : null;
      final inventory = collections is Map ? collections['inventory'] : null;
      if (inventory is! List) {
        throw const FormatException('Not an InventoryPro product backup.');
      }
      final products = inventory
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .toList();
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore products?'),
          content: Text(
            '${products.length} product records found. Existing products will be skipped and never overwritten.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      final restored = await controller.restoreMissingProducts(products);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$restored new product${restored == 1 ? '' : 's'} restored. Existing products were skipped.',
            ),
          ),
        );
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not restore products. Check the JSON file and Firestore access.',
            ),
          ),
        );
      }
    }
  }

  Future<void> addProduct() async {
    final aliases = TextEditingController();
    final name = TextEditingController(),
        tamilName = TextEditingController(),
        marathiName = TextEditingController(),
        category = TextEditingController(text: 'Other'),
        min = TextEditingController(text: '10'),
        imageUrl = TextEditingController();
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) {
        final screenWidth = MediaQuery.sizeOf(c).width;
        final screenHeight = MediaQuery.sizeOf(c).height;
        final horizontalInset = screenWidth * .05;
        final verticalInset = screenHeight * .03;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalInset,
            verticalInset,
            horizontalInset,
            MediaQuery.viewInsetsOf(c).bottom + verticalInset,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Add product',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                field(name, 'Product name (English)'),
                field(tamilName, 'Product name (Tamil)'),
                field(marathiName, 'Product name (Marathi)'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: aliases,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: 'Product aliases', helperText: 'One supplier name per line', border: OutlineInputBorder()),
                  ),
                ),
                field(category, 'Category'),
                field(imageUrl, 'Image URL'),
                field(min, 'Low stock level', true),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: primary,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: const Text('Save product'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (save == true && name.text.trim().isNotEmpty) {
      try {
      await controller.addProduct(
        name: name.text.trim(),
        category: category.text.trim(),
        cost: 0,
        quantity: 0,
        threshold: int.tryParse(min.text) ?? 10,
        imageUrl: imageUrl.text,
        tamilName: tamilName.text,
        marathiName: marathiName.text,
        aliases: Product.cleanAliases(aliases.text.split('\n')),
      );
      } on StateError catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    }
  }

  Widget field(TextEditingController c, String label, [bool number = false]) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: number ? TextInputType.number : null,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );
  Future<void> adjust(Product p, int delta) async {
    await controller.adjustStock(p, delta);
  }

  Future<void> recordTransaction(
    Product product,
    int quantity,
    String type,
    double unitPrice,
    String party,
    String city,
    String note,
    DateTime date,
  ) async {
    if (quantity <= 0) return;
    await controller.recordTransaction(
      product: product,
      quantity: quantity,
      type: type,
      unitPrice: unitPrice,
      party: party,
      city: city,
      note: note,
      date: date,
    );
  }

  Future<void> recordExpense(
    String description,
    double amount,
    String party,
    String city,
    String note,
    DateTime date,
  ) => controller.recordExpense(
    description: description,
    amount: amount,
    party: party,
    city: city,
    note: note,
    date: date,
  );

  Future<void> editProduct(Product p) async {
    final aliases = TextEditingController(text: p.aliases.join('\n'));
    final name = TextEditingController(text: p.name);
    final tamilName = TextEditingController(text: p.tamilName ?? '');
    final marathiName = TextEditingController(text: p.marathiName ?? '');
    final category = TextEditingController(text: p.category);
    final cost = TextEditingController(text: p.cost.toString());
    final threshold = TextEditingController(text: p.minStock.toString());
    final image = TextEditingController(text: p.imageUrl ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Edit product'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              field(name, 'Product name (English)'),
              field(tamilName, 'Product name (Tamil)'),
              field(marathiName, 'Product name (Marathi)'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: aliases,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: 'Product aliases', helperText: 'One supplier name per line', border: OutlineInputBorder()),
                  ),
                ),
              field(category, 'Category'),
              field(image, 'Image URL'),
              field(cost, 'Price', true),
              field(threshold, 'Low stock level', true),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
      await controller.updateProduct(
        product: p,
        name: name.text.trim(),
        category: category.text.trim(),
        cost: double.tryParse(cost.text) ?? p.cost,
        threshold: int.tryParse(threshold.text) ?? p.minStock,
        imageUrl: image.text.trim(),
        tamilName: tamilName.text,
        marathiName: marathiName.text,
        aliases: Product.cleanAliases(aliases.text.split('\n')),
      );
      } on StateError catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    }
  }

  Future<void> deleteProduct(Product p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text('Remove ${p.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.deleteProduct(p);
  }
}


class _UserAccessPage extends StatefulWidget {
  const _UserAccessPage();

  @override
  State<_UserAccessPage> createState() => _UserAccessPageState();
}

class _UserAccessPageState extends State<_UserAccessPage> {
  final drivers = FirebaseFirestore.instance.collection('drivers');
  bool busy = false;

  Future<void> addDriver() async {
    final name = TextEditingController();
    final username = TextEditingController();
    final password = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add driver — Sales2'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Driver name')),
          TextField(controller: username, decoration: const InputDecoration(labelText: 'Username')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password (minimum 5 characters)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    final n = name.text.trim();
    final u = username.text.trim().toLowerCase();
    final p = password.text;
    name.dispose();
    username.dispose();
    password.dispose();
    if (confirmed != true || !mounted) {
      return;
    }
    if (n.isEmpty || !RegExp(r'^[a-z0-9_]{3,32}$').hasMatch(u) ||
        ['admin', 'sales', 'sales1'].contains(u) || p.length < 5) {
      notify('Enter a name, unique username (3–32 letters, digits or underscores) and a password of at least 5 characters.');
      return;
    }
    setState(() => busy = true);
    try {
      final random = Random.secure();
      final salt = List<int>.generate(16, (_) => random.nextInt(256));
      final hash = await driverPasswordHash(p, salt);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final ref = drivers.doc(u);
        final existing = await tx.get(ref);
        if (existing.exists) {
          throw StateError('Username already exists.');
        }
        tx.set(ref, {
          'name': n,
          'username': u,
          'role': 'sales2',
          'enabled': true,
          'passwordSalt': base64Encode(salt),
          'passwordHash': hash,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      notify('Driver created. Share the username and password privately.');
    } catch (error) {
      notify('Driver creation failed: $error');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  void notify(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> changeAccess(DocumentReference<Map<String, dynamic>> ref, bool enabled) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? 'Allow driver access?' : 'Deny driver access?'),
        content: const Text('Existing business records will remain unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => busy = true);
    try {
      await ref.update({'enabled': enabled, 'updatedAt': FieldValue.serverTimestamp()});
    } catch (error) {
      notify('Access update failed: $error');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: drivers.snapshots(includeMetadataChanges: true),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Unable to load drivers.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.data!;
      final verified = !data.metadata.isFromCache && !data.metadata.hasPendingWrites;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Driver Management', style: Theme.of(context).textTheme.headlineSmall),
        FilledButton.icon(onPressed: busy || !verified ? null : addDriver, icon: const Icon(Icons.person_add), label: const Text('Add driver')),
        if (!verified) const Text('Awaiting server confirmation'),
        for (final doc in data.docs)
          Card(child: SwitchListTile(
            title: Text(doc.data()['name']?.toString() ?? ''),
            subtitle: Text('${doc.data()['username']} · Sales2'),
            value: doc.data()['enabled'] == true,
            onChanged: busy || !verified ? null : (enabled) => changeAccess(doc.reference, enabled),
          )),
      ]);
    },
  );
}
