import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'app_state.dart';
import 'app_theme.dart';
import 'role_dashboard_router.dart';

class RiderStudio extends StatefulWidget {
  const RiderStudio({
    super.key,
    this.embedded = false,
  });

  final bool embedded;

  @override
  State<RiderStudio> createState() => _RiderStudioState();
}

class _RiderStudioState extends State<RiderStudio>
    with SingleTickerProviderStateMixin {
  final FirebaseFunctions _functions = FirebaseFunctions.instanceFor(
    region: 'us-central1',
  );

  late final TabController _tabController;
  bool _togglingOnline = false;
  bool _updatingGps = false;
  bool _actionBusy = false;
  String? _acceptingOrderId;
  String? _lastGpsLabel;
  int _accountNonce = 0;
  int _dispatchNonce = 0;
  int _activeOrderNonce = 0;
  int _earningsNonce = 0;

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _accountStream;
  String _subscribedAccountUid = '';
  int _subscribedAccountNonce = -1;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _dispatchStream;
  int _subscribedDispatchNonce = -1;

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _activeOrderStream;
  String _subscribedActiveOrderId = '';
  int _subscribedActiveOrderNonce = -1;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _earningsStream;
  String _subscribedEarningsUid = '';
  int _subscribedEarningsNonce = -1;

  Stream<DocumentSnapshot<Map<String, dynamic>>> _accountStreamFor(String uid) {
    if (_accountStream == null ||
        _subscribedAccountUid != uid ||
        _subscribedAccountNonce != _accountNonce) {
      _subscribedAccountUid = uid;
      _subscribedAccountNonce = _accountNonce;
      _accountStream = FirebaseFirestore.instance
          .collection('rider_accounts')
          .doc(uid)
          .snapshots();
    }
    return _accountStream!;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _dispatchStreamFor() {
    if (_dispatchStream == null ||
        _subscribedDispatchNonce != _dispatchNonce) {
      _subscribedDispatchNonce = _dispatchNonce;
      _dispatchStream = FirebaseFirestore.instance
          .collection('delivery_dispatch')
          .where('status', isEqualTo: 'open')
          .limit(30)
          .snapshots();
    }
    return _dispatchStream!;
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _activeOrderStreamFor(
    String orderId,
  ) {
    if (_activeOrderStream == null ||
        _subscribedActiveOrderId != orderId ||
        _subscribedActiveOrderNonce != _activeOrderNonce) {
      _subscribedActiveOrderId = orderId;
      _subscribedActiveOrderNonce = _activeOrderNonce;
      _activeOrderStream = FirebaseFirestore.instance
          .collection('orders')
          .doc(orderId)
          .snapshots();
    }
    return _activeOrderStream!;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _earningsStreamFor(String uid) {
    if (_earningsStream == null ||
        _subscribedEarningsUid != uid ||
        _subscribedEarningsNonce != _earningsNonce) {
      _subscribedEarningsUid = uid;
      _subscribedEarningsNonce = _earningsNonce;
      _earningsStream = FirebaseFirestore.instance
          .collection('orders')
          .where('riderId', isEqualTo: uid)
          .limit(30)
          .snapshots();
    }
    return _earningsStream!;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.coral.withValues(alpha: 0.92) : null,
      ),
    );
  }

  String _errorMessage(Object error, String fallback) {
    if (error is FirebaseFunctionsException) {
      final msg = error.message?.trim() ?? '';
      if (msg.isNotEmpty) return msg;
    }
    if (error is FirebaseException) {
      final msg = error.message?.trim() ?? '';
      if (msg.isNotEmpty) return msg;
    }
    return fallback;
  }

  String _orderTail(String id) {
    final upper = id.trim().toUpperCase();
    if (upper.length <= 6) return upper;
    return upper.substring(upper.length - 6);
  }

  bool _isCod(String paymentMethod) {
    final normalized = paymentMethod.trim().toLowerCase();
    return normalized == 'cod' ||
        normalized == 'cash' ||
        normalized.contains('cash on delivery') ||
        normalized.split(RegExp(r'[\s_-]+')).contains('cod');
  }

  Future<void> _setOnline(bool value) async {
    if (_togglingOnline) return;
    setState(() => _togglingOnline = true);
    try {
      await _functions.httpsCallable('setRiderAvailability').call({
        'isOnline': value,
      });
      if (!mounted) return;
      _showSnack(value ? 'You are now online.' : 'You are now offline.');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not change availability status.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _togglingOnline = false);
    }
  }

  Future<void> _acceptDelivery(String orderId) async {
    if (_acceptingOrderId != null) return;
    setState(() => _acceptingOrderId = orderId);
    try {
      await _functions.httpsCallable('riderAcceptDelivery').call({
        'orderId': orderId,
      });
      if (!mounted) return;
      _showSnack('Delivery accepted! Head to the store for pickup.');
      _tabController.animateTo(1);
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not accept this delivery.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _acceptingOrderId = null);
    }
  }

  Future<void> _updateDelivery({
    required Map<String, dynamic> payload,
    required String successMessage,
  }) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await _functions.httpsCallable('riderUpdateDelivery').call(payload);
      if (!mounted) return;
      _showSnack(successMessage);
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not update delivery status.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _verifyPickupCode(String orderId) async {
    final result = await showSafeFieldsDialog(
      context,
      title: 'Verify Pickup Code',
      subtitle: 'Ask the picker for the 4-digit pickup code on the sealed bag.',
      confirmLabel: 'Confirm Pickup',
      fields: [
        DialogFieldSpec(
          label: '4-digit pickup code',
          hint: 'e.g. 4821',
          maxLength: 4,
          keyboardType: TextInputType.number,
          validator: (value) {
            final cleaned = (value ?? '').trim();
            if (!RegExp(r'^\d{4}$').hasMatch(cleaned)) {
              return 'Enter the exact 4-digit code.';
            }
            return null;
          },
        ),
      ],
    );
    if (result == null || !mounted) return;
    await _updateDelivery(
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'picked_up',
        'code': result[0].trim(),
      },
      successMessage: 'Pickup confirmed.',
    );
  }

  Future<void> _startOutForDelivery(String orderId) async {
    await _updateDelivery(
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'out_for_delivery',
      },
      successMessage: 'Trip marked out for delivery.',
    );
  }

  Future<void> _completeDeliveryWithOtp(String orderId) async {
    final result = await showSafeFieldsDialog(
      context,
      title: 'Complete Delivery (OTP)',
      subtitle: 'Ask the customer for their 4-digit delivery OTP to finish.',
      confirmLabel: 'Complete Delivery',
      fields: [
        DialogFieldSpec(
          label: '4-digit customer OTP',
          hint: 'e.g. 7390',
          maxLength: 4,
          keyboardType: TextInputType.number,
          validator: (value) {
            final cleaned = (value ?? '').trim();
            if (!RegExp(r'^\d{4}$').hasMatch(cleaned)) {
              return 'Enter the exact 4-digit OTP.';
            }
            return null;
          },
        ),
      ],
    );
    if (result == null || !mounted) return;
    await _updateDelivery(
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'delivered',
        'code': result[0].trim(),
      },
      successMessage: 'Delivery completed! Earnings updated.',
    );
  }

  Future<void> _reportFailedDelivery(String orderId) async {
    final result = await showSafeFieldsDialog(
      context,
      title: 'Report Failed Delivery',
      subtitle: 'Select or enter why this delivery could not be completed.',
      confirmLabel: 'Submit Report',
      fields: [
        DialogFieldSpec(
          label: 'Failure reason',
          hint: 'Describe the issue',
          maxLines: 3,
          maxLength: 300,
          presets: const <String>[
            'Customer unreachable',
            'Wrong address',
            'Customer refused delivery',
            'Cash payment issue',
          ],
          validator: (value) {
            if ((value ?? '').trim().length < 3) {
              return 'Enter at least 3 characters.';
            }
            return null;
          },
        ),
      ],
    );
    if (result == null || !mounted) return;
    await _updateDelivery(
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'failed_delivery',
        'reason': result[0].trim(),
      },
      successMessage: 'Failed delivery reported.',
    );
  }

  Future<void> _updateGpsLocation(String orderId) async {
    if (_updatingGps) return;
    setState(() => _updatingGps = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        _showSnack('Turn on device location services to share GPS.', isError: true);
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        _showSnack('Location permission is required to update GPS.', isError: true);
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      await _functions.httpsCallable('updateRiderLocation').call({
        'latitude': position.latitude,
        'longitude': position.longitude,
        'orderId': orderId,
      });
      if (!mounted) return;
      final lat = position.latitude.toStringAsFixed(4);
      final lng = position.longitude.toStringAsFixed(4);
      setState(() => _lastGpsLabel = '$lat, $lng');
      _showSnack('GPS location updated ($lat, $lng).');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not fetch or send your GPS location.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _updatingGps = false);
    }
  }

  Widget _wrapShell(Widget child) {
    if (widget.embedded) return child;
    return Scaffold(
      appBar: AppBar(title: const Text('Rider Hub')),
      body: SafeArea(child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _wrapShell(
        const Padding(
          padding: EdgeInsets.all(16),
          child: EmptyStateCard(
            icon: Icons.delivery_dining_outlined,
            title: 'Sign in required',
            subtitle: 'Please sign in with an approved rider account to access deliveries.',
          ),
        ),
      );
    }

    return _wrapShell(
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        key: ValueKey<String>('rider-account-${user.uid}-$_accountNonce'),
        stream: _accountStreamFor(user.uid),
        builder: (context, snapshot) {
          final streamError = snapshot.error;
          if (streamError != null) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: ErrorStateCard(
                message: _errorMessage(
                  streamError,
                  'Could not load your rider profile.',
                ),
                onRetry: () => setState(() => _accountNonce++),
              ),
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final doc = snapshot.data;
          final data = doc?.data() ?? <String, dynamic>{};
          final status = doc != null && doc.exists
              ? readString(data['status'])
              : '';
          if (status != 'approved') {
            return RoleAccessDeniedView(
              role: AppRole.rider,
              status: status.isEmpty ? null : status,
              onReturnToShop: () {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                } else {
                  _showSnack('Switch back to Shop using the role bar above.');
                }
              },
            );
          }

          final isOnline = readBool(
            data['isOnline'],
            readBool(data['online']),
          );
          final activeOrderId = readString(data['activeOrderId']);
          final earningsPaise = readInt(data['earningsPaise']);
          final codCashOnHandPaise = readInt(data['codCashOnHandPaise']);
          final completedDeliveries = readInt(data['completedDeliveries']);
          final vehicleType = readString(data['vehicleType']);
          final vehicleNumber = readString(data['vehicleNumber']);

          return Column(
            children: [
              _buildStatusHeader(
                isOnline: isOnline,
                activeOrderId: activeOrderId,
                vehicleType: vehicleType,
                vehicleNumber: vehicleNumber,
              ),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  indicator: BoxDecoration(
                    color: AppColors.limeMuted,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.lime.withValues(alpha: 0.45),
                    ),
                  ),
                  labelColor: AppColors.lime,
                  unselectedLabelColor: AppColors.textMuted,
                  labelStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                  tabs: [
                    const Tab(text: 'Available'),
                    Tab(
                      text: activeOrderId.isNotEmpty
                          ? 'Active Trip ●'
                          : 'Active Trip',
                    ),
                    const Tab(text: 'Earnings'),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildAvailableTab(
                      isOnline: isOnline,
                      activeOrderId: activeOrderId,
                    ),
                    _buildActiveTripTab(activeOrderId: activeOrderId),
                    _buildEarningsTab(
                      uid: user.uid,
                      earningsPaise: earningsPaise,
                      codCashOnHandPaise: codCashOnHandPaise,
                      completedDeliveries: completedDeliveries,
                      vehicleType: vehicleType,
                      vehicleNumber: vehicleNumber,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStatusHeader({
    required bool isOnline,
    required String activeOrderId,
    required String vehicleType,
    required String vehicleNumber,
  }) {
    final vehicleLabel = [
      if (vehicleType.isNotEmpty) vehicleType,
      if (vehicleNumber.isNotEmpty) vehicleNumber,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isOnline
                ? AppColors.emerald.withValues(alpha: 0.45)
                : AppColors.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline ? AppColors.emerald : AppColors.textSubtle,
                boxShadow: isOnline
                    ? [
                        BoxShadow(
                          color: AppColors.emerald.withValues(alpha: 0.45),
                          blurRadius: 8,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isOnline ? 'Online · Ready for dispatch' : 'Offline',
                    style: TextStyle(
                      color: isOnline
                          ? AppColors.emerald
                          : AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    activeOrderId.isNotEmpty
                        ? 'Active order #${_orderTail(activeOrderId)}'
                        : (vehicleLabel.isNotEmpty
                              ? vehicleLabel
                              : 'Toggle on to receive nearby orders'),
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            if (_togglingOnline)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Switch(
                value: isOnline,
                onChanged: _setOnline,
                thumbColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return AppColors.bg;
                  }
                  return AppColors.textMuted;
                }),
                trackColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return AppColors.emerald;
                  }
                  return AppColors.cardElevated;
                }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvailableTab({
    required bool isOnline,
    required String activeOrderId,
  }) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      key: ValueKey<String>('dispatch-$_dispatchNonce'),
      stream: _dispatchStreamFor(),
      builder: (context, snapshot) {
        final streamError = snapshot.error;
        if (streamError != null) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorStateCard(
              message: _errorMessage(
                streamError,
                'Could not load open delivery dispatches.',
              ),
              onRetry: () => setState(() => _dispatchNonce++),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snapshot.data?.docs ??
            const <QueryDocumentSnapshot<Map<String, dynamic>>>[];

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            if (!isOnline)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.amber.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.amber.withValues(alpha: 0.4),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline_rounded, color: AppColors.amber, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Go online using the switch above before accepting deliveries.',
                        style: TextStyle(
                          color: AppColors.amber,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (activeOrderId.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.blue.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.route_rounded, color: AppColors.blue, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Complete your active trip before accepting a new job.',
                        style: TextStyle(
                          color: AppColors.blue,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _tabController.animateTo(1),
                      child: const Text('View'),
                    ),
                  ],
                ),
              ),
            if (docs.isEmpty)
              const EmptyStateCard(
                icon: Icons.delivery_dining_outlined,
                title: 'No open deliveries right now',
                subtitle:
                    'New packed orders waiting for pickup will appear here instantly.',
              )
            else
              for (final doc in docs)
                _buildDispatchCard(
                  orderId: doc.id,
                  data: doc.data(),
                  canAccept: isOnline &&
                      activeOrderId.isEmpty &&
                      _acceptingOrderId == null,
                ),
          ],
        );
      },
    );
  }

  Widget _buildDispatchCard({
    required String orderId,
    required Map<String, dynamic> data,
    required bool canAccept,
  }) {
    final storeName = readString(data['storeName'], 'Nearby Store');
    final areaHint = readString(data['areaHint'], 'Local delivery zone');
    final itemCount = readInt(data['itemCount'], 1);
    final distanceKm = readDouble(data['distanceKm']);
    final payoutPaise = readInt(data['payoutPaise']);
    final paymentMethod = readString(
      data['paymentMethod'],
      readString(data['payment'], 'Prepaid'),
    );
    final cod = _isCod(paymentMethod);
    final isAcceptingThis = _acceptingOrderId == orderId;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    storeName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  formatPaise(payoutPaise),
                  style: const TextStyle(
                    color: AppColors.emerald,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.location_on_outlined,
                  size: 15,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    areaHint,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                StatusPill(
                  label: cod ? 'COD' : 'Prepaid',
                  color: cod ? AppColors.amber : AppColors.emerald,
                  icon: cod ? Icons.payments_outlined : Icons.verified_outlined,
                ),
                StatusPill(
                  label: '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  color: AppColors.blue,
                  icon: Icons.inventory_2_outlined,
                ),
                if (distanceKm > 0)
                  StatusPill(
                    label: '${distanceKm.toStringAsFixed(1)} km',
                    color: AppColors.purple,
                    icon: Icons.route_outlined,
                  ),
                StatusPill(
                  label: '#${_orderTail(orderId)}',
                  color: AppColors.textMuted,
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: canAccept ? () => _acceptDelivery(orderId) : null,
                icon: isAcceptingThis
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: Text(
                  isAcceptingThis ? 'Accepting…' : 'Accept Delivery',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveTripTab({required String activeOrderId}) {
    if (activeOrderId.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: EmptyStateCard(
          icon: Icons.route_outlined,
          title: 'No active trip',
          subtitle: 'Accept an open job from the Available tab to start delivering.',
          action: FilledButton.icon(
            onPressed: () => _tabController.animateTo(0),
            icon: const Icon(Icons.list_alt_rounded, size: 18),
            label: const Text('Browse Available Jobs'),
          ),
        ),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey<String>('active-order-$activeOrderId-$_activeOrderNonce'),
      stream: _activeOrderStreamFor(activeOrderId),
      builder: (context, snapshot) {
        final streamError = snapshot.error;
        if (streamError != null) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorStateCard(
              message: _errorMessage(
                streamError,
                'Could not load active trip details.',
              ),
              onRetry: () => setState(() => _activeOrderNonce++),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final doc = snapshot.data;
        if (doc == null || !doc.exists) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: EmptyStateCard(
              icon: Icons.search_off_rounded,
              title: 'Trip unavailable',
              subtitle:
                  'Order #${_orderTail(activeOrderId)} could not be found or is no longer assigned to you.',
            ),
          );
        }

        final data = doc.data() ?? <String, dynamic>{};
        final status = readString(data['status']).toLowerCase();
        final storeName = readString(
          data['storeName'],
          readString(data['merchantStoreName'], 'Store Pickup'),
        );
        final bagCode = readString(data['bagCode']);
        final customerName = readString(
          data['recipient'],
          readString(data['customerName'], 'Customer'),
        );
        final phone = readString(data['phone'], readString(data['customerPhone']));
        final address = readString(
          data['address'],
          readString(data['deliveryAddress']),
        );
        final instructions = readString(
          data['instructions'],
          readString(data['deliveryInstructions']),
        );
        final paymentMethod = readString(
          data['paymentMethod'],
          readString(data['payment'], 'Prepaid'),
        );
        final cod = _isCod(paymentMethod);
        final totalPaise = data['totalPaise'] != null
            ? readInt(data['totalPaise'])
            : readInt(data['total']) * 100;

        final stepIndex = switch (status) {
          'rider_assigned' => 0,
          'picked_up' => 1,
          'out_for_delivery' => 2,
          'delivered' => 3,
          _ => 0,
        };

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Order #${_orderTail(activeOrderId)}',
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        StatusPill(
                          label: orderStatusLabel(status),
                          color: orderStatusColor(status),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _TripStepper(currentStep: stepIndex),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cod
                    ? AppColors.amber.withValues(alpha: 0.14)
                    : AppColors.emerald.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: cod
                      ? AppColors.amber.withValues(alpha: 0.5)
                      : AppColors.emerald.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    cod ? Icons.payments_rounded : Icons.verified_rounded,
                    color: cod ? AppColors.amber : AppColors.emerald,
                    size: 26,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cod
                              ? 'Collect ${formatPaise(totalPaise)} cash'
                              : 'Prepaid · ₹0 to collect',
                          style: TextStyle(
                            color: cod ? AppColors.amber : AppColors.emerald,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          cod
                              ? 'Verify cash collected before entering customer OTP.'
                              : 'Paid online via Razorpay sandbox.',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pickup Point',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(
                          Icons.storefront_rounded,
                          color: AppColors.lime,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            storeName,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (bagCode.isNotEmpty)
                          StatusPill(
                            label: bagCode,
                            color: AppColors.purple,
                            icon: Icons.shopping_bag_outlined,
                          ),
                      ],
                    ),
                    const Divider(height: 22),
                    const Text(
                      'Customer Drop-off',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _infoRow(Icons.person_outline_rounded, customerName),
                    if (phone.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _infoRow(Icons.phone_outlined, phone),
                    ],
                    if (address.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _infoRow(Icons.location_on_outlined, address),
                    ],
                    if (instructions.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'Notes: $instructions',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (status == 'rider_assigned')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _actionBusy
                      ? null
                      : () => _verifyPickupCode(activeOrderId),
                  icon: const Icon(Icons.pin_outlined, size: 18),
                  label: Text(
                    _actionBusy ? 'Updating…' : 'Verify Pickup Code',
                  ),
                ),
              )
            else if (status == 'picked_up')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _actionBusy
                      ? null
                      : () => _startOutForDelivery(activeOrderId),
                  icon: const Icon(Icons.navigation_outlined, size: 18),
                  label: Text(_actionBusy ? 'Updating…' : 'Start Delivery'),
                ),
              )
            else if (status == 'out_for_delivery')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _actionBusy
                      ? null
                      : () => _completeDeliveryWithOtp(activeOrderId),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.emerald,
                    foregroundColor: AppColors.bg,
                  ),
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: Text(
                    _actionBusy ? 'Completing…' : 'Complete Delivery (OTP)',
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _updatingGps
                        ? null
                        : () => _updateGpsLocation(activeOrderId),
                    icon: _updatingGps
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location_rounded, size: 18),
                    label: Text(
                      _updatingGps ? 'Locating…' : 'Update GPS Location',
                    ),
                  ),
                ),
              ],
            ),
            if (_lastGpsLabel != null) ...[
              const SizedBox(height: 6),
              Text(
                'Last GPS sent: $_lastGpsLabel',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSubtle,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _actionBusy
                    ? null
                    : () => _reportFailedDelivery(activeOrderId),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.coral,
                  side: BorderSide(
                    color: AppColors.coral.withValues(alpha: 0.45),
                  ),
                ),
                icon: const Icon(Icons.report_problem_outlined, size: 18),
                label: const Text('Report Failed Delivery'),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _infoRow(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEarningsTab({
    required String uid,
    required int earningsPaise,
    required int codCashOnHandPaise,
    required int completedDeliveries,
    required String vehicleType,
    required String vehicleNumber,
  }) {
    final vehicleText = [
      if (vehicleType.isNotEmpty) vehicleType,
      if (vehicleNumber.isNotEmpty) vehicleNumber,
    ].join(' ');

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: KpiTile(
                label: 'Total Earnings',
                value: formatPaise(earningsPaise),
                icon: Icons.account_balance_wallet_outlined,
                accent: AppColors.emerald,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: KpiTile(
                label: 'COD Cash to Deposit',
                value: formatPaise(codCashOnHandPaise),
                icon: Icons.payments_outlined,
                accent: AppColors.amber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: KpiTile(
                label: 'Completed Trips',
                value: '$completedDeliveries',
                icon: Icons.check_circle_outline_rounded,
                accent: AppColors.lime,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: KpiTile(
                label: 'Vehicle',
                value: vehicleText.isNotEmpty ? vehicleText : 'Not set',
                icon: Icons.two_wheeler_outlined,
                accent: AppColors.blue,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SectionHeader(title: 'Recent Completed Deliveries'),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          key: ValueKey<String>('earnings-$uid-$_earningsNonce'),
          stream: _earningsStreamFor(uid),
          builder: (context, snapshot) {
            final streamError = snapshot.error;
            if (streamError != null) {
              return ErrorStateCard(
                message: _errorMessage(
                  streamError,
                  'Could not load completed delivery history.',
                ),
                onRetry: () => setState(() => _earningsNonce++),
              );
            }
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }

            final deliveredDocs = (snapshot.data?.docs ??
                    const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
                .where(
                  (doc) =>
                      readString(doc.data()['status']).toLowerCase() ==
                      'delivered',
                )
                .toList();

            deliveredDocs.sort((a, b) {
              final aTime = readTimestamp(a.data()['deliveredAt']) ??
                  readTimestamp(a.data()['updatedAt']) ??
                  readTimestamp(a.data()['createdAt']);
              final bTime = readTimestamp(b.data()['deliveredAt']) ??
                  readTimestamp(b.data()['updatedAt']) ??
                  readTimestamp(b.data()['createdAt']);
              if (aTime == null && bTime == null) return 0;
              if (aTime == null) return 1;
              if (bTime == null) return -1;
              return bTime.compareTo(aTime);
            });

            if (deliveredDocs.isEmpty) {
              return const EmptyStateCard(
                icon: Icons.history_rounded,
                title: 'No completed trips yet',
                subtitle: 'Delivered orders and payouts will show up here.',
              );
            }

            return Column(
              children: [
                for (final doc in deliveredDocs)
                  _buildDeliveredRow(doc.id, doc.data()),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildDeliveredRow(String orderId, Map<String, dynamic> data) {
    final storeName = readString(
      data['storeName'],
      readString(data['merchantStoreName'], 'Store order'),
    );
    final deliveredAt = readTimestamp(data['deliveredAt']) ??
        readTimestamp(data['updatedAt']) ??
        readTimestamp(data['createdAt']);
    final paymentMethod = readString(
      data['paymentMethod'],
      readString(data['payment'], 'Prepaid'),
    );
    final cod = _isCod(paymentMethod);
    final payoutPaise = readInt(
      data['riderPayoutPaise'],
      readInt(data['deliveryFeePaise']),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.emerald.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.check_rounded,
                color: AppColors.emerald,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '#${_orderTail(orderId)} · $storeName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    formatShortDateTime(deliveredAt),
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  payoutPaise > 0 ? formatPaise(payoutPaise) : 'Done',
                  style: const TextStyle(
                    color: AppColors.emerald,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                StatusPill(
                  label: cod ? 'COD' : 'Prepaid',
                  color: cod ? AppColors.amber : AppColors.blue,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TripStepper extends StatelessWidget {
  const _TripStepper({required this.currentStep});

  final int currentStep;

  static const List<String> _labels = <String>[
    'Assigned',
    'Picked up',
    'On the way',
    'Delivered',
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < _labels.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: i <= currentStep
                        ? AppColors.lime
                        : AppColors.cardElevated,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: i <= currentStep
                        ? AppColors.lime
                        : AppColors.textSubtle,
                    fontSize: 10,
                    fontWeight:
                        i == currentStep ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (i < _labels.length - 1) const SizedBox(width: 6),
        ],
      ],
    );
  }
}
