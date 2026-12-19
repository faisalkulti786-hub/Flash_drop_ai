import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import 'delivery_form.dart';
import 'shopping_copilot.dart';
import 'product_image.dart';
import 'razorpay_checkout.dart';
import 'voice_search.dart';

class PilotCatalog extends StatefulWidget {
  const PilotCatalog({
    super.key,
    required this.openGroups,
    this.useSandbox = true,
    required this.openOrders,
  });
  final bool useSandbox;
  final VoidCallback openGroups;
  final VoidCallback openOrders;
  @override
  State<PilotCatalog> createState() => _PilotCatalogState();
}

class _PilotCatalogState extends State<PilotCatalog> {
  late final Stream<List<({String id, Map<String, dynamic> data})>> products =
      widget.useSandbox
      ? FirebaseFirestore.instance
            .collection('products')
            .where('status', isEqualTo: 'active')
            .limit(100)
            .snapshots()
            .map(
              (snapshot) => snapshot.docs
                  .map((doc) => (id: doc.id, data: doc.data()))
                  .toList(),
            )
      : loadPreviewCatalogue().asStream();

  Future<List<({String id, Map<String, dynamic> data})>>
  loadPreviewCatalogue() async {
    final rows = jsonDecode(
      await rootBundle.loadString('assets/demo_catalog.json'),
    ) as List;
    return rows.indexed.map<({String id, Map<String, dynamic> data})>((entry) {
      final (index, row) = entry;
      final image = row[4];
      return (
        id: 'sample-$index',
        data: <String, dynamic>{
          'name': row[0],
          'category': row[1],
          'unit': row[2],
          'pricePaise': row[3],
          'description': row[5],
          'availableStock': 20,
          'merchantId': 'sample-merchant',
          if (image is int)
            'sampleAsset': 'assets/products/$image.png'
          else
            'sampleIcon': image,
        },
      );
    }).toList();
  }

  Timer? bannerTimer;
  int bannerPage = 0;
  String selectedCategory = 'All';
  final searchController = TextEditingController();
  bool listening = false;
  Future<void> openAssistant() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ShoppingCopilotPage()),
    );
    if (id == null || !mounted) return;
    try {
      final product = await FirebaseFirestore.instance
          .collection('products')
          .doc(id)
          .get();
      final data = product.data();
      if (!mounted) return;
      if (data == null ||
          data['status'] != 'active' ||
          (data['availableStock'] as num? ?? 0) < 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This product is no longer available.')),
        );
        return;
      }
      change(id, data, 1);
    } on FirebaseException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not add this product. Please try again.'),
          ),
        );
      }
    }
  }

  Future<void> voiceSearch() async {
    setState(() => listening = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Listening… Your browser may process voice online.'),
      ),
    );
    try {
      final text = await listenForSearch();
      if (!mounted) return;
      searchController.text = text;
      setState(() {
        query = text.trim().toLowerCase();
        selectedCategory = 'All';
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Voice search unavailable. Allow microphone access or type your search.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => listening = false);
    }
  }

  static const categories = <(String, IconData)>[
    ('All', Icons.grid_view_rounded),
    ('Fruits & vegetables', Icons.spa_outlined),
    ('Dairy & breakfast', Icons.breakfast_dining_outlined),
    ('Pantry', Icons.kitchen_outlined),
    ('Snacks & drinks', Icons.local_cafe_outlined),
    ('Home care', Icons.cleaning_services_outlined),
  ];

  Widget categoryBar() => SizedBox(
    height: 78,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: categories.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        final item = categories[index];
        final active = selectedCategory == item.$1;
        final label = switch (item.$1) {
          'Fruits & vegetables' => 'Fresh',
          'Dairy & breakfast' => 'Breakfast',
          'Snacks & drinks' => 'Snacks',
          'Home care' => 'Home',
          _ => item.$1,
        };
        return InkWell(
          onTap: () => setState(() => selectedCategory = item.$1),
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            width: 78,
            decoration: BoxDecoration(
              color: active ? const Color(0xffd6ff3f) : const Color(0xff202723),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  item.$2,
                  color: active
                      ? const Color(0xff111313)
                      : const Color(0xffd6ff3f),
                  size: 25,
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: active ? const Color(0xff111313) : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  @override
  void initState() {
    super.initState();
    bannerTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) setState(() => bannerPage = (bannerPage + 1) % 3);
    });
  }

  Widget promotionalShowcase(
    List<({String id, Map<String, dynamic> data})> docs,
  ) {
    final inStock = docs
        .where((doc) => (doc.data['availableStock'] as num? ?? 0) > 0)
        .toList();
    if (inStock.isEmpty) return const SizedBox.shrink();
    final highlights = inStock
        .where((doc) => doc.data['sampleAsset'] != null)
        .toList();
    final available = highlights.isNotEmpty ? highlights : inStock;
    final data = available[bannerPage % available.length].data;
    final tiles = categories
        .skip(1)
        .where((item) => inStock.any((doc) => doc.data['category'] == item.$1))
        .take(4)
        .toList();
    const lime = Color(0xffd6ff3f);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 900),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(.06, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(parent: animation, curve: Curves.easeOut),
                  ),
              child: child,
            ),
          ),
          child: Container(
            key: ValueKey('banner-$bannerPage'),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  [
                    const Color(0xff3c5130),
                    const Color(0xff15281f),
                    const Color(0xff20201a),
                  ],
                  [
                    const Color(0xff66522d),
                    const Color(0xff34251c),
                    const Color(0xff1d2019),
                  ],
                  [
                    const Color(0xff344d48),
                    const Color(0xff19312b),
                    const Color(0xff20201a),
                  ],
                ][bannerPage],
              ),
              border: Border.all(color: const Color(0xff596e3b)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'THE EVERYDAY DROP',
                            style: TextStyle(
                              color: lime,
                              letterSpacing: 1.6,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            [
                              'A little more\ntogether.',
                              'Fresh picks,\nhappy baskets.',
                              'Good things\ncome in groups.',
                            ][bannerPage],
                            style: const TextStyle(
                              fontSize: 28,
                              height: 1.02,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 9),
                          const Text(
                            'Find fresh favourites and group deals.',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 700),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position:
                              Tween<Offset>(
                                begin: const Offset(.3, .12),
                                end: Offset.zero,
                              ).animate(
                                CurvedAnimation(
                                  parent: animation,
                                  curve: Curves.easeOut,
                                ),
                              ),
                          child: child,
                        ),
                      ),
                      child: Column(
                        key: ValueKey(data['name']),
                        children: [
                          ProductImage(
                            path: data['imagePath'] as String?,
                            sampleAsset: data['sampleAsset'] as String?,
                            sampleIcon: data['sampleIcon'] as String?,
                            size: 106,
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: 110,
                            child: Text(
                              data['name'] as String,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            '₹${((data['pricePaise'] as num) / 100).toStringAsFixed(0)}',
                            style: const TextStyle(
                              color: lime,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton(
                      onPressed: widget.openGroups,
                      style: FilledButton.styleFrom(
                        backgroundColor: lime,
                        foregroundColor: const Color(0xff111313),
                      ),
                      child: const Text('Explore group deals  →'),
                    ),
                    const Spacer(),
                    const Text(
                      'DEMO',
                      style: TextStyle(
                        color: Colors.white60,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'THE DAILY COLLECTION',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w900,
            letterSpacing: .7,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Tap a collection to browse',
          style: TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final tileWidth = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: tiles.map((item) {
                final product = inStock
                    .firstWhere((doc) => doc.data['category'] == item.$1)
                    .data;
                return InkWell(
                  onTap: () => setState(() => selectedCategory = item.$1),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    width: tileWidth,
                    height: 115,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xff252e27),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xff3c4938)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Text(
                                'EXPLORE',
                                style: TextStyle(
                                  color: lime,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                item.$1,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        ProductImage(
                          path: product['imagePath'] as String?,
                          sampleAsset: product['sampleAsset'] as String?,
                          sampleIcon: product['sampleIcon'] as String?,
                          size: 60,
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 22),
        Text(
          selectedCategory == 'All' ? 'Shop all products' : selectedCategory,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  @override
  void dispose() {
    bannerTimer?.cancel();
    searchController.dispose();
    super.dispose();
  }

  String query = '';
  final basket = <String, Map<String, dynamic>>{};
  final quantities = <String, int>{};
  bool busy = false;
  int get count => quantities.values.fold(0, (a, b) => a + b);
  void change(String id, Map<String, dynamic> data, int delta) {
    if (delta > 0 &&
        basket.isNotEmpty &&
        basket.values.first['merchantId'] != data['merchantId']) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please order from one merchant at a time.'),
        ),
      );
      return;
    }
    final next = (quantities[id] ?? 0) + delta;
    if (next > 10 ||
        (delta > 0 && !basket.containsKey(id) && basket.length >= 20)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The sandbox limit is 10 of each item and 20 products.',
          ),
        ),
      );
      return;
    }
    setState(() {
      if (next <= 0) {
        quantities.remove(id);
        basket.remove(id);
      } else {
        quantities[id] = next;
        basket[id] = data;
      }
    });
  }

  void showBasket() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, updateSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Test basket',
                style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              const Text(
                'Prices and stock are checked again before the test order.',
                style: TextStyle(color: Colors.white70),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: basket.entries
                      .map(
                        (entry) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(entry.value['name'] as String),
                          subtitle: Text(
                            '₹${((entry.value['pricePaise'] as num) / 100).toStringAsFixed(2)} · ${entry.value['unit']}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                onPressed: () {
                                  change(entry.key, entry.value, -1);
                                  updateSheet(() {});
                                },
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${quantities[entry.key]}'),
                              IconButton(
                                onPressed: () {
                                  change(entry.key, entry.value, 1);
                                  updateSheet(() {});
                                },
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              if (basket.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Your basket is empty.'),
                ),
              if (basket.isNotEmpty)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy
                        ? null
                        : () {
                            Navigator.pop(sheet);
                            checkout();
                          },
                    child: const Text('Enter delivery details'),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  Future<void> saveCloudPreview(DeliveryDetails details) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || busy) return;
    final items = quantities.entries.map((entry) {
      final product = basket[entry.key]!;
      return <String, dynamic>{
        'name': product['name'],
        'unit': product['unit'],
        'price': (product['pricePaise'] as int) ~/ 100,
        'quantity': entry.value,
      };
    }).toList();
    final total = items.fold<int>(
      0,
      (subtotal, item) =>
          subtotal + (item['price'] as int) * (item['quantity'] as int),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Review sample order'),
        content: Text(
          '₹$total · ${details.name}\n${details.address}\n\nThis saves an order preview.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Save preview'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('order_previews')
          .add({
            'status': 'preview',
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'payment': details.payment,
            'items': items,
            'total': total,
            'createdAt': FieldValue.serverTimestamp(),
          });
      if (!mounted) return;
      setState(() {
        basket.clear();
        quantities.clear();
      });
      widget.openOrders();
    } on FirebaseException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save your order preview. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> checkout() async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute(
        builder: (_) => DeliveryForm(
          pilotMode: widget.useSandbox,
          allowRazorpayTest: widget.useSandbox,
        ),
      ),
    );
    if (!mounted || details == null || basket.isEmpty) return;
    if (!widget.useSandbox) {
      await saveCloudPreview(details);
      return;
    }

    if (![
      'Cash on delivery',
      'Demo online payment',
      'Razorpay test',
    ].contains(details.payment)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Razorpay test payments are not configured yet.'),
        ),
      );
      return;
    }
    setState(() => busy = true);
    bool paymentVerified = false;
    bool paymentReturned = false;
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      final result = await functions
          .httpsCallable('requestSandboxCartQuote')
          .call({
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'instructions': details.instructions,
            if (details.latitude != null) 'latitude': details.latitude,
            if (details.longitude != null) 'longitude': details.longitude,
            'items': quantities.entries
                .map((e) => {'productId': e.key, 'quantity': e.value})
                .toList(),
          });
      if (!mounted) return;
      final quote = Map<String, dynamic>.from(result.data as Map);
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Review sandbox order'),
          content: Text(
            'Test delivery fee: ₹${((quote['feePaise'] as num) / 100).toStringAsFixed(2)}\nTotal: ₹${((quote['totalPaise'] as num) / 100).toStringAsFixed(2)}\n\nDeliver to ${details.name}\n${details.address}\n\nTest only: no payment is collected and no delivery is dispatched.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Confirm test order'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      if (details.payment == 'Razorpay test') {
        final created = await functions
            .httpsCallable('createRazorpayTestOrder')
            .call({'quoteId': quote['quoteId']});
        final payment = await openRazorpayTestCheckout(
          Map<String, dynamic>.from(created.data as Map),
        );
        paymentReturned = true;
        await functions.httpsCallable('verifyRazorpayTestPayment').call({
          'quoteId': quote['quoteId'],
          'paymentId': payment['paymentId'],
          'signature': payment['signature'],
        });
        paymentVerified = true;
      }
      await functions.httpsCallable('placeSandboxCartCodOrder').call({
        'quoteId': quote['quoteId'],
        'paymentMethod': details.payment == 'Razorpay test'
            ? 'razorpay_test'
            : details.payment == 'Demo online payment'
            ? 'demo_online'
            : 'cash_on_delivery',
      });
      if (!mounted) return;
      setState(() {
        basket.clear();
        quantities.clear();
      });
      widget.openOrders();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Test order placed. No real payment or delivery was created.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              paymentVerified || paymentReturned
                  ? 'A test payment may have been received, but the order could not be completed. Check the Razorpay test dashboard before retrying.'
                  : e.message ?? 'Could not complete the test checkout.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              paymentVerified || paymentReturned
                  ? 'A test payment may have been received, but the order could not be completed. Check the Razorpay test dashboard before retrying.'
                  : 'Razorpay test checkout could not be completed. Check configuration and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (FirebaseAuth.instance.currentUser == null) {
      return const Center(
        child: Text('Sign in to browse the pilot catalogue.'),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.useSandbox
                ? 'FLASHDROP · SANDBOX'
                : 'FLASHDROP · SAMPLE CATALOGUE',
            style: const TextStyle(
              color: Color(0xffd6ff3f),
              fontWeight: FontWeight.w900,
              letterSpacing: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Shop local, together.',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: searchController,
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search products',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: 'Voice search',
                onPressed: listening ? null : voiceSearch,
                icon: Icon(listening ? Icons.mic : Icons.mic_none),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: widget.openGroups,
                  icon: const Icon(Icons.groups),
                  label: const Text('Group deals'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Shopping assistant',
                onPressed: widget.useSandbox
                    ? openAssistant
                    : () => ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Flash AI is available in the local demo.',
                          ),
                        ),
                      ),
                icon: const Icon(Icons.auto_awesome),
              ),
            ],
          ),
          const SizedBox(height: 10),
          categoryBar(),
          const SizedBox(height: 12),
          Expanded(
            child: StreamBuilder<List<({String id, Map<String, dynamic> data})>>(
              stream: products,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('Could not load products.'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final allDocs = snapshot.data!;
                final docs = allDocs
                    .where(
                      (doc) =>
                          (selectedCategory == 'All' ||
                              doc.data['category'] == selectedCategory) &&
                          '${doc.data['name']} ${doc.data['category']}'
                              .toLowerCase()
                              .contains(query),
                    )
                    .toList();
                if (docs.isEmpty) {
                  return const Center(
                    child: Text('No matching merchant products yet.'),
                  );
                }
                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: promotionalShowcase(allDocs)),
                    SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 210,
                            mainAxisExtent: 245,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                          ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final data = docs[index].data;
                        return Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Center(
                                    child: ProductImage(
                                      path: data['imagePath'] as String?,
                                      sampleAsset:
                                          data['sampleAsset'] as String?,
                                      sampleIcon: data['sampleIcon'] as String?,
                                      size: 105,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    data['name'] as String,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    '${data['unit']}',
                                    maxLines: 1,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const Spacer(),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '₹${((data['pricePaise'] as num) / 100).toStringAsFixed(2)}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed:
                                            (data['availableStock'] as num? ??
                                                    0) >
                                                0
                                            ? () => change(
                                                docs[index].id,
                                                data,
                                                1,
                                              )
                                            : null,
                                        child: const Text('ADD'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            onTap: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              showDragHandle: true,
                              builder: (context) => SafeArea(
                                child: SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Center(
                                          child: ProductImage(
                                            path: data['imagePath'] as String?,
                                            sampleAsset:
                                                data['sampleAsset'] as String?,
                                            sampleIcon:
                                                data['sampleIcon'] as String?,
                                            size: 160,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          data['name'] as String,
                                          style: const TextStyle(
                                            fontSize: 23,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          '${data['unit']} · ₹${((data['pricePaise'] as num) / 100).toStringAsFixed(2)} (tax included)',
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          data['description'] as String? ?? '',
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'Category: ${data['category']}  ·  Available: ${data['availableStock']}',
                                        ),
                                        if (data['sampleAsset'] != null ||
                                            data['sampleIcon'] != null) ...[
                                          const SizedBox(height: 20),
                                          const Text(
                                            'Sample reviews',
                                            style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const Text(
                                            'Demo reviews are fictional.',
                                            style: TextStyle(
                                              color: Colors.white60,
                                              fontSize: 12,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          const Text(
                                            '★★★★★  Priya (sample)',
                                            style: TextStyle(
                                              color: Color(0xffd6ff3f),
                                            ),
                                          ),
                                          const Text(
                                            'Easy to add to my weekly basket.',
                                          ),
                                          const SizedBox(height: 8),
                                          const Text(
                                            '★★★★☆  Aarav (sample)',
                                            style: TextStyle(
                                              color: Color(0xffd6ff3f),
                                            ),
                                          ),
                                          const Text(
                                            'A convenient option for everyday shopping.',
                                          ),
                                        ],
                                        const SizedBox(height: 12),
                                        FilledButton(
                                          onPressed:
                                              (data['availableStock'] as num? ??
                                                      0) >
                                                  0
                                              ? () {
                                                  change(
                                                    docs[index].id,
                                                    data,
                                                    1,
                                                  );
                                                  Navigator.pop(context);
                                                }
                                              : null,
                                          child: const Text(
                                            'Add to test basket',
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
                      }, childCount: docs.length),
                    ),
                  ],
                );
              },
            ),
          ),
          if (count > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy ? null : showBasket,
                  child: Text(
                    busy ? 'Preparing…' : 'View test basket · $count items',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
