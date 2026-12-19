import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

enum AppRole { customer, merchant, picker, rider, support, admin }

extension AppRoleDetails on AppRole {
  String get label {
    switch (this) {
      case AppRole.customer:
        return 'Customer';
      case AppRole.merchant:
        return 'Merchant';
      case AppRole.picker:
        return 'Picker';
      case AppRole.rider:
        return 'Rider';
      case AppRole.support:
        return 'Support';
      case AppRole.admin:
        return 'Admin';
    }
  }

  String get shortLabel {
    switch (this) {
      case AppRole.customer:
        return 'Shop';
      case AppRole.merchant:
        return 'Sell';
      case AppRole.picker:
        return 'Pick';
      case AppRole.rider:
        return 'Ride';
      case AppRole.support:
        return 'Support';
      case AppRole.admin:
        return 'Admin';
    }
  }

  IconData get icon {
    switch (this) {
      case AppRole.customer:
        return Icons.shopping_bag_outlined;
      case AppRole.merchant:
        return Icons.storefront_outlined;
      case AppRole.picker:
        return Icons.inventory_2_outlined;
      case AppRole.rider:
        return Icons.delivery_dining_outlined;
      case AppRole.support:
        return Icons.support_agent_outlined;
      case AppRole.admin:
        return Icons.admin_panel_settings_outlined;
    }
  }

  Color get color {
    switch (this) {
      case AppRole.customer:
        return AppColors.lime;
      case AppRole.merchant:
        return AppColors.amber;
      case AppRole.picker:
        return AppColors.blue;
      case AppRole.rider:
        return AppColors.emerald;
      case AppRole.support:
        return AppColors.purple;
      case AppRole.admin:
        return AppColors.coral;
    }
  }
}

class RoleSession {
  const RoleSession({
    required this.uid,
    this.isAdmin = false,
    this.isSupport = false,
    this.merchantStatus,
    this.merchantStoreName = '',
    this.pickerStatus,
    this.pickerMerchantId,
    this.riderStatus,
    this.riderOnline = false,
  });

  final String uid;
  final bool isAdmin;
  final bool isSupport;
  final String? merchantStatus;
  final String merchantStoreName;
  final String? pickerStatus;
  final String? pickerMerchantId;
  final String? riderStatus;
  final bool riderOnline;

  bool get isApprovedMerchant => merchantStatus == 'approved';

  bool get isActivePicker =>
      pickerStatus == 'active' && (pickerMerchantId?.isNotEmpty ?? false);

  bool get isApprovedRider => riderStatus == 'approved';

  List<AppRole> get availableRoles {
    final roles = <AppRole>[AppRole.customer];
    if (isApprovedMerchant) roles.add(AppRole.merchant);
    if (isActivePicker) roles.add(AppRole.picker);
    if (isApprovedRider) roles.add(AppRole.rider);
    if (isSupport) roles.add(AppRole.support);
    if (isAdmin) roles.add(AppRole.admin);
    return List<AppRole>.unmodifiable(roles);
  }

  bool hasRole(AppRole role) {
    switch (role) {
      case AppRole.customer:
        return true;
      case AppRole.merchant:
        return isApprovedMerchant;
      case AppRole.picker:
        return isActivePicker;
      case AppRole.rider:
        return isApprovedRider;
      case AppRole.support:
        return isSupport;
      case AppRole.admin:
        return isAdmin;
    }
  }

  RoleSession copyWith({
    String? uid,
    bool? isAdmin,
    bool? isSupport,
    Object? merchantStatus = _sentinel,
    String? merchantStoreName,
    Object? pickerStatus = _sentinel,
    Object? pickerMerchantId = _sentinel,
    Object? riderStatus = _sentinel,
    bool? riderOnline,
  }) {
    return RoleSession(
      uid: uid ?? this.uid,
      isAdmin: isAdmin ?? this.isAdmin,
      isSupport: isSupport ?? this.isSupport,
      merchantStatus: identical(merchantStatus, _sentinel)
          ? this.merchantStatus
          : merchantStatus as String?,
      merchantStoreName: merchantStoreName ?? this.merchantStoreName,
      pickerStatus: identical(pickerStatus, _sentinel)
          ? this.pickerStatus
          : pickerStatus as String?,
      pickerMerchantId: identical(pickerMerchantId, _sentinel)
          ? this.pickerMerchantId
          : pickerMerchantId as String?,
      riderStatus: identical(riderStatus, _sentinel)
          ? this.riderStatus
          : riderStatus as String?,
      riderOnline: riderOnline ?? this.riderOnline,
    );
  }

  static const Object _sentinel = Object();
}

class RoleSessionController extends ChangeNotifier {
  RoleSessionController(this.uid, {this.enabled = true})
    : _session = RoleSession(uid: uid) {
    if (enabled && uid.isNotEmpty) {
      _subscribe();
    }
  }

  final String uid;
  final bool enabled;

  RoleSession _session;
  AppRole _activeRole = AppRole.customer;
  bool _disposed = false;
  final List<StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>
  _subscriptions = <StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>[];

  RoleSession get session => _session;
  AppRole get activeRole => _activeRole;

  void setActiveRole(AppRole role) {
    if (_disposed) return;
    if (!_session.availableRoles.contains(role)) return;
    if (_activeRole == role) return;
    _activeRole = role;
    notifyListeners();
  }

  void _subscribe() {
    final db = FirebaseFirestore.instance;

    _subscriptions.add(
      db.collection('admin_accounts').doc(uid).snapshots().listen(
        (snap) {
          final data = snap.data();
          final active =
              snap.exists && readString(data?['status']) == 'active';
          _updateSession(_session.copyWith(isAdmin: active));
        },
        onError: (Object _) {
          _updateSession(_session.copyWith(isAdmin: false));
        },
      ),
    );

    _subscriptions.add(
      db.collection('support_accounts').doc(uid).snapshots().listen(
        (snap) {
          final data = snap.data();
          final active =
              snap.exists && readString(data?['status']) == 'active';
          _updateSession(_session.copyWith(isSupport: active));
        },
        onError: (Object _) {
          _updateSession(_session.copyWith(isSupport: false));
        },
      ),
    );

    _subscriptions.add(
      db.collection('merchant_accounts').doc(uid).snapshots().listen(
        (snap) {
          final data = snap.data();
          final status = snap.exists ? readString(data?['status']) : '';
          final storeName = snap.exists
              ? readString(
                  data?['storeName'],
                  readString(data?['businessName']),
                )
              : '';
          _updateSession(
            _session.copyWith(
              merchantStatus: status.isEmpty ? null : status,
              merchantStoreName: storeName,
            ),
          );
        },
        onError: (Object _) {
          _updateSession(
            _session.copyWith(merchantStatus: null, merchantStoreName: ''),
          );
        },
      ),
    );

    _subscriptions.add(
      db.collection('picker_accounts').doc(uid).snapshots().listen(
        (snap) {
          final data = snap.data();
          final status = snap.exists ? readString(data?['status']) : '';
          final merchantId = snap.exists
              ? readString(data?['merchantId'])
              : '';
          _updateSession(
            _session.copyWith(
              pickerStatus: status.isEmpty ? null : status,
              pickerMerchantId: merchantId.isEmpty ? null : merchantId,
            ),
          );
        },
        onError: (Object _) {
          _updateSession(
            _session.copyWith(pickerStatus: null, pickerMerchantId: null),
          );
        },
      ),
    );

    _subscriptions.add(
      db.collection('rider_accounts').doc(uid).snapshots().listen(
        (snap) {
          final data = snap.data();
          final status = snap.exists ? readString(data?['status']) : '';
          final online =
              snap.exists &&
              (readBool(data?['online']) || readBool(data?['isOnline']));
          _updateSession(
            _session.copyWith(
              riderStatus: status.isEmpty ? null : status,
              riderOnline: online,
            ),
          );
        },
        onError: (Object _) {
          _updateSession(
            _session.copyWith(riderStatus: null, riderOnline: false),
          );
        },
      ),
    );
  }

  void _updateSession(RoleSession next) {
    if (_disposed) return;
    _session = next;
    if (!_session.hasRole(_activeRole)) {
      _activeRole = AppRole.customer;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    super.dispose();
  }
}

class CartItem {
  const CartItem({
    required this.productId,
    this.merchantId = '',
    required this.name,
    this.unit = '',
    required this.pricePaise,
    this.mrpPaise = 0,
    this.imagePath,
    this.sampleAsset,
    this.sampleIcon,
    this.availableStock = 99,
    this.quantity = 1,
  });

  final String productId;
  final String merchantId;
  final String name;
  final String unit;
  final int pricePaise;
  final int mrpPaise;
  final String? imagePath;
  final String? sampleAsset;
  final String? sampleIcon;
  final int availableStock;
  final int quantity;

  int get lineTotalPaise => pricePaise * quantity;

  int get effectiveMrpPaise => mrpPaise > pricePaise ? mrpPaise : pricePaise;

  int get lineMrpPaise => effectiveMrpPaise * quantity;

  CartItem copyWith({
    String? productId,
    String? merchantId,
    String? name,
    String? unit,
    int? pricePaise,
    int? mrpPaise,
    Object? imagePath = _sentinel,
    Object? sampleAsset = _sentinel,
    Object? sampleIcon = _sentinel,
    int? availableStock,
    int? quantity,
  }) {
    return CartItem(
      productId: productId ?? this.productId,
      merchantId: merchantId ?? this.merchantId,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      pricePaise: pricePaise ?? this.pricePaise,
      mrpPaise: mrpPaise ?? this.mrpPaise,
      imagePath: identical(imagePath, _sentinel)
          ? this.imagePath
          : imagePath as String?,
      sampleAsset: identical(sampleAsset, _sentinel)
          ? this.sampleAsset
          : sampleAsset as String?,
      sampleIcon: identical(sampleIcon, _sentinel)
          ? this.sampleIcon
          : sampleIcon as String?,
      availableStock: availableStock ?? this.availableStock,
      quantity: quantity ?? this.quantity,
    );
  }

  static const Object _sentinel = Object();
}

class CartController extends ChangeNotifier {
  static const Set<String> _validSubstitutionPrefs = <String>{
    'replace_similar',
    'refund',
    'call_me',
  };

  final Map<String, CartItem> _items = <String, CartItem>{};
  String? _couponCode;
  int _tipPaise = 0;
  String _substitutionPref = 'replace_similar';
  int _freeDeliveryThresholdPaise = 49900;

  Map<String, CartItem> get items => Map<String, CartItem>.unmodifiable(_items);

  int get count =>
      _items.values.fold<int>(0, (total, item) => total + item.quantity);

  int get subtotalPaise =>
      _items.values.fold<int>(0, (total, item) => total + item.lineTotalPaise);

  int get mrpTotalPaise =>
      _items.values.fold<int>(0, (total, item) => total + item.lineMrpPaise);

  int get mrpSavingsPaise {
    final diff = mrpTotalPaise - subtotalPaise;
    return diff > 0 ? diff : 0;
  }

  String? get merchantId {
    for (final item in _items.values) {
      if (item.merchantId.isNotEmpty) return item.merchantId;
    }
    return null;
  }

  String? get couponCode => _couponCode;

  int get tipPaise => _tipPaise;

  String get substitutionPref => _substitutionPref;

  int get freeDeliveryThresholdPaise => _freeDeliveryThresholdPaise;

  int get freeDeliveryGapPaise {
    final gap = _freeDeliveryThresholdPaise - subtotalPaise;
    return gap > 0 ? gap : 0;
  }

  double get totalRupees => subtotalPaise / 100.0;

  int quantityOf(String productId) => _items[productId]?.quantity ?? 0;

  String? addItem(
    CartItem item, {
    int maxPerItem = 10,
    int maxProducts = 20,
  }) {
    if (item.productId.isEmpty) {
      return 'Invalid product.';
    }
    if (item.pricePaise <= 0) {
      return 'This item has an invalid price.';
    }
    if (item.quantity <= 0) {
      return 'Select at least 1 unit.';
    }
    if (item.availableStock <= 0) {
      return 'This item is currently out of stock.';
    }
    final activeMerchant = merchantId;
    if (activeMerchant != null &&
        item.merchantId.isNotEmpty &&
        activeMerchant != item.merchantId) {
      return 'Your basket already has items from another store. Clear your basket to switch stores.';
    }
    final existing = _items[item.productId];
    if (existing == null && _items.length >= maxProducts) {
      return 'Basket limit reached (max $maxProducts items).';
    }
    final nextQty = (existing?.quantity ?? 0) + item.quantity;
    if (nextQty > maxPerItem) {
      return 'Maximum $maxPerItem units allowed per item.';
    }
    if (nextQty > item.availableStock) {
      return 'Only ${item.availableStock} left in stock.';
    }
    _items[item.productId] = existing == null
        ? item
        : existing.copyWith(
            merchantId: item.merchantId.isNotEmpty
                ? item.merchantId
                : existing.merchantId,
            name: item.name,
            unit: item.unit,
            pricePaise: item.pricePaise,
            mrpPaise: item.mrpPaise,
            imagePath: item.imagePath,
            sampleAsset: item.sampleAsset,
            sampleIcon: item.sampleIcon,
            availableStock: item.availableStock,
            quantity: nextQty,
          );
    notifyListeners();
    return null;
  }

  String? addProductMap(
    String id,
    Map<String, dynamic> data, {
    int maxPerItem = 10,
    int maxProducts = 20,
  }) {
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);
    final stock = data.containsKey('availableStock')
        ? readInt(data['availableStock'])
        : 99;
    final item = CartItem(
      productId: id.trim(),
      merchantId: readString(data['merchantId']),
      name: readString(data['name'], 'Product'),
      unit: readString(data['unit']),
      pricePaise: readInt(data['pricePaise']),
      mrpPaise: readInt(data['mrpPaise']),
      imagePath: imagePath.isEmpty ? null : imagePath,
      sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
      sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
      availableStock: stock,
      quantity: 1,
    );
    return addItem(item, maxPerItem: maxPerItem, maxProducts: maxProducts);
  }

  void increment(String productId, {int maxPerItem = 10}) {
    final existing = _items[productId];
    if (existing == null) return;
    final limit = existing.availableStock < maxPerItem
        ? existing.availableStock
        : maxPerItem;
    if (existing.quantity >= limit) return;
    _items[productId] = existing.copyWith(quantity: existing.quantity + 1);
    notifyListeners();
  }

  void decrement(String productId) {
    final existing = _items[productId];
    if (existing == null) return;
    if (existing.quantity <= 1) {
      _items.remove(productId);
      if (_items.isEmpty) _couponCode = null;
    } else {
      _items[productId] = existing.copyWith(quantity: existing.quantity - 1);
    }
    notifyListeners();
  }

  void remove(String productId) {
    if (_items.remove(productId) == null) return;
    if (_items.isEmpty) _couponCode = null;
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty && _couponCode == null && _tipPaise == 0) return;
    _items.clear();
    _couponCode = null;
    _tipPaise = 0;
    notifyListeners();
  }

  void setCouponCode(String? code) {
    final normalized = (code ?? '').trim().toUpperCase();
    final next = normalized.isEmpty ? null : normalized;
    if (_couponCode == next) return;
    _couponCode = next;
    notifyListeners();
  }

  void setTipPaise(int paise) {
    final next = paise.clamp(0, 100000);
    if (_tipPaise == next) return;
    _tipPaise = next;
    notifyListeners();
  }

  void setSubstitutionPref(String pref) {
    if (!_validSubstitutionPrefs.contains(pref)) return;
    if (_substitutionPref == pref) return;
    _substitutionPref = pref;
    notifyListeners();
  }

  void setFreeDeliveryThreshold(int paise) {
    final next = paise < 0 ? 0 : paise;
    if (_freeDeliveryThresholdPaise == next) return;
    _freeDeliveryThresholdPaise = next;
    notifyListeners();
  }

  List<Map<String, dynamic>> toQuoteItems() {
    return _items.values
        .map(
          (item) => <String, dynamic>{
            'productId': item.productId,
            'quantity': item.quantity,
          },
        )
        .toList();
  }

  List<Map<String, dynamic>> toPreviewItems() {
    return _items.values
        .map(
          (item) => <String, dynamic>{
            'productId': item.productId,
            'name': item.name,
            'unit': item.unit,
            'quantity': item.quantity,
            'pricePaise': item.pricePaise,
            'totalPaise': item.lineTotalPaise,
          },
        )
        .toList();
  }
}
