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

class PilotOrdersPage extends StatefulWidget {
  const PilotOrdersPage({
    super.key,
    this.useSandbox = true,
    this.cart,
  });

  final bool useSandbox;
  final CartController? cart;

  @override
  State<PilotOrdersPage> createState() => _PilotOrdersPageState();
}

class _PilotOrdersPageState extends State<PilotOrdersPage> {
  static const List<String> _timelineSteps = <String>[
    'pending_merchant',
    'accepted',
    'picking',
    'ready_for_pickup',
    'rider_assigned',
    'picked_up',
    'out_for_delivery',
    'delivered',
  ];

  static const Set<String> _otpVisibleStatuses = <String>{
    'ready_for_pickup',
    'rider_assigned',
    'picked_up',
    'out_for_delivery',
  };

  static const Set<String> _activeStatuses = <String>{
    'pending_merchant',
    'accepted',
    'picking',
    'ready_for_pickup',
    'rider_assigned',
    'picked_up',
    'out_for_delivery',
  };

  late final Future<Map<String, Object>> _sampleArt = rootBundle
      .loadString('assets/demo_catalog.json')
      .then((source) {
        final decoded = readList(jsonDecode(source));
        final map = <String, Object>{};
        for (final entry in decoded) {
          final row = readList(entry);
          if (row.length >= 5) {
            final name = readString(row[0]);
            final art = row[4];
            if (name.isNotEmpty && art != null) {
              map[name] = art;
            }
          }
        }
        return map;
      });

  // Single-fetch product metadata cache to eliminate N+1 snapshot streams.
  final Map<String, Map<String, dynamic>> _productCache =
      <String, Map<String, dynamic>>{};
  final Set<String> _productInFlight = <String>{};
  final Set<String> _productFailed = <String>{};

  Stream<QuerySnapshot<Map<String, dynamic>>>? _ordersStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _draftsStream;
  String? _streamUid;
  String? _processing;
  String _search = '';

  void _ensureStreams(String uid) {
    if (_streamUid == uid && _ordersStream != null) return;
    _streamUid = uid;
    final db = FirebaseFirestore.instance;
    // Composite index (customerId ASC, createdAt DESC) is defined in firestore.indexes.json.
    _ordersStream = widget.useSandbox
        ? db
              .collection('orders')
              .where('customerId', isEqualTo: uid)
              .orderBy('createdAt', descending: true)
              .limit(50)
              .snapshots()
        : db
              .collection('users')
              .doc(uid)
              .collection('order_previews')
              .orderBy('createdAt', descending: true)
              .limit(50)
              .snapshots();
    _draftsStream = widget.useSandbox
        ? db
              .collection('users')
              .doc(uid)
              .collection('group_checkout_drafts')
              .limit(30)
              .snapshots()
        : null;
  }

  void _retryStreams(String uid) {
    setState(() {
      _streamUid = null;
      _ordersStream = null;
      _draftsStream = null;
      _ensureStreams(uid);
    });
  }

  void _ensureProductLoaded(String productId) {
    if (!widget.useSandbox ||
        productId.isEmpty ||
        _productCache.containsKey(productId) ||
        _productInFlight.contains(productId) ||
        _productFailed.contains(productId)) {
      return;
    }
    _productInFlight.add(productId);
    FirebaseFirestore.instance
        .collection('products')
        .doc(productId)
        .get()
        .then((snap) {
          _productInFlight.remove(productId);
          if (!mounted) return;
          if (snap.exists) {
            setState(() {
              _productCache[productId] = readMap(snap.data());
            });
          } else {
            _productFailed.add(productId);
          }
        })
        .catchError((Object _) {
          _productInFlight.remove(productId);
          _productFailed.add(productId);
        });
  }

  List<Map<String, dynamic>> _extractItems(
    Map<String, dynamic> data,
    bool preview,
  ) {
    final rawItems = readList(data['items']);
    if (rawItems.isNotEmpty) {
      return rawItems.map((entry) {
        final item = readMap(entry);
        final pricePaise = preview && !item.containsKey('pricePaise')
            ? readInt(item['price']) * 100
            : readInt(item['pricePaise']);
        return <String, dynamic>{...item, 'pricePaise': pricePaise};
      }).toList();
    }
    final productName = readString(data['productName']);
    if (productName.isEmpty) return <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'productId': readString(data['productId']),
        'name': productName,
        'unit': readString(data['productUnit']),
        'quantity': readInt(data['quantity'], 1),
        'pricePaise': readInt(data['unitPricePaise']),
      },
    ];
  }

  String _paymentLabel(Map<String, dynamic> data, bool preview) {
    if (preview) {
      return readString(data['payment'], 'Sample order');
    }
    return switch (readString(data['paymentMethod'])) {
      'razorpay_test' => 'Razorpay test',
      'demo_online' => 'Simulated online',
      _ => 'Cash on delivery',
    };
  }

  Future<void> _cancelOrder(String orderId, String paymentMethod) async {
    final isRazorpay = paymentMethod == 'razorpay_test';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          isRazorpay
              ? 'Request cancel & refund?'
              : 'Cancel this order?',
        ),
        content: Text(
          isRazorpay
              ? 'We will ask the server to cancel this Razorpay test order and initiate a refund request if supported.'
              : 'Reserved items will be returned to available stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.coral,
              foregroundColor: AppColors.bg,
            ),
            child: Text(isRazorpay ? 'Request cancel' : 'Cancel order'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _processing = orderId);
    try {
      final result = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('cancelPendingCodOrder')
          .call(<String, dynamic>{'orderId': orderId});
      final res = readMap(result.data);
      final status = readString(res['status'], 'cancelled');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              status == 'refund_pending'
                  ? 'Cancellation recorded. Refund is pending review.'
                  : 'Order cancelled.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not cancel the order.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not cancel the order. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = null);
    }
  }

  Future<void> _reorderItems(List<Map<String, dynamic>> items) async {
    final cart = widget.cart;
    if (cart == null || items.isEmpty) return;

    int added = 0;
    String? lastError;
    for (final item in items) {
      final productId = readString(item['productId']);
      if (productId.isEmpty) continue;
      Map<String, dynamic>? productData = _productCache[productId];
      if (productData == null && widget.useSandbox) {
        try {
          final snap = await FirebaseFirestore.instance
              .collection('products')
              .doc(productId)
              .get();
          if (snap.exists) {
            productData = readMap(snap.data());
            _productCache[productId] = productData;
          }
        } on FirebaseException {
          // Fall back to order snapshot data below.
        }
      }
      final qty = readInt(item['quantity'], 1).clamp(1, 10);
      final source = productData ?? item;
      final cartItem = CartItem(
        productId: productId,
        merchantId: readString(source['merchantId']),
        name: readString(source['name'], readString(item['name'], 'Product')),
        unit: readString(source['unit'], readString(item['unit'])),
        pricePaise: readInt(source['pricePaise'], readInt(item['pricePaise'])),
        mrpPaise: readInt(source['mrpPaise']),
        imagePath: readString(source['imagePath']).isEmpty
            ? null
            : readString(source['imagePath']),
        sampleAsset: readString(source['sampleAsset']).isEmpty
            ? null
            : readString(source['sampleAsset']),
        sampleIcon: readString(source['sampleIcon']).isEmpty
            ? null
            : readString(source['sampleIcon']),
        availableStock: source.containsKey('availableStock')
            ? readInt(source['availableStock'])
            : 20,
        quantity: qty,
      );
      final err = cart.addItem(cartItem);
      if (err == null) {
        added += qty;
      } else {
        lastError = err;
      }
    }

    if (!mounted) return;
    if (added > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            lastError == null
                ? 'Added $added ${added == 1 ? 'item' : 'items'} to your basket.'
                : 'Added $added ${added == 1 ? 'item' : 'items'}. Note: $lastError',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            lastError ?? 'Could not reorder items from this order.',
          ),
        ),
      );
    }
  }

  Future<void> _checkoutGroupDraft(String offerId) async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute<DeliveryDetails>(
        builder: (_) => const DeliveryForm(pilotMode: true),
      ),
    );
    if (!mounted || details == null) return;
    if (details.payment != 'Cash on delivery' &&
        details.payment != 'Demo online payment') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only cash on delivery or demo online is enabled for group checkouts.'),
        ),
      );
      return;
    }

    setState(() => _processing = offerId);
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      final result = await functions
          .httpsCallable('requestSandboxDeliveryQuote')
          .call(<String, dynamic>{
            'offerId': offerId,
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'instructions': details.instructions,
            if (details.latitude != null) 'latitude': details.latitude,
            if (details.longitude != null) 'longitude': details.longitude,
          });
      if (!mounted) return;
      final quote = readMap(result.data);
      final breakdown = readMap(quote['breakdown']);
      final deliveryFee = breakdown.containsKey('deliveryFeePaise')
          ? readInt(breakdown['deliveryFeePaise'])
          : quote.containsKey('deliveryFeePaise')
          ? readInt(quote['deliveryFeePaise'])
          : readInt(quote['feePaise']);
      final handlingFee = breakdown.containsKey('handlingFeePaise')
          ? readInt(breakdown['handlingFeePaise'])
          : readInt(quote['handlingFeePaise']);
      final smallCartFee = breakdown.containsKey('smallCartFeePaise')
          ? readInt(breakdown['smallCartFeePaise'])
          : readInt(quote['smallCartFeePaise']);
      final surgeFee = breakdown.containsKey('surgeFeePaise')
          ? readInt(breakdown['surgeFeePaise'])
          : readInt(quote['surgeFeePaise']);
      final totalPaise = breakdown.containsKey('totalPaise')
          ? readInt(breakdown['totalPaise'])
          : readInt(quote['totalPaise']);
      final subtotalPaise = breakdown.containsKey('subtotalPaise')
          ? readInt(breakdown['subtotalPaise'])
          : quote.containsKey('subtotalPaise')
          ? readInt(quote['subtotalPaise'])
          : (totalPaise - deliveryFee - handlingFee - smallCartFee - surgeFee)
                .clamp(0, totalPaise);
      final etaMins = breakdown.containsKey('etaMinutes')
          ? readInt(breakdown['etaMinutes'])
          : readInt(quote['etaMinutes']);
      final distKm = breakdown.containsKey('distanceKm')
          ? readDouble(breakdown['distanceKm'])
          : readDouble(quote['distanceKm']);
      final quoteId = readString(quote['quoteId']);

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Review group order'),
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
                _billRow('Item subtotal', formatPaise(subtotalPaise)),
                _billRow(
                  'Delivery fee',
                  deliveryFee == 0 ? 'FREE' : formatPaise(deliveryFee),
                  accent: deliveryFee == 0 ? AppColors.emerald : null,
                ),
                if (handlingFee > 0)
                  _billRow('Handling fee', formatPaise(handlingFee)),
                if (smallCartFee > 0)
                  _billRow('Small cart fee', formatPaise(smallCartFee)),
                if (surgeFee > 0)
                  _billRow('Surge fee', formatPaise(surgeFee)),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Divider(color: AppColors.border),
                ),
                _billRow(
                  'Grand total',
                  formatPaise(totalPaise),
                  bold: true,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Taxes included',
                  style: TextStyle(color: AppColors.textSubtle, fontSize: 11),
                ),
                const SizedBox(height: 12),
                Text(
                  'Deliver to ${details.name}\n${details.address}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sandbox test only: no payment is collected and no delivery is dispatched.',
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
      if (confirmed != true || !mounted) return;
      await functions.httpsCallable('placeGroupCodOrder').call(<String, dynamic>{
        'offerId': offerId,
        'quoteId': quoteId,
        'paymentMethod': details.payment == 'Demo online payment'
            ? 'demo_online'
            : 'cash_on_delivery',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Test order placed. No real delivery or payment was created.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.message ?? 'Could not complete the group checkout.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not complete the group checkout. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = null);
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

  Widget _productThumb(
    Map<String, dynamic> item, {
    required bool preview,
    double size = 60,
  }) {
    final name = readString(item['name'], 'Item');
    if (preview) {
      return FutureBuilder<Map<String, Object>>(
        future: _sampleArt,
        builder: (context, snapshot) {
          final art = snapshot.data?[name];
          return ProductImage(
            path: null,
            size: size,
            borderRadius: 12,
            sampleAsset: art is int ? 'assets/products/$art.png' : null,
            sampleIcon: art is String ? art : null,
            semanticLabel: name,
          );
        },
      );
    }
    final productId = readString(item['productId']);
    if (productId.isNotEmpty && !_productCache.containsKey(productId)) {
      _ensureProductLoaded(productId);
    }
    final cached = _productCache[productId];
    final imagePath = readString(
      cached?['imagePath'],
      readString(item['imagePath']),
    );
    final sampleAsset = readString(
      cached?['sampleAsset'],
      readString(item['sampleAsset']),
    );
    final sampleIcon = readString(
      cached?['sampleIcon'],
      readString(item['sampleIcon']),
    );
    return ProductImage(
      path: imagePath.isEmpty ? null : imagePath,
      sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
      sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
      size: size,
      borderRadius: 12,
      semanticLabel: name,
    );
  }

  void _openTrackingSheet(String orderId, Map<String, dynamic> initialData) {
    final preview = readString(initialData['status']) == 'preview';
    final stream = widget.useSandbox && !preview
        ? FirebaseFirestore.instance.collection('orders').doc(orderId).snapshots()
        : null;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheetContext) {
        if (stream == null) {
          return _buildTrackingSheetBody(sheetContext, orderId, initialData);
        }
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: stream,
          builder: (context, snap) {
            final data = snap.hasData && snap.data!.exists
                ? readMap(snap.data!.data())
                : initialData;
            return _buildTrackingSheetBody(sheetContext, orderId, data);
          },
        );
      },
    );
  }

  Widget _buildTrackingSheetBody(
    BuildContext sheetContext,
    String orderId,
    Map<String, dynamic> data,
  ) {
    final status = readString(data['status'], 'unknown');
    final preview = status == 'preview';
    final items = _extractItems(data, preview);
    final totalPaise = data.containsKey('totalPaise')
        ? readInt(data['totalPaise'])
        : readInt(data['total']) * 100;
    final subtotalPaise = data.containsKey('subtotalPaise')
        ? readInt(data['subtotalPaise'])
        : items.fold<int>(
            0,
            (sum, it) =>
                sum + readInt(it['pricePaise']) * readInt(it['quantity'], 1),
          );
    final bill = readMap(data['billBreakdown']);
    final deliveryFeePaise = data.containsKey('deliveryFeePaise')
        ? readInt(data['deliveryFeePaise'])
        : readInt(bill['deliveryFeePaise']);
    final handlingFeePaise = bill.containsKey('handlingFeePaise')
        ? readInt(bill['handlingFeePaise'])
        : readInt(data['handlingFeePaise']);
    final smallCartFeePaise = bill.containsKey('smallCartFeePaise')
        ? readInt(bill['smallCartFeePaise'])
        : readInt(data['smallCartFeePaise']);
    final surgeFeePaise = bill.containsKey('surgeFeePaise')
        ? readInt(bill['surgeFeePaise'])
        : readInt(data['surgeFeePaise']);
    final surgeReason = readString(
      bill['surgeReason'],
      readString(data['surgeReason']),
    );
    final couponCode = readString(
      data['couponCode'],
      readString(bill['couponCode']),
    );
    final couponDiscountPaise = bill.containsKey('couponDiscountPaise')
        ? readInt(bill['couponDiscountPaise'])
        : readInt(data['couponDiscountPaise']);
    final tipPaise = data.containsKey('tipPaise')
        ? readInt(data['tipPaise'])
        : readInt(bill['tipPaise']);
    final mrpSavingsPaise = bill.containsKey('mrpSavingsPaise')
        ? readInt(bill['mrpSavingsPaise'])
        : readInt(data['mrpSavingsPaise']);
    final paymentMethod = readString(data['paymentMethod']);
    final paymentStatus = readString(data['paymentStatus']);
    final substitutionNotes = readString(data['substitutionNotes']);
    final substitutionPref = readString(data['substitutionPref']);
    final riderName = readString(data['riderName']);
    final riderVehicle = readString(data['riderVehicle']);
    final hasRiderLoc =
        (data['riderLatitude'] != null && data['riderLongitude'] != null) ||
        readMap(data['riderLocation']).isNotEmpty;
    final etaMinutes = readInt(data['etaMinutes'], readInt(bill['etaMinutes']));
    final reason = readString(
      data['rejectionReason'],
      readString(
        data['cancelledReason'],
        readString(
          data['failedDeliveryReason'],
          readString(data['cancellationReason']),
        ),
      ),
    );
    final created = readTimestamp(data['createdAt']);
    final reviewed = readBool(data['reviewed']);
    final isActive = _activeStatuses.contains(status);
    final showOtp =
        widget.useSandbox && !preview && _otpVisibleStatuses.contains(status);
    final isBusy = _processing == orderId;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) => SafeArea(
        child: ListView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            MediaQuery.viewInsetsOf(context).bottom + 24,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preview
                            ? 'Order preview'
                            : 'Order #${orderId.length > 8 ? orderId.substring(orderId.length - 8).toUpperCase() : orderId.toUpperCase()}',
                        style: const TextStyle(
                          color: AppColors.textSubtle,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        orderStatusLabel(status),
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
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
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isActive && etaMinutes > 0) EtaBadge(minutes: etaMinutes),
                Text(
                  '${formatPaise(totalPaise)} · ${created == null ? 'Recently placed' : formatShortDateTime(created)}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            if (showOtp) ...[
              const SizedBox(height: 16),
              _DeliveryOtpCard(orderId: orderId),
            ],
            if (!preview && (riderName.isNotEmpty || readString(data['riderId']).isNotEmpty)) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.emerald.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.emerald.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.delivery_dining_rounded,
                        color: AppColors.emerald,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            riderName.isEmpty
                                ? 'Delivery partner assigned'
                                : riderName,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            riderVehicle.isEmpty
                                ? 'On the way with your order'
                                : riderVehicle,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasRiderLoc)
                      const StatusPill(
                        label: 'Live GPS',
                        color: AppColors.emerald,
                        icon: Icons.gps_fixed_rounded,
                      ),
                  ],
                ),
              ),
            ],
            if (!preview) ...[
              const SizedBox(height: 18),
              const Text(
                'Order timeline',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              _buildTimeline(status, reason),
            ],
            const SizedBox(height: 18),
            const Text(
              'Items',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    Row(
                      children: [
                        _productThumb(items[i], preview: preview, size: 46),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                readString(items[i]['name'], 'Product'),
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'Qty ${readInt(items[i]['quantity'], 1)}${readString(items[i]['unit']).isEmpty ? '' : ' · ${readString(items[i]['unit'])}'}',
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          formatPaise(
                            readInt(items[i]['pricePaise']) *
                                readInt(items[i]['quantity'], 1),
                          ),
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    if (i < items.length - 1)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(color: AppColors.border),
                      ),
                  ],
                  if (substitutionPref.isNotEmpty ||
                      substitutionNotes.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Divider(color: AppColors.border),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        [
                          if (substitutionPref.isNotEmpty)
                            'If unavailable: ${_formatSubPref(substitutionPref)}',
                          if (substitutionNotes.isNotEmpty)
                            'Note: $substitutionNotes',
                        ].join('\n'),
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Bill breakdown',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _billRow('Item subtotal', formatPaise(subtotalPaise)),
                  if (mrpSavingsPaise > 0)
                    _billRow(
                      'MRP savings',
                      '-${formatPaise(mrpSavingsPaise)}',
                      accent: AppColors.emerald,
                    ),
                  if (!preview)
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
                      couponCode.isEmpty
                          ? 'Coupon discount'
                          : 'Coupon ($couponCode)',
                      '-${formatPaise(couponDiscountPaise)}',
                      accent: AppColors.emerald,
                    ),
                  if (tipPaise > 0)
                    _billRow('Rider tip', formatPaise(tipPaise)),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(color: AppColors.border),
                  ),
                  _billRow('Grand total', formatPaise(totalPaise), bold: true),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      StatusPill(
                        label: _paymentLabel(data, preview),
                        color: AppColors.blue,
                      ),
                      if (paymentStatus.isNotEmpty)
                        StatusPill(
                          label: paymentStatus.replaceAll('_', ' '),
                          color: paymentStatus == 'test_captured' ||
                                  paymentStatus == 'simulated_paid'
                              ? AppColors.emerald
                              : AppColors.amber,
                        ),
                      if (!preview)
                        const StatusPill(
                          label: 'Taxes included',
                          color: AppColors.textMuted,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Delivery details',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    readString(data['recipient'], 'Recipient'),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  if (readString(data['phone']).isNotEmpty)
                    Text(
                      readString(data['phone']),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    readString(data['address'], 'No address recorded'),
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  if (readString(data['instructions']).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Note: ${readString(data['instructions'])}',
                      style: const TextStyle(
                        color: AppColors.textSubtle,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.useSandbox &&
                !preview &&
                status == 'delivered' &&
                !reviewed) ...[
              const SizedBox(height: 18),
              _OrderReviewCard(orderId: orderId),
            ],
            if (widget.useSandbox &&
                !preview &&
                status == 'delivered' &&
                reviewed) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.emerald.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.emerald.withValues(alpha: 0.4),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.verified_rounded, color: AppColors.emerald, size: 18),
                    SizedBox(width: 8),
                    Text(
                      'Thanks for rating this order!',
                      style: TextStyle(
                        color: AppColors.emerald,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                if (widget.cart != null && !preview && items.isNotEmpty)
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _reorderItems(items);
                      },
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: const Text('Reorder items'),
                    ),
                  ),
                if (widget.cart != null &&
                    !preview &&
                    items.isNotEmpty &&
                    status == 'pending_merchant')
                  const SizedBox(width: 10),
                if (!preview && status == 'pending_merchant')
                  Expanded(
                    child: OutlinedButton(
                      onPressed: isBusy
                          ? null
                          : () {
                              Navigator.pop(sheetContext);
                              _cancelOrder(orderId, paymentMethod);
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.coral,
                        side: BorderSide(
                          color: AppColors.coral.withValues(alpha: 0.55),
                        ),
                      ),
                      child: Text(
                        paymentMethod == 'razorpay_test'
                            ? 'Request refund'
                            : 'Cancel order',
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatSubPref(String pref) {
    return switch (pref) {
      'replace_similar' => 'Replace with similar item',
      'refund' || 'refund_item' => 'Refund unavailable item',
      'call_me' => 'Call me before replacing',
      _ => pref.replaceAll('_', ' '),
    };
  }

  Widget _buildTimeline(String status, String reason) {
    final isTerminal = status == 'cancelled' ||
        status == 'rejected' ||
        status == 'failed_delivery' ||
        status == 'refund_pending';
    final currentIndex = _timelineSteps.indexOf(status);

    if (isTerminal) {
      final accent = orderStatusColor(status);
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, color: accent, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    orderStatusLabel(status),
                    style: TextStyle(
                      color: accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  if (reason.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      reason,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    const labels = <String, String>{
      'pending_merchant': 'Order placed',
      'accepted': 'Store accepted',
      'picking': 'Packing your bag',
      'ready_for_pickup': 'Ready for pickup',
      'rider_assigned': 'Rider assigned',
      'picked_up': 'Picked up from store',
      'out_for_delivery': 'Out for delivery',
      'delivered': 'Delivered',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          for (var i = 0; i < _timelineSteps.length; i++) ...[
            Builder(
              builder: (_) {
                final step = _timelineSteps[i];
                final done = currentIndex >= 0 && i < currentIndex;
                final current = i == currentIndex;
                final color = current
                    ? AppColors.lime
                    : done
                    ? AppColors.emerald
                    : AppColors.textSubtle;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: current || done
                                ? color.withValues(alpha: 0.18)
                                : Colors.transparent,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: color,
                              width: current ? 2 : 1.5,
                            ),
                          ),
                          child: done
                              ? Icon(Icons.check_rounded, size: 13, color: color)
                              : current
                              ? Center(
                                  child: Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                        if (i < _timelineSteps.length - 1)
                          Container(
                            width: 2,
                            height: 22,
                            color: done ? AppColors.emerald : AppColors.border,
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          labels[step] ?? orderStatusLabel(step),
                          style: TextStyle(
                            color: current
                                ? AppColors.textPrimary
                                : done
                                ? AppColors.textMuted
                                : AppColors.textSubtle,
                            fontWeight: current
                                ? FontWeight.w800
                                : done
                                ? FontWeight.w600
                                : FontWeight.w500,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOrderCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = readMap(doc.data());
    final status = readString(data['status'], 'unknown');
    final preview = status == 'preview';
    final totalPaise = data.containsKey('totalPaise')
        ? readInt(data['totalPaise'])
        : readInt(data['total']) * 100;
    final items = _extractItems(data, preview);
    final created = readTimestamp(data['createdAt']);
    final dateText = created == null
        ? 'Recently placed'
        : formatShortDateTime(created);
    final payment = _paymentLabel(data, preview);
    final statusColor = orderStatusColor(status);
    final isActive = _activeStatuses.contains(status);
    final etaMins = readInt(data['etaMinutes']);
    final isBusy = _processing == doc.id;
    final paymentMethod = readString(data['paymentMethod']);

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isActive
              ? AppColors.lime.withValues(alpha: 0.4)
              : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openTrackingSheet(doc.id, data),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      status == 'cancelled' ||
                              status == 'rejected' ||
                              status == 'failed_delivery'
                          ? Icons.close_rounded
                          : status == 'delivered'
                          ? Icons.check_circle_outline_rounded
                          : status == 'out_for_delivery' ||
                                status == 'picked_up'
                          ? Icons.delivery_dining_rounded
                          : status == 'ready_for_pickup' ||
                                status == 'picking'
                          ? Icons.inventory_2_outlined
                          : Icons.schedule_rounded,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                orderStatusLabel(status),
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            Text(
                              formatPaise(totalPaise),
                              style: const TextStyle(
                                color: AppColors.lime,
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '$dateText · $payment',
                              style: const TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                            if (isActive && etaMins > 0)
                              EtaBadge(minutes: etaMins),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (items.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 60,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) => _productThumb(
                      items[index],
                      preview: preview,
                      size: 60,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              const Divider(color: AppColors.border),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text(
                    'Track & details',
                    style: TextStyle(
                      color: AppColors.lime,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.lime,
                    size: 18,
                  ),
                  const Spacer(),
                  if (widget.cart != null && !preview && items.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _reorderItems(items),
                      icon: const Icon(Icons.replay_rounded, size: 16),
                      label: const Text('Reorder'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  if (!preview && status == 'pending_merchant')
                    TextButton(
                      onPressed: isBusy
                          ? null
                          : () => _cancelOrder(doc.id, paymentMethod),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.coral,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        isBusy
                            ? 'Wait…'
                            : paymentMethod == 'razorpay_test'
                            ? 'Refund'
                            : 'Cancel',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) {
      return const EmptyStateCard(
        icon: Icons.receipt_long_outlined,
        title: 'Sign in to view orders',
        subtitle: 'Track live deliveries, delivery OTPs, and past orders here.',
      );
    }

    _ensureStreams(user.uid);

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        TextField(
          onChanged: (value) =>
              setState(() => _search = value.trim().toLowerCase()),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'Search your orders',
          ),
        ),
        const SizedBox(height: 20),
        if (widget.useSandbox && _draftsStream != null) ...[
          const SectionHeader(title: 'Group checkouts'),
          const SizedBox(height: 4),
          const Text(
            'After a group reaches its target, your reserved item appears here.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _draftsStream,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text(
                  'Could not load group checkouts.',
                  style: TextStyle(color: AppColors.coral, fontSize: 13),
                );
              }
              if (!snapshot.hasData) {
                return const LinearProgressIndicator(
                  color: AppColors.lime,
                  backgroundColor: AppColors.cardElevated,
                );
              }
              if (snapshot.data!.docs.isEmpty) {
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Text(
                    'No pending group checkouts right now.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                  ),
                );
              }
              final now = DateTime.now();
              return Column(
                children: snapshot.data!.docs.map((doc) {
                  final data = readMap(doc.data());
                  final deadline = readTimestamp(data['checkoutDeadline']);
                  final status = readString(data['status'], 'unavailable');
                  final productName = readString(
                    data['productName'],
                    'Group item',
                  );
                  final unitPricePaise = readInt(data['unitPricePaise']);
                  final canCheckout = status == 'awaiting_checkout' &&
                      deadline != null &&
                      deadline.isAfter(now);
                  final isBusy = _processing == doc.id;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    color: AppColors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: canCheckout
                            ? AppColors.emerald.withValues(alpha: 0.5)
                            : AppColors.border,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  productName,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                              StatusPill(
                                label: status.replaceAll('_', ' '),
                                color: canCheckout
                                    ? AppColors.emerald
                                    : AppColors.textMuted,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${formatPaise(unitPricePaise)}${deadline != null ? ' · Checkout by ${formatShortDateTime(deadline)}' : ''}',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          if (status == 'awaiting_checkout') ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: _processing == null && canCheckout
                                    ? () => _checkoutGroupDraft(doc.id)
                                    : null,
                                child: Text(
                                  isBusy
                                      ? 'Preparing quote…'
                                      : canCheckout
                                      ? 'Review & checkout'
                                      : 'Checkout window expired',
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 22),
        ],
        const SectionHeader(title: 'Orders'),
        const SizedBox(height: 10),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _ordersStream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ErrorStateCard(
                message: 'Could not load orders. Please try again.',
                onRetry: () => _retryStreams(user.uid),
              );
            }
            if (!snapshot.hasData) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              );
            }
            if (snapshot.data!.docs.isEmpty) {
              return const EmptyStateCard(
                icon: Icons.shopping_bag_outlined,
                title: 'No orders yet',
                subtitle: 'Place an order from the shop to track it live here.',
              );
            }
            final docs = snapshot.data!.docs.where((doc) {
              if (_search.isEmpty) return true;
              final data = readMap(doc.data());
              final itemsText = readList(data['items'])
                  .map((e) => readString(readMap(e)['name']))
                  .join(' ');
              final haystack =
                  '${doc.id} ${readString(data['productName'])} $itemsText ${orderStatusLabel(readString(data['status']))}'
                      .toLowerCase();
              return haystack.contains(_search);
            }).toList();
            if (docs.isEmpty) {
              return const EmptyStateCard(
                icon: Icons.search_off_rounded,
                title: 'No matching orders',
                subtitle: 'Try searching by item name or order status.',
              );
            }
            return Column(children: docs.map(_buildOrderCard).toList());
          },
        ),
      ],
    );
  }
}

class _DeliveryOtpCard extends StatefulWidget {
  const _DeliveryOtpCard({required this.orderId});

  final String orderId;

  @override
  State<_DeliveryOtpCard> createState() => _DeliveryOtpCardState();
}

class _DeliveryOtpCardState extends State<_DeliveryOtpCard> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _secretStream;

  @override
  void initState() {
    super.initState();
    _secretStream = FirebaseFirestore.instance
        .collection('order_secrets')
        .doc(widget.orderId)
        .snapshots();
  }

  @override
  void didUpdateWidget(covariant _DeliveryOtpCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId) {
      _secretStream = FirebaseFirestore.instance
          .collection('order_secrets')
          .doc(widget.orderId)
          .snapshots();
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _secretStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const SizedBox.shrink();
        }
        final data = readMap(snapshot.data?.data());
        final otp = readString(
          data['otp'],
          readString(
            data['deliveryOtp'],
            readString(data['code'], readString(data['pin'])),
          ),
        );
        if (otp.isEmpty) {
          return const SizedBox.shrink();
        }
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.limeMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppColors.lime.withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.pin_outlined,
                color: AppColors.lime,
                size: 26,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Delivery OTP',
                      style: TextStyle(
                        color: AppColors.lime,
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Share this PIN only with your rider at handover.',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.lime.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  otp.split('').join(' '),
                  style: const TextStyle(
                    color: AppColors.lime,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OrderReviewCard extends StatefulWidget {
  const _OrderReviewCard({required this.orderId});

  final String orderId;

  @override
  State<_OrderReviewCard> createState() => _OrderReviewCardState();
}

class _OrderReviewCardState extends State<_OrderReviewCard> {
  final TextEditingController _commentController = TextEditingController();
  int _productRating = 5;
  int _deliveryRating = 5;
  bool _submitting = false;
  bool _submitted = false;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || _submitted) return;
    setState(() => _submitting = true);
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('submitOrderReview')
          .call(<String, dynamic>{
            'orderId': widget.orderId,
            'rating': _productRating,
            'deliveryRating': _deliveryRating,
            'comment': _commentController.text.trim(),
          });
      if (!mounted) return;
      setState(() => _submitted = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Thanks for your review!')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not submit your review.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not submit your review. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _starRow(String label, int value, ValueChanged<int> onChanged) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(5, (i) {
            final star = i + 1;
            final active = star <= value;
            return InkWell(
              onTap: _submitting ? null : () => onChanged(star),
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  active ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: active ? AppColors.amber : AppColors.textSubtle,
                  size: 26,
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_submitted) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.emerald.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: AppColors.emerald.withValues(alpha: 0.4),
          ),
        ),
        child: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: AppColors.emerald),
            SizedBox(width: 8),
            Text(
              'Review submitted. Thank you!',
              style: TextStyle(
                color: AppColors.emerald,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.amber.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Rate your order',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          _starRow(
            'Products',
            _productRating,
            (v) => setState(() => _productRating = v),
          ),
          _starRow(
            'Delivery',
            _deliveryRating,
            (v) => setState(() => _deliveryRating = v),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _commentController,
            maxLines: 2,
            maxLength: 400,
            decoration: const InputDecoration(
              hintText: 'Share a quick note (optional)',
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submitting ? null : _submit,
              child: Text(_submitting ? 'Submitting…' : 'Submit rating'),
            ),
          ),
        ],
      ),
    );
  }
}
