import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'delivery_form.dart';

const _lime = Color(0xffd6ff3f),
    _card = Color(0xff1c201e),
    _muted = Color(0xffa6aea8);

class ShopItem {
  const ShopItem(
    this.name,
    this.category,
    this.unit,
    this.price,
    this.icon,
    this.color,
  );
  final String name, category, unit, icon;
  final int price;
  final Color color;
}

const shopItems = <ShopItem>[
  ShopItem(
    'Farm fresh bananas',
    'Fruits & vegetables',
    '6 pieces',
    49,
    '🍌',
    Color(0xff685a31),
  ),
  ShopItem(
    'Red delicious apples',
    'Fruits & vegetables',
    '4 pieces',
    159,
    '🍎',
    Color(0xff653e3c),
  ),
  ShopItem(
    'Fresh tomatoes',
    'Fruits & vegetables',
    '500 g',
    39,
    '🍅',
    Color(0xff613f37),
  ),
  ShopItem(
    'Full cream milk',
    'Dairy & breakfast',
    '1 litre',
    68,
    '🥛',
    Color(0xff465b63),
  ),
  ShopItem(
    'Farm fresh eggs',
    'Dairy & breakfast',
    '6 pieces',
    75,
    '🥚',
    Color(0xff695e49),
  ),
  ShopItem(
    'Classic bread',
    'Dairy & breakfast',
    '400 g',
    45,
    '🍞',
    Color(0xff6c513a),
  ),
  ShopItem(
    'Potato chips',
    'Snacks & drinks',
    '75 g',
    35,
    '🥔',
    Color(0xff68582c),
  ),
  ShopItem(
    'Cold brew coffee',
    'Snacks & drinks',
    '250 ml',
    99,
    '☕',
    Color(0xff654631),
  ),
  ShopItem(
    'Orange juice',
    'Snacks & drinks',
    '1 litre',
    125,
    '🍊',
    Color(0xff735138),
  ),
  ShopItem('Basmati rice', 'Pantry', '1 kg', 165, '🍚', Color(0xff5e5b4b)),
  ShopItem('Whole wheat atta', 'Pantry', '1 kg', 69, '🌾', Color(0xff695b3c)),
  ShopItem('Toor dal', 'Pantry', '500 g', 99, '🫘', Color(0xff67533e)),
  ShopItem('Hand wash', 'Home care', '250 ml', 89, '🧴', Color(0xff46585b)),
  ShopItem(
    'Dishwashing liquid',
    'Home care',
    '500 ml',
    110,
    '🫧',
    Color(0xff3e5d50),
  ),
  ShopItem(
    'Sweet oranges',
    'Fruits & vegetables',
    '1 kg',
    119,
    '🍊',
    Color(0xff735138),
  ),
  ShopItem(
    'Potatoes',
    'Fruits & vegetables',
    '1 kg',
    42,
    '🥔',
    Color(0xff695a40),
  ),
  ShopItem(
    'Green grapes',
    'Fruits & vegetables',
    '500 g',
    89,
    '🍇',
    Color(0xff4e6541),
  ),
  ShopItem(
    'Fresh carrots',
    'Fruits & vegetables',
    '500 g',
    45,
    '🥕',
    Color(0xff73513b),
  ),
  ShopItem(
    'Cucumbers',
    'Fruits & vegetables',
    '500 g',
    35,
    '🥒',
    Color(0xff405c42),
  ),
  ShopItem(
    'Plain curd',
    'Dairy & breakfast',
    '400 g',
    55,
    '🥣',
    Color(0xff5a6768),
  ),
  ShopItem(
    'Salted butter',
    'Dairy & breakfast',
    '100 g',
    60,
    '🧈',
    Color(0xff6b603e),
  ),
  ShopItem(
    'Cheese slices',
    'Dairy & breakfast',
    '200 g',
    145,
    '🧀',
    Color(0xff6a6037),
  ),
  ShopItem(
    'Rolled oats',
    'Dairy & breakfast',
    '500 g',
    135,
    '🥣',
    Color(0xff6a5a45),
  ),
  ShopItem(
    'Chocolate cookies',
    'Snacks & drinks',
    '150 g',
    45,
    '🍪',
    Color(0xff654735),
  ),
  ShopItem(
    'Salted popcorn',
    'Snacks & drinks',
    '60 g',
    40,
    '🍿',
    Color(0xff6d603e),
  ),
  ShopItem(
    'Sparkling water',
    'Snacks & drinks',
    '750 ml',
    55,
    '💧',
    Color(0xff405d68),
  ),
  ShopItem(
    'Dark chocolate',
    'Snacks & drinks',
    '80 g',
    95,
    '🍫',
    Color(0xff59413a),
  ),
  ShopItem('Sunflower oil', 'Pantry', '1 litre', 159, '🫙', Color(0xff6c603a)),
  ShopItem('Chickpeas', 'Pantry', '500 g', 75, '🫘', Color(0xff6a5a42)),
  ShopItem('Green tea', 'Pantry', '25 bags', 145, '🍵', Color(0xff4c6041)),
  ShopItem('Ground coffee', 'Pantry', '200 g', 220, '☕', Color(0xff624533)),
  ShopItem(
    'Laundry detergent',
    'Home care',
    '1 kg',
    149,
    '🧺',
    Color(0xff465b69),
  ),
  ShopItem(
    'Kitchen towels',
    'Home care',
    '2 rolls',
    95,
    '🧻',
    Color(0xff5d6660),
  ),
  ShopItem(
    'Floor cleaner',
    'Home care',
    '1 litre',
    120,
    '🧴',
    Color(0xff435f55),
  ),
  ShopItem('Shampoo', 'Personal care', '180 ml', 125, '🧴', Color(0xff50546c)),
  ShopItem('Toothpaste', 'Personal care', '150 g', 89, '🪥', Color(0xff4a606b)),
  ShopItem(
    'Bath soap',
    'Personal care',
    '3 bars',
    105,
    '🧼',
    Color(0xff5e6153),
  ),
  ShopItem(
    'Potato wedges',
    'Frozen foods',
    '400 g',
    140,
    '🍟',
    Color(0xff6b573d),
  ),
  ShopItem('Green peas', 'Frozen foods', '500 g', 99, '🟢', Color(0xff456346)),
  ShopItem(
    'Vanilla ice cream',
    'Frozen foods',
    '500 ml',
    165,
    '🍨',
    Color(0xff665e54),
  ),
];

/// A local catalogue until merchant inventory and checkout are connected.
class CustomerShop extends StatefulWidget {
  final ValueChanged<Map<String, dynamic>>? onPreviewSaved;
  const CustomerShop({super.key, this.onPreviewSaved});
  @override
  State<CustomerShop> createState() => _CustomerShopState();
}

class _CustomerShopState extends State<CustomerShop> {
  final bannerController = PageController();
  final searchController = TextEditingController();
  final productHeadingKey = GlobalKey();
  late final Timer bannerTimer;
  bool checkoutBusy = false;
  int bannerPage = 0;
  @override
  void initState() {
    super.initState();
    bannerTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (bannerController.hasClients) {
        bannerController.animateToPage(
          (bannerPage + 1) % 3,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  @override
  void dispose() {
    bannerTimer.cancel();
    bannerController.dispose();
    searchController.dispose();
    super.dispose();
  }

  final quantities = <String, int>{};
  String query = '', category = 'All';
  void openBanner(int index) {
    searchController.clear();
    setState(() {
      query = '';
      category = ['Fruits & vegetables', 'Pantry', 'Dairy & breakfast'][index];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = productHeadingKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  int get count => quantities.values.fold(0, (a, b) => a + b);
  int get total => shopItems.fold(
    0,
    (subtotal, item) => subtotal + item.price * (quantities[item.name] ?? 0),
  );
  void change(ShopItem item, int delta) => setState(() {
    final value = (quantities[item.name] ?? 0) + delta;
    if (value <= 0) {
      quantities.remove(item.name);
    } else {
      quantities[item.name] = value;
    }
  });

  Widget productImage(ShopItem item, {double? height}) {
    final index = shopItems.indexOf(item);
    return Container(
      height: height,
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: item.color,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: index < 16
          ? Image.asset(
              'assets/products/$index.png',
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
            )
          : Text(item.icon, style: const TextStyle(fontSize: 54)),
    );
  }

  void showProduct(ShopItem item) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: const Color(0xff202420),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, updateSheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              productImage(item, height: 190),
              const SizedBox(height: 16),
              Text(
                item.category.toUpperCase(),
                style: const TextStyle(
                  color: _lime,
                  fontSize: 11,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item.name,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 5),
              Text(item.unit, style: const TextStyle(color: _muted)),
              const SizedBox(height: 14),
              Text(
                '₹${item.price}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Product details',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 7),
              Text(
                '${item.name} · ${item.unit}\nCategory: ${item.category}',
                style: const TextStyle(color: _muted, height: 1.5),
              ),
              const SizedBox(height: 8),
              const Text(
                'Sample listing. Ingredients, availability and pricing are not verified.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  IconButton(
                    onPressed: (quantities[item.name] ?? 0) == 0
                        ? null
                        : () {
                            change(item, -1);
                            updateSheet(() {});
                          },
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text(
                    '${quantities[item.name] ?? 0}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    onPressed: () {
                      change(item, 1);
                      updateSheet(() {});
                    },
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        if ((quantities[item.name] ?? 0) == 0) change(item, 1);
                        Navigator.pop(sheetContext);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: _lime,
                        foregroundColor: Colors.black,
                      ),
                      child: Text(
                        (quantities[item.name] ?? 0) == 0
                            ? 'Add to basket'
                            : 'Done',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> reviewCheckout() async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute(builder: (_) => const DeliveryForm()),
    );
    if (details == null || !mounted) return;
    final orderTotal = total;
    final items = count;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Review sample order'),
        content: Text(
          '$items ${items == 1 ? 'item' : 'items'} · ₹$orderTotal\n\nDeliver to ${details.name}\n${details.address}\nPayment preference: ${details.payment}\n\nThis is a checkout preview. No payment will be collected and no delivery will be placed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm preview'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || checkoutBusy) return;
    final order = <String, dynamic>{
      'status': 'preview',
      'recipient': details.name,
      'phone': details.phone,
      'address': details.address,
      'payment': details.payment,
      'total': orderTotal,
      'items': shopItems
          .where((item) => (quantities[item.name] ?? 0) > 0)
          .map(
            (item) => {
              'name': item.name,
              'unit': item.unit,
              'price': item.price,
              'quantity': quantities[item.name],
            },
          )
          .toList(),
      if (details.latitude != null) 'latitude': details.latitude,
      if (details.longitude != null) 'longitude': details.longitude,
      'createdAt': FieldValue.serverTimestamp(),
    };
    setState(() => checkoutBusy = true);
    try {
      final user = Firebase.apps.isNotEmpty
          ? FirebaseAuth.instance.currentUser
          : null;
      if (user != null) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('order_previews')
            .add(order);
      }
      if (!mounted) return;
      setState(() => quantities.clear());
      widget.onPreviewSaved?.call(order);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Sample order saved. No payment or delivery was created.',
            ),
          ),
        );
      }
    } on FirebaseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.message ??
                  'Could not save your order preview. Your basket was kept.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => checkoutBusy = false);
    }
  }

  void showCart() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: const Color(0xff202420),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, updateSheet) {
        final selected = shopItems
            .where((item) => (quantities[item.name] ?? 0) > 0)
            .toList();
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.viewInsetsOf(context).bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your basket',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Sample catalogue · prices shown for preview',
                  style: TextStyle(color: _muted),
                ),
                const SizedBox(height: 16),
                if (selected.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text('Your basket is empty.'),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: selected
                        .map(
                          (item) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Text(
                              item.icon,
                              style: const TextStyle(fontSize: 28),
                            ),
                            title: Text(item.name),
                            subtitle: Text('${item.unit} · ₹${item.price}'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  onPressed: () {
                                    change(item, -1);
                                    updateSheet(() {});
                                  },
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                Text('${quantities[item.name]}'),
                                IconButton(
                                  onPressed: () {
                                    change(item, 1);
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
                const Divider(),
                Row(
                  children: [
                    const Text(
                      'Items total',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    Text(
                      '₹$total',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (selected.isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        reviewCheckout();
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: _lime,
                        foregroundColor: Colors.black,
                        minimumSize: const Size.fromHeight(50),
                      ),
                      child: const Text('Review checkout'),
                    ),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'Demo checkout only · no payment or delivery',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final categories = ['All', ...shopItems.map((e) => e.category).toSet()];
    final shown = shopItems
        .where(
          (item) =>
              (category == 'All' || item.category == category) &&
              ('${item.name} ${item.category}'.toLowerCase().contains(
                query.toLowerCase().trim(),
              )),
        )
        .toList();
    return Stack(
      children: [
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xff25352a),
                  Color(0xff111614),
                  Color(0xff202523),
                ],
              ),
            ),
          ),
        ),
        CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: _lime,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.bolt, color: Colors.black),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'FLASHDROP',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.7,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                'Your everyday essentials',
                                style: TextStyle(color: _muted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: showCart,
                          tooltip: 'Open basket',
                          icon: Badge(
                            isLabelVisible: count > 0,
                            label: Text('$count'),
                            child: const Icon(Icons.shopping_bag_outlined),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Everything you need,\nall in one place.',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 29,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(height: 15),
                    TextField(
                      controller: searchController,
                      onChanged: (value) => setState(() => query = value),
                      decoration: InputDecoration(
                        hintText: 'Search milk, snacks, fruits…',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        fillColor: _card,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 215,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: PageView.builder(
                          controller: bannerController,
                          itemCount: 3,
                          onPageChanged: (value) =>
                              setState(() => bannerPage = value),
                          itemBuilder: (context, index) {
                            final headlines = [
                              'Winter favourites',
                              'Everyday essentials',
                              'Fresh picks, bright days',
                            ];
                            final subtitles = [
                              'Seasonal offers to explore',
                              'Discover our sample price drops',
                              'Stock up on the good stuff',
                            ];
                            return InkWell(
                              onTap: () => openBanner(index),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.asset(
                                    'assets/banners/seasonal.png',
                                    fit: BoxFit.cover,
                                  ),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xff101b14)
                                              .withValues(alpha: .97),
                                          const Color(0xff101b14)
                                              .withValues(alpha: .75),
                                          Colors.transparent,
                                        ],
                                        stops: const [0, .48, 1],
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(18),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          [
                                            'SEASONAL DROP',
                                            'PRICE DROP',
                                            'FRESH FOR YOU',
                                          ][index],
                                          style: const TextStyle(
                                            color: _lime,
                                            letterSpacing: 1.3,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        const SizedBox(height: 7),
                                        SizedBox(
                                          width: 200,
                                          child: Text(
                                            headlines[index],
                                            style: const TextStyle(
                                              fontSize: 24,
                                              fontWeight: FontWeight.w900,
                                              height: 1.05,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          subtitles[index],
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        const Text(
                                          'SHOP THIS COLLECTION  →',
                                          style: TextStyle(
                                            color: _lime,
                                            fontSize: 10,
                                            letterSpacing: .5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        const Text(
                                          'SAMPLE PROMOTION · PREVIEW ONLY',
                                          style: TextStyle(
                                            color: Colors.white60,
                                            fontSize: 8,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(
                        3,
                        (i) => GestureDetector(
                          onTap: () => bannerController.animateToPage(
                            i,
                            duration: const Duration(milliseconds: 350),
                            curve: Curves.easeInOut,
                          ),
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              width: bannerPage == i ? 20 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: bannerPage == i ? _lime : Colors.white30,
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      'Shop by category',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 42,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: categories.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) => ChoiceChip(
                          label: Text(categories[index]),
                          selected: category == categories[index],
                          onSelected: (_) =>
                              setState(() => category = categories[index]),
                          selectedColor: _lime,
                          labelStyle: TextStyle(
                            color: category == categories[index]
                                ? Colors.black
                                : Colors.white,
                          ),
                          side: BorderSide.none,
                          backgroundColor: _card,
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      key: productHeadingKey,
                      children: [
                        Expanded(
                          child: Text(
                            category == 'All' ? 'Popular essentials' : category,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        Text(
                          '${shown.length} items',
                          style: const TextStyle(color: _muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Sample items · availability and prices are not live',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                    const SizedBox(height: 13),
                  ],
                ),
              ),
            ),
            if (shown.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(30),
                  child: Center(
                    child: Text('No items found. Try another search.'),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, count > 0 ? 100 : 25),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final columns = (constraints.crossAxisExtent / 175)
                        .floor()
                        .clamp(2, 5);
                    return SliverGrid(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final item = shown[index];
                        final qty = quantities[item.name] ?? 0;
                        final imageIndex = shopItems.indexOf(item);
                        return InkWell(
                          onTap: () => showProduct(item),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _card,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Container(
                                    width: double.infinity,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: item.color,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: imageIndex < 16
                                        ? Image.asset(
                                            'assets/products/$imageIndex.png',
                                            width: double.infinity,
                                            height: double.infinity,
                                            fit: BoxFit.cover,
                                          )
                                        : Text(
                                            item.icon,
                                            style: const TextStyle(
                                              fontSize: 40,
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  item.unit,
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '₹${item.price}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    if (qty == 0)
                                      InkWell(
                                        onTap: () => change(item, 1),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border.all(color: _lime),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: const Text(
                                            'ADD',
                                            style: TextStyle(
                                              color: _lime,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          InkWell(
                                            onTap: () => change(item, -1),
                                            child: const Icon(
                                              Icons.remove_circle_outline,
                                              size: 20,
                                              color: _lime,
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                            ),
                                            child: Text('$qty'),
                                          ),
                                          InkWell(
                                            onTap: () => change(item, 1),
                                            child: const Icon(
                                              Icons.add_circle_outline,
                                              size: 20,
                                              color: _lime,
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }, childCount: shown.length),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: .75,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
        if (count > 0)
          Positioned(
            left: 20,
            right: 20,
            bottom: 12,
            child: FilledButton(
              onPressed: showCart,
              style: FilledButton.styleFrom(
                backgroundColor: _lime,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.all(16),
              ),
              child: Row(
                children: [
                  Text(
                    '$count ${count == 1 ? 'item' : 'items'} · ₹$total',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  const Spacer(),
                  const Text(
                    'View basket  →',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
