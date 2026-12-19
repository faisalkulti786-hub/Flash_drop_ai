import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app_state.dart';
import 'app_theme.dart';
import 'product_image.dart';
import 'role_dashboard_router.dart';

FirebaseFunctions get _functions =>
    FirebaseFunctions.instanceFor(region: 'us-central1');

int? _parseRupeesToPaise(String input, {bool allowZero = false}) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return allowZero ? 0 : null;
  if (!RegExp(r'^\d{1,6}(\.\d{1,2})?$').hasMatch(trimmed)) return null;
  final parsed = double.tryParse(trimmed);
  if (parsed == null || !parsed.isFinite) return null;
  final paise = (parsed * 100).round();
  if (paise < 0 || (!allowZero && paise == 0)) return null;
  return paise;
}

String _paiseToRupeeInput(int paise) {
  if (paise <= 0) return '0';
  final whole = paise ~/ 100;
  final rem = paise % 100;
  if (rem == 0) return '$whole';
  return (paise / 100).toStringAsFixed(2);
}

int _effectiveLowStockThreshold(Map<String, dynamic> data) {
  final threshold = readInt(data['lowStockThreshold'], 5);
  return threshold > 0 ? threshold : 5;
}

const Set<String> _openOrderStatuses = <String>{
  'pending_merchant',
  'accepted',
  'picking',
  'ready_for_pickup',
  'rider_assigned',
  'picked_up',
  'out_for_delivery',
};

const Set<String> _preparingStatuses = <String>{'accepted', 'picking'};

const Set<String> _readyStatuses = <String>{
  'ready_for_pickup',
  'rider_assigned',
  'picked_up',
  'out_for_delivery',
};

class MerchantStudio extends StatelessWidget {
  const MerchantStudio({super.key, this.embedded = false});

  final bool embedded;

  Widget _wrapBody(BuildContext context, {required Widget child, String? title}) {
    if (embedded) return child;
    return Scaffold(
      appBar: AppBar(title: Text(title ?? 'Merchant Studio')),
      body: child,
    );
  }

  void _returnToShop(BuildContext context) {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _wrapBody(
        context,
        child: RoleAccessDeniedView(
          role: AppRole.merchant,
          message: 'Sign in with an approved merchant account to manage your store.',
          onReturnToShop: () => _returnToShop(context),
        ),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('merchant_accounts')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _wrapBody(
            context,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ErrorStateCard(
                message: 'Could not verify merchant access. Check your connection.',
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return _wrapBody(
            context,
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final doc = snapshot.data!;
        final merchantData = readMap(doc.data());
        final status = doc.exists ? readString(merchantData['status']) : '';
        if (!doc.exists || status != 'approved') {
          return _wrapBody(
            context,
            child: RoleAccessDeniedView(
              role: AppRole.merchant,
              status: status.isEmpty ? null : status,
              onReturnToShop: () => _returnToShop(context),
            ),
          );
        }
        return _MerchantWorkspace(
          uid: user.uid,
          merchantData: merchantData,
          embedded: embedded,
        );
      },
    );
  }
}

class _MerchantWorkspace extends StatefulWidget {
  const _MerchantWorkspace({
    required this.uid,
    required this.merchantData,
    required this.embedded,
  });

  final String uid;
  final Map<String, dynamic> merchantData;
  final bool embedded;

  @override
  State<_MerchantWorkspace> createState() => _MerchantWorkspaceState();
}

class _MerchantWorkspaceState extends State<_MerchantWorkspace> {
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _ordersSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _productsSub;

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _orders =
      <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _products =
      <QueryDocumentSnapshot<Map<String, dynamic>>>[];

  bool _ordersLoading = true;
  bool _productsLoading = true;
  String? _ordersError;
  String? _productsError;
  String _orderFilter = 'New';
  String _catalogFilter = 'All';

  @override
  void initState() {
    super.initState();
    _subscribeStreams();
  }

  @override
  void didUpdateWidget(covariant _MerchantWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) {
      _cancelSubscriptions();
      setState(() {
        _orders = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        _products = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        _ordersLoading = true;
        _productsLoading = true;
        _ordersError = null;
        _productsError = null;
      });
      _subscribeStreams();
    }
  }

  void _subscribeStreams() {
    final db = FirebaseFirestore.instance;
    _ordersSub = db
        .collection('orders')
        .where('merchantId', isEqualTo: widget.uid)
        .orderBy('createdAt', descending: true)
        .limit(60)
        .snapshots()
        .listen(
          (snap) {
            if (!mounted) return;
            setState(() {
              _orders = snap.docs;
              _ordersLoading = false;
              _ordersError = null;
            });
          },
          onError: (Object _) {
            if (!mounted) return;
            setState(() {
              _ordersLoading = false;
              _ordersError = 'Could not load incoming orders.';
            });
          },
        );

    _productsSub = db
        .collection('products')
        .where('merchantId', isEqualTo: widget.uid)
        .snapshots()
        .listen(
          (snap) {
            if (!mounted) return;
            final sorted = List<QueryDocumentSnapshot<Map<String, dynamic>>>.from(
              snap.docs,
            )..sort((a, b) {
              final nameA = readString(a.data()['name']).toLowerCase();
              final nameB = readString(b.data()['name']).toLowerCase();
              return nameA.compareTo(nameB);
            });
            setState(() {
              _products = sorted;
              _productsLoading = false;
              _productsError = null;
            });
          },
          onError: (Object _) {
            if (!mounted) return;
            setState(() {
              _productsLoading = false;
              _productsError = 'Could not load your catalog.';
            });
          },
        );
  }

  void _cancelSubscriptions() {
    _ordersSub?.cancel();
    _productsSub?.cancel();
    _ordersSub = null;
    _productsSub = null;
  }

  void _retryStreams() {
    _cancelSubscriptions();
    setState(() {
      _ordersLoading = true;
      _productsLoading = true;
      _ordersError = null;
      _productsError = null;
    });
    _subscribeStreams();
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    super.dispose();
  }

  Future<void> _openStoreSettings() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _StoreSettingsSheet(initialData: widget.merchantData),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Store settings updated.')),
      );
    }
  }

  Future<void> _openProductDialog([
    QueryDocumentSnapshot<Map<String, dynamic>>? product,
  ]) async {
    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ProductEditorDialog(product: product),
    );
    if (payload == null || !mounted) return;
    try {
      await _functions.httpsCallable('saveMerchantProduct').call(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            product == null ? 'Product added.' : 'Product updated.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not save product.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save product.')),
      );
    }
  }

  Future<void> _openOfferDialog(
    QueryDocumentSnapshot<Map<String, dynamic>> product,
  ) async {
    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CreateOfferDialog(product: product),
    );
    if (payload == null || !mounted) return;
    try {
      await _functions.httpsCallable('createGroupOffer').call(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Group offer created.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not create group offer.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not create group offer.')),
      );
    }
  }

  Future<void> _uploadImage(
    QueryDocumentSnapshot<Map<String, dynamic>> product,
  ) async {
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final type = file.mimeType ?? '';
      final extension = const <String, String>{
        'image/jpeg': 'jpg',
        'image/png': 'png',
        'image/webp': 'webp',
      }[type];
      final length = await file.length();
      if (extension == null || length < 1 || length > 5 * 1024 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Choose a JPEG, PNG or WebP image under 5 MB.'),
          ),
        );
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final id = FirebaseFirestore.instance.collection('_ids').doc().id;
      final path = 'merchant_images/${widget.uid}/$id.$extension';
      await FirebaseStorage.instance
          .ref(path)
          .putData(bytes, SettableMetadata(contentType: type));
      await _functions.httpsCallable('setSandboxProductImage').call({
        'productId': product.id,
        'imagePath': path,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Product image saved.')),
      );
    } on FirebaseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not upload the image.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not choose or upload that image.')),
      );
    }
  }

  int get _revenuePaise {
    var total = 0;
    for (final doc in _orders) {
      final data = doc.data();
      final status = readString(data['status']);
      if (status != 'cancelled' && status != 'rejected') {
        total += readInt(data['totalPaise']);
      }
    }
    return total;
  }

  int get _openOrdersCount {
    var count = 0;
    for (final doc in _orders) {
      if (_openOrderStatuses.contains(readString(doc.data()['status']))) {
        count++;
      }
    }
    return count;
  }

  int get _lowStockCount {
    var count = 0;
    for (final doc in _products) {
      final data = doc.data();
      final stock = readInt(data['availableStock']);
      if (stock <= _effectiveLowStockThreshold(data)) count++;
    }
    return count;
  }

  int get _activeProductsCount {
    var count = 0;
    for (final doc in _products) {
      if (readString(doc.data()['status']) == 'active') count++;
    }
    return count;
  }

  Widget _buildKpiStrip() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Row(
        children: [
          SizedBox(
            width: 152,
            child: KpiTile(
              label: 'Revenue',
              value: _ordersLoading ? '…' : formatPaise(_revenuePaise),
              icon: Icons.payments_outlined,
              accent: AppColors.lime,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 140,
            child: KpiTile(
              label: 'Open orders',
              value: _ordersLoading ? '…' : '$_openOrdersCount',
              icon: Icons.receipt_long_outlined,
              accent: AppColors.amber,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 142,
            child: KpiTile(
              label: 'Low stock',
              value: _productsLoading ? '…' : '$_lowStockCount',
              icon: Icons.warning_amber_rounded,
              accent: _lowStockCount > 0 ? AppColors.coral : AppColors.emerald,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 144,
            child: KpiTile(
              label: 'Active SKUs',
              value: _productsLoading ? '…' : '$_activeProductsCount',
              icon: Icons.inventory_2_outlined,
              accent: AppColors.blue,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderRow(String storeName, bool isOpen) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  storeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                StatusPill(
                  label: isOpen ? 'Open' : 'Paused',
                  color: isOpen ? AppColors.emerald : AppColors.amber,
                  icon: isOpen
                      ? Icons.storefront_outlined
                      : Icons.pause_circle_outline,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Store settings',
            onPressed: _openStoreSettings,
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _retryStreams,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildOrdersTab() {
    if (_ordersError != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ErrorStateCard(message: _ordersError!, onRetry: _retryStreams),
      );
    }
    if (_ordersLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    int countFor(String filter) {
      switch (filter) {
        case 'New':
          return _orders
              .where((d) => readString(d.data()['status']) == 'pending_merchant')
              .length;
        case 'Preparing':
          return _orders
              .where((d) => _preparingStatuses.contains(readString(d.data()['status'])))
              .length;
        case 'Ready':
          return _orders
              .where((d) => _readyStatuses.contains(readString(d.data()['status'])))
              .length;
        default:
          return _orders.length;
      }
    }

    final filtered = _orders.where((doc) {
      final status = readString(doc.data()['status']);
      switch (_orderFilter) {
        case 'New':
          return status == 'pending_merchant';
        case 'Preparing':
          return _preparingStatuses.contains(status);
        case 'Ready':
          return _readyStatuses.contains(status);
        default:
          return true;
      }
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['New', 'Preparing', 'Ready', 'All'].map((filter) {
              final selected = _orderFilter == filter;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('$filter (${countFor(filter)})'),
                  selected: selected,
                  onSelected: (_) => setState(() => _orderFilter = filter),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          EmptyStateCard(
            icon: Icons.receipt_long_outlined,
            title: 'No $_orderFilter orders',
            subtitle: 'Incoming orders matching this filter will appear live here.',
          )
        else
          for (final doc in filtered) _MerchantOrderCard(order: doc),
      ],
    );
  }

  Widget _buildCatalogTab() {
    if (_productsError != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ErrorStateCard(message: _productsError!, onRetry: _retryStreams),
      );
    }
    if (_productsLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final filtered = _products.where((doc) {
      final data = doc.data();
      if (_catalogFilter == 'Low stock') {
        return readInt(data['availableStock']) <=
            _effectiveLowStockThreshold(data);
      }
      if (_catalogFilter == 'Paused') {
        return readString(data['status']) != 'active';
      }
      return true;
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['All', 'Low stock', 'Paused'].map((filter) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(filter),
                        selected: _catalogFilter == filter,
                        onSelected: (_) =>
                            setState(() => _catalogFilter = filter),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _openProductDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          EmptyStateCard(
            icon: Icons.inventory_2_outlined,
            title: _products.isEmpty
                ? 'No products yet'
                : 'No matching products',
            subtitle: _products.isEmpty
                ? 'Add your first SKU to start accepting orders.'
                : 'Switch the catalog filter or add a new SKU.',
            action: FilledButton.icon(
              onPressed: () => _openProductDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add product'),
            ),
          )
        else
          for (final doc in filtered)
            _MerchantProductCard(
              product: doc,
              onEdit: () => _openProductDialog(doc),
              onUploadImage: () => _uploadImage(doc),
              onCreateOffer: () => _openOfferDialog(doc),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final storeName = readString(
      widget.merchantData['storeName'],
      readString(widget.merchantData['businessName'], 'Merchant Store'),
    );
    final isOpen = readBool(widget.merchantData['isOpen'], true);

    final content = Column(
      children: [
        if (widget.embedded) _buildHeaderRow(storeName, isOpen),
        _buildKpiStrip(),
        const TabBar(
          indicatorColor: AppColors.lime,
          labelColor: AppColors.lime,
          unselectedLabelColor: AppColors.textMuted,
          tabs: [
            Tab(text: 'Orders'),
            Tab(text: 'Catalog'),
            Tab(text: 'Offers'),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: TabBarView(
            children: [
              _buildOrdersTab(),
              _buildCatalogTab(),
              _MerchantOffersTab(merchantId: widget.uid),
            ],
          ),
        ),
      ],
    );

    return DefaultTabController(
      length: 3,
      child: widget.embedded
          ? content
          : Scaffold(
              appBar: AppBar(
                title: Row(
                  children: [
                    Flexible(
                      child: Text(storeName, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: isOpen ? 'Open' : 'Paused',
                      color: isOpen ? AppColors.emerald : AppColors.amber,
                    ),
                  ],
                ),
                actions: [
                  IconButton(
                    tooltip: 'Store settings',
                    onPressed: _openStoreSettings,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _retryStreams,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              body: content,
            ),
    );
  }
}

class _StoreSettingsSheet extends StatefulWidget {
  const _StoreSettingsSheet({required this.initialData});

  final Map<String, dynamic> initialData;

  @override
  State<_StoreSettingsSheet> createState() => _StoreSettingsSheetState();
}

class _StoreSettingsSheetState extends State<_StoreSettingsSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _storeName;
  late final TextEditingController _prepTime;
  late final TextEditingController _baseDeliveryFee;
  late final TextEditingController _freeDeliveryAbove;
  late final TextEditingController _handlingFee;
  late final TextEditingController _serviceRadiusKm;
  late final TextEditingController _openingHours;
  late bool _isOpen;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final d = widget.initialData;
    _storeName = TextEditingController(
      text: readString(d['storeName'], readString(d['businessName'])),
    );
    _prepTime = TextEditingController(
      text: '${readInt(d['prepTimeMinutes'], 10)}',
    );
    _baseDeliveryFee = TextEditingController(
      text: _paiseToRupeeInput(readInt(d['baseDeliveryFeePaise'], 3500)),
    );
    _freeDeliveryAbove = TextEditingController(
      text: _paiseToRupeeInput(readInt(d['freeDeliveryAbovePaise'], 49900)),
    );
    _handlingFee = TextEditingController(
      text: _paiseToRupeeInput(readInt(d['handlingFeePaise'], 0)),
    );
    _serviceRadiusKm = TextEditingController(
      text: '${readDouble(d['serviceRadiusKm'], 5)}',
    );
    _openingHours = TextEditingController(
      text: readString(d['openingHours']),
    );
    _isOpen = readBool(d['isOpen'], true);
  }

  @override
  void dispose() {
    _storeName.dispose();
    _prepTime.dispose();
    _baseDeliveryFee.dispose();
    _freeDeliveryAbove.dispose();
    _handlingFee.dispose();
    _serviceRadiusKm.dispose();
    _openingHours.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _functions.httpsCallable('updateMerchantStoreSettings').call({
        'storeName': _storeName.text.trim(),
        'isOpen': _isOpen,
        'prepTimeMinutes': int.parse(_prepTime.text.trim()),
        'baseDeliveryFeePaise': _parseRupeesToPaise(
          _baseDeliveryFee.text,
          allowZero: true,
        )!,
        'freeDeliveryAbovePaise': _parseRupeesToPaise(
          _freeDeliveryAbove.text,
          allowZero: true,
        )!,
        'handlingFeePaise': _parseRupeesToPaise(
          _handlingFee.text,
          allowZero: true,
        )!,
        'serviceRadiusKm': double.parse(_serviceRadiusKm.text.trim()),
        'openingHours': _openingHours.text.trim(),
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message ?? 'Could not save store settings.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not save store settings.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Store settings',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Store open for orders'),
                  subtitle: Text(
                    _isOpen
                        ? 'Customers can place new orders.'
                        : 'Temporarily paused.',
                  ),
                  value: _isOpen,
                  activeThumbColor: AppColors.lime,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _isOpen = value),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _storeName,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Store name'),
                  validator: (v) =>
                      (v ?? '').trim().length < 2 ? 'Enter a store name.' : null,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _prepTime,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Prep time (mins)',
                        ),
                        validator: (v) {
                          final n = int.tryParse((v ?? '').trim());
                          return n == null || n < 1 || n > 45
                              ? '1–45 mins'
                              : null;
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _serviceRadiusKm,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Radius (km)',
                        ),
                        validator: (v) {
                          final d = double.tryParse((v ?? '').trim());
                          return d == null || !d.isFinite || d < 0.5 || d > 50
                              ? '0.5–50 km'
                              : null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _baseDeliveryFee,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Delivery fee (₹)',
                        ),
                        validator: (v) =>
                            _parseRupeesToPaise(v ?? '', allowZero: true) ==
                                    null
                                ? 'Invalid'
                                : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _handlingFee,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Handling fee (₹)',
                        ),
                        validator: (v) =>
                            _parseRupeesToPaise(v ?? '', allowZero: true) ==
                                    null
                                ? 'Invalid'
                                : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _freeDeliveryAbove,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Free delivery above (₹)',
                  ),
                  validator: (v) =>
                      _parseRupeesToPaise(v ?? '', allowZero: true) == null
                          ? 'Enter a valid amount.'
                          : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _openingHours,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: 'Opening hours',
                    hintText: '7:00 AM - 11:00 PM',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(color: AppColors.coral, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save store settings'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductEditorDialog extends StatefulWidget {
  const _ProductEditorDialog({this.product});

  final QueryDocumentSnapshot<Map<String, dynamic>>? product;

  @override
  State<_ProductEditorDialog> createState() => _ProductEditorDialogState();
}

class _ProductEditorDialogState extends State<_ProductEditorDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _category;
  late final TextEditingController _unit;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late final TextEditingController _mrp;
  late final TextEditingController _brand;
  late final TextEditingController _aisle;
  late final TextEditingController _bin;
  late final TextEditingController _lowStockThreshold;
  late final TextEditingController _stock;
  late String _status;

  @override
  void initState() {
    super.initState();
    final data = widget.product?.data();
    _name = TextEditingController(text: readString(data?['name']));
    _category = TextEditingController(text: readString(data?['category']));
    _unit = TextEditingController(text: readString(data?['unit']));
    _description = TextEditingController(
      text: readString(data?['description']),
    );
    _price = TextEditingController(
      text: data == null ? '' : _paiseToRupeeInput(readInt(data['pricePaise'])),
    );
    final existingMrp = readInt(data?['mrpPaise']);
    _mrp = TextEditingController(
      text: existingMrp > 0 ? _paiseToRupeeInput(existingMrp) : '',
    );
    _brand = TextEditingController(text: readString(data?['brand']));
    _aisle = TextEditingController(text: readString(data?['aisle']));
    _bin = TextEditingController(text: readString(data?['bin']));
    _lowStockThreshold = TextEditingController(
      text: '${readInt(data?['lowStockThreshold'], 5)}',
    );
    _stock = TextEditingController(
      text: data == null ? '0' : '${readInt(data['availableStock'])}',
    );
    final rawStatus = readString(data?['status'], 'active');
    _status = rawStatus == 'paused' ? 'paused' : 'active';
  }

  @override
  void dispose() {
    _name.dispose();
    _category.dispose();
    _unit.dispose();
    _description.dispose();
    _price.dispose();
    _mrp.dispose();
    _brand.dispose();
    _aisle.dispose();
    _bin.dispose();
    _lowStockThreshold.dispose();
    _stock.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final pricePaise = _parseRupeesToPaise(_price.text);
    if (pricePaise == null || pricePaise <= 0) return;
    final mrpText = _mrp.text.trim();
    final mrpPaise =
        mrpText.isEmpty ? 0 : (_parseRupeesToPaise(mrpText, allowZero: true) ?? 0);
    final payload = <String, dynamic>{
      'name': _name.text.trim(),
      'category': _category.text.trim(),
      'unit': _unit.text.trim(),
      'description': _description.text.trim(),
      'pricePaise': pricePaise,
      'mrpPaise': mrpPaise > 0 ? mrpPaise : pricePaise,
      if (_brand.text.trim().isNotEmpty) 'brand': _brand.text.trim(),
      if (_aisle.text.trim().isNotEmpty) 'aisle': _aisle.text.trim(),
      if (_bin.text.trim().isNotEmpty) 'bin': _bin.text.trim(),
      'lowStockThreshold': int.tryParse(_lowStockThreshold.text.trim()) ?? 5,
      'availableStock': int.parse(_stock.text.trim()),
      'status': _status,
      if (widget.product != null) 'productId': widget.product!.id,
    };
    Navigator.of(context).pop(payload);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.product == null ? 'Add product' : 'Edit product'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _name,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Enter a name.' : null,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _category,
                maxLength: 60,
                decoration: const InputDecoration(labelText: 'Category'),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Enter a category.' : null,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _unit,
                      maxLength: 50,
                      decoration: const InputDecoration(
                        labelText: 'Unit (e.g. 1 kg)',
                      ),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'Enter a unit.' : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _brand,
                      maxLength: 60,
                      decoration: const InputDecoration(
                        labelText: 'Brand (opt)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _description,
                maxLength: 1000,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Price (₹)',
                      ),
                      validator: (v) {
                        final paise = _parseRupeesToPaise(v ?? '');
                        if (paise == null || paise <= 0 || paise > 10000000) {
                          return 'Invalid price';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _mrp,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'MRP ₹ (opt)',
                      ),
                      validator: (v) {
                        final raw = (v ?? '').trim();
                        if (raw.isEmpty) return null;
                        final mrpPaise = _parseRupeesToPaise(raw);
                        final pricePaise = _parseRupeesToPaise(_price.text);
                        if (mrpPaise == null || mrpPaise <= 0) {
                          return 'Invalid MRP';
                        }
                        if (pricePaise != null && mrpPaise < pricePaise) {
                          return 'MRP < price';
                        }
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _stock,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Available stock',
                      ),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        return n == null || n < 0 || n > 100000
                            ? '0–100000'
                            : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _lowStockThreshold,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Low stock alert',
                      ),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        return n == null || n < 0 || n > 1000
                            ? '0–1000'
                            : null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _aisle,
                      maxLength: 40,
                      decoration: const InputDecoration(
                        labelText: 'Aisle (opt)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _bin,
                      maxLength: 40,
                      decoration: const InputDecoration(
                        labelText: 'Bin (opt)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: ValueKey<String>(_status),
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Status'),
                items: const [
                  DropdownMenuItem(value: 'active', child: Text('Active')),
                  DropdownMenuItem(value: 'paused', child: Text('Paused')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _status = value);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _CreateOfferDialog extends StatefulWidget {
  const _CreateOfferDialog({required this.product});

  final QueryDocumentSnapshot<Map<String, dynamic>> product;

  @override
  State<_CreateOfferDialog> createState() => _CreateOfferDialogState();
}

class _CreateOfferDialogState extends State<_CreateOfferDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _price = TextEditingController();
  final TextEditingController _target = TextEditingController(text: '2');
  final TextEditingController _hours = TextEditingController(text: '24');
  final TextEditingController _terms = TextEditingController();

  @override
  void dispose() {
    _price.dispose();
    _target.dispose();
    _hours.dispose();
    _terms.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final groupPricePaise = _parseRupeesToPaise(_price.text);
    if (groupPricePaise == null) return;
    Navigator.of(context).pop(<String, dynamic>{
      'productId': widget.product.id,
      'requestId': FirebaseFirestore.instance.collection('group_offers').doc().id,
      'groupPricePaise': groupPricePaise,
      'target': int.parse(_target.text.trim()),
      'deadlineMillis': DateTime.now()
          .add(Duration(hours: int.parse(_hours.text.trim())))
          .millisecondsSinceEpoch,
      'terms': _terms.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.product.data();
    final regularPricePaise = readInt(data['pricePaise']);
    final availableStock = readInt(data['availableStock']);
    return AlertDialog(
      title: const Text('Create group offer'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${readString(data['name'], 'Product')} · Regular ${formatPaise(regularPricePaise)} · Stock $availableStock',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Group price in ₹',
                ),
                validator: (v) {
                  final amount = _parseRupeesToPaise(v ?? '');
                  if (amount == null ||
                      amount <= 0 ||
                      amount >= regularPricePaise) {
                    return 'Enter a price below ${formatPaise(regularPricePaise)}.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _target,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Target (2–30)',
                      ),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        if (n == null || n < 2 || n > 30) {
                          return '2 to 30';
                        }
                        if (n > availableStock) {
                          return 'Max $availableStock';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _hours,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Hours (1–720)',
                      ),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        return n == null || n < 1 || n > 720 ? '1–720' : null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _terms,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Offer terms'),
                validator: (v) => (v ?? '').trim().length < 5
                    ? 'Enter at least 5 characters.'
                    : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Create')),
      ],
    );
  }
}

class _MerchantProductCard extends StatefulWidget {
  const _MerchantProductCard({
    required this.product,
    required this.onEdit,
    required this.onUploadImage,
    required this.onCreateOffer,
  });

  final QueryDocumentSnapshot<Map<String, dynamic>> product;
  final VoidCallback onEdit;
  final VoidCallback onUploadImage;
  final VoidCallback onCreateOffer;

  @override
  State<_MerchantProductCard> createState() => _MerchantProductCardState();
}

class _MerchantProductCardState extends State<_MerchantProductCard> {
  bool _adjusting = false;

  Future<void> _adjustStock(int delta) async {
    if (_adjusting) return;
    setState(() => _adjusting = true);
    try {
      await _functions.httpsCallable('adjustMerchantProductStock').call({
        'productId': widget.product.id,
        'delta': delta,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not adjust stock.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not adjust stock.')),
      );
    } finally {
      if (mounted) setState(() => _adjusting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product.data();
    final name = readString(p['name'], 'Unnamed product');
    final brand = readString(p['brand']);
    final unit = readString(p['unit']);
    final status = readString(p['status'], 'active');
    final isActive = status == 'active';
    final pricePaise = readInt(p['pricePaise']);
    final mrpPaise = readInt(p['mrpPaise']);
    final offPct = discountPercent(pricePaise, mrpPaise);
    final availableStock = readInt(p['availableStock']);
    final reservedStock = readInt(p['reservedStock']);
    final threshold = _effectiveLowStockThreshold(p);
    final isLowStock = availableStock <= threshold;
    final aisle = readString(p['aisle']);
    final bin = readString(p['bin']);
    final imagePath = readString(p['imagePath']);
    final sampleAsset = readString(p['sampleAsset']);
    final sampleIcon = readString(p['sampleIcon']);

    return Card(
      child: InkWell(
        onTap: widget.onEdit,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductImage(
                    path: imagePath.isEmpty ? null : imagePath,
                    sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
                    sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                    size: 62,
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
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (brand.isNotEmpty) brand,
                            if (unit.isNotEmpty) unit,
                            readString(p['category']),
                          ].where((s) => s.isNotEmpty).join(' · '),
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Text(
                              formatPaise(pricePaise),
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (mrpPaise > pricePaise) ...[
                              const SizedBox(width: 6),
                              Text(
                                formatPaise(mrpPaise),
                                style: const TextStyle(
                                  color: AppColors.textSubtle,
                                  fontSize: 12,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (choice) {
                      if (choice == 'edit') {
                        widget.onEdit();
                      } else if (choice == 'image') {
                        widget.onUploadImage();
                      } else if (choice == 'offer') {
                        widget.onCreateOffer();
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit product'),
                      ),
                      const PopupMenuItem(
                        value: 'image',
                        child: Text('Upload product image'),
                      ),
                      if (isActive && availableStock >= 2)
                        const PopupMenuItem(
                          value: 'offer',
                          child: Text('Create group offer'),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusPill(
                    label: isActive ? 'Active' : 'Paused',
                    color: isActive ? AppColors.emerald : AppColors.textMuted,
                  ),
                  if (offPct > 0)
                    StatusPill(
                      label: '$offPct% OFF',
                      color: AppColors.lime,
                    ),
                  if (isLowStock)
                    StatusPill(
                      label: availableStock <= 0
                          ? 'Out of stock'
                          : 'Low stock ($availableStock)',
                      color: availableStock <= 0
                          ? AppColors.coral
                          : AppColors.amber,
                      icon: Icons.warning_amber_rounded,
                    ),
                  if (aisle.isNotEmpty || bin.isNotEmpty)
                    StatusPill(
                      label: [
                        if (aisle.isNotEmpty) 'Aisle $aisle',
                        if (bin.isNotEmpty) 'Bin $bin',
                      ].join(' · '),
                      color: AppColors.blue,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Avail: $availableStock · Reserved: $reservedStock',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 34),
                    ),
                    onPressed: _adjusting || availableStock <= 0
                        ? null
                        : () => _adjustStock(-1),
                    child: const Text('-1'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 34),
                    ),
                    onPressed: _adjusting ? null : () => _adjustStock(5),
                    child: const Text('+5'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MerchantOrderCard extends StatefulWidget {
  const _MerchantOrderCard({required this.order});

  final QueryDocumentSnapshot<Map<String, dynamic>> order;

  @override
  State<_MerchantOrderCard> createState() => _MerchantOrderCardState();
}

class _MerchantOrderCardState extends State<_MerchantOrderCard> {
  bool _busy = false;

  Future<void> _performAction(String action, {String? reason}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('merchantOrderAction').call({
        'orderId': widget.order.id,
        'action': action,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not update the order.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update the order.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmReject() async {
    final values = await showSafeFieldsDialog(
      context,
      title: 'Reject order',
      subtitle: 'Provide an optional reason for the customer.',
      confirmLabel: 'Reject order',
      fields: const [
        DialogFieldSpec(
          label: 'Reason',
          hint: 'Item out of stock, store closing, etc.',
          maxLines: 2,
          maxLength: 200,
          presets: ['Out of stock', 'Store busy', 'Closing soon'],
        ),
      ],
    );
    if (values == null || !mounted) return;
    await _performAction('reject', reason: values.first);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.order.data();
    final status = readString(data['status'], 'unknown');
    final items = readList(data['items']);
    final createdAt = readTimestamp(data['createdAt']);
    final totalPaise = readInt(data['totalPaise']);
    final paymentStatus = readString(data['paymentStatus'], 'unknown');
    final paymentMethod = readString(data['paymentMethod']);
    final recipient = readString(data['recipient'], 'Customer');
    final phone = readString(data['phone']);
    final address = readString(data['address']);
    final instructions = readString(data['instructions']);
    final substitutionPref = readString(data['substitutionPref']);
    final rawSubNotes = data['substitutionNotes'];
    final substitutionNoteTexts = <String>[
      if (rawSubNotes is String && rawSubNotes.trim().isNotEmpty)
        rawSubNotes.trim(),
      if (rawSubNotes is List)
        for (final entry in rawSubNotes)
          if (readString(readMap(entry)['note']).isNotEmpty)
            readString(readMap(entry)['note'])
          else if (entry is String && entry.trim().isNotEmpty)
            entry.trim(),
    ];
    final shortId = widget.order.id.length > 8
        ? widget.order.id.substring(widget.order.id.length - 8)
        : widget.order.id;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        readString(data['productName'], 'Order'),
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          '#$shortId',
                          if (createdAt != null) formatShortDateTime(createdAt),
                        ].join(' · '),
                        style: const TextStyle(
                          color: AppColors.textSubtle,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                StatusPill(
                  label: orderStatusLabel(status),
                  color: orderStatusColor(status),
                ),
              ],
            ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: items.map((entry) {
                    final item = readMap(entry);
                    final qty = readInt(item['quantity'], 1);
                    final itemName = readString(item['name'], 'Item');
                    final unit = readString(item['unit']);
                    final unitPrice = readInt(item['pricePaise']);
                    final lineTotal = readInt(
                      item['totalPaise'],
                      unitPrice * qty,
                    );
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${qty}× $itemName${unit.isEmpty ? '' : ' ($unit)'}',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Text(
                            formatPaise(lineTotal),
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Bill: ${formatPaise(totalPaise)}',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(
                  label: paymentStatus.replaceAll('_', ' '),
                  color: paymentStatus.contains('paid') ||
                          paymentStatus.contains('captured')
                      ? AppColors.emerald
                      : AppColors.amber,
                ),
                if (paymentMethod.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      paymentMethod.replaceAll('_', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textSubtle,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '$recipient${phone.isEmpty ? '' : ' · $phone'}',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (address.isNotEmpty)
              Text(
                address,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
            if (instructions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Note: $instructions',
                  style: const TextStyle(
                    color: AppColors.textSubtle,
                    fontSize: 12,
                  ),
                ),
              ),
            if (substitutionPref.isNotEmpty ||
                substitutionNoteTexts.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.amber.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.amber.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (substitutionPref.isNotEmpty)
                      Text(
                        'Substitution preference: ${substitutionPref.replaceAll('_', ' ')}',
                        style: const TextStyle(
                          color: AppColors.amber,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    for (final noteText in substitutionNoteTexts)
                      Padding(
                        padding: EdgeInsets.only(
                          top: substitutionPref.isNotEmpty ? 3 : 0,
                        ),
                        child: Text(
                          '• $noteText',
                          style: const TextStyle(
                            color: AppColors.amber,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (status == 'ready_for_pickup') ...[
              const SizedBox(height: 10),
              _PickupCodeBadge(orderId: widget.order.id),
            ],
            if (status == 'pending_merchant' ||
                status == 'accepted' ||
                status == 'picking') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (status == 'pending_merchant') ...[
                    FilledButton(
                      onPressed: _busy ? null : () => _performAction('accept'),
                      child: const Text('Accept'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : _confirmReject,
                      child: const Text('Reject'),
                    ),
                  ],
                  if (status == 'accepted')
                    OutlinedButton.icon(
                      onPressed:
                          _busy ? null : () => _performAction('mark_picking'),
                      icon: const Icon(Icons.checklist_rounded, size: 17),
                      label: const Text('Start Picking'),
                    ),
                  if (status == 'accepted' || status == 'picking')
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _performAction('pack'),
                      icon: const Icon(Icons.inventory_2_outlined, size: 17),
                      label: const Text('Mark Packed & Ready'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PickupCodeBadge extends StatelessWidget {
  const _PickupCodeBadge({required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('order_pickup_codes')
          .doc(orderId)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text(
            'Pickup code unavailable right now.',
            style: TextStyle(color: AppColors.textSubtle, fontSize: 12),
          );
        }
        if (!snapshot.hasData) {
          return const LinearProgressIndicator(minHeight: 2);
        }
        final data = readMap(snapshot.data?.data());
        final code = readString(data['code'], readString(data['pickupCode']));
        if (code.isEmpty) {
          return const Text(
            'Awaiting rider pickup code.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          );
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.purple.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.purple.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.pin_outlined, color: AppColors.purple, size: 18),
              const SizedBox(width: 8),
              const Text(
                'Pickup code: ',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
              Text(
                code,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 3,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MerchantOffersTab extends StatelessWidget {
  const _MerchantOffersTab({required this.merchantId});

  final String merchantId;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('group_offers')
          .where('merchantId', isEqualTo: merchantId)
          .orderBy('createdAt', descending: true)
          .limit(40)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: ErrorStateCard(message: 'Could not load group offers.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: EmptyStateCard(
              icon: Icons.groups_outlined,
              title: 'No group offers yet',
              subtitle:
                  'Create a group offer from any active SKU in the Catalog tab.',
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          itemCount: docs.length,
          itemBuilder: (context, index) => _MerchantOfferCard(offer: docs[index]),
        );
      },
    );
  }
}

class _MerchantOfferCard extends StatefulWidget {
  const _MerchantOfferCard({required this.offer});

  final QueryDocumentSnapshot<Map<String, dynamic>> offer;

  @override
  State<_MerchantOfferCard> createState() => _MerchantOfferCardState();
}

class _MerchantOfferCardState extends State<_MerchantOfferCard> {
  bool _busy = false;

  Future<void> _cancelOffer() async {
    final values = await showSafeFieldsDialog(
      context,
      title: 'Cancel group offer',
      subtitle: 'Reserved stock will be restored when cancelled.',
      confirmLabel: 'Cancel Offer',
      fields: const [
        DialogFieldSpec(
          label: 'Reason',
          hint: 'Optional reason for cancelling',
          maxLines: 2,
          maxLength: 200,
          presets: ['Stock unavailable', 'Price change', 'Ended early'],
        ),
      ],
    );
    if (values == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('cancelMerchantGroupOffer').call({
        'offerId': widget.offer.id,
        'reason': values.first,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Group offer cancelled.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not cancel offer.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not cancel offer.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.offer.data();
    final status = readString(data['status'], 'open');
    final count = readInt(data['count']);
    final target = readInt(data['target'], 1);
    final progress = (count / (target < 1 ? 1 : target)).clamp(0.0, 1.0);
    final deadline = readTimestamp(data['deadline']);
    final groupPrice = readInt(data['groupPricePaise']);
    final regularPrice = readInt(data['regularPricePaise']);
    final terms = readString(data['terms']);
    final statusColor = switch (status) {
      'open' => AppColors.lime,
      'succeeded' => AppColors.emerald,
      'cancelled' || 'expired' => AppColors.coral,
      _ => AppColors.textMuted,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    readString(data['productName'], 'Group Offer'),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: status.toUpperCase(),
                  color: statusColor,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  formatPaise(groupPrice),
                  style: const TextStyle(
                    color: AppColors.lime,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (regularPrice > groupPrice) ...[
                  const SizedBox(width: 6),
                  Text(
                    formatPaise(regularPrice),
                    style: const TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 12,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                ],
                const SizedBox(width: 10),
                Text(
                  '$count / $target joined',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: AppColors.surface,
                valueColor: AlwaysStoppedAnimation<Color>(statusColor),
              ),
            ),
            if (deadline != null) ...[
              const SizedBox(height: 8),
              Text(
                'Ends ${formatShortDateTime(deadline)}${status == 'open' ? ' · ${formatDurationLeft(deadline, DateTime.now())} left' : ''}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
            if (terms.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                terms,
                style: const TextStyle(
                  color: AppColors.textSubtle,
                  fontSize: 12,
                ),
              ),
            ],
            if (status == 'open') ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _cancelOffer,
                icon: const Icon(Icons.cancel_outlined, size: 17),
                label: const Text('Cancel Offer'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
