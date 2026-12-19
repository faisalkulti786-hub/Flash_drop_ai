import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'delivery_form.dart';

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

/// A local sample catalogue used for guest preview mode.
class CustomerShop extends StatefulWidget {
  const CustomerShop({super.key, this.onPreviewSaved});

  final ValueChanged<Map<String, dynamic>>? onPreviewSaved;

  @override
  State<CustomerShop> createState() => _CustomerShopState();
}

class _CustomerShopState extends State<CustomerShop> {
  static const int _freeDeliveryThreshold = 499;

  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _productHeadingKey = GlobalKey();
  final Map<String, int> _quantities = <String, int>{};

  bool _checkoutBusy = false;
  String _query = '';
  String _category = 'All';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openBanner(int index) {
    _searchController.clear();
    setState(() {
      _query = '';
      _category = const <String>[
        'Fruits & vegetables',
        'Pantry',
        'Dairy & breakfast',
      ][index % 3];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _productHeadingKey.currentContext;
      if (target != null && mounted) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  int get _count => _quantities.values.fold<int>(0, (a, b) => a + b);

  int get _total => shopItems.fold<int>(
    0,
    (subtotal, item) => subtotal + item.price * (_quantities[item.name] ?? 0),
  );

  void _change(ShopItem item, int delta) {
    setState(() {
      final value = (_quantities[item.name] ?? 0) + delta;
      if (value <= 0) {
        _quantities.remove(item.name);
      } else if (value <= 20) {
        _quantities[item.name] = value;
      }
    });
  }

  Widget _productImage(ShopItem item, {double? height}) {
    final index = shopItems.indexOf(item);
    final emojiFallback = Text(
      item.icon,
      style: TextStyle(fontSize: height != null ? 54 : 40),
    );
    return Semantics(
      label: item.name,
      image: true,
      child: Container(
        height: height,
        width: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: item.color,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: index >= 0 && index < 16
            ? Image.asset(
                'assets/products/$index.png',
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                semanticLabel: item.name,
                errorBuilder: (_, _, _) => emojiFallback,
              )
            : ExcludeSemantics(child: emojiFallback),
      ),
    );
  }

  void _showProduct(ShopItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          final qty = _quantities[item.name] ?? 0;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _productImage(item, height: 190),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      StatusPill(
                        label: item.category.toUpperCase(),
                        color: AppColors.lime,
                        icon: categoryIcon(item.category),
                      ),
                      const SizedBox(width: 8),
                      const EtaBadge(minutes: 10),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    item.name,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 25,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.unit,
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '₹${item.price}',
                    style: const TextStyle(
                      color: AppColors.lime,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Product details',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '${item.name} · ${item.unit}\nCategory: ${item.category}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sample listing. Ingredients, availability and pricing are not verified.',
                    style: TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: IconButton(
                          onPressed: qty == 0
                              ? null
                              : () {
                                  _change(item, -1);
                                  updateSheet(() {});
                                },
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                      ),
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$qty',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: IconButton(
                          onPressed: () {
                            _change(item, 1);
                            updateSheet(() {});
                          },
                          icon: const Icon(Icons.add_circle_outline_rounded),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: () {
                            if ((_quantities[item.name] ?? 0) == 0) {
                              _change(item, 1);
                            }
                            Navigator.pop(sheetContext);
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.lime,
                            foregroundColor: AppColors.bg,
                            minimumSize: const Size.fromHeight(48),
                          ),
                          child: Text(qty == 0 ? 'Add to basket' : 'Done'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _reviewCheckout() async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute<DeliveryDetails>(
        builder: (_) => const DeliveryForm(),
      ),
    );
    if (details == null || !mounted) return;
    final orderTotal = _total;
    final items = _count;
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
    if (confirmed != true || !mounted || _checkoutBusy) return;
    final order = <String, dynamic>{
      'status': 'preview',
      'recipient': details.name,
      'phone': details.phone,
      'address': details.address,
      'payment': details.payment,
      'total': orderTotal,
      'items': shopItems
          .where((item) => (_quantities[item.name] ?? 0) > 0)
          .map(
            (item) => <String, dynamic>{
              'name': item.name,
              'unit': item.unit,
              'price': item.price,
              'quantity': _quantities[item.name],
            },
          )
          .toList(),
      if (details.latitude != null) 'latitude': details.latitude,
      if (details.longitude != null) 'longitude': details.longitude,
      'createdAt': FieldValue.serverTimestamp(),
    };
    setState(() => _checkoutBusy = true);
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
      setState(() => _quantities.clear());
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
      if (mounted) setState(() => _checkoutBusy = false);
    }
  }

  void _showCart() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          final selected = shopItems
              .where((item) => (_quantities[item.name] ?? 0) > 0)
              .toList();
          final currentTotal = _total;
          final gap = (_freeDeliveryThreshold - currentTotal).clamp(
            0,
            _freeDeliveryThreshold,
          );
          final progress = (currentTotal / _freeDeliveryThreshold).clamp(
            0.0,
            1.0,
          );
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
                  const Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Your basket',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      EtaBadge(minutes: 10),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Sample catalogue · prices shown for preview',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                  if (selected.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: gap == 0
                            ? AppColors.emerald.withValues(alpha: 0.12)
                            : AppColors.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: gap == 0
                              ? AppColors.emerald.withValues(alpha: 0.4)
                              : AppColors.border,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            gap == 0
                                ? 'FREE delivery unlocked (preview)'
                                : 'Add ₹$gap more for free delivery (preview)',
                            style: TextStyle(
                              color: gap == 0
                                  ? AppColors.emerald
                                  : AppColors.lime,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 7),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 6,
                              color: gap == 0
                                  ? AppColors.emerald
                                  : AppColors.lime,
                              backgroundColor: AppColors.cardElevated,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (selected.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'Your basket is empty.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: selected.map((item) {
                        final qty = _quantities[item.name] ?? 0;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Text(
                                item.icon,
                                style: const TextStyle(fontSize: 28),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      style: const TextStyle(
                                        color: AppColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${item.unit} · ₹${item.price}',
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: IconButton(
                                      padding: EdgeInsets.zero,
                                      onPressed: () {
                                        _change(item, -1);
                                        updateSheet(() {});
                                      },
                                      icon: const Icon(
                                        Icons.remove_circle_outline_rounded,
                                        color: AppColors.lime,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 24,
                                    child: Text(
                                      '$qty',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: IconButton(
                                      padding: EdgeInsets.zero,
                                      onPressed: () {
                                        _change(item, 1);
                                        updateSheet(() {});
                                      },
                                      icon: const Icon(
                                        Icons.add_circle_outline_rounded,
                                        color: AppColors.lime,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Divider(color: AppColors.border),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text(
                        'Items total',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '₹$currentTotal',
                        style: const TextStyle(
                          color: AppColors.lime,
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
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
                          _reviewCheckout();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.lime,
                          foregroundColor: AppColors.bg,
                          minimumSize: const Size.fromHeight(50),
                        ),
                        child: const Text('Review checkout'),
                      ),
                    ),
                  const SizedBox(height: 8),
                  const Text(
                    'Demo checkout only · no payment or delivery',
                    style: TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = <String>[
      'All',
      ...shopItems.map((e) => e.category).toSet(),
    ];
    final normalizedQuery = _query.toLowerCase().trim();
    final shown = shopItems
        .where(
          (item) =>
              (_category == 'All' || item.category == _category) &&
              '${item.name} ${item.category}'.toLowerCase().contains(
                normalizedQuery,
              ),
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
                  Color(0xff1d2b22),
                  AppColors.bg,
                  Color(0xff181e1c),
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
                            color: AppColors.lime,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.bolt_rounded,
                            color: AppColors.bg,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'FLASHDROP',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.7,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                'Your everyday essentials',
                                style: TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const EtaBadge(minutes: 10),
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: _showCart,
                          tooltip: 'Open basket',
                          icon: Badge(
                            isLabelVisible: _count > 0,
                            label: Text('$_count'),
                            backgroundColor: AppColors.lime,
                            textColor: AppColors.bg,
                            child: const Icon(Icons.shopping_bag_outlined),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Everything you need,\nall in one place.',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w900,
                        fontSize: 28,
                        height: 1.06,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _searchController,
                      onChanged: (value) => setState(() => _query = value),
                      decoration: InputDecoration(
                        hintText: 'Search milk, snacks, fruits…',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: AppColors.card,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(
                            color: AppColors.lime,
                            width: 1.3,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    _GuestBannerCarousel(onTapBanner: _openBanner),
                    const SizedBox(height: 22),
                    const SectionHeader(title: 'Shop by category'),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 42,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: categories.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final cat = categories[index];
                          final selected = _category == cat;
                          return ChoiceChip(
                            label: Text(cat),
                            selected: selected,
                            onSelected: (_) => setState(() => _category = cat),
                            selectedColor: AppColors.lime,
                            backgroundColor: AppColors.card,
                            side: BorderSide(
                              color: selected
                                  ? AppColors.lime
                                  : AppColors.border,
                            ),
                            labelStyle: TextStyle(
                              color: selected
                                  ? AppColors.bg
                                  : AppColors.textPrimary,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              fontSize: 12,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      key: _productHeadingKey,
                      children: [
                        Expanded(
                          child: Text(
                            _category == 'All'
                                ? 'Popular essentials'
                                : _category,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        Text(
                          '${shown.length} items',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Sample items · availability and prices are not live',
                      style: TextStyle(
                        color: AppColors.textSubtle,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 13),
                  ],
                ),
              ),
            ),
            if (shown.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                  child: EmptyStateCard(
                    icon: Icons.search_off_rounded,
                    title: 'No items found',
                    subtitle: 'Try another search term or category.',
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, _count > 0 ? 104 : 25),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final columns = (constraints.crossAxisExtent / 175)
                        .floor()
                        .clamp(2, 5);
                    final tileWidth =
                        (constraints.crossAxisExtent - (columns - 1) * 10) /
                        columns;
                    final textScale = MediaQuery.textScalerOf(context)
                        .scale(1.0)
                        .clamp(1.0, 1.6);
                    final cardHeight =
                        (tileWidth * 0.78) + (96 * textScale) + 28;
                    return SliverGrid(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final item = shown[index];
                        final qty = _quantities[item.name] ?? 0;
                        return _buildItemCard(item, qty);
                      }, childCount: shown.length),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        mainAxisExtent: cardHeight,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
        if (_count > 0)
          Positioned(
            left: 16,
            right: 16,
            bottom: 12,
            child: Material(
              color: Colors.transparent,
              child: FilledButton(
                onPressed: _showCart,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.lime,
                  foregroundColor: AppColors.bg,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '$_count ${_count == 1 ? 'item' : 'items'} · ₹$_total',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'View basket  →',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildItemCard(ShopItem item, int qty) {
    return InkWell(
      onTap: () => _showProduct(item),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: qty > 0
                ? AppColors.lime.withValues(alpha: 0.45)
                : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _productImage(item)),
            const SizedBox(height: 8),
            Text(
              item.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w800,
                fontSize: 13,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.unit,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '₹${item.price}',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w900,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (qty == 0)
                  InkWell(
                    onTap: () => _change(item, 1),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 56,
                        minHeight: 36,
                      ),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: AppColors.limeMuted,
                        border: Border.all(color: AppColors.lime),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'ADD',
                        style: TextStyle(
                          color: AppColors.lime,
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.limeMuted,
                      border: Border.all(color: AppColors.lime),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () => _change(item, -1),
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(10),
                          ),
                          child: const SizedBox(
                            width: 34,
                            height: 36,
                            child: Icon(
                              Icons.remove_rounded,
                              size: 18,
                              color: AppColors.lime,
                            ),
                          ),
                        ),
                        Text(
                          '$qty',
                          style: const TextStyle(
                            color: AppColors.lime,
                            fontWeight: FontWeight.w900,
                            fontSize: 13,
                          ),
                        ),
                        InkWell(
                          onTap: () => _change(item, 1),
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(10),
                          ),
                          child: const SizedBox(
                            width: 34,
                            height: 36,
                            child: Icon(
                              Icons.add_rounded,
                              size: 18,
                              color: AppColors.lime,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GuestBannerCarousel extends StatefulWidget {
  const _GuestBannerCarousel({required this.onTapBanner});

  final ValueChanged<int> onTapBanner;

  @override
  State<_GuestBannerCarousel> createState() => _GuestBannerCarouselState();
}

class _GuestBannerCarouselState extends State<_GuestBannerCarousel> {
  static const List<String> _eyebrows = <String>[
    'SEASONAL DROP',
    'PRICE DROP',
    'FRESH FOR YOU',
  ];
  static const List<String> _headlines = <String>[
    'Winter favourites',
    'Everyday essentials',
    'Fresh picks, bright days',
  ];
  static const List<String> _subtitles = <String>[
    'Seasonal offers to explore',
    'Discover our sample price drops',
    'Stock up on the good stuff',
  ];

  final PageController _controller = PageController();
  Timer? _timer;
  int _page = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _paused || !_controller.hasClients) return;
      _controller.animateToPage(
        (_page + 1) % 3,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 232,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: 3,
                  onPageChanged: (value) => setState(() => _page = value),
                  itemBuilder: (context, index) => InkWell(
                    onTap: () => widget.onTapBanner(index),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.asset(
                          'assets/banners/seasonal.png',
                          fit: BoxFit.cover,
                          semanticLabel: _headlines[index],
                          errorBuilder: (_, _, _) => const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Color(0xff2c402f),
                                  Color(0xff16201a),
                                ],
                              ),
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                const Color(0xff101b14).withValues(alpha: 0.97),
                                const Color(0xff101b14).withValues(alpha: 0.78),
                                Colors.transparent,
                              ],
                              stops: const [0, 0.52, 1],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _eyebrows[index],
                                style: const TextStyle(
                                  color: AppColors.lime,
                                  letterSpacing: 1.3,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 7),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 210),
                                child: Text(
                                  _headlines[index],
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 23,
                                    fontWeight: FontWeight.w900,
                                    height: 1.06,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 220),
                                child: Text(
                                  _subtitles[index],
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'SHOP THIS COLLECTION  →',
                                style: TextStyle(
                                  color: AppColors.lime,
                                  fontSize: 10,
                                  letterSpacing: 0.5,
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
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton.filledTonal(
                    tooltip: _paused ? 'Resume banner' : 'Pause banner',
                    onPressed: () => setState(() => _paused = !_paused),
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.bg.withValues(alpha: 0.65),
                      foregroundColor: AppColors.textPrimary,
                      minimumSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                    ),
                    icon: Icon(
                      _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 18,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List<Widget>.generate(
            3,
            (i) => GestureDetector(
              onTap: () => _controller.animateToPage(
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
                  width: _page == i ? 20 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: _page == i ? AppColors.lime : Colors.white30,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
