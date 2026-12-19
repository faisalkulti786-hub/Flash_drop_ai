import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'account_page.dart';
import 'admin_studio.dart';
import 'app_state.dart';
import 'app_theme.dart';
import 'customer_shop.dart';
import 'firebase_options.dart';
import 'group_page.dart';
import 'merchant_studio.dart';
import 'orders_page.dart';
import 'picker_studio.dart';
import 'pilot_catalog.dart';
import 'pilot_group_page.dart';
import 'pilot_orders_page.dart';
import 'rider_studio.dart';
import 'role_dashboard_router.dart';
import 'support_console.dart';

const bool pilotSandbox = bool.fromEnvironment('PILOT_SANDBOX');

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
    FirebaseFunctions.instanceFor(
      region: 'us-central1',
    ).useFunctionsEmulator(host, 5001);
    await FirebaseStorage.instance.useStorageEmulator(host, 9199);
  } else {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  runApp(const FlashDrop());
}

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.onContinue,
    this.onExploreDemo,
  });

  final ValueChanged<String> onContinue;
  final VoidCallback? onExploreDemo;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController email = TextEditingController();
  final TextEditingController password = TextEditingController();
  bool createAccount = false;
  bool busy = false;
  bool obscurePassword = true;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> submit() async {
    if (busy) return;
    final address = email.text.trim();
    if (!address.contains('@')) {
      _showMessage('Enter a valid email address to continue.');
      return;
    }
    if (password.text.length < 6) {
      _showMessage('Password must be at least 6 characters.');
      return;
    }
    if (Firebase.apps.isEmpty) {
      _showMessage(
        'Sign-in is unavailable in offline mode. Tap Explore demo to preview the shop.',
      );
      return;
    }
    setState(() => busy = true);
    try {
      if (createAccount) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: address,
          password: password.text,
        );
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: address,
          password: password.text,
        );
      }
      // Signing in never grants privileged roles from client UI input;
      // server-verified account documents determine workspace access.
      if (mounted) widget.onContinue('Customer');
    } on FirebaseAuthException catch (e) {
      _showMessage(switch (e.code) {
        'invalid-credential' || 'wrong-password' || 'user-not-found' =>
          'Email or password is incorrect. If you are new, create a FlashDrop account first.',
        'email-already-in-use' =>
          'This email already has an account. Sign in instead.',
        'network-request-failed' =>
          'Could not connect. Check your internet connection and try again.',
        _ => e.message ?? 'Unable to sign in. Please try again.',
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resetPassword() async {
    if (busy) return;
    final address = email.text.trim();
    if (!address.contains('@')) {
      _showMessage('Enter your email address first.');
      return;
    }
    if (Firebase.apps.isEmpty) {
      _showMessage('Password reset requires a connected Firebase project.');
      return;
    }
    setState(() => busy = true);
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
      _showMessage(e.message ?? 'Could not send the reset email.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openDemo() async {
    if (busy) return;
    if (!pilotSandbox) {
      final explore = widget.onExploreDemo;
      if (explore != null) {
        explore();
      } else {
        widget.onContinue('Customer');
      }
      return;
    }
    if (Firebase.apps.isEmpty) {
      _showMessage('Demo sign-in requires the local Firebase emulators.');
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
      _showMessage(
        'Demo sign-in failed. Start the demo services and seed the sample accounts, then try again.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const Logo(),
                        const SizedBox(width: 10),
                        const Text(
                          'FLASHDROP',
                          style: TextStyle(
                            letterSpacing: 2.5,
                            fontWeight: FontWeight.w900,
                            fontSize: 17,
                          ),
                        ),
                        const Spacer(),
                        if (pilotSandbox)
                          const StatusPill(
                            label: 'LOCAL SANDBOX',
                            color: AppColors.amber,
                            icon: Icons.science_outlined,
                          ),
                      ],
                    ),
                    const SizedBox(height: 44),
                    const Text(
                      'Drops move\nfaster together.',
                      style: TextStyle(
                        fontSize: 38,
                        height: 0.98,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Shop local, build group savings, and get every order moving.',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 16,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 30),
                    const Text(
                      'EMAIL ADDRESS',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const <String>[AutofillHints.email],
                      onSubmitted: (_) {
                        if (!busy) submit();
                      },
                      decoration: const InputDecoration(
                        hintText: 'you@example.com',
                        prefixIcon: Icon(Icons.mail_outline_rounded),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'PASSWORD',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: password,
                      obscureText: obscurePassword,
                      textInputAction: TextInputAction.done,
                      autofillHints: <String>[
                        createAccount
                            ? AutofillHints.newPassword
                            : AutofillHints.password,
                      ],
                      onSubmitted: (_) {
                        if (!busy) submit();
                      },
                      decoration: InputDecoration(
                        hintText: 'Password (at least 6 characters)',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: obscurePassword
                              ? 'Show password'
                              : 'Hide password',
                          onPressed: () => setState(
                            () => obscurePassword = !obscurePassword,
                          ),
                          icon: Icon(
                            obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          size: 15,
                          color: AppColors.textSubtle,
                        ),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Your role (shopper, merchant, picker, rider, support, or admin) is resolved automatically from your server-verified account.',
                            style: TextStyle(
                              color: AppColors.textSubtle,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: busy ? null : submit,
                        style: FilledButton.styleFrom(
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
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton(
                        onPressed: busy
                            ? null
                            : () =>
                                  setState(() => createAccount = !createAccount),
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
                    if (pilotSandbox)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Center(
                          child: Text(
                            'Demo signs in as shopper@example.test (local emulator only).',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.textSubtle,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: AppColors.limeMuted,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.lime.withValues(alpha: 0.28),
                        ),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.auto_awesome, color: AppColors.lime),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Flash AI helps you find better baskets and smarter drops.',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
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
      ),
    );
  }
}

class FlashDrop extends StatefulWidget {
  const FlashDrop({super.key});

  @override
  State<FlashDrop> createState() => _FlashDropState();
}

class _FlashDropState extends State<FlashDrop> {
  StreamSubscription<User?>? _authSub;
  User? _authUser;
  bool _demoMode = false;
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    if (Firebase.apps.isNotEmpty) {
      _authUser = FirebaseAuth.instance.currentUser;
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (!mounted) return;
        if (user != null) {
          setState(() {
            _authUser = user;
            _demoMode = false;
          });
        } else if (_authUser != null) {
          // Only leave Hub when a previously signed-in session ends; never
          // let authStateChanges(null) kick users out of the guest demo.
          setState(() {
            _authUser = null;
            _demoMode = false;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  void _onAuthenticated(String _) {
    if (!mounted) return;
    setState(() {
      _authUser = Firebase.apps.isNotEmpty
          ? FirebaseAuth.instance.currentUser
          : null;
      _demoMode = _authUser == null;
    });
  }

  void _onExploreDemo() {
    if (!mounted) return;
    setState(() {
      _authUser = Firebase.apps.isNotEmpty
          ? FirebaseAuth.instance.currentUser
          : null;
      _demoMode = _authUser == null;
    });
  }

  void _handleLogout() {
    unawaited(_signOut());
  }

  Future<void> _signOut() async {
    try {
      if (Firebase.apps.isNotEmpty) {
        await FirebaseAuth.instance.signOut();
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('FlashDrop sign-out error: $error');
      }
    }
    if (!mounted) return;
    setState(() {
      _authUser = null;
      _demoMode = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool hasSession = _authUser != null || _demoMode;
    return MaterialApp(
      title: 'FlashDrop',
      debugShowCheckedModeBanner: false,
      theme: buildFlashDropTheme(),
      home: _showSplash
          ? StartupSplash(
              onFinished: () {
                if (mounted) setState(() => _showSplash = false);
              },
            )
          : !hasSession
          ? LoginPage(
              onContinue: _onAuthenticated,
              onExploreDemo: _onExploreDemo,
            )
          : Hub(
              key: ValueKey<String>(_authUser?.uid ?? 'guest-demo'),
              initialRole: 'Customer',
              uid: _authUser?.uid,
              isGuestDemo: _demoMode && _authUser == null,
              onLogout: _handleLogout,
            ),
    );
  }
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
  bool _started = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    entrance = CurvedAnimation(
      parent: controller,
      curve: const Interval(0, 0.55, curve: Curves.easeOutBack),
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _complete();
      }
    });
  }

  void _complete() {
    if (_finished || !mounted) return;
    _finished = true;
    widget.onFinished();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _complete());
    } else {
      controller.forward();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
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
                scale: 0.72 + 0.28 * entrance.value,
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
                  color: AppColors.lime,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.lime.withValues(alpha: 0.22),
                      blurRadius: 36,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  size: 58,
                  color: AppColors.bg,
                ),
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
                style: TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 14,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class Hub extends StatefulWidget {
  const Hub({
    super.key,
    required this.initialRole,
    required this.onLogout,
    this.uid,
    this.isGuestDemo = false,
  });

  final String initialRole;
  final VoidCallback onLogout;
  final String? uid;
  final bool isGuestDemo;

  @override
  State<Hub> createState() => _HubState();
}

class _HubState extends State<Hub> {
  int tab = 0;
  final List<Map<String, dynamic>> demoOrders = <Map<String, dynamic>>[];
  late final CartController _cart;
  RoleSessionController? _roleController;
  AppRole _selectedRole = AppRole.customer;
  late String guestRole;

  String get _effectiveUid {
    final explicit = widget.uid?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    if (!widget.isGuestDemo && Firebase.apps.isNotEmpty) {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    }
    return '';
  }

  bool get _isAuthenticated => !widget.isGuestDemo && _effectiveUid.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _cart = CartController();
    guestRole = widget.initialRole;
    if (_isAuthenticated) {
      _roleController = RoleSessionController(
        _effectiveUid,
        enabled: pilotSandbox || _isAuthenticated,
      )..addListener(_onRoleSessionChanged);
    }
  }

  @override
  void dispose() {
    _roleController?.removeListener(_onRoleSessionChanged);
    _roleController?.dispose();
    _cart.dispose();
    super.dispose();
  }

  void _onRoleSessionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _selectRole(AppRole role) {
    final controller = _roleController;
    setState(() {
      _selectedRole = role;
      if (role == AppRole.customer) {
        tab = 0;
      }
    });
    if (controller != null && controller.session.hasRole(role)) {
      controller.setActiveRole(role);
    }
  }

  void _returnToShop() {
    setState(() {
      _selectedRole = AppRole.customer;
      tab = 0;
    });
  }

  String? _statusForRole(RoleSession session, AppRole role) {
    switch (role) {
      case AppRole.customer:
        return null;
      case AppRole.merchant:
        return session.merchantStatus;
      case AppRole.picker:
        return session.pickerStatus;
      case AppRole.rider:
        return session.riderStatus;
      case AppRole.support:
        return session.isSupport ? 'active' : 'revoked';
      case AppRole.admin:
        return session.isAdmin ? 'active' : 'revoked';
    }
  }

  void note(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isAuthenticated && _roleController != null) {
      return _buildAuthenticatedHub(_roleController!.session);
    }
    return _buildGuestDemoHub();
  }

  Widget _buildAuthenticatedHub(RoleSession session) {
    final hasAccess =
        _selectedRole == AppRole.customer || session.hasRole(_selectedRole);
    final switcherRole = hasAccess ? _selectedRole : AppRole.customer;
    final showSwitcher = session.availableRoles.length > 1;

    if (!hasAccess) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _roleHeader(_selectedRole),
              if (showSwitcher)
                RoleSwitcherStrip(
                  session: session,
                  activeRole: switcherRole,
                  onSelected: _selectRole,
                ),
              Expanded(
                child: RoleAccessDeniedView(
                  role: _selectedRole,
                  status: _statusForRole(session, _selectedRole),
                  onReturnToShop: _returnToShop,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_selectedRole != AppRole.customer) {
      final Widget studioWidget = switch (_selectedRole) {
        AppRole.merchant => const MerchantStudio(embedded: true),
        AppRole.picker => PickerStudio(
          merchantId: session.pickerMerchantId ?? '',
          embedded: true,
        ),
        AppRole.rider => const RiderStudio(embedded: true),
        AppRole.support => SupportConsole(
          embedded: true,
          isAdmin: session.isAdmin,
        ),
        AppRole.admin => const AdminStudio(embedded: true),
        AppRole.customer => const SizedBox.shrink(),
      };
      return Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _roleHeader(_selectedRole),
              if (showSwitcher)
                RoleSwitcherStrip(
                  session: session,
                  activeRole: _selectedRole,
                  onSelected: _selectRole,
                ),
              Expanded(child: studioWidget),
            ],
          ),
        ),
      );
    }

    final pages = <Widget>[
      PilotCatalog(
        useSandbox: pilotSandbox,
        cart: _cart,
        onOpenGroups: () => setState(() => tab = 1),
        onOpenOrders: () => setState(() => tab = 2),
      ),
      shell(
        over: 'Community shopping',
        title: 'Group buys',
        child: pilotSandbox
            ? PilotGroupPage(onOpenOrders: () => setState(() => tab = 2))
            : const GroupPage(),
      ),
      shell(
        over: 'Your orders',
        title: 'Orders',
        child: PilotOrdersPage(useSandbox: pilotSandbox, cart: _cart),
      ),
      shell(
        over: 'Your account',
        title: 'Profile & address',
        child: AccountPage(
          useSandbox: pilotSandbox,
          onLogout: widget.onLogout,
          onOpenOrders: () => setState(() => tab = 2),
          roleSession: session,
          onSelectRole: _selectRole,
        ),
      ),
    ];

    final activeTab = tab.clamp(0, pages.length - 1);

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showSwitcher)
              RoleSwitcherStrip(
                session: session,
                activeRole: AppRole.customer,
                onSelected: _selectRole,
              ),
            Expanded(
              child: IndexedStack(index: activeTab, children: pages),
            ),
          ],
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _cart,
        builder: (context, _) {
          final count = _cart.count;
          return NavigationBar(
            selectedIndex: activeTab,
            onDestinationSelected: (index) => setState(() => tab = index),
            destinations: [
              NavigationDestination(
                icon: Badge.count(
                  count: count,
                  isLabelVisible: count > 0,
                  backgroundColor: AppColors.lime,
                  textColor: AppColors.bg,
                  child: const Icon(Icons.storefront_outlined),
                ),
                selectedIcon: Badge.count(
                  count: count,
                  isLabelVisible: count > 0,
                  backgroundColor: AppColors.lime,
                  textColor: AppColors.bg,
                  child: const Icon(Icons.storefront),
                ),
                label: 'Shop',
              ),
              const NavigationDestination(
                icon: Icon(Icons.groups_outlined),
                selectedIcon: Icon(Icons.groups),
                label: 'Groups',
              ),
              const NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: 'Orders',
              ),
              const NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person),
                label: 'Account',
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGuestDemoHub() {
    final bool isCustomer = guestRole == 'Customer';
    final List<Widget> pages = isCustomer
        ? <Widget>[
            CustomerShop(
              onPreviewSaved: (order) {
                setState(() {
                  demoOrders.insert(0, order);
                  tab = 2;
                });
              },
            ),
            shell(
              over: 'Community shopping',
              title: 'Group buys',
              child: EmptyStateCard(
                icon: Icons.groups_outlined,
                title: 'Sign in to join group buys',
                subtitle:
                    'Group buys reserve live stock and coordinate pricing across neighbours. Sign in to create or join a shared drop.',
                action: FilledButton(
                  onPressed: widget.onLogout,
                  child: const Text('Go to sign in'),
                ),
              ),
            ),
            shell(
              over: 'Your orders',
              title: 'Orders',
              child: OrdersPage(demoOrders: demoOrders),
            ),
            _demoProfile(),
          ]
        : guestRole == 'Merchant'
        ? <Widget>[_merchant(), _orders(), _demoProfile()]
        : <Widget>[_rider(), _orders(), _demoProfile()];

    final List<NavigationDestination> destinations = isCustomer
        ? const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.storefront_outlined),
              selectedIcon: Icon(Icons.storefront),
              label: 'Shop',
            ),
            NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups),
              label: 'Groups',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Orders',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Account',
            ),
          ]
        : const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view),
              label: 'Dashboard',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Orders',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Account',
            ),
          ];

    final activeTab = tab.clamp(0, pages.length - 1);

    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          key: ValueKey<String>(guestRole),
          index: activeTab,
          children: pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: activeTab,
        onDestinationSelected: (index) => setState(() => tab = index),
        destinations: destinations,
      ),
    );
  }

  Widget _roleHeader(AppRole activeRole) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          const Logo(),
          const SizedBox(width: 9),
          const Text(
            'FLASHDROP',
            style: TextStyle(
              letterSpacing: 2.0,
              fontWeight: FontWeight.w900,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 10),
          StatusPill(
            label: activeRole.label,
            color: activeRole.color,
            icon: activeRole.icon,
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Account',
            onPressed: () => setState(() {
              _selectedRole = AppRole.customer;
              tab = 3;
            }),
            icon: const Icon(Icons.person_outline),
          ),
        ],
      ),
    );
  }

  Widget shell({
    required Widget child,
    String? over,
    String? title,
    Widget? end,
  }) {
    return Padding(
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
                color: AppColors.lime,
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
                fontSize: 28,
                fontWeight: FontWeight.w900,
                height: 1.06,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _orders() {
    final bool isMerchant = guestRole == 'Merchant';
    return shell(
      over: isMerchant ? 'Order desk' : 'Delivery queue',
      title: isMerchant ? '24 orders to dispatch' : '8 deliveries today',
      end: const StatusPill(
        label: 'Preview mockup',
        color: AppColors.amber,
        icon: Icons.visibility_outlined,
      ),
      child: ListView(
        children: [
          for (final entry in const <String>[
            'FreshLand · #FD-2081',
            'Juniper Coffee · #FD-2087',
            'Little Leaf · #FD-2090',
          ])
            Container(
              margin: const EdgeInsets.only(bottom: 11),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.receipt_long, color: AppColors.lime),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      entry,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    'Ready',
                    style: TextStyle(
                      color: isMerchant ? AppColors.coral : AppColors.lime,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _merchant() {
    return shell(
      over: 'Merchant studio',
      title: 'Good business looks fast.',
      end: _guestRoleMenu(),
      child: ListView(
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: StatusPill(
              label: 'Preview mockup — static sample metrics',
              color: AppColors.amber,
              icon: Icons.visibility_outlined,
            ),
          ),
          const SizedBox(height: 14),
          const Row(
            children: [
              Expanded(
                child: KpiTile(
                  label: 'Today’s sales',
                  value: '₹18,640',
                  icon: Icons.trending_up,
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: KpiTile(
                  label: 'Open orders',
                  value: '24',
                  icon: Icons.inventory_2_outlined,
                  accent: AppColors.amber,
                ),
              ),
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
              color: AppColors.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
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
                  style: TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: const LinearProgressIndicator(
                    value: 0.6,
                    minHeight: 9,
                    color: AppColors.lime,
                    backgroundColor: AppColors.cardElevated,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      '₹4,210 projected',
                      style: TextStyle(
                        color: AppColors.lime,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () =>
                          note('Preview mockup only. Sign in for live studio.'),
                      child: const Text('Manage'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () =>
                note('Preview mockup only. Sign in as a merchant to create drops.'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Create group campaign'),
          ),
        ],
      ),
    );
  }

  Widget _rider() {
    return shell(
      over: 'Rider control',
      title: 'Your route is ready.',
      end: _guestRoleMenu(),
      child: ListView(
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: StatusPill(
              label: 'Preview mockup — static route sample',
              color: AppColors.amber,
              icon: Icons.visibility_outlined,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.border),
            ),
            child: const Row(
              children: [
                CircleAvatar(
                  radius: 25,
                  backgroundColor: AppColors.lime,
                  child: Icon(Icons.bolt, color: AppColors.bg),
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
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: true,
                  onChanged: null,
                  activeThumbColor: AppColors.lime,
                ),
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
              color: AppColors.card,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.lime.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.route, color: AppColors.lime),
                    SizedBox(width: 7),
                    Text(
                      '2.4 km · ₹82',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                    Spacer(),
                    Text(
                      '08 min',
                      style: TextStyle(
                        color: AppColors.lime,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text(
                  'PICK UP FROM',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                    letterSpacing: 1,
                  ),
                ),
                const Text(
                  'FreshLand Market',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 11),
                  child: Divider(),
                ),
                const Text(
                  'DELIVER TO',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                    letterSpacing: 1,
                  ),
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
                        note('Preview mockup only. Sign in as a rider for dispatch.'),
                    child: const Text('Start pickup'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _demoProfile() {
    return shell(
      over: 'Account',
      title: 'Demo workspace',
      end: _guestRoleMenu(),
      child: ListView(
        children: [
          const Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: AppColors.lime,
                child: Text(
                  'G',
                  style: TextStyle(
                    color: AppColors.bg,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Guest demo',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Sign in to use saved places, live drops, and verified workspaces.',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          for (final item in const <String>[
            'Saved places',
            'Payment & rewards',
            'Help centre',
            'App settings',
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.arrow_outward),
              title: Text(
                item,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                color: AppColors.textMuted,
              ),
              onTap: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: Text(item),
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
          const SizedBox(height: 14),
          const Row(
            children: [
              Text(
                'PREVIEW MOCKUP',
                style: TextStyle(
                  color: AppColors.textMuted,
                  letterSpacing: 1.2,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(width: 8),
              StatusPill(
                label: 'UI preview only',
                color: AppColors.amber,
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'These tabs preview sample screens only. Real customer, merchant, picker, rider, support, and admin roles require server-verified accounts.',
            style: TextStyle(
              color: AppColors.textSubtle,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'Customer', label: Text('Shop')),
              ButtonSegment<String>(value: 'Merchant', label: Text('Sell')),
              ButtonSegment<String>(value: 'Rider', label: Text('Ride')),
            ],
            selected: <String>{guestRole},
            onSelectionChanged: (selection) => setState(() {
              guestRole = selection.first;
              tab = 0;
            }),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: AppColors.limeMuted,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.lime.withValues(alpha: 0.25),
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.auto_awesome, color: AppColors.lime),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Flash AI helps signed-in shoppers build smarter baskets.',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _guestRoleMenu() {
    return PopupMenuButton<String>(
      tooltip: 'Preview mockup role',
      icon: const Icon(Icons.tune),
      color: AppColors.cardElevated,
      onSelected: (selected) => setState(() {
        guestRole = selected;
        tab = 0;
      }),
      itemBuilder: (_) => const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'Customer',
          child: Text('Shop preview mockup'),
        ),
        PopupMenuItem<String>(
          value: 'Merchant',
          child: Text('Merchant preview mockup'),
        ),
        PopupMenuItem<String>(
          value: 'Rider',
          child: Text('Rider preview mockup'),
        ),
      ],
    );
  }
}

class Logo extends StatelessWidget {
  const Logo({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 25,
      height: 25,
      decoration: BoxDecoration(
        color: AppColors.lime,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(Icons.bolt, color: AppColors.bg, size: 18),
    );
  }
}
