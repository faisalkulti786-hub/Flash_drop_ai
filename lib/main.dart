import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import 'firebase_options.dart';
import 'group_page.dart';
import 'customer_shop.dart';
import 'orders_page.dart';
import 'account_page.dart';
import 'pilot_group_page.dart';
import 'pilot_orders_page.dart';
import 'pilot_catalog.dart';

const pilotSandbox = bool.fromEnvironment('PILOT_SANDBOX');

const bg = Color(0xff111313),
    card = Color(0xff1c201e),
    lime = Color(0xffd6ff3f),
    coral = Color(0xffff6e61),
    muted = Color(0xff9fa7a1);
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (pilotSandbox) {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: 'demo-key',
        appId: '1:123456789:web:demo',
        messagingSenderId: '123456789',
        projectId: 'demo-flashdrop',
        storageBucket: 'demo-flashdrop.appspot.com',
      ),
    );
    final host = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? '10.0.2.2'
        : '127.0.0.1';
    await FirebaseAuth.instance.useAuthEmulator(host, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
    FirebaseFunctions.instanceFor(region: 'us-central1')
        .useFunctionsEmulator(host, 5001);
    await FirebaseStorage.instance.useStorageEmulator(host, 9199);
  } else {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  runApp(const FlashDrop());
}

class LoginPage extends StatefulWidget {
  final ValueChanged<String> onContinue;
  const LoginPage({super.key, required this.onContinue});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  String role = 'Customer';
  bool createAccount = false, busy = false;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (!email.text.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid email address to continue.'),
        ),
      );
      return;
    }
    if (password.text.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password must be at least 6 characters.'),
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      if (createAccount) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email.text.trim(),
          password: password.text,
        );
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email.text.trim(),
          password: password.text,
        );
      }
      // Signing in never grants a merchant or rider role from a UI selection.
      if (mounted) widget.onContinue('Customer');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(switch (e.code) {
              'invalid-credential' || 'wrong-password' || 'user-not-found' => 'Email or password is incorrect. If you are new, create a FlashDrop account first.',
              'email-already-in-use' =>
                'This email already has an account. Sign in instead.',
              'network-request-failed' => 'Could not connect. Check your internet connection and try again.',
              _ => e.message ?? 'Unable to sign in. Please try again.',
            }),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resetPassword() async {
    final address = email.text.trim();
    if (!address.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your email address first.')),
      );
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: address);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'If an account exists, a password reset email will arrive shortly. Check your spam folder too.',
            ),
            duration: Duration(seconds: 8),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not send the reset email.'),
          ),
        );
      }
    }
  }

  Future<void> openDemo() async {
    if (!pilotSandbox) {
      widget.onContinue(role);
      return;
    }
    setState(() => busy = true);
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: 'shopper@example.test',
        password: 'sandbox-only-123',
      );
      if (mounted) widget.onContinue('Customer');
    } on FirebaseAuthException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Demo sign-in failed. Start the demo services and seed the sample accounts, then try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),
                const Row(
                  children: [
                    Logo(),
                    SizedBox(width: 10),
                    Text(
                      'FLASHDROP',
                      style: TextStyle(
                        letterSpacing: 2.5,
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 48),
                const Text(
                  'Drops move\nfaster together.',
                  style: TextStyle(
                    fontSize: 38,
                    height: .98,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Shop local, build group savings, and get every order moving.',
                  style: TextStyle(color: muted, fontSize: 16, height: 1.4),
                ),
                const SizedBox(height: 34),
                const Text(
                  'Choose a demo workspace',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'Customer',
                      icon: Icon(Icons.shopping_bag_outlined),
                      label: Text('Shop'),
                    ),
                    ButtonSegment(
                      value: 'Merchant',
                      icon: Icon(Icons.storefront_outlined),
                      label: Text('Sell'),
                    ),
                    ButtonSegment(
                      value: 'Rider',
                      icon: Icon(Icons.delivery_dining),
                      label: Text('Ride'),
                    ),
                  ],
                  selected: {role},
                  onSelectionChanged: (v) => setState(() => role = v.first),
                ),
                const SizedBox(height: 25),
                const Text(
                  'EMAIL ADDRESS',
                  style: TextStyle(
                    color: muted,
                    fontSize: 11,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    hintText: 'you@example.com',
                    filled: true,
                    fillColor: card,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: password,
                  obscureText: true,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    hintText: 'Password (at least 6 characters)',
                    filled: true,
                    fillColor: card,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy ? null : submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: lime,
                      foregroundColor: bg,
                      minimumSize: const Size.fromHeight(54),
                    ),
                    child: Text(
                      busy
                          ? 'Please wait…'
                          : createAccount
                          ? 'Create account'
                          : 'Sign in',
                    ),
                  ),
                ),
                const SizedBox(height: 13),
                Center(
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() => createAccount = !createAccount),
                    child: Text(
                      createAccount
                          ? 'Already have an account? Sign in'
                          : 'New here? Create an account',
                    ),
                  ),
                ),
                if (!createAccount)
                  Center(
                    child: TextButton(
                      onPressed: busy ? null : resetPassword,
                      child: const Text('Forgot password?'),
                    ),
                  ),
                Center(
                  child: TextButton(
                    onPressed: busy ? null : openDemo,
                    child: const Text('Explore demo'),
                  ),
                ),
                const SizedBox(height: 26),
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: const Color(0xff252c22),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.auto_awesome, color: lime),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Flash AI helps you find better baskets and smarter drops.',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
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

class FlashDrop extends StatefulWidget {
  const FlashDrop({super.key});
  @override
  State<FlashDrop> createState() => _FlashDropState();
}

class _FlashDropState extends State<FlashDrop> {
  String? signedInRole;
  bool showSplash = true;
  @override
  void initState() {
    super.initState();
    if (Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null) {
      signedInRole = 'Customer';
    }
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(primary: lime, surface: card),
      fontFamily: 'Arial',
    ),
    home: showSplash
        ? StartupSplash(onFinished: () => setState(() => showSplash = false))
        : signedInRole == null
        ? LoginPage(onContinue: (role) => setState(() => signedInRole = role))
        : Hub(
            initialRole: signedInRole!,
            onLogout: () async {
              if (Firebase.apps.isNotEmpty) {
                await FirebaseAuth.instance.signOut();
              }
              if (mounted) setState(() => signedInRole = null);
            },
          ),
  );
}

class StartupSplash extends StatefulWidget {
  const StartupSplash({super.key, required this.onFinished});
  final VoidCallback onFinished;
  @override
  State<StartupSplash> createState() => _StartupSplashState();
}

class _StartupSplashState extends State<StartupSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  late final Animation<double> entrance;
  @override
  void initState() {
    super.initState();
    controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    entrance = CurvedAnimation(
      parent: controller,
      curve: const Interval(0, .55, curve: Curves.easeOutBack),
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) widget.onFinished();
    });
    controller.forward();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: Center(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, child) => Opacity(
          opacity: Curves.easeIn.transform(
            (controller.value * 3).clamp(0.0, 1.0),
          ),
          child: Transform.translate(
            offset: Offset(0, 35 * (1 - entrance.value)),
            child: Transform.scale(
              scale: .72 + .28 * entrance.value,
              child: child,
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: lime,
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                    color: lime.withValues(alpha: .22),
                    blurRadius: 36,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: const Icon(Icons.bolt_rounded, size: 58, color: bg),
            ),
            const SizedBox(height: 22),
            const Text(
              'FLASHDROP',
              style: TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w900,
                letterSpacing: 5,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Shop local. Save together.',
              style: TextStyle(color: muted, fontSize: 14, letterSpacing: .5),
            ),
          ],
        ),
      ),
    ),
  );
}

class Hub extends StatefulWidget {
  final String initialRole;
  final VoidCallback onLogout;
  const Hub({super.key, required this.initialRole, required this.onLogout});
  @override
  State<Hub> createState() => _HubState();
}

class _HubState extends State<Hub> {
  int tab = 0, group = 18;
  final demoOrders = <Map<String, dynamic>>[];
  late String role;
  bool joined = false;
  @override
  void initState() {
    super.initState();
    role = widget.initialRole;
  }

  void note(String s) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(s),
      backgroundColor: card,
      behavior: SnackBarBehavior.floating,
    ),
  );
  @override
  Widget build(BuildContext c) {
    final pages = role == 'Customer'
        ? [
            (pilotSandbox ||
                    (Firebase.apps.isNotEmpty &&
                        FirebaseAuth.instance.currentUser != null))
                ? PilotCatalog(
                    useSandbox: pilotSandbox,
                    openGroups: () => setState(() => tab = 1),
                    openOrders: () => setState(() => tab = 2),
                  )
                : CustomerShop(
                    onPreviewSaved: (order) {
                      setState(() {
                        if (Firebase.apps.isEmpty ||
                            FirebaseAuth.instance.currentUser == null) {
                          demoOrders.insert(0, order);
                        }
                        tab = 2;
                      });
                    },
                  ),
            _groups(),
            shell(
              over: 'Your orders',
              title: 'Orders',
              child:
                  (pilotSandbox ||
                      (Firebase.apps.isNotEmpty &&
                          FirebaseAuth.instance.currentUser != null))
                  ? const PilotOrdersPage(useSandbox: pilotSandbox)
                  : OrdersPage(demoOrders: demoOrders),
            ),
            _profile(),
          ]
        : role == 'Merchant'
        ? [_merchant(), _orders(), _merchant(), _profile()]
        : [_rider(), _orders(), _rider(), _profile()];
    final labels = role == 'Customer'
        ? const [
            ('Shop', Icons.storefront_outlined),
            ('Groups', Icons.groups_outlined),
            ('Orders', Icons.receipt_long_outlined),
            ('Profile', Icons.person_outline),
          ]
        : const [
            ('Dashboard', Icons.grid_view_outlined),
            ('Orders', Icons.receipt_long_outlined),
            ('Activity', Icons.local_shipping_outlined),
            ('Profile', Icons.person_outline),
          ];
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(key: ValueKey(role), index: tab, children: pages),
      ),
      bottomNavigationBar: NavigationBar(
        height: 70,
        backgroundColor: const Color(0xff171a18),
        indicatorColor: const Color(0xff343c27),
        selectedIndex: tab,
        onDestinationSelected: (x) => setState(() => tab = x),
        destinations: labels
            .map((x) => NavigationDestination(icon: Icon(x.$2), label: x.$1))
            .toList(),
      ),
    );
  }

  Widget shell({
    required Widget child,
    String? over,
    String? title,
    Widget? end,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Logo(),
            const SizedBox(width: 9),
            const Text(
              'FLASHDROP',
              style: TextStyle(
                letterSpacing: 2.2,
                fontWeight: FontWeight.w900,
                fontSize: 14,
              ),
            ),
            const Spacer(),
            if (end case final Widget widget) widget,
          ],
        ),
        if (over != null) ...[
          const SizedBox(height: 22),
          Text(
            over.toUpperCase(),
            style: const TextStyle(
              color: lime,
              letterSpacing: 1.4,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
        if (title != null) ...[
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(
              fontSize: 29,
              fontWeight: FontWeight.w900,
              height: 1.05,
            ),
          ),
        ],
        const SizedBox(height: 17),
        Expanded(child: child),
      ],
    ),
  );
  // Retained until the merchant-backed catalogue replaces sample inventory.
  // ignore: unused_element
  Widget _shop() => shell(
    end: IconButton(
      onPressed: () => note('You’re all caught up.'),
      icon: const Icon(Icons.notifications_none),
    ),
    child: ListView(
      children: [
        const Text(
          'Good evening, Aisha',
          style: TextStyle(color: muted, fontSize: 16),
        ),
        const SizedBox(height: 4),
        const Text(
          'What are we dropping today?',
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 17),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const TextField(
            decoration: InputDecoration(
              border: InputBorder.none,
              icon: Icon(Icons.search, color: muted),
              hintText: 'Search local stores and essentials',
              hintStyle: TextStyle(color: muted),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _flash(),
        const SizedBox(height: 23),
        const Text(
          'Popular near you',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 11),
        SizedBox(
          height: 205,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: const [
              Product(
                '☕',
                'Cold brew kit',
                'Juniper Coffee',
                '₹289',
                Color(0xff72543d),
              ),
              SizedBox(width: 12),
              Product(
                '🍜',
                'Miso ramen',
                'Kumo Kitchen',
                '₹379',
                Color(0xff553d66),
              ),
              SizedBox(width: 12),
              Product(
                '🥬',
                'Market greens',
                'Earth Basket',
                '₹199',
                Color(0xff37594b),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Drop categories',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: ['Groceries', 'Meals', 'Daily care', 'Gifts']
              .map(
                (e) => Chip(
                  label: Text(e),
                  backgroundColor: card,
                  side: BorderSide.none,
                ),
              )
              .toList(),
        ),
      ],
    ),
  );
  Widget _flash() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xffb8eb28), Color(0xffdfff62)],
      ),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.bolt, color: bg),
            const SizedBox(width: 5),
            const Text(
              'GROUP BUY DEMO',
              style: TextStyle(
                color: bg,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                '08:42',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'The more we buy,\nthe less we pay.',
          style: TextStyle(
            color: bg,
            fontSize: 25,
            fontWeight: FontWeight.w900,
            height: 1,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '$group neighbors are building today’s drop',
          style: const TextStyle(
            color: Color(0xff414820),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 15),
        FilledButton(
          onPressed: () => setState(() => tab = 1),
          style: FilledButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: Colors.white,
          ),
          child: const Text('Join the group buy  →'),
        ),
      ],
    ),
  );
  Widget _groups() => shell(
    over: 'Community shopping',
    title: 'Group buys',
    child: Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null
        ? (pilotSandbox ? const PilotGroupPage() : const GroupPage())
        : const Center(
            child: Text('Sign in to create and join shared groups.'),
          ),
  );
  // ignore: unused_element
  Widget deal(
    String name,
    String store,
    String save,
    int now,
    int total,
    String emoji,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xff324134),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(emoji, style: const TextStyle(fontSize: 26)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(store, style: const TextStyle(color: muted)),
                  ],
                ),
              ),
              Text(
                save,
                style: const TextStyle(
                  color: lime,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: now / total,
                    minHeight: 8,
                    color: lime,
                    backgroundColor: const Color(0xff2a2e2b),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Text(
                '$now/$total',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          if (name.startsWith('Weekly')) ...[
            const SizedBox(height: 13),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  setState(() {
                    joined = !joined;
                    group += joined ? 1 : -1;
                  });
                  note(
                    joined
                        ? 'You’re in! Your group price is locked.'
                        : 'You left the group buy.',
                  );
                },
                style: FilledButton.styleFrom(
                  backgroundColor: joined ? const Color(0xff303530) : lime,
                  foregroundColor: joined ? Colors.white : bg,
                ),
                child: Text(
                  joined ? 'Joined · Price locked' : 'Join this drop',
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
  // ignore: unused_element
  Widget _track() => shell(
    over: 'Your drop',
    title: 'Tracking order',
    child: ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(19),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(23),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.bolt, color: lime),
                  SizedBox(width: 7),
                  Text(
                    'ORDER #FD-2081',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                  Spacer(),
                  Text('₹842', style: TextStyle(fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Your group drop is on the move.',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 3),
              const Text(
                'ETA 7:18 PM · 12 minutes away',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 19),
              Container(
                height: 135,
                decoration: BoxDecoration(
                  color: const Color(0xff28312c),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Stack(
                  children: [
                    Positioned(
                      left: 35,
                      top: 64,
                      right: 33,
                      child: Divider(color: lime, thickness: 4),
                    ),
                    Positioned(
                      left: 27,
                      top: 47,
                      child: MapDot(icon: Icons.store),
                    ),
                    Positioned(
                      right: 25,
                      top: 47,
                      child: MapDot(icon: Icons.home),
                    ),
                    Positioned(
                      left: 145,
                      top: 44,
                      child: Text('🛵', style: TextStyle(fontSize: 30)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Row(
                children: [
                  CircleAvatar(
                    backgroundColor: coral,
                    child: Text(
                      'K',
                      style: TextStyle(color: bg, fontWeight: FontWeight.bold),
                    ),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Karan is delivering',
                          style: TextStyle(fontWeight: FontWeight.w900),
                        ),
                        Text(
                          '4.9 ★ · Electric scooter',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chat_bubble_outline),
                  SizedBox(width: 17),
                  Icon(Icons.call_outlined),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Drop timeline',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 13),
        ...[
          'Group buy confirmed',
          'Merchant packed your order',
          'Rider collected the drop',
          'Heading to your door',
        ].asMap().entries.map(
          (e) => Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                Icon(
                  e.key < 3 ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: e.key < 3 ? lime : muted,
                ),
                const SizedBox(width: 12),
                Text(
                  e.value,
                  style: TextStyle(
                    fontWeight: e.key < 3 ? FontWeight.w700 : FontWeight.normal,
                    color: e.key < 3 ? Colors.white : muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  Widget _orders() => shell(
    over: role == 'Merchant' ? 'Order desk' : 'Delivery queue',
    title: role == 'Merchant' ? '24 orders to dispatch' : '8 deliveries today',
    child: ListView(
      children: [
        for (final x in [
          'FreshLand · #FD-2081',
          'Juniper Coffee · #FD-2087',
          'Little Leaf · #FD-2090',
        ])
          Container(
            margin: const EdgeInsets.only(bottom: 11),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Row(
              children: [
                const Icon(Icons.receipt_long, color: lime),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    x,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  'Ready',
                  style: TextStyle(color: role == 'Merchant' ? coral : lime),
                ),
              ],
            ),
          ),
      ],
    ),
  );
  Widget _merchant() => shell(
    over: 'Merchant studio',
    title: 'Good business looks fast.',
    end: roles(),
    child: ListView(
      children: [
        Row(
          children: [
            metric('₹18,640', 'Today’s sales', Icons.trending_up),
            const SizedBox(width: 10),
            metric('24', 'Open orders', Icons.inventory_2_outlined),
          ],
        ),
        const SizedBox(height: 22),
        const Text(
          'Live group campaigns',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 11),
        Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Weekly pantry restock',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 7),
              const Text(
                '18 shoppers · closes in 08:42',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: const LinearProgressIndicator(
                  value: .6,
                  minHeight: 9,
                  color: lime,
                  backgroundColor: Color(0xff2a2e2b),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text(
                    '₹4,210 projected',
                    style: TextStyle(color: lime, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => note('Campaign editor opened.'),
                    child: const Text('Manage'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: () => note('New flash campaign started.'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            backgroundColor: lime,
            foregroundColor: bg,
          ),
          icon: const Icon(Icons.add),
          label: const Text('Create group campaign'),
        ),
      ],
    ),
  );
  Widget _rider() => shell(
    over: 'Rider control',
    title: 'Your route is ready.',
    end: roles(),
    child: ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(22),
          ),
          child: const Row(
            children: [
              CircleAvatar(
                radius: 25,
                backgroundColor: lime,
                child: Icon(Icons.bolt, color: bg),
              ),
              SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'You’re online',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'High demand in Koramangala',
                      style: TextStyle(color: muted),
                    ),
                  ],
                ),
              ),
              Switch(value: true, onChanged: null, activeThumbColor: lime),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Next delivery',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 11),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: lime.withValues(alpha: .4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.route, color: lime),
                  SizedBox(width: 7),
                  Text(
                    '2.4 km · ₹82',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Spacer(),
                  Text('08 min', style: TextStyle(color: lime)),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                'PICK UP FROM',
                style: TextStyle(color: muted, fontSize: 11, letterSpacing: 1),
              ),
              const Text(
                'FreshLand Market',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 11),
                child: Divider(color: Color(0xff303530)),
              ),
              const Text(
                'DELIVER TO',
                style: TextStyle(color: muted, fontSize: 11, letterSpacing: 1),
              ),
              const Text(
                'Aisha · 2nd Cross, 5th Block',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 17),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () =>
                      note('Navigation started for FreshLand Market.'),
                  style: FilledButton.styleFrom(
                    backgroundColor: lime,
                    foregroundColor: bg,
                  ),
                  child: const Text('Start pickup'),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _profile() =>
      Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null
      ? shell(
          over: 'Your account',
          title: 'Profile & address',
          child: AccountPage(
            useSandbox: pilotSandbox,
            onLogout: widget.onLogout,
            onOrders: () => setState(() => tab = 2),
          ),
        )
      : _demoProfile();
  Widget _demoProfile() => shell(
    over: 'Account',
    title: 'Demo workspace',
    end: roles(),
    child: ListView(
      children: [
        const CircleAvatar(
          radius: 34,
          backgroundColor: lime,
          child: Text(
            'A',
            style: TextStyle(
              color: bg,
              fontSize: 28,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const SizedBox(height: 11),
        const Text(
          'Guest demo',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900),
        ),
        const Text(
          'Sign in to use saved places and account features.',
          style: TextStyle(color: muted),
        ),
        const SizedBox(height: 22),
        ...[
          'Saved places',
          'Payment & rewards',
          'Help centre',
          'App settings',
        ].map(
          (e) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.arrow_outward),
            title: Text(e, style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Icon(Icons.chevron_right, color: muted),
            onTap: () => showDialog<void>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: Text(e),
                content: const Text(
                  'This guest screen cannot save account information. Sign in to the local demo account to use saved addresses and support.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('Not now'),
                  ),
                  FilledButton(
                    onPressed: () {
                      Navigator.pop(dialog);
                      widget.onLogout();
                    },
                    child: const Text('Go to sign in'),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'SWITCH WORKSPACE',
          style: TextStyle(color: muted, letterSpacing: 1.2, fontSize: 11),
        ),
        const SizedBox(height: 9),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'Customer', label: Text('Shop')),
            ButtonSegment(value: 'Merchant', label: Text('Sell')),
            ButtonSegment(value: 'Rider', label: Text('Ride')),
          ],
          selected: {role},
          onSelectionChanged: (v) => setState(() {
            role = v.first;
            tab = 0;
          }),
        ),
        const SizedBox(height: 21),
        OutlinedButton.icon(
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout),
          label: const Text('Sign out'),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: const Color(0xff252c22),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Row(
            children: [
              Icon(Icons.auto_awesome, color: lime),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Flash AI will soon help you build smarter baskets.',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget roles() => PopupMenuButton<String>(
    icon: const Icon(Icons.tune),
    color: card,
    onSelected: (x) => setState(() {
      role = x;
      tab = 0;
    }),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'Customer', child: Text('Customer view')),
      PopupMenuItem(value: 'Merchant', child: Text('Merchant view')),
      PopupMenuItem(value: 'Rider', child: Text('Delivery partner view')),
    ],
  );
  Widget metric(String value, String label, IconData icon) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: lime, size: 20),
          const SizedBox(height: 15),
          Text(
            value,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
          ),
          Text(label, style: const TextStyle(color: muted, fontSize: 12)),
        ],
      ),
    ),
  );
}

class Logo extends StatelessWidget {
  const Logo({super.key});
  @override
  Widget build(BuildContext c) => Container(
    width: 25,
    height: 25,
    decoration: BoxDecoration(
      color: lime,
      borderRadius: BorderRadius.circular(8),
    ),
    child: const Icon(Icons.bolt, color: bg, size: 18),
  );
}

class MapDot extends StatelessWidget {
  final IconData icon;
  const MapDot({super.key, required this.icon});
  @override
  Widget build(BuildContext c) => Container(
    padding: const EdgeInsets.all(7),
    decoration: const BoxDecoration(color: lime, shape: BoxShape.circle),
    child: Icon(icon, color: bg, size: 17),
  );
}

class Product extends StatelessWidget {
  final String icon, name, store, price;
  final Color color;
  const Product(
    this.icon,
    this.name,
    this.store,
    this.price,
    this.color, {
    super.key,
  });
  @override
  Widget build(BuildContext c) => Container(
    width: 158,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: card,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 82,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(icon, style: const TextStyle(fontSize: 38)),
        ),
        const Spacer(),
        Text(name, style: const TextStyle(fontWeight: FontWeight.w900)),
        Text(store, style: const TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 3),
        Text(
          price,
          style: const TextStyle(color: lime, fontWeight: FontWeight.w900),
        ),
      ],
    ),
  );
}
