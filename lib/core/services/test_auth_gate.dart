import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'test_firebase_connection.dart';

const authorizedTestUid = 'UcXFvIR5Ctf2c8cIxNIOiev0vIp1';

void verifyTestAccount() {
  verifyTestProject();
  if (FirebaseAuth.instance.currentUser?.uid != authorizedTestUid) {
    throw StateError('Authorized test account required.');
  }
}

class TestAuthGate extends StatelessWidget {
  const TestAuthGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const MaterialApp(home: Scaffold(body: Center(child: CircularProgressIndicator())));
        }
        if (snapshot.data?.uid == authorizedTestUid) return child;
        return const MaterialApp(home: _TestSignIn());
      },
    );
  }
}

class _TestSignIn extends StatefulWidget {
  const _TestSignIn();
  @override
  State<_TestSignIn> createState() => _TestSignInState();
}

class _TestSignInState extends State<_TestSignIn> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String message = '';

  Future<void> signIn() async {
    setState(() { busy = true; message = ''; });
    try {
      verifyTestProject();
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.text.trim(), password: password.text,
      );
      if (result.user?.uid != authorizedTestUid) {
        await FirebaseAuth.instance.signOut();
        throw StateError('This account is not authorized for testing.');
      }
    } catch (error) {
      if (mounted) setState(() => message = testError(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('InventoryPro Test — Firebase login')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('Sign in using your authorized Firebase test account.'),
      TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
      TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
      const SizedBox(height: 16),
      FilledButton(onPressed: busy ? null : signIn, child: Text(busy ? 'Signing in...' : 'Sign in')),
      SelectableText(message),
    ]),
  );
}
