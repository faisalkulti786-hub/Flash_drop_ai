import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'app_theme.dart';
import 'delivery_form.dart';
import 'product_image.dart';
import 'razorpay_checkout.dart';
import 'shopping_copilot.dart';
import 'voice_search.dart';

class PilotCatalog extends StatefulWidget {
  const PilotCatalog({
    super.key,
    this.useSandbox = true,
    this.cart,
    this.openGroups,
    this.openOrders,
    this.onOpenGroups,
    this.onOpenOrders,
  });

  final bool useSandbox;
  final CartController? cart;
  final VoidCallback? openGroups;
  final VoidCallback? openOrders;
  final VoidCallback? onOpenGroups;
  final VoidCallback? onOpenOrders;

  @override
  State<PilotCatalog> createState() => _PilotCatalogState();
}

class _PilotCatalogState extends State<PilotCatalog> {
  static const List<String> _quickCoupons = <String>[
    'WELCOME50',
    'FLASH10',
    'FREESHIP',
  ];

  late final CartController _cart;
  late final bool _ownsCart;
  late Stream<List<({String id, Map<String, dynamic> data})>> _productsStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _storesStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _groupUrgencyStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _recentOrdersStream;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _configSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _favoritesSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _alertsSub;

  final TextEditingController _searchController = TextEditingController();
  final Set<String> _favoriteIds = <String>{};
  final Set<String> _alertIds = <String>{};

  String _selectedCategory = 'All';
  String _query = '';
  bool _listening = false;
  bool _busy = false;
  String? _selectedStoreId;

  // Platform config values (gracefully optional).
  int _basePrepMinutes = 6;
  int _surgeFeePaise = 0;
  String _surgeReason = '';
  String _bannerMessage = '';

  String? get _uid =>
      Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser?.uid : null;

  void _triggerOpenGroups() => (widget.onOpenGroups ?? widget.openGroups)?.call();

  void _triggerOpenOrders() => (widget.onOpenOrders ?? widget.openOrders)?.call();

  @override
  void initState() {
    super.initState();
    _ownsCart = widget.cart == null;
    _cart = widget.cart ?? CartController();
    _initStreams();
  }

  void _initStreams() {
    _productsStream = _createProductsStream();
    final uid = _uid;
    if (widget.useSandbox && uid != null && Firebase.apps.isNotEmpty) {
      final db = FirebaseFirestore.instance;
      _storesStream = db.collection('store_directory').limit(20).snapshots();
      _groupUrgencyStream = db
          .collection('group_offers')
          .where('status', isEqualTo: 'open')
          .limit(10)
          .snapshots();
      _recentOrdersStream = db
          .collection('orders')
          .where('customerId', isEqualTo: uid)
          .orderBy('createdAt', descending: true)
          .limit(5)
          .snapshots();

      _configSub?.cancel();
      _configSub = db
          .collection('platform_config')
          .doc('default')
          .snapshots()
          .listen(
            (snap) {
              if (!mounted || !snap.exists) return;
              final cfg = readMap(snap.data());
              final threshold = cfg.containsKey('freeDeliveryThresholdPaise')
                  ? readInt(cfg['freeDeliveryThresholdPaise'], 49900)
                  : 49900;
              _cart.setFreeDeliveryThreshold(threshold);
              setState(() {
                _basePrepMinutes = readInt(cfg['basePrepMinutes'], 6).clamp(1, 45);
                _surgeFeePaise = readInt(cfg['surgeFeePaise']);
                _surgeReason = readString(cfg['surgeReason']);
                _bannerMessage = readString(cfg['bannerMessage']);
              });
            },
            onError: (Object _) {
              // Platform config is optional; keep safe defaults.
            },
          );

      _favoritesSub?.cancel();
      _favoritesSub = db
          .collection('customer_profiles')
          .doc(uid)
          .collection('favorites')
          .snapshots()
          .listen(
            (snap) {
              if (!mounted) return;
              setState(() {
                _favoriteIds
                  ..clear()
                  ..addAll(snap.docs.map((d) => d.id));
              });
            },
            onError: (Object _) {
              // Favorites are optional.
            },
          );

      _alertsSub?.cancel();
      _alertsSub = db
          .collection('customer_profiles')
          .doc(uid)
          .collection('restock_alerts')
          .snapshots()
          .listen(
            (snap) {
              if (!mounted) return;
              setState(() {
                _alertIds
                  ..clear()
                  ..addAll(snap.docs.map((d) => d.id));
              });
            },
            onError: (Object _) {
              // Restock alerts are optional.
            },
          );
    }
  }

  Stream<List<({String id, Map<String, dynamic> data})>> _createProductsStream() {
    if (widget.useSandbox && Firebase.apps.isNotEmpty) {
      // Matches hardened firestore.rules: status == 'active' && merchantApproved == true.
      return FirebaseFirestore.instance
          .collection('products')
          .where('status', isEqualTo: 'active')
          .where('merchantApproved', isEqualTo: true)
          .limit(100)
          .snapshots()
          .map(
            (snapshot) => snapshot.docs
                .map((doc) => (id: doc.id, data: readMap(doc.data())))
                .toList(),
          );
    }
    return _loadPreviewCatalogue().asStream();
  }

  void _retryProducts() {
    setState(() {
      _productsStream = _createProductsStream();
    });
  }

  Future<List<({String id, Map<String, dynamic> data})>>
  _loadPreviewCatalogue() async {
    final decoded = readList(
      jsonDecode(await rootBundle.loadString('assets/demo_catalog.json')),
    );
    final result = <({String id, Map<String, dynamic> data})>[];
    for (var i = 0; i < decoded.length; i++) {
      final row = readList(decoded[i]);
      if (row.length < 6) continue;
      final image = row[4];
      result.add((
        id: 'sample-$i',
        data: <String, dynamic>{
          'name': readString(row[0], 'Product'),
          'category': readString(row[1], 'Essentials'),
          'unit': readString(row[2]),
          'pricePaise': readInt(row[3]),
          'description': readString(row[5]),
          'availableStock': 20,
          'merchantId': 'sample-merchant',
          if (image is int)
            'sampleAsset': 'assets/products/$image.png'
          else
            'sampleIcon': readString(image),
        },
      ));
    }
    return result;
  }

  @override
  void dispose() {
    _configSub?.cancel();
    _favoritesSub?.cancel();
    _alertsSub?.cancel();
    _searchController.dispose();
    if (_ownsCart) {
      _cart.dispose();
    }
    super.dispose();
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _addProduct(String id, Map<String, dynamic> data) {
    final error = _cart.addProductMap(id, data);
    if (error != null) {
      _showSnack(error);
    }
  }

  Future<void> _toggleFavorite(String productId) async {
    final uid = _uid;
    if (!widget.useSandbox || uid == null || productId.isEmpty) return;
    final ref = FirebaseFirestore.instance
        .collection('customer_profiles')
        .doc(uid)
        .collection('favorites')
        .doc(productId);
    final isFav = _favoriteIds.contains(productId);
    try {
      if (isFav) {
        await ref.delete();
      } else {
        await ref.set(<String, dynamic>{
          'productId': productId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    } on FirebaseException catch (e) {
      _showSnack(e.message ?? 'Could not update favorites.');
    }
  }

  Future<void> _toggleRestockAlert(String productId, String name) async {
    final uid = _uid;
    if (!widget.useSandbox || uid == null || productId.isEmpty) return;
    final ref = FirebaseFirestore.instance
        .collection('customer_profiles')
        .doc(uid)
        .collection('restock_alerts')
        .doc(productId);
    final exists = _alertIds.contains(productId);
    try {
      if (exists) {
        await ref.delete();
        _showSnack('Restock alert removed for $name.');
      } else {
        await ref.set(<String, dynamic>{
          'productId': productId,
          'createdAt': FieldValue.serverTimestamp(),
        });
        _showSnack('We will notify you when $name is back in stock.');
      }
    } on FirebaseException catch (e) {
      _showSnack(e.message ?? 'Could not save restock alert.');
    }
  }

  Future<void> _openAssistant() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(builder: (_) => const ShoppingCopilotPage()),
    );
    if (id == null || !mounted) return;
    try {
      final product = await FirebaseFirestore.instance
          .collection('products')
          .doc(id)
          .get();
      final data = readMap(product.data());
      if (!mounted) return;
      if (!product.exists ||
          readString(data['status']) != 'active' ||
          !readBool(data['merchantApproved'], true) ||
          readInt(data['availableStock']) < 1) {
        _showSnack('This product is no longer available.');
        return;
      }
      _addProduct(id, data);
    } on FirebaseException {
      _showSnack('Could not add this product. Please try again.');
    }
  }

  Future<void> _voiceSearch() async {
    setState(() => _listening = true);
    _showSnack('Listening… Your browser may process voice online.');
    try {
      final text = await listenForSearch();
      if (!mounted) return;
      _searchController.text = text;
      setState(() {
        _query = text.trim().toLowerCase();
        _selectedCategory = 'All';
      });
    } catch (_) {
      _showSnack(
        'Voice search unavailable. Allow microphone access or type your search.',
      );
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  List<String> _deriveCategories(
    List<({String id, Map<String, dynamic> data})> allDocs,
  ) {
    final seen = <String>{};
    final result = <String>['All'];
    for (final doc in allDocs) {
      final cat = readString(doc.data['category']).trim();
      if (cat.isNotEmpty && seen.add(cat)) {
        result.add(cat);
      }
    }
    return result;
  }

  int _computedEtaMinutes(List<QueryDocumentSnapshot<Map<String, dynamic>>> stores) {
    int prep = _basePrepMinutes;
    if (stores.isNotEmpty) {
      final active = stores.firstWhere(
        (d) => d.id == _selectedStoreId,
        orElse: () => stores.first,
      );
      final storePrep = readInt(readMap(active.data())['prepTimeMinutes']);
      if (storePrep > 0) prep = storePrep;
    }
    final surgeBuffer = _surgeFeePaise > 0 ? 5 : 0;
    return (prep + 6 + surgeBuffer).clamp(8, 60);
  }

  Widget _buildStoreAndEtaHeader() {
    if (!widget.useSandbox || _storesStream == null) {
      final eta = (_basePrepMinutes + 6 + (_surgeFeePaise > 0 ? 5 : 0)).clamp(
        8,
        60,
      );
      return Row(
        children: [
          EtaBadge(minutes: eta, subtitle: 'Express'),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Sample catalogue',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ),
        ],
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _storesStream,
      builder: (context, snapshot) {
        final stores = snapshot.hasData
            ? snapshot.data!.docs
            : <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        final eta = _computedEtaMinutes(stores);
        QueryDocumentSnapshot<Map<String, dynamic>>? activeStore;
        if (stores.isNotEmpty) {
          activeStore = stores.firstWhere(
            (d) => d.id == _selectedStoreId,
            orElse: () => stores.first,
          );
        }
        final storeData = activeStore == null
            ? <String, dynamic>{}
            : readMap(activeStore.data());
        final storeName = readString(
          storeData['storeName'],
          readString(storeData['name'], 'Local dark store'),
        );
        final isOpen = activeStore == null
            ? true
            : readBool(storeData['isOpen'], true);
        final area = readString(
          storeData['area'],
          readString(storeData['locality'], readString(storeData['city'])),
        );

        return Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            EtaBadge(minutes: eta),
            InkWell(
              onTap: stores.isEmpty ? null : () => _showStoreSheet(stores),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: isOpen ? AppColors.emerald : AppColors.coral,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 165),
                      child: Text(
                        area.isEmpty ? storeName : '$storeName · $area',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isOpen ? 'Open' : 'Closed',
                      style: TextStyle(
                        color: isOpen ? AppColors.emerald : AppColors.coral,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (stores.length > 1)
                      const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 14,
                        color: AppColors.textMuted,
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showStoreSheet(List<QueryDocumentSnapshot<Map<String, dynamic>>> stores) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Nearby stores',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: stores.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final doc = stores[index];
                    final data = readMap(doc.data());
                    final name = readString(
                      data['storeName'],
                      readString(data['name'], 'Local store'),
                    );
                    final isOpen = readBool(data['isOpen'], true);
                    final prep = readInt(data['prepTimeMinutes'], _basePrepMinutes);
                    final area = readString(
                      data['area'],
                      readString(data['locality'], readString(data['city'])),
                    );
                    final selected = (_selectedStoreId ?? stores.first.id) == doc.id;
                    return InkWell(
                      onTap: () {
                        setState(() => _selectedStoreId = doc.id);
                        Navigator.pop(sheetContext);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: selected ? AppColors.limeMuted : AppColors.card,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: selected ? AppColors.lime : AppColors.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.storefront_rounded,
                              color: selected
                                  ? AppColors.lime
                                  : AppColors.textMuted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    area.isEmpty
                                        ? 'Prep ~$prep mins'
                                        : '$area · Prep ~$prep mins',
                                    style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            StatusPill(
                              label: isOpen ? 'Open' : 'Closed',
                              color: isOpen ? AppColors.emerald : AppColors.coral,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryRail(List<String> categories) {
    final activeCategory = categories.contains(_selectedCategory)
        ? _selectedCategory
        : 'All';
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: categories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = categories[index];
          final active = activeCategory == cat;
          return InkWell(
            onTap: () => setState(() => _selectedCategory = cat),
            borderRadius: BorderRadius.circular(16),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 78,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: active ? AppColors.lime : AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: active ? AppColors.lime : AppColors.border,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    categoryIcon(cat),
                    color: active ? AppColors.bg : AppColors.lime,
                    size: 24,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    shortCategoryLabel(cat),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? AppColors.bg : AppColors.textPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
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

  Widget _buildBuyAgainRail(
    List<({String id, Map<String, dynamic> data})> allDocs,
  ) {
    if (!widget.useSandbox || _recentOrdersStream == null || allDocs.isEmpty) {
      return const SizedBox.shrink();
    }
    final byId = <String, ({String id, Map<String, dynamic> data})>{
      for (final d in allDocs) d.id: d,
    };

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _recentOrdersStream,
      builder: (context, snapshot) {
        if (snapshot.hasError || !snapshot.hasData) {
          return const SizedBox.shrink();
        }
        final orderedIds = <String>[];
        final seen = <String>{};
        for (final doc in snapshot.data!.docs) {
          final data = readMap(doc.data());
          final status = readString(data['status']);
          if (status == 'cancelled' || status == 'rejected') continue;
          final items = readList(data['items']);
          for (final entry in items) {
            final id = readString(readMap(entry)['productId']);
            if (id.isNotEmpty && byId.containsKey(id) && seen.add(id)) {
              orderedIds.add(id);
            }
          }
          final singleId = readString(data['productId']);
          if (singleId.isNotEmpty &&
              byId.containsKey(singleId) &&
              seen.add(singleId)) {
            orderedIds.add(singleId);
          }
          if (orderedIds.length >= 10) break;
        }
        if (orderedIds.isEmpty) return const SizedBox.shrink();

        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(title: 'Buy again'),
              const SizedBox(height: 10),
              SizedBox(
                height: 132,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: orderedIds.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final entry = byId[orderedIds[index]]!;
                    final data = entry.data;
                    final name = readString(data['name'], 'Product');
                    final pricePaise = readInt(data['pricePaise']);
                    final stock = readInt(data['availableStock']);
                    final imagePath = readString(data['imagePath']);
                    final sampleAsset = readString(data['sampleAsset']);
                    final sampleIcon = readString(data['sampleIcon']);
                    return Container(
                      width: 112,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: ProductImage(
                              path: imagePath.isEmpty ? null : imagePath,
                              sampleAsset:
                                  sampleAsset.isEmpty ? null : sampleAsset,
                              sampleIcon:
                                  sampleIcon.isEmpty ? null : sampleIcon,
                              size: 46,
                              borderRadius: 10,
                              semanticLabel: name,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  formatPaise(pricePaise),
                                  style: const TextStyle(
                                    color: AppColors.lime,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: stock > 0
                                    ? () => _addProduct(entry.id, data)
                                    : null,
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: stock > 0
                                        ? AppColors.limeMuted
                                        : AppColors.cardElevated,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: stock > 0
                                          ? AppColors.lime
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: Text(
                                    stock > 0 ? '+' : 'OUT',
                                    style: TextStyle(
                                      color: stock > 0
                                          ? AppColors.lime
                                          : AppColors.textSubtle,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProductCard(
    ({String id, Map<String, dynamic> data}) entry,
  ) {
    final id = entry.id;
    final data = entry.data;
    final name = readString(data['name'], 'Product');
    final unit = readString(data['unit']);
    final brand = readString(data['brand']);
    final pricePaise = readInt(data['pricePaise']);
    final mrpPaise = readInt(data['mrpPaise']);
    final off = discountPercent(pricePaise, mrpPaise);
    final hasStock = data.containsKey('availableStock');
    final stock = hasStock ? readInt(data['availableStock']) : 99;
    final outOfStock = hasStock && stock <= 0;
    final lowStock = hasStock && stock >= 1 && stock <= 5;
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);
    final isFav = _favoriteIds.contains(id);
    final hasAlert = _alertIds.contains(id);

    return ListenableBuilder(
      listenable: _cart,
      builder: (context, _) {
        final qty = _cart.quantityOf(id);
        return Card(
          margin: EdgeInsets.zero,
          color: AppColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: qty > 0
                  ? AppColors.lime.withValues(alpha: 0.48)
                  : AppColors.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _showProductDetail(id, data),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      Center(
                        child: Opacity(
                          opacity: outOfStock ? 0.45 : 1.0,
                          child: ProductImage(
                            path: imagePath.isEmpty ? null : imagePath,
                            sampleAsset:
                                sampleAsset.isEmpty ? null : sampleAsset,
                            sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                            size: 100,
                            borderRadius: 12,
                            semanticLabel: name,
                          ),
                        ),
                      ),
                      if (off > 0)
                        Positioned(
                          top: 0,
                          left: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.emerald,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              '$off% OFF',
                              style: const TextStyle(
                                color: AppColors.bg,
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      if (widget.useSandbox)
                        Positioned(
                          top: -4,
                          right: -4,
                          child: IconButton(
                            tooltip: isFav
                                ? 'Remove from favorites'
                                : 'Add to favorites',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _toggleFavorite(id),
                            icon: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: AppColors.bg.withValues(alpha: 0.7),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                isFav
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 16,
                                color: isFav
                                    ? AppColors.coral
                                    : AppColors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      if (outOfStock)
                        Positioned.fill(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.bg.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppColors.coral.withValues(alpha: 0.6),
                                ),
                              ),
                              child: const Text(
                                'OUT OF STOCK',
                                style: TextStyle(
                                  color: AppColors.coral,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (brand.isNotEmpty)
                    Text(
                      brand.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textSubtle,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  Text(
                    name,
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
                  Row(
                    children: [
                      if (unit.isNotEmpty)
                        Expanded(
                          child: Text(
                            unit,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      if (lowStock)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            'Only $stock left',
                            style: const TextStyle(
                              color: AppColors.amber,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              formatPaise(pricePaise),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w900,
                                fontSize: 14,
                              ),
                            ),
                            if (mrpPaise > pricePaise)
                              Text(
                                formatPaise(mrpPaise),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textSubtle,
                                  fontSize: 10,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (outOfStock)
                        widget.useSandbox
                            ? InkWell(
                                onTap: () => _toggleRestockAlert(id, name),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 34,
                                  ),
                                  alignment: Alignment.center,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: hasAlert
                                        ? AppColors.emerald
                                              .withValues(alpha: 0.14)
                                        : AppColors.cardElevated,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: hasAlert
                                          ? AppColors.emerald
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: Text(
                                    hasAlert ? 'Alert set' : 'Notify me',
                                    style: TextStyle(
                                      color: hasAlert
                                          ? AppColors.emerald
                                          : AppColors.textPrimary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink()
                      else if (qty == 0)
                        InkWell(
                          onTap: () => _addProduct(id, data),
                          borderRadius: BorderRadius.circular(9),
                          child: Container(
                            constraints: const BoxConstraints(
                              minWidth: 54,
                              minHeight: 36,
                            ),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: AppColors.limeMuted,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: AppColors.lime),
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
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppColors.lime),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () => _cart.decrement(id),
                                borderRadius: const BorderRadius.horizontal(
                                  left: Radius.circular(9),
                                ),
                                child: const SizedBox(
                                  width: 28,
                                  height: 36,
                                  child: Icon(
                                    Icons.remove_rounded,
                                    size: 16,
                                    color: AppColors.lime,
                                  ),
                                ),
                              ),
                              Text(
                                '$qty',
                                style: const TextStyle(
                                  color: AppColors.lime,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 12,
                                ),
                              ),
                              InkWell(
                                onTap: () => _addProduct(id, data),
                                borderRadius: const BorderRadius.horizontal(
                                  right: Radius.circular(9),
                                ),
                                child: const SizedBox(
                                  width: 28,
                                  height: 36,
                                  child: Icon(
                                    Icons.add_rounded,
                                    size: 16,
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
          ),
        );
      },
    );
  }

  void _showProductDetail(String id, Map<String, dynamic> data) {
    final name = readString(data['name'], 'Product');
    final brand = readString(data['brand']);
    final unit = readString(data['unit']);
    final category = readString(data['category']);
    final description = readString(data['description']);
    final pricePaise = readInt(data['pricePaise']);
    final mrpPaise = readInt(data['mrpPaise']);
    final savingsPaise = mrpPaise > pricePaise ? mrpPaise - pricePaise : 0;
    final off = discountPercent(pricePaise, mrpPaise);
    final hasStock = data.containsKey('availableStock');
    final stock = hasStock ? readInt(data['availableStock']) : 99;
    final outOfStock = hasStock && stock <= 0;
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (context, scrollController) => ListenableBuilder(
          listenable: _cart,
          builder: (context, _) {
            final qty = _cart.quantityOf(id);
            final isFav = _favoriteIds.contains(id);
            final hasAlert = _alertIds.contains(id);
            return SafeArea(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Stack(
                    children: [
                      Center(
                        child: ProductImage(
                          path: imagePath.isEmpty ? null : imagePath,
                          sampleAsset:
                              sampleAsset.isEmpty ? null : sampleAsset,
                          sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                          size: 180,
                          borderRadius: 18,
                          semanticLabel: name,
                        ),
                      ),
                      if (widget.useSandbox)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: IconButton.filledTonal(
                            onPressed: () => _toggleFavorite(id),
                            icon: Icon(
                              isFav
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              color: isFav
                                  ? AppColors.coral
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (category.isNotEmpty)
                        StatusPill(
                          label: category,
                          color: AppColors.blue,
                          icon: categoryIcon(category),
                        ),
                      if (off > 0)
                        StatusPill(
                          label: '$off% OFF',
                          color: AppColors.emerald,
                        ),
                      if (outOfStock)
                        const StatusPill(
                          label: 'Out of stock',
                          color: AppColors.coral,
                        )
                      else if (stock <= 5)
                        StatusPill(
                          label: 'Only $stock left',
                          color: AppColors.amber,
                        )
                      else
                        const StatusPill(
                          label: 'In stock',
                          color: AppColors.emerald,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (brand.isNotEmpty)
                    Text(
                      brand.toUpperCase(),
                      style: const TextStyle(
                        color: AppColors.lime,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  Text(
                    name,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (unit.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      unit,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatPaise(pricePaise),
                        style: const TextStyle(
                          color: AppColors.lime,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (mrpPaise > pricePaise) ...[
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            formatPaise(mrpPaise),
                            style: const TextStyle(
                              color: AppColors.textSubtle,
                              fontSize: 14,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                      ],
                      if (savingsPaise > 0) ...[
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            'Save ${formatPaise(savingsPaise)}',
                            style: const TextStyle(
                              color: AppColors.emerald,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Inclusive of all applicable taxes',
                    style: TextStyle(color: AppColors.textSubtle, fontSize: 11),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Product details',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      description,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.swap_horiz_rounded,
                          color: AppColors.blue,
                          size: 18,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Choose your substitution preference (replace similar, refund, or call me) in your basket before checkout.',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (widget.useSandbox) _ProductReviewsSection(productId: id),
                  const SizedBox(height: 18),
                  if (outOfStock && widget.useSandbox)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _toggleRestockAlert(id, name),
                        icon: Icon(
                          hasAlert
                              ? Icons.notifications_active_rounded
                              : Icons.notifications_none_rounded,
                        ),
                        label: Text(
                          hasAlert ? 'Restock alert enabled' : 'Notify me',
                        ),
                      ),
                    )
                  else if (qty == 0)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: outOfStock
                            ? null
                            : () {
                                _addProduct(id, data);
                                Navigator.pop(sheetContext);
                              },
                        child: Text(
                          outOfStock ? 'Out of stock' : 'Add to basket',
                        ),
                      ),
                    )
                  else
                    Row(
                      children: [
                        Container(
                          height: 48,
                          decoration: BoxDecoration(
                            color: AppColors.limeMuted,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.lime),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                onPressed: () => _cart.decrement(id),
                                icon: const Icon(
                                  Icons.remove_rounded,
                                  color: AppColors.lime,
                                ),
                              ),
                              Text(
                                '$qty',
                                style: const TextStyle(
                                  color: AppColors.lime,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 16,
                                ),
                              ),
                              IconButton(
                                onPressed: () => _addProduct(id, data),
                                icon: const Icon(
                                  Icons.add_rounded,
                                  color: AppColors.lime,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            child: const Text('Done'),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _showBasket() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) => _BasketSheet(
        cart: _cart,
        useSandbox: widget.useSandbox,
        quickCoupons: _quickCoupons,
        busy: _busy,
        onCheckout: () {
          Navigator.pop(sheetContext);
          _checkout();
        },
      ),
    );
  }

  Future<void> _saveCloudPreview(DeliveryDetails details) async {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null || _busy) return;
    final items = _cart.toPreviewItems().map((item) {
      return <String, dynamic>{
        'name': readString(item['name'], 'Item'),
        'unit': readString(item['unit']),
        'price': readInt(item['pricePaise']) ~/ 100,
        'quantity': readInt(item['quantity'], 1),
      };
    }).toList();
    final total = items.fold<int>(
      0,
      (subtotal, item) =>
          subtotal + readInt(item['price']) * readInt(item['quantity'], 1),
    );
    final allowedPayment = details.payment == 'Razorpay'
        ? 'Razorpay'
        : 'Cash on delivery';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Review sample order'),
        content: Text(
          '₹$total · ${details.name}\n${details.address}\n\nThis saves an order preview. No payment or delivery is created.',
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
    if (confirmed != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('order_previews')
          .add(<String, dynamic>{
            'status': 'preview',
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'payment': allowedPayment,
            'items': items,
            'total': total,
            if (details.latitude != null) 'latitude': details.latitude,
            if (details.longitude != null) 'longitude': details.longitude,
            'createdAt': FieldValue.serverTimestamp(),
          });
      if (!mounted) return;
      _cart.clear();
      _triggerOpenOrders();
    } on FirebaseException {
      _showSnack('Could not save your order preview. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _billRow(
    String label,
    String value, {
    bool bold = false,
    Color? accent,
    String? subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: bold ? AppColors.textPrimary : AppColors.textMuted,
                    fontSize: bold ? 14 : 13,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              color:
                  accent ?? (bold ? AppColors.lime : AppColors.textPrimary),
              fontSize: bold ? 15 : 13,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _checkout() async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute<DeliveryDetails>(
        builder: (_) => DeliveryForm(
          pilotMode: widget.useSandbox,
          allowRazorpayTest: widget.useSandbox,
        ),
      ),
    );
    if (!mounted || details == null || _cart.count == 0) return;
    if (!widget.useSandbox) {
      await _saveCloudPreview(details);
      return;
    }

    final isRazorpay = details.payment == 'Razorpay test';
    final isDemoOnline = details.payment == 'Demo online payment';
    if (!isRazorpay && !isDemoOnline && details.payment != 'Cash on delivery') {
      _showSnack('Selected payment method is not configured yet.');
      return;
    }

    setState(() => _busy = true);
    bool paymentVerified = false;
    bool paymentReturned = false;
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      final couponCode = _cart.couponCode;
      final tipPaise = _cart.tipPaise;
      final substitutionPref = _cart.substitutionPref;
      final wireSubstitutionPref = substitutionPref == 'refund'
          ? 'refund_item'
          : substitutionPref;

      final result = await functions
          .httpsCallable('requestSandboxCartQuote')
          .call(<String, dynamic>{
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'instructions': details.instructions,
            if (details.latitude != null) 'latitude': details.latitude,
            if (details.longitude != null) 'longitude': details.longitude,
            'items': _cart.toQuoteItems(),
            if (couponCode != null && couponCode.isNotEmpty)
              'couponCode': couponCode,
            if (tipPaise > 0) 'tipPaise': tipPaise,
            'substitutionPref': wireSubstitutionPref,
          });
      if (!mounted) return;
      final quote = readMap(result.data);
      final breakdown = readMap(quote['breakdown']);
      final quoteId = readString(quote['quoteId']);
      final subtotalPaise = breakdown.containsKey('subtotalPaise')
          ? readInt(breakdown['subtotalPaise'])
          : quote.containsKey('subtotalPaise')
          ? readInt(quote['subtotalPaise'])
          : _cart.subtotalPaise;
      final mrpSavingsPaise = breakdown.containsKey('mrpSavingsPaise')
          ? readInt(breakdown['mrpSavingsPaise'])
          : quote.containsKey('mrpSavingsPaise')
          ? readInt(quote['mrpSavingsPaise'])
          : _cart.mrpSavingsPaise;
      final deliveryFeePaise = breakdown.containsKey('deliveryFeePaise')
          ? readInt(breakdown['deliveryFeePaise'])
          : quote.containsKey('deliveryFeePaise')
          ? readInt(quote['deliveryFeePaise'])
          : readInt(quote['feePaise']);
      final handlingFeePaise = breakdown.containsKey('handlingFeePaise')
          ? readInt(breakdown['handlingFeePaise'])
          : readInt(quote['handlingFeePaise']);
      final smallCartFeePaise = breakdown.containsKey('smallCartFeePaise')
          ? readInt(breakdown['smallCartFeePaise'])
          : readInt(quote['smallCartFeePaise']);
      final surgeFeePaise = breakdown.containsKey('surgeFeePaise')
          ? readInt(breakdown['surgeFeePaise'])
          : readInt(quote['surgeFeePaise']);
      final surgeReason = readString(
        breakdown['surgeReason'],
        readString(quote['surgeReason']),
      );
      final appliedCoupon = readString(
        breakdown['couponCode'],
        readString(quote['couponCode']),
      );
      final couponDiscountPaise = breakdown.containsKey('couponDiscountPaise')
          ? readInt(breakdown['couponDiscountPaise'])
          : readInt(quote['couponDiscountPaise']);
      final couponReason = readString(
        breakdown['couponReason'],
        readString(quote['couponReason']),
      );
      final quotedTipPaise = breakdown.containsKey('tipPaise')
          ? readInt(breakdown['tipPaise'])
          : quote.containsKey('tipPaise')
          ? readInt(quote['tipPaise'])
          : tipPaise;
      final totalPaise = breakdown.containsKey('totalPaise')
          ? readInt(breakdown['totalPaise'])
          : readInt(quote['totalPaise']);
      final etaMins = breakdown.containsKey('etaMinutes')
          ? readInt(breakdown['etaMinutes'])
          : readInt(quote['etaMinutes']);
      final distKm = breakdown.containsKey('distanceKm')
          ? readDouble(breakdown['distanceKm'])
          : readDouble(quote['distanceKm']);
      final serviceable = breakdown.containsKey('serviceable')
          ? readBool(breakdown['serviceable'], true)
          : readBool(quote['serviceable'], true);

      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Review bill & order'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (etaMins > 0) ...[
                  EtaBadge(
                    minutes: etaMins,
                    subtitle: distKm > 0
                        ? '${distKm.toStringAsFixed(1)} km'
                        : null,
                  ),
                  const SizedBox(height: 12),
                ],
                if (!serviceable)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.coral.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.coral.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Text(
                      'This address may be outside the store delivery radius.',
                      style: TextStyle(color: AppColors.coral, fontSize: 12),
                    ),
                  ),
                if (couponReason.isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.amber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.amber.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      'Coupon not applied: $couponReason',
                      style: const TextStyle(
                        color: AppColors.amber,
                        fontSize: 12,
                      ),
                    ),
                  ),
                _billRow('Subtotal', formatPaise(subtotalPaise)),
                if (mrpSavingsPaise > 0)
                  _billRow(
                    'MRP savings',
                    '-${formatPaise(mrpSavingsPaise)}',
                    accent: AppColors.emerald,
                  ),
                _billRow(
                  'Delivery fee',
                  deliveryFeePaise == 0
                      ? 'FREE'
                      : formatPaise(deliveryFeePaise),
                  accent: deliveryFeePaise == 0 ? AppColors.emerald : null,
                ),
                if (handlingFeePaise > 0)
                  _billRow('Handling fee', formatPaise(handlingFeePaise)),
                if (smallCartFeePaise > 0)
                  _billRow('Small cart fee', formatPaise(smallCartFeePaise)),
                if (surgeFeePaise > 0)
                  _billRow(
                    'Surge fee',
                    formatPaise(surgeFeePaise),
                    subtitle: surgeReason,
                  ),
                if (couponDiscountPaise > 0)
                  _billRow(
                    appliedCoupon.isEmpty
                        ? 'Coupon discount'
                        : 'Coupon ($appliedCoupon)',
                    '-${formatPaise(couponDiscountPaise)}',
                    accent: AppColors.emerald,
                  ),
                if (quotedTipPaise > 0)
                  _billRow('Rider tip', formatPaise(quotedTipPaise)),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Divider(color: AppColors.border),
                ),
                _billRow('Grand total', formatPaise(totalPaise), bold: true),
                const SizedBox(height: 4),
                const Text(
                  'Taxes included',
                  style: TextStyle(color: AppColors.textSubtle, fontSize: 11),
                ),
                const SizedBox(height: 12),
                Text(
                  'Deliver to ${details.name}\n${details.address}\nPayment: ${details.payment}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Test only: no real payment is collected and no delivery is dispatched.',
                  style: TextStyle(color: AppColors.textSubtle, fontSize: 11),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: quoteId.isEmpty
                  ? null
                  : () => Navigator.pop(dialog, true),
              child: const Text('Confirm test order'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;

      if (isRazorpay) {
        final created = await functions
            .httpsCallable('createRazorpayTestOrder')
            .call(<String, dynamic>{'quoteId': quoteId});
        final payment = await openRazorpayTestCheckout(readMap(created.data));
        paymentReturned = true;
        await functions.httpsCallable('verifyRazorpayTestPayment').call(
          <String, dynamic>{
            'quoteId': quoteId,
            'paymentId': readString(payment['paymentId']),
            'signature': readString(payment['signature']),
          },
        );
        paymentVerified = true;
      }

      await functions.httpsCallable('placeSandboxCartCodOrder').call(
        <String, dynamic>{
          'quoteId': quoteId,
          'paymentMethod': isRazorpay
              ? 'razorpay_test'
              : isDemoOnline
              ? 'demo_online'
              : 'cash_on_delivery',
          if (tipPaise > 0) 'tipPaise': tipPaise,
          'substitutionPref': wireSubstitutionPref,
        },
      );
      if (!mounted) return;
      _cart.clear();
      _triggerOpenOrders();
      _showSnack(
        'Test order placed. No real payment or delivery was created.',
      );
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        _showSnack(
          paymentVerified || paymentReturned
              ? 'A test payment may have been received, but the order could not be completed. Check the Razorpay test dashboard before retrying.'
              : e.message ?? 'Could not complete checkout. Please try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        _showSnack(
          paymentVerified || paymentReturned
              ? 'A test payment may have been received, but the order could not be completed. Check the Razorpay test dashboard before retrying.'
              : isRazorpay
              ? 'Razorpay test checkout could not be completed. Check configuration and try again.'
              : 'Could not place your order. Please check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildFloatingCartBar() {
    return ListenableBuilder(
      listenable: _cart,
      builder: (context, _) {
        final count = _cart.count;
        if (count <= 0) return const SizedBox.shrink();
        final subtotal = _cart.subtotalPaise;
        final savings = _cart.mrpSavingsPaise;
        final threshold = _cart.freeDeliveryThresholdPaise;
        final gap = _cart.freeDeliveryGapPaise;
        final progress = threshold > 0
            ? (subtotal / threshold).clamp(0.0, 1.0)
            : 1.0;

        return Container(
          margin: const EdgeInsets.fromLTRB(0, 6, 0, 10),
          decoration: BoxDecoration(
            color: AppColors.cardElevated,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppColors.lime.withValues(alpha: 0.45),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (threshold > 0)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  color: gap == 0
                      ? AppColors.emerald.withValues(alpha: 0.14)
                      : AppColors.surface,
                  child: Row(
                    children: [
                      Icon(
                        gap == 0
                            ? Icons.check_circle_rounded
                            : Icons.local_shipping_outlined,
                        size: 14,
                        color: gap == 0 ? AppColors.emerald : AppColors.lime,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          gap == 0
                              ? 'FREE delivery unlocked'
                              : 'Add ${formatPaise(gap)} more for free delivery',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: gap == 0
                                ? AppColors.emerald
                                : AppColors.textMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (threshold > 0)
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 2.5,
                  color: gap == 0 ? AppColors.emerald : AppColors.lime,
                  backgroundColor: AppColors.border,
                ),
              Material(
                color: AppColors.lime,
                child: InkWell(
                  onTap: _busy ? null : _showBasket,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '$count ${count == 1 ? 'item' : 'items'} · ${formatPaise(subtotal)}',
                                style: const TextStyle(
                                  color: AppColors.bg,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                ),
                              ),
                              if (savings > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.bg.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Save ${formatPaise(savings)}',
                                    style: const TextStyle(
                                      color: AppColors.bg,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _busy ? 'Preparing…' : 'View basket →',
                          style: const TextStyle(
                            color: AppColors.bg,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_uid == null) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: EmptyStateCard(
          icon: Icons.storefront_outlined,
          title: 'Sign in to browse FlashDrop',
          subtitle: 'Sign in to shop live local products, deals, and fast delivery.',
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildStoreAndEtaHeader(),
          if (_bannerMessage.isNotEmpty || _surgeReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _surgeFeePaise > 0
                    ? AppColors.amber.withValues(alpha: 0.12)
                    : AppColors.limeMuted,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _surgeFeePaise > 0
                      ? AppColors.amber.withValues(alpha: 0.4)
                      : AppColors.lime.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _surgeFeePaise > 0
                        ? Icons.trending_up_rounded
                        : Icons.campaign_outlined,
                    size: 16,
                    color: _surgeFeePaise > 0
                        ? AppColors.amber
                        : AppColors.lime,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _surgeFeePaise > 0 && _surgeReason.isNotEmpty
                          ? '$_surgeReason (+${formatPaise(_surgeFeePaise)} surge)'
                          : _bannerMessage,
                      style: TextStyle(
                        color: _surgeFeePaise > 0
                            ? AppColors.amber
                            : AppColors.lime,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'Search milk, snacks, fruits…',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_query.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  IconButton(
                    tooltip: 'Voice search',
                    onPressed: _listening ? null : _voiceSearch,
                    icon: Icon(
                      _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                      color: _listening ? AppColors.lime : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _triggerOpenGroups,
                  icon: const Icon(Icons.groups_rounded, size: 18),
                  label: const Text('Group deals'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.cardElevated,
                    foregroundColor: AppColors.textPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: widget.useSandbox
                    ? _openAssistant
                    : () => _showSnack(
                        'Flash AI is available in the local demo.',
                      ),
                icon: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: AppColors.lime,
                ),
                label: const Text('Flash AI'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.limeMuted,
                  foregroundColor: AppColors.lime,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: StreamBuilder<List<({String id, Map<String, dynamic> data})>>(
              stream: _productsStream,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return ErrorStateCard(
                    message:
                        'Could not load products. Check your connection and try again.',
                    onRetry: _retryProducts,
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final allDocs = snapshot.data!;
                final categories = _deriveCategories(allDocs);
                final activeCategory = categories.contains(_selectedCategory)
                    ? _selectedCategory
                    : 'All';
                final docs = allDocs.where((doc) {
                  final cat = readString(doc.data['category']);
                  final name = readString(doc.data['name']);
                  final brand = readString(doc.data['brand']);
                  final catMatch = activeCategory == 'All' || cat == activeCategory;
                  final queryMatch = _query.isEmpty ||
                      '$name $cat $brand'.toLowerCase().contains(_query);
                  return catMatch && queryMatch;
                }).toList();

                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildCategoryRail(categories),
                          const SizedBox(height: 14),
                          if (_query.isEmpty && activeCategory == 'All') ...[
                            _PromoCarousel(
                              products: allDocs,
                              onExploreGroups: _triggerOpenGroups,
                            ),
                            const SizedBox(height: 18),
                            if (widget.useSandbox && _groupUrgencyStream != null)
                              _GroupUrgencyStrip(
                                stream: _groupUrgencyStream!,
                                onOpenGroups: _triggerOpenGroups,
                              ),
                            _buildBuyAgainRail(allDocs),
                          ],
                          SectionHeader(
                            title: activeCategory == 'All'
                                ? 'Shop all products'
                                : activeCategory,
                            trailing: '${docs.length} items',
                          ),
                          const SizedBox(height: 10),
                        ],
                      ),
                    ),
                    if (docs.isEmpty)
                      SliverToBoxAdapter(
                        child: EmptyStateCard(
                          icon: Icons.search_off_rounded,
                          title: 'No matching products',
                          subtitle:
                              'Try clearing your search or choosing another category.',
                          action: OutlinedButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _query = '';
                                _selectedCategory = 'All';
                              });
                            },
                            child: const Text('Reset filters'),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.only(bottom: 16),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final crossWidth = constraints.crossAxisExtent;
                            final columns = (crossWidth / 172).floor().clamp(2, 5);
                            final textScale = MediaQuery.textScalerOf(context)
                                .scale(1.0)
                                .clamp(1.0, 1.6);
                            final cardExtent = 148 + (116 * textScale);
                            return SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: 10,
                                    mainAxisSpacing: 10,
                                    mainAxisExtent: cardExtent,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) =>
                                    _buildProductCard(docs[index]),
                                childCount: docs.length,
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          _buildFloatingCartBar(),
        ],
      ),
    );
  }
}

/// Isolated hero carousel so its 4s auto-advance timer never rebuilds the grid.
class _PromoCarousel extends StatefulWidget {
  const _PromoCarousel({
    required this.products,
    required this.onExploreGroups,
  });

  final List<({String id, Map<String, dynamic> data})> products;
  final VoidCallback onExploreGroups;

  @override
  State<_PromoCarousel> createState() => _PromoCarouselState();
}

class _PromoCarouselState extends State<_PromoCarousel> {
  static const List<List<Color>> _gradients = <List<Color>>[
    <Color>[Color(0xff354a2c), Color(0xff14251c), Color(0xff1b1d18)],
    <Color>[Color(0xff5b4a2a), Color(0xff2c2018), Color(0xff191c16)],
    <Color>[Color(0xff2d4540), Color(0xff162924), Color(0xff1a1d19)],
  ];

  static const List<String> _headlines = <String>[
    'A little more\ntogether.',
    'Fresh picks,\nminutes away.',
    'Group drops,\nbigger savings.',
  ];

  Timer? _timer;
  int _page = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _paused) return;
      setState(() => _page = (_page + 1) % 3);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inStock = widget.products
        .where((doc) => readInt(doc.data['availableStock'], 1) > 0)
        .toList();
    if (inStock.isEmpty) return const SizedBox.shrink();
    final highlights = inStock
        .where((doc) => readString(doc.data['sampleAsset']).isNotEmpty)
        .toList();
    final available = highlights.isNotEmpty ? highlights : inStock;
    final data = available[_page % available.length].data;
    final name = readString(data['name'], 'Fresh pick');
    final pricePaise = readInt(data['pricePaise']);
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 550),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: child,
      ),
      child: Container(
        key: ValueKey<int>(_page),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: _gradients[_page],
          ),
          border: Border.all(
            color: AppColors.lime.withValues(alpha: 0.3),
          ),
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
                          color: AppColors.lime,
                          letterSpacing: 1.4,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _headlines[_page],
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 24,
                          height: 1.04,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Local favourites & shared savings.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  children: [
                    ProductImage(
                      path: imagePath.isEmpty ? null : imagePath,
                      sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
                      sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                      size: 92,
                      borderRadius: 16,
                      semanticLabel: name,
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 96,
                      child: Text(
                        name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      formatPaise(pricePaise),
                      style: const TextStyle(
                        color: AppColors.lime,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton(
                  onPressed: widget.onExploreGroups,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.lime,
                    foregroundColor: AppColors.bg,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  child: const Text('Explore group deals →'),
                ),
                const Spacer(),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: _page == i ? 14 : 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: _page == i ? AppColors.lime : Colors.white30,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: _paused ? 'Resume banner' : 'Pause banner',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _paused = !_paused),
                      icon: Icon(
                        _paused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                        size: 18,
                        color: Colors.white70,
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
  }
}

class _GroupUrgencyStrip extends StatefulWidget {
  const _GroupUrgencyStrip({
    required this.stream,
    required this.onOpenGroups,
  });

  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final VoidCallback onOpenGroups;

  @override
  State<_GroupUrgencyStrip> createState() => _GroupUrgencyStripState();
}

class _GroupUrgencyStripState extends State<_GroupUrgencyStrip> {
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: widget.stream,
      builder: (context, snapshot) {
        if (snapshot.hasError || !snapshot.hasData) {
          return const SizedBox.shrink();
        }
        final offers = snapshot.data!.docs.where((doc) {
          final deadline = readTimestamp(readMap(doc.data())['deadline']);
          return deadline == null || deadline.isAfter(_now);
        }).toList();
        if (offers.isEmpty) return const SizedBox.shrink();

        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Live group deals',
                trailing: 'See all →',
                onTrailingTap: widget.onOpenGroups,
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 152,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: offers.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final data = readMap(offers[index].data());
                    final name = readString(data['productName'], 'Group deal');
                    final groupPrice = readInt(data['groupPricePaise']);
                    final regPrice = readInt(data['regularPricePaise']);
                    final off = discountPercent(groupPrice, regPrice);
                    final target = readInt(data['target']);
                    final count = readInt(data['count']);
                    final progress = target > 0
                        ? (count / target).clamp(0.0, 1.0)
                        : 0.0;
                    final deadline = readTimestamp(data['deadline']);
                    final timeLeft = formatDurationLeft(deadline, _now);
                    final imagePath = readString(data['imagePath']);
                    final sampleAsset = readString(data['sampleAsset']);
                    final sampleIcon = readString(data['sampleIcon']);

                    return InkWell(
                      onTap: widget.onOpenGroups,
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 242,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppColors.lime.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ProductImage(
                                  path: imagePath.isEmpty ? null : imagePath,
                                  sampleAsset:
                                      sampleAsset.isEmpty ? null : sampleAsset,
                                  sampleIcon:
                                      sampleIcon.isEmpty ? null : sampleIcon,
                                  size: 52,
                                  borderRadius: 10,
                                  semanticLabel: name,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (off > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.emerald,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            '$off% OFF',
                                            style: const TextStyle(
                                              color: AppColors.bg,
                                              fontSize: 9,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                      const SizedBox(height: 3),
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.textPrimary,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          Text(
                                            formatPaise(groupPrice),
                                            style: const TextStyle(
                                              color: AppColors.lime,
                                              fontWeight: FontWeight.w900,
                                              fontSize: 13,
                                            ),
                                          ),
                                          if (regPrice > groupPrice) ...[
                                            const SizedBox(width: 5),
                                            Text(
                                              formatPaise(regPrice),
                                              style: const TextStyle(
                                                color: AppColors.textSubtle,
                                                fontSize: 11,
                                                decoration:
                                                    TextDecoration.lineThrough,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Text(
                                  target > 0
                                      ? '$count/$target joined'
                                      : '$count joined',
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const Spacer(),
                                if (timeLeft.isNotEmpty)
                                  Text(
                                    timeLeft,
                                    style: const TextStyle(
                                      color: AppColors.amber,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 5,
                                color: AppColors.lime,
                                backgroundColor: AppColors.cardElevated,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              height: 30,
                              child: FilledButton(
                                onPressed: widget.onOpenGroups,
                                style: FilledButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  textStyle: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                child: const Text('Join deal'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProductReviewsSection extends StatefulWidget {
  const _ProductReviewsSection({required this.productId});

  final String productId;

  @override
  State<_ProductReviewsSection> createState() => _ProductReviewsSectionState();
}

class _ProductReviewsSectionState extends State<_ProductReviewsSection> {
  late Stream<QuerySnapshot<Map<String, dynamic>>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = _query();
  }

  @override
  void didUpdateWidget(covariant _ProductReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.productId != widget.productId) {
      _stream = _query();
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _query() {
    // Matches composite index (productId ASC, createdAt DESC) in firestore.indexes.json.
    return FirebaseFirestore.instance
        .collection('reviews')
        .where('productId', isEqualTo: widget.productId)
        .orderBy('createdAt', descending: true)
        .limit(10)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text(
            'Verified reviews are temporarily unavailable.',
            style: TextStyle(color: AppColors.textSubtle, fontSize: 12),
          );
        }
        if (!snapshot.hasData) {
          return const LinearProgressIndicator(
            color: AppColors.lime,
            backgroundColor: AppColors.cardElevated,
          );
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.rate_review_outlined,
                  color: AppColors.textSubtle,
                  size: 18,
                ),
                SizedBox(width: 8),
                Text(
                  'No verified reviews yet',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }

        final avg = docs.fold<double>(0, (acc, d) {
              final m = readMap(d.data());
              final rating = m.containsKey('productRating')
                  ? readDouble(m['productRating'])
                  : readDouble(m['rating']);
              return acc + rating;
            }) /
            docs.length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Verified reviews',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                StatusPill(
                  label: '${avg.toStringAsFixed(1)} ★ (${docs.length})',
                  color: AppColors.amber,
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final doc in docs)
              Builder(
                builder: (_) {
                  final m = readMap(doc.data());
                  final rating = m.containsKey('productRating')
                      ? readInt(m['productRating'], 5).clamp(1, 5)
                      : readInt(m['rating'], 5).clamp(1, 5);
                  final comment = readString(m['comment']);
                  final author = readString(
                    m['authorLabel'],
                    readString(m['reviewerName'], 'Verified shopper'),
                  );
                  final date = formatShortDateTime(
                    readTimestamp(m['createdAt']),
                  );
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '${'★' * rating}${'☆' * (5 - rating)}',
                              style: const TextStyle(
                                color: AppColors.amber,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                author,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (date.isNotEmpty)
                              Text(
                                date,
                                style: const TextStyle(
                                  color: AppColors.textSubtle,
                                  fontSize: 11,
                                ),
                              ),
                          ],
                        ),
                        if (comment.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            comment,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}

class _BasketSheet extends StatefulWidget {
  const _BasketSheet({
    required this.cart,
    required this.useSandbox,
    required this.quickCoupons,
    required this.busy,
    required this.onCheckout,
  });

  final CartController cart;
  final bool useSandbox;
  final List<String> quickCoupons;
  final bool busy;
  final VoidCallback onCheckout;

  @override
  State<_BasketSheet> createState() => _BasketSheetState();
}

class _BasketSheetState extends State<_BasketSheet> {
  late final TextEditingController _couponController;

  static const List<(String, String)> _subOptions = <(String, String)>[
    ('replace_similar', 'Replace similar'),
    ('refund', 'Refund'),
    ('call_me', 'Call me'),
  ];

  static const List<int> _tipOptionsPaise = <int>[0, 1000, 2000, 3000];

  @override
  void initState() {
    super.initState();
    _couponController = TextEditingController(
      text: widget.cart.couponCode ?? '',
    );
  }

  @override
  void dispose() {
    _couponController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.cart,
      builder: (context, _) {
        final items = widget.cart.items.values.toList();
        final subtotal = widget.cart.subtotalPaise;
        final mrpSavings = widget.cart.mrpSavingsPaise;
        final threshold = widget.cart.freeDeliveryThresholdPaise;
        final gap = widget.cart.freeDeliveryGapPaise;
        final progress = threshold > 0
            ? (subtotal / threshold).clamp(0.0, 1.0)
            : 1.0;
        final activeCoupon = widget.cart.couponCode;

        return SafeArea(
          child: SingleChildScrollView(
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
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Your basket',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if (items.isNotEmpty)
                      TextButton(
                        onPressed: widget.cart.clear,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.coral,
                        ),
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                const Text(
                  'Prices and stock are re-verified at checkout.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'Your basket is empty.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  )
                else ...[
                  if (threshold > 0) ...[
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
                                ? 'FREE delivery unlocked!'
                                : 'Add ${formatPaise(gap)} more for free delivery',
                            style: TextStyle(
                              color: gap == 0
                                  ? AppColors.emerald
                                  : AppColors.lime,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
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
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          ProductImage(
                            path: item.imagePath,
                            sampleAsset: item.sampleAsset,
                            sampleIcon: item.sampleIcon,
                            size: 48,
                            borderRadius: 10,
                            semanticLabel: item.name,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Text(
                                      '${formatPaise(item.lineTotalPaise)}${item.unit.isEmpty ? '' : ' · ${item.unit}'}',
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                    if (item.lineMrpPaise >
                                        item.lineTotalPaise) ...[
                                      const SizedBox(width: 6),
                                      Text(
                                        formatPaise(item.lineMrpPaise),
                                        style: const TextStyle(
                                          color: AppColors.textSubtle,
                                          fontSize: 11,
                                          decoration:
                                              TextDecoration.lineThrough,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Container(
                            height: 36,
                            decoration: BoxDecoration(
                              color: AppColors.limeMuted,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.lime),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  onTap: () =>
                                      widget.cart.decrement(item.productId),
                                  child: const SizedBox(
                                    width: 30,
                                    height: 36,
                                    child: Icon(
                                      Icons.remove_rounded,
                                      size: 16,
                                      color: AppColors.lime,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${item.quantity}',
                                  style: const TextStyle(
                                    color: AppColors.lime,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13,
                                  ),
                                ),
                                InkWell(
                                  onTap: () =>
                                      widget.cart.increment(item.productId),
                                  child: const SizedBox(
                                    width: 30,
                                    height: 36,
                                    child: Icon(
                                      Icons.add_rounded,
                                      size: 16,
                                      color: AppColors.lime,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (widget.useSandbox) ...[
                    const SizedBox(height: 14),
                    const Divider(color: AppColors.border),
                    const SizedBox(height: 12),
                    const Text(
                      'If an item is unavailable',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _subOptions.map((opt) {
                        final selected = widget.cart.substitutionPref == opt.$1;
                        return ChoiceChip(
                          label: Text(opt.$2),
                          selected: selected,
                          onSelected: (_) =>
                              widget.cart.setSubstitutionPref(opt.$1),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Apply coupon',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _couponController,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              hintText: 'Enter code',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (activeCoupon != null)
                          OutlinedButton(
                            onPressed: () {
                              _couponController.clear();
                              widget.cart.setCouponCode(null);
                            },
                            child: const Text('Remove'),
                          )
                        else
                          FilledButton(
                            onPressed: () {
                              widget.cart.setCouponCode(_couponController.text);
                              FocusScope.of(context).unfocus();
                            },
                            child: const Text('Apply'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: widget.quickCoupons.map((code) {
                        final selected = activeCoupon == code;
                        return ActionChip(
                          avatar: Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.local_offer_outlined,
                            size: 14,
                            color: selected
                                ? AppColors.emerald
                                : AppColors.lime,
                          ),
                          label: Text(code),
                          onPressed: () {
                            if (selected) {
                              _couponController.clear();
                              widget.cart.setCouponCode(null);
                            } else {
                              _couponController.text = code;
                              widget.cart.setCouponCode(code);
                            }
                          },
                        );
                      }).toList(),
                    ),
                    if (activeCoupon != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Coupon "$activeCoupon" will be validated when quoting.',
                        style: const TextStyle(
                          color: AppColors.emerald,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Text(
                      'Tip your delivery partner',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _tipOptionsPaise.map((tip) {
                        final selected = widget.cart.tipPaise == tip;
                        return ChoiceChip(
                          label: Text(tip == 0 ? '₹0' : formatPaise(tip)),
                          selected: selected,
                          onSelected: (_) => widget.cart.setTipPaise(tip),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Divider(color: AppColors.border),
                  const SizedBox(height: 10),
                  if (mrpSavings > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          const Text(
                            'MRP savings',
                            style: TextStyle(
                              color: AppColors.emerald,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '-${formatPaise(mrpSavings)}',
                            style: const TextStyle(
                              color: AppColors.emerald,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      const Text(
                        'Estimated subtotal',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formatPaise(
                          subtotal + (widget.useSandbox ? widget.cart.tipPaise : 0),
                        ),
                        style: const TextStyle(
                          color: AppColors.lime,
                          fontWeight: FontWeight.w900,
                          fontSize: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: widget.busy ? null : widget.onCheckout,
                      child: const Text('Enter delivery details'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
